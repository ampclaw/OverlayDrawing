# OverlayDrawing

Draw and talk over any app, finish with a searchable Markdown note.

A lightweight, native macOS menu-bar app for live annotation and reading notes.

[**Download v0.2.0-beta (.dmg)**](https://github.com/ampclaw/OverlayDrawing/releases/download/v0.2.0-beta/OverlayDrawing.dmg) · [Release notes](https://github.com/ampclaw/OverlayDrawing/releases/tag/v0.2.0-beta) · macOS 13+ · Apple silicon

![Present mode: draw on top of a slide while you present](docs/demo-present.gif)

![Learn mode: highlight what you are reading and keep a clean note](docs/demo-learn.gif)

## Modes

OverlayDrawing has two modes:

- **Present** — Explain on a real slide or shared screen. Draw arrows and circles over any app while you talk, let strokes auto-fade, then use Finish note to save a searchable Markdown note.
- **Learn** — Capture what you are reading into a workspace. Highlight the key sentence, add a margin note, and save key points and highlights as a Markdown note.

## How it works

1. Launch OverlayDrawing from the menu bar.
2. Switch to **Present** or **Learn** in the floating HUD.
3. Hold **`⌃ Control`** to draw (or drag to draw). Press **`Esc`** to stop drawing.
4. Use **Finish note** / Save Note (`⌘⇧S`) when you want to keep what you marked.
5. The note is saved as Markdown with the annotated image, OCR transcript, highlights, and timestamps where the app produces them.

## Highlights

- **Global toggle (`⌘⇧D`) & `Esc`** — turn drawing on/off in Present, or release pointer confinement in Learn
- **Normal mouse by default** — with Draw ON, quick clicks and scrolling reach the app underneath
- **Drag to draw** — press and drag to draw a stroke; hold still for 0.5 seconds to place a dot
- **Hold `⌃ Control` to draw** — move the mouse while holding Control to draw without holding the mouse button
- **Hold `⌥ Option` for mouse access** — pass through to apps in Present, or free the pointer in Learn
- **6 tools (`1`–`6`)** — Pen, Line, Rectangle, Circle, Arrow, and Highlighter
- **Auto-fade** — strokes can disappear automatically after 1–60 seconds (Present mode)
- **Floating HUD** — Present/Learn switch, color picker, stroke size, Undo (`⌘Z`), Clear (`⌘⇧X`), and note/export controls
- **Learn capture (`⌘⇧R`)** — capture what you are reading into a Learn workspace, annotate it, copy OCR text, or save a note
- **1-click PNG export** — composites your annotations with the screen underneath
- **Save Note (`⌘⇧S`)** — writes a Markdown note with the annotated screen, key points, highlights, annotations, and a focused OCR transcript
- **Transcribe (`⌃⌥⌘T`)** — records microphone and Mac system audio, transcribes on-device, and saves a standalone Markdown transcript
- **On-device by default** — OCR and transcription run on this Mac; the deterministic Markdown note still saves without Apple Intelligence

## Support and feedback

- Support development: [Ko-fi](https://ko-fi.com/ampclaw)
- Send feedback: [Feedback form](https://ampclaw.github.io/?product=overlaydrawing#feedback)

## Files

| File | Purpose |
|------|---------|
| `OverlayDrawing/main.swift` | Explicit NSApplication entry point |
| `OverlayDrawing/AppDelegate.swift` | Menu bar item, global hotkeys (`⌘⇧D`, `⌘⇧S`, `⌘⇧R`, `⌃⌥⌘T`, `Esc`, `1`–`6`), Accessibility prompt, note handoff, Open/Copy/Reveal Last Note |
| `OverlayDrawing/OverlayWindow.swift` | Transparent `NSPanel` above all windows, mode switching, `⌥`/`⌃` pass-through, direct fallback |
| `OverlayDrawing/HoldToDrawController.swift` | Session event tap, 0.5-second hold state machine, event replay, permission recovery |
| `OverlayDrawing/DrawingCursorView.swift` | Non-interactive hold-progress arc and brush cursor |
| `OverlayDrawing/CanvasView.swift` | Stroke capture, trackpad touch mapping, highlighter, auto-fade, PNG export |
| `OverlayDrawing/DrawingModel.swift` | `DrawingTool`, pressure-aware `Stroke`, trackpad coordinate mapping, and shape model types |
| `OverlayDrawing/ToolbarPanel.swift` | Floating HUD — Present/Learn switch, draw toggle, color, size, tools, fade, undo/clear, Save Note, PNG export, Learn capture, Transcribe, status pills |
| `OverlayDrawing/ReadCaptureWindow.swift` | Learn capture window with annotation canvas, OCR copy, and Save Note |
| `OverlayDrawing/ReadNoteCoordinator.swift` | Converts Learn annotations into a Markdown note artifact |
| `OverlayDrawing/NoteExportCoordinator.swift` | Two-phase Save Note pipeline: capture → OCR → annotations → fast deterministic Markdown, then background AI enrichment updates the same file |
| `OverlayDrawing/ScreenCaptureService.swift` | Hides overlay UI, captures the screen below it, and composites strokes at native scale |
| `OverlayDrawing/TextRecognitionService.swift` | On-device Vision OCR with accurate recognition on a downscaled capture and a fast fallback |
| `OverlayDrawing/AnnotationBuilder.swift` | Deterministic stroke-to-text matching (highlights, boxes, circles, arrows, underlines, freehand) |
| `OverlayDrawing/NoteEnricher.swift` | Optional Apple Intelligence enrichment via Foundation Models, with a strict on-device fallback |
| `OverlayDrawing/NoteTextSanitizer.swift` | Validates model quotations against OCR and sanitizes tags |
| `OverlayDrawing/MarkdownNoteRenderer.swift` | Builds the YAML frontmatter, knowledge sections, grounded References section, primary/secondary transcript, escaping, and deterministic fallback text |
| `OverlayDrawing/NoteStorage.swift` | Slugging, collision handling, remembered notes folder, and atomic Markdown + PNG writes |
| `OverlayDrawing/TranscriptCoordinator.swift` | Transcription state machine: permissions → temp session → capture → recognition → Markdown, with generation guards |
| `OverlayDrawing/TranscriptCoordinator+Live.swift` | Production wiring for the transcription dependency graph |
| `OverlayDrawing/TranscriptModels.swift` | Transcript sources, entries, sessions, duration formatting, chunks, manifest, and state |
| `OverlayDrawing/TranscriptTempStore.swift` | Per-session temp directory, JSON manifest, incremental chunk deletion, and launch cleanup |
| `OverlayDrawing/TranscriptRenderer.swift` | Standalone transcript Markdown: frontmatter, on-device marker, timestamped entries |
| `OverlayDrawing/TranscriptPermissions.swift` | Microphone, Speech Recognition, Screen Recording, on-device locale checks and actionable messages |
| `OverlayDrawing/AudioCaptureController.swift` | `AVAudioEngine` mic tap + `ScreenCaptureKit` system audio, converted to 16 kHz mono PCM and rotated into 45-second chunks |
| `OverlayDrawing/SpeechTranscriber.swift` | `SFSpeechRecognizer` behind a `SpeechTranscribing` protocol, always `requiresOnDeviceRecognition` |
| `OverlayDrawing/NoteModels.swift` | Note-specific models plus capture, OCR, annotation, and image helpers |
| `OverlayDrawing/StrokeRenderer.swift` | Draws strokes into the note's capture bitmap |
| `OverlayDrawing/NoteProgressPanel.swift` | Non-modal failure/retry card; normal saves stay silent in the background |
| `OverlayDrawingTests/` | Unit tests for geometry, OCR association, Markdown/YAML, quotation validation, slugs, and collisions |
| `OverlayDrawing/WelcomeWindow.swift` | First-launch onboarding window |
| `OverlayDrawing/Assets.xcassets` | Native macOS `AppIcon` asset catalog |
| `OverlayDrawing/Info.plist` | `LSUIElement` + sandbox disabled (required for `screenSaverWindow` level) |
| `docs/` | Landing page assets and demo media |
| `LAUNCH.md` | Beta launch and validation checklist |

## Build & Run from Source

1. Open `OverlayDrawing.xcodeproj` in Xcode (macOS 13.0+ target).
2. Build & Run (`⌘R`), or run via CLI:
   ```bash
   xcodebuild -project OverlayDrawing.xcodeproj -scheme OverlayDrawing -configuration Release -derivedDataPath build build
   ```
   Build with your Apple Development identity rather than `CODE_SIGN_IDENTITY="-"`. macOS ties Accessibility and Screen Recording grants to the app's code signature, and an ad-hoc rebuild gets a new identity every time.
3. Grant **Accessibility** access when prompted (required for the global `⌘⇧D` hotkey and hold-to-draw). If it is unavailable, Draw ON falls back to direct drawing and the HUD shows **Draw: ON** in orange.

**Save Note requirements**

- **Screen Recording access** is required so the saved image contains the screen behind your annotations. OverlayDrawing prompts once, then asks you to relaunch. Without it, the save fails with a clear message instead of writing an annotations-only image.
- Keep the same signed app in `/Applications` while testing. Switching between an ad-hoc Xcode build and a signed DMG build makes macOS treat them as different apps.
- The deterministic Markdown note (image, exact OCR transcript, key points, detected URLs/file paths in a References section, highlights, and annotation geometry) works on macOS 13+ and needs no AI. It prioritizes text inside your marks, or the frontmost window when you drew nothing.
- On-device knowledge sections use Apple Intelligence through Foundation Models on macOS 26+. Without Apple Intelligence, the note still saves and is labelled `ai: "none"`.
- All recognition and generation happen on-device. No screen content, OCR text, or note data is sent to a network service.

**Transcribe requirements**

- **Microphone access** is required for the Microphone source; **Speech Recognition access** is required for on-device transcription.
- **System audio** reuses the Screen Recording grant. If it is missing, the session continues with the microphone and marks System audio as not captured; if the microphone is also unavailable, the session refuses with a clear message.
- On-device recognition must support the current system language. When it does not, the app refuses with an actionable message instead of falling back to a server.
- Each transcript is a separate Markdown file named `<local timestamp>-audio-transcript.md` in the remembered notes folder. It never modifies the knowledge note and creates no image asset. Raw audio lives only in a temporary directory and is deleted after success, failure, cancellation, or the next launch.

Run the note and transcript unit tests with:

```bash
xcodebuild test -project OverlayDrawing.xcodeproj -scheme OverlayDrawingTests -configuration Debug -derivedDataPath build CODE_SIGN_IDENTITY="-"
```

## Demos

Two scripted demos drive the real app pipeline via `--demo` (normal launch is unchanged):

```bash
./demo/record.sh present   # Present: annotate a slide, auto-fade, save a note
./demo/record.sh learn     # Learn: capture, highlight, margin note, Markdown note
```

Each produces `demo/out/overlaydrawing-<mode>.mp4` and `.gif` from `demo/<mode>.json`.

## Usage

- The app has **no Dock icon** — it lives in your menu bar (`✏️`, turns to `🖊️` while drawing).
- Use the **Present | Learn** switch at the top-left of the HUD.
- Press **`⌘⇧D`** from any app to turn drawing ON. Press **`Esc`** or **`⌘⇧D`** to stop in Present; in Learn, **`Esc`** releases the pointer and keeps the canvas open.
- With Draw ON, quick clicks and scrolling pass through to the app underneath.
- Press and **drag** to draw a stroke at the pointer. To place a dot, hold the primary button stationary for 0.5 seconds and release.
- Hold **`⌃ Control`** and move the mouse to draw without holding the mouse button; releasing Control ends the stroke.
- In **Present**, hold **`⌥ Option`** while drawing is ON to click, drag, or scroll underneath immediately.
- In **Learn**, draw on the canvas with mouse/trackpad. Drag the canvas header to move it and the lower-right grip to resize it. Hold **`⌥ Option`** to temporarily free the pointer; **`Esc`** frees the pointer without closing the canvas.
- Press **`1`–`6`** while drawing is ON to switch tools (Pen, Line, Rectangle, Circle, Arrow, Highlighter), **`⌘Z`** to undo, or **`⌘⇧X`** to clear.
- Click the **export** icon to export a composited PNG.
- Press **`⌘⇧R`** to capture into a Learn workspace. Draw over the captured image, then use **Copy OCR** or **Save Note** in that window.
- Press **`⌘⇧S`** (or **Finish note** / Save Note in the UI) to write a Markdown note. The first save asks for a folder and remembers it. The note path is copied to the clipboard; **Open Last Note**, **Copy Last Note Path**, and **Reveal Last Note in Finder** are available in the menu bar.
- Press **`⌃⌥⌘T`** to record and transcribe microphone + Mac system audio on-device. The transcript is saved as a separate Markdown file in the same notes folder.

## Architecture Notes

```
NSScreenSaverWindowLevel + 2  ← ToolbarPanel (HUD)
NSScreenSaverWindowLevel + 1  ← OverlayWindow (transparent canvas)
Normal window level           ← All other apps (Safari, Keynote, etc.)
```

While Draw ON is idle, `ignoresMouseEvents = true` and a session event tap withholds a
primary press only long enough to decide whether it is a drag or a click. Moving past a
small threshold starts a stroke immediately; holding still for half a second places a dot;
a quick press and release is replayed to the app underneath.

If the event tap cannot be installed (for example Accessibility is denied), Draw ON uses
direct capture (`ignoresMouseEvents = false`) so drawing still works.

Learn mode draws an opaque canvas surface inside the full-screen transparent overlay. The pointer
is confined to the canvas by default. Option temporarily releases confinement and passes mouse
input through to other apps except over the draggable header and resize grip. Escape persistently
releases confinement without leaving Learn mode.

### Save Note pipeline

1. Snapshot visible strokes and source metadata.
2. Capture the screen below the overlay, then composite the strokes into one PNG.
3. Run Vision OCR on-device (`.accurate`, with a fast fallback when needed).
4. Derive annotation facts from stroke geometry (highlights, boxes, circles, arrows, underlines, freehand).
5. Immediately render and atomically write a deterministic Markdown note with the image, key points, highlights, annotations, and OCR transcript.
6. If Apple Intelligence is available, enrich the same Markdown file in the background with summary/terms/questions/references; a timeout or failure leaves the deterministic note intact.

The PNG export path stays separate and unchanged.

## Distribution (Beta vs. Notarized Release)

Because App Sandbox blocks `NSScreenSaverWindowLevel`, this app is distributed outside the Mac App Store (direct `.dmg` download or GitHub Releases).

- **v0.2 beta (not notarized):** Users who download the `.dmg` can allow it via **System Settings → Privacy & Security → Open Anyway**, or build directly from source in Xcode.
- **Permission testing:** Build the DMG with a stable signing identity (Apple Development or Developer ID). An ad-hoc DMG still runs locally, but every rebuild changes its code identity, and macOS will keep asking for Accessibility and Screen Recording.
- **Notarized release (with Apple Developer account):** Sign with a Developer ID Application certificate and run:
  `xcrun notarytool submit OverlayDrawing.dmg --apple-id ... --wait`
