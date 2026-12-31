#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-present}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEMO_DIR="$ROOT/demo"
OUT_DIR="$DEMO_DIR/out"
ASSETS_DIR="$DEMO_DIR/assets"
BUILD_APP="$ROOT/build/Build/Products/Debug/OverlayDrawing.app"
APP_BIN="$BUILD_APP/Contents/MacOS/OverlayDrawing"
STAMP="$(date +%Y%m%d-%H%M%S)"

# Learn is the single Learn scenario. "read" is a backward-compat alias.
if [[ "$MODE" == "write" ]]; then
  echo "The separate write demo is parked; use ./demo/record.sh learn (or read) for the single Learn scenario." >&2
  exit 1
fi
if [[ "$MODE" == "read" || "$MODE" == "learn" ]]; then
  MODE="learn"
  TIMELINE="$DEMO_DIR/learn.json"
else
  TIMELINE="$DEMO_DIR/$MODE.json"
fi

WORK="$OUT_DIR/${MODE}-${STAMP}"
mkdir -p "$WORK"

if [[ ! -f "$TIMELINE" ]]; then
  echo "Unknown demo mode: $MODE (missing $TIMELINE)" >&2
  exit 1
fi

echo "==> Building app"
xcodebuild -project "$ROOT/OverlayDrawing.xcodeproj" -scheme OverlayDrawing -configuration Debug -derivedDataPath "$ROOT/build" CODE_SIGNING_ALLOWED=NO build >/tmp/overlaydrawing-demo-build.log

echo "==> Using assets in $ASSETS_DIR"

VOICE="${DEMO_VOICE:-Samantha}"
RATE="${DEMO_RATE:-185}"
DURATION="$(python3 - "$TIMELINE" <<'PY'
import json,sys
t=json.load(open(sys.argv[1]))
end=0
for a in t.get('actions',[]): end=max(end, float(a.get('at',0)))
for s in t.get('subtitles',[]): end=max(end, float(s.get('at',0))+float(s.get('duration',0)))
print(max(12,int(end+2)))
PY
)"

echo "==> Generating narration"
NARRATION_AIFF="$WORK/narration.aiff"
NARRATION_WAV="$WORK/narration.wav"
python3 - "$TIMELINE" "$WORK" "$VOICE" "$RATE" <<'PY'
import json,sys,subprocess,os
timeline=json.load(open(sys.argv[1]))
work=sys.argv[2]; voice=sys.argv[3]; rate=sys.argv[4]
items=timeline.get('narration') or []
# fallback: narrate subtitles
if not items:
    items=[{"at":s["at"], "text":s["text"]} for s in timeline.get('subtitles',[])]
parts=[]
for i,it in enumerate(items):
    aiff=os.path.join(work,f'n_{i:02d}.aiff')
    wav=os.path.join(work,f'n_{i:02d}.wav')
    subprocess.run(['say','-v',voice,'-r',rate,'-o',aiff,it['text']], check=True)
    subprocess.run(['afconvert','-f','WAVE','-d','LEI16@44100',aiff,wav], check=True)
    parts.append((float(it['at']), wav))
# mix with silence offsets using ffmpeg
if not parts:
    subprocess.run(['ffmpeg','-y','-f','lavfi','-i','anullsrc=r=44100:cl=mono','-t','1',os.path.join(work,'narration.wav')], check=True)
    raise SystemExit
# build filter_complex
inputs=[]
filters=[]
for i,(at,wav) in enumerate(parts):
    inputs += ['-i', wav]
    delay_ms=max(0,int(at*1000))
    filters.append(f'[{i}:a]adelay={delay_ms}|{delay_ms}[a{i}]')
mix=''.join(f'[a{i}]' for i in range(len(parts)))
filters.append(f'{mix}amix=inputs={len(parts)}:normalize=0:duration=longest[aout]')
cmd=['ffmpeg','-y',*inputs,'-filter_complex',';'.join(filters),'-map','[aout]','-ar','44100','-ac','2',os.path.join(work,'narration.wav')]
subprocess.run(cmd, check=True)
PY

# Compute final duration including narration tail
DURATION="$(python3 - "$TIMELINE" "$NARRATION_WAV" <<'PY'
import json,sys,subprocess
t=json.load(open(sys.argv[1]))
end=0
for a in t.get('actions',[]): end=max(end, float(a.get('at',0)))
for s in t.get('subtitles',[]): end=max(end, float(s.get('at',0))+float(s.get('duration',0)))
# narration length
try:
    out=subprocess.check_output(['ffprobe','-v','error','-show_entries','format=duration','-of','default=noprint_wrappers=1:nokey=1',sys.argv[2]], text=True).strip()
    nar=float(out)
except Exception:
    nar=0
print(max(end+1.5, nar+1.0, 12))
PY
)"

echo "==> Demo duration: ${DURATION}s"

CAPTURE="$WORK/capture.mov"
DONE_FILE="$WORK/demo.done"
READY_FILE="$WORK/demo.ready"
WINDOW_ID_FILE="$WORK/demo.windowid"
BOUNDS_FILE="$WORK/demo.bounds"
rm -f "$DONE_FILE" "$READY_FILE" "$WINDOW_ID_FILE" "$BOUNDS_FILE"

echo "==> Launching demo app: $MODE"
"$APP_BIN" --demo "$MODE" --demo-timeline "$TIMELINE" --demo-done-file "$DONE_FILE" --demo-ready-file "$READY_FILE" --demo-window-id-file "$WINDOW_ID_FILE" --demo-bounds-file "$BOUNDS_FILE" >"$WORK/app.log" 2>&1 &
APP_PID=$!

# Wait for the app to show its window (fixture/overlay) before recording.
echo "==> Waiting for demo window..."
READY_DEADLINE=$(( $(date +%s) + 20 ))
while [[ ! -f "$READY_FILE" && $(date +%s) -lt $READY_DEADLINE ]]; do
  if ! kill -0 "$APP_PID" 2>/dev/null; then break; fi
  sleep 0.1
done
sleep 0.3

# Determine capture region. Prefer explicit bounds (fixture window region) so we
# don't record desktop/menubar/terminal. Fall back to full screen.
CAPTURE_ARGS=(-V "$(python3 -c "import sys,math; print(int(math.ceil(float('$DURATION') + 1.5)))")" -x "$CAPTURE")
if [[ -f "$BOUNDS_FILE" ]]; then
  BOUNDS="$(cat "$BOUNDS_FILE")"
  if [[ -n "$BOUNDS" ]]; then
    echo "==> Recording window region: $BOUNDS"
    CAPTURE_ARGS=(-R"$BOUNDS" "${CAPTURE_ARGS[@]}")
  else
    echo "==> Recording full screen (no bounds)"
    CAPTURE_ARGS=(-g "${CAPTURE_ARGS[@]}")
  fi
else
  echo "==> Recording full screen (no bounds file)"
  CAPTURE_ARGS=(-g "${CAPTURE_ARGS[@]}")
fi

echo "==> Starting screen capture (grant Screen Recording permission to your terminal if prompted)"
CAPTURE_START_EPOCH="$(python3 -c 'import time; print(time.time())')"
echo "==> Capture start epoch: $CAPTURE_START_EPOCH ($(date +%H:%M:%S))"
screencapture "${CAPTURE_ARGS[@]}" >/tmp/overlaydrawing-screencapture.log 2>&1 &
SC_PID=$!
echo "==> Screencapture PID: $SC_PID at $(date +%H:%M:%S)"

# Wait for app to emit done (or timeout). The screen capture keeps running to
# include the final frame and then finalizes on its own.
END_AT=$(( $(date +%s) + ${DURATION%.*} + 30 ))
while [[ ! -f "$DONE_FILE" && $(date +%s) -lt $END_AT ]]; do
  if ! kill -0 "$APP_PID" 2>/dev/null; then break; fi
  sleep 0.2
done

echo "==> Done seen at $(date +%H:%M:%S), waiting for capture to finalize"
# Let capture finalize on its own (fixed duration). Keep app alive so the
# fixture window stays on screen (avoids flashing desktop/terminal at tail).
wait "$SC_PID" 2>/dev/null || true
echo "==> Capture finalized at $(date +%H:%M:%S)"
# Now safe to stop app.
if kill -0 "$APP_PID" 2>/dev/null; then
  kill "$APP_PID" 2>/dev/null || true
fi
wait "$APP_PID" 2>/dev/null || true
# Safety: ensure cursor is visible even if app was killed before NSCursor.unhide().
python3 - <<'PY2'
try:
    from Quartz import CGDisplayShowCursor, CGMainDisplayID
    CGDisplayShowCursor(CGMainDisplayID())
except Exception:
    pass
PY2

if [[ ! -f "$CAPTURE" ]]; then
  echo "Screen capture missing. Make sure your terminal has Screen Recording permission." >&2
  echo "=== screencapture log ===" >&2
  tail -40 /tmp/overlaydrawing-screencapture.log >&2 || true
  echo "=== capture path: $CAPTURE ===" >&2
  ls -la "$(dirname "$CAPTURE")" >&2 || true
  exit 2
fi

# Trim the fixed-duration recording to the app's done signal (+0.35s pad).
# Anything after that is capture overrun and could expose the desktop or terminal.
if [[ -f "$DONE_FILE" ]]; then
  DONE_EPOCH="$(tr -d '[:space:]' < "$DONE_FILE")"
  CAPTURE_DUR="$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$CAPTURE")"
  TRIM_TO="$(python3 - "$DONE_EPOCH" "$CAPTURE_START_EPOCH" "$CAPTURE_DUR" <<'PY'
import sys
done, start, duration = map(float, sys.argv[1:4])
print(f'{max(0.0, min(duration, done - start + 0.35)):.3f}')
PY
)"
  echo "==> Done epoch: $DONE_EPOCH; capture duration: $CAPTURE_DUR; trimming to ${TRIM_TO}s (done signal)"
  TRIMMED="$WORK/capture-trimmed.mov"
  ffmpeg -y -i "$CAPTURE" -t "$TRIM_TO" -c:v libx264 -preset veryfast -crf 18 -pix_fmt yuv420p -an "$TRIMMED" >/tmp/overlaydrawing-ffmpeg-trim.log 2>&1
  CAPTURE="$TRIMMED"
fi

echo "==> Composing final video"
FINAL_MP4="$OUT_DIR/overlaydrawing-${MODE}.mp4"
FINAL_GIF="$OUT_DIR/overlaydrawing-${MODE}.gif"

# End card (match main video resolution so concat/GIF don't break)
CAP_W=$(ffprobe -v error -select_streams v:0 -show_entries stream=width -of csv=p=0 "$CAPTURE" | head -1)
CAP_H=$(ffprobe -v error -select_streams v:0 -show_entries stream=height -of csv=p=0 "$CAPTURE" | head -1)
MAIN_W=1920
MAIN_H=$(python3 -c "capw=int('$CAP_W'); caph=int('$CAP_H'); h=int(round(1920*caph/capw)); print(h if h%2==0 else h+1)")
ENDCARD="$WORK/endcard.png"
python3 - "$ENDCARD" "$MAIN_W" "$MAIN_H" <<'PY'
from PIL import Image, ImageDraw, ImageFont
import sys,os
W,H=int(sys.argv[2]),int(sys.argv[3])
img=Image.new('RGB',(W,H),(18,18,20))
d=ImageDraw.Draw(img)
def font(size):
    for p in ['/System/Library/Fonts/Supplemental/Arial.ttf','/System/Library/Fonts/Supplemental/Helvetica.ttc','/Library/Fonts/Arial.ttf']:
        if os.path.exists(p):
            try: return ImageFont.truetype(p,size)
            except: pass
    return ImageFont.load_default()
d.text((W/2, H/2-60), 'OverlayDrawing', fill=(245,245,245), font=font(72), anchor='mm')
d.text((W/2, H/2+30), 'Draw on top of any app. Keep the note when it matters.', fill=(180,180,185), font=font(34), anchor='mm')
d.text((W/2, H/2+110), 'github.com/ampclaw/OverlayDrawing', fill=(120,170,255), font=font(28), anchor='mm')
img.save(sys.argv[1])
PY

ffmpeg -y -i "$CAPTURE" -i "$NARRATION_WAV" \
  -filter_complex "[0:v]fps=30,scale=${MAIN_W}:${MAIN_H}:flags=lanczos,format=yuv420p[v0];[1:a]volume=1.0,apad[a0]" \
  -map "[v0]" -map "[a0]" -c:v libx264 -preset veryfast -crf 23 -c:a aac -b:a 160k -shortest "$WORK/main.mp4" >/tmp/overlaydrawing-ffmpeg-main.log 2>&1

ffmpeg -y -loop 1 -t 2.2 -i "$ENDCARD" -f lavfi -t 2.2 -i anullsrc=r=44100:cl=stereo \
  -filter_complex "[0:v]fps=30,scale=${MAIN_W}:${MAIN_H},format=yuv420p[v];[1:a]anull[a]" \
  -map "[v]" -map "[a]" -c:v libx264 -preset veryfast -crf 23 -c:a aac -b:a 160k -shortest "$WORK/endcard.mp4" >/tmp/overlaydrawing-ffmpeg-end.log 2>&1

printf "file '%s'\nfile '%s'\n" "$WORK/main.mp4" "$WORK/endcard.mp4" > "$WORK/concat.txt"
ffmpeg -y -f concat -safe 0 -i "$WORK/concat.txt" -c copy "$FINAL_MP4" >/tmp/overlaydrawing-ffmpeg-concat.log 2>&1

echo "==> Making GIF"
ffmpeg -y -i "$FINAL_MP4" \
  -vf "fps=12,scale=960:-1:flags=lanczos,split[s0][s1];[s0]palettegen=max_colors=96[p];[s1][p]paletteuse=dither=sierra2_4a" \
  -loop 0 "$FINAL_GIF" >/tmp/overlaydrawing-ffmpeg-gif.log 2>&1

# Trim GIF if too big
if [[ -f "$FINAL_GIF" ]]; then
  GIF_SIZE=$(stat -f%z "$FINAL_GIF")
  if [[ "$GIF_SIZE" -gt 10485760 ]]; then
    echo "==> GIF too large (${GIF_SIZE} bytes), compressing"
    ffmpeg -y -i "$FINAL_MP4" -vf "fps=10,scale=800:-1:flags=lanczos,split[s0][s1];[s0]palettegen=max_colors=64[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5" -loop 0 "$WORK/out-small.gif" >/tmp/overlaydrawing-ffmpeg-gif2.log 2>&1
    mv "$WORK/out-small.gif" "$FINAL_GIF"
  fi
fi

python3 - "$FINAL_MP4" "$FINAL_GIF" <<'PY'
import os,sys
for p in sys.argv[1:]:
    if os.path.exists(p):
        print(p, os.path.getsize(p))
PY

echo "==> Done"
echo "MP4: $FINAL_MP4"
echo "GIF: $FINAL_GIF"
