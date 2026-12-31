# OverlayDrawing — macOS Transparent Drawing Overlay

![OverlayDrawing demo](docs/demo.gif)

A lightweight, native Swift/AppKit menu-bar utility that lets you draw on top of any macOS app (Safari, Keynote, Xcode, Zoom, Loom) while screen sharing.

[**Download v0.2.0-beta (.dmg)**](https://github.com/ampclaw/OverlayDrawing/releases/download/v0.2.0-beta/OverlayDrawing.dmg) · [Release notes](https://github.com/ampclaw/OverlayDrawing/releases/tag/v0.2.0-beta) · macOS 13+ · Apple silicon

## Highlights

- **Global toggle (`⌘⇧D`) & `Esc` controls** — stop Present drawing, or release pointer confinement in Learn
- **Normal mouse by default** — with Draw ON, quick clicks and scrolling reach the app underneath
- **Drag to draw** — press and drag to draw a stroke immediately; hold still for 0.5 seconds to place a dot
- **Hold `⌃ Control` to draw** — move the mouse while holding Control to draw without holding the mouse button; release Control to end the stroke
- **Write canvas (Learn mode)** — draw with the trackpad or mouse on a movable, resizable canvas whose drawing area matches the trackpad's physical aspect ratio; Force Touch varies pen width
- **Hold `⌥ Option` to restore mouse access** — pass through to apps in Present, or freely move and resize the canvas in Learn
- **Present / Learn modes** — annotate live in Present, or capture/read/write and save notes in Learn, in a single HUD
- **Auto-fade laser mode** — strokes disappear automatically after 1–60 seconds (Present mode)
- **6 tools (`1`–`6` keys)** — Catmull-Rom smoothed Pen, Line, Rectangle, Circle, Arrow, and Highlighter
- **Floating HUD** — grouped Present/Learn controls, color picker, stroke size slider, Undo (`⌘Z`), Clear (`⌘⇧X`), minimize (`−`), and hide (`✕`); hide or restore the HUD from the menu bar
- **Active display detection** — automatically opens on whichever monitor your cursor is on
- **Capture for Reading (`⌘⇧R`)** — pins a screenshot in a window so you can highlight, box, and annotate it, then copy OCR text or save a note
- **1-click PNG export** — composites your annotations with the screen underneath and saves to Desktop
- **Save Note (`⌘⇧S`)** — writes a Markdown knowledge-base note with the annotated screen, key points, terms, highlights, annotations, relevant references, and a focused OCR transcript; the note path is copied for pasting into a terminal or Claude Code
- **Transcribe (`⌃⌥⌘T`)** — records the microphone and Mac system audio together, transcribes both on-device, and saves a standalone Markdown transcript
- **Fast save, then enrich** — the note and image are written as soon as capture and OCR finish; Apple Intelligence adds the title, summary, key points, terms, questions, references, tags, and freehand descriptions in the background, updating the same Markdown file
- **On-device only** — the deterministic Markdown note still saves without Apple Intelligence, focusing first on the annotated or frontmost window; audio is transcribed on this Mac and never uploaded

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
| `OverlayDrawing/ReadCaptureWindow.swift` | Pinned screenshot window with annotation canvas, OCR copy, and Save Note |
| `OverlayDrawing/ReadNoteCoordinator.swift` | Converts Learn-mode annotations into the same Markdown note artifact as Present mode |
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
| `docs/index.html` | Static landing page with demo video & interactive canvas preview (GitHub Pages) |
| `docs/demo.mp4` | 32-second trimmed web demo video |
| `docs/demo.gif` | Looping README demo GIF |
| `docs/og-preview.png` | Social preview / Open Graph banner |
| `LAUNCH.md` | Step-by-step beta launch & validation checklist |

## Build & Run from Source

1. Open `OverlayDrawing.xcodeproj` in Xcode (macOS 13.0+ target).
2. Build & Run (`⌘R`), or run via CLI:
   ```bash
   xcodebuild -project OverlayDrawing.xcodeproj -scheme OverlayDrawing -configuration Release -derivedDataPath build build
   ```
   Build with your Apple Development identity rather than `CODE_SIGN_IDENTITY="-"`. macOS ties Accessibility and Screen Recording grants to the app's code signature, and an ad-hoc rebuild gets a new identity every time, so macOS treats it as a new app and asks for permissions again.
3. Grant **Accessibility** access when prompted (required for the global `⌘⇧D` hotkey and hold-to-draw). If it is unavailable, Draw ON falls back to direct drawing and the HUD shows **Draw: ON** in orange.

**Save Note requirements**

- **Screen Recording access** is required so the saved image contains the screen behind your annotations. OverlayDrawing prompts once, then asks you to relaunch. Without it, the save fails with a clear message instead of writing an annotations-only image.
- Keep the same signed app in `/Applications` while testing. Switching between an ad-hoc Xcode build and a signed DMG build makes macOS treat them as different apps, so the permission appears to reset.
- The deterministic Markdown note (image, exact OCR transcript, key points, detected URLs/file paths in a References section, highlights, and annotation geometry) works on macOS 13+ and needs no AI. It prioritizes text inside your marks, or the frontmost window when you drew nothing.
- On-device knowledge sections use Apple Intelligence through Foundation Models on macOS 26+. Without Apple Intelligence, the note still saves and is labelled `ai: "none"`.
- Building the optional image-attachment path for handwriting/diagram reading requires a macOS 27.2+ SDK and `OVERLAY_IMAGE_ENRICHMENT`; it is off by default because the Xcode 27.0 beta SDK is not sufficient. Text-only enrichment still runs on macOS 26.
- All recognition and generation happen on-device. No screen content, OCR text, or note data is sent to a network service.

**Transcribe requirements**

- **Microphone access** is required for the Microphone source; **Speech Recognition access** is required for on-device transcription. OverlayDrawing requests both the first time you press Transcribe.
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
- Use the **Present | Learn** switch at the top-left of the HUD. **Present** is the live transparent overlay; **Learn** captures/reads/writes on a canvas so you can annotate, extract text, and save notes.
- Press **`⌘⇧D`** from any app to turn drawing ON. Press **`Esc`** or **`⌘⇧D`** to stop in Present; in Learn, **`Esc`** releases the pointer and keeps the canvas open. Switch away from Learn and back to relock, or press **`⌘⇧D`** to leave Learn.
- With Draw ON, quick clicks and scrolling pass through to the app underneath.
- Press and **drag** to draw a stroke at the pointer. To place a dot, hold the primary button stationary for 0.5 seconds and release. A press that is released without moving (or that happens over the HUD/menu bar) is passed through as a normal click.
- Hold **`⌃ Control`** and move the mouse to draw without holding the mouse button; releasing Control ends the stroke.
- In **Present**, hold **`⌥ Option`** while drawing is ON to click, drag, or scroll underneath immediately.
- In **Learn** mode, draw with one finger mapped across the canvas or click-drag with a mouse. The drawing area matches the trackpad's physical aspect ratio; Force Touch pressure changes pen width. Drag the canvas header to move it and the lower-right grip to resize it without changing its aspect ratio. Hold **`⌥ Option`** to temporarily free the pointer and pass mouse input through to other apps; the canvas header and resize grip remain draggable. Press **`Esc`** to free the pointer persistently without closing the canvas; switch modes and return to Learn to relock.
- Press **`1`–`6`** while drawing is ON to switch tools (Pen, Line, Rectangle, Circle, Arrow, Highlighter), **`⌘Z`** to undo, or **`⌘⇧X`** to clear all strokes.
- Click the **color well** to pick any stroke color; the picker stays above the overlay while drawing.
- Click the **export** icon in the HUD (or **Save Drawing to Desktop** in the menu) to export a composited PNG.
- Press **`⌘⇧R`**, click the **capture** icon in the HUD, or choose **Capture for Reading…** to pin a screenshot of the content underneath. Draw over the pinned image, then use **Copy OCR** or **Save Note** in that window. Use **Undo**/**Clear** there without affecting the live overlay.
- Press **`⌘⇧S`**, click the **Save Note** icon in the HUD, or choose **Save Note…** to write a Markdown knowledge note. The first save asks for a folder (defaulting to `~/Documents/OverlayDrawing Notes`) and remembers it. Each note is saved as `<local timestamp>-<slug>.md` with its image at `assets/<local timestamp>-<slug>.png`. Later saves run in the background: the deterministic note and image are written immediately, the HUD briefly shows **Saved**, and if Apple Intelligence is still working it shows **Adding summary…** before updating the same Markdown file with the summary, terms, questions, and references. The note path is copied to the clipboard automatically, so you can paste it into a terminal or Claude Code; **Copy Last Note Path** and **Reveal Last Note in Finder** remain available in the menu bar. Click the **Open** link in the status pill to open the saved note, or use **Open Last Note** in the menu bar after the pill clears. Prose focuses on text inside your marks or in the frontmost window; the collapsible transcript keeps text from other windows in a separate background section. A **References** section lists visible book, article, document, URL, or file references instead of app/display capture metadata.
- Press **`⌃⌥⌘T`**, click **Record** in the Present-mode HUD, or choose **Start Transcription** to record. The third-row pill shows the elapsed time; press again to stop. The microphone and Mac system audio are recorded together, transcribed sequentially on-device, and written as `<local timestamp>-audio-transcript.md` in the same notes folder. Recognized words are grouped into readable phrases, entries are labelled **Microphone** or **System audio**, and a microphone echo of nearby system audio is omitted so nothing is listed twice. A missing source is listed as not captured. Click **Open** on the saved-transcript pill or use **Open Last Transcript** in the menu bar. Recording does not change the canvas, strokes, PNG export, or Save Note.

## Architecture Notes

```
NSScreenSaverWindowLevel + 2  ← ToolbarPanel (HUD)
NSScreenSaverWindowLevel + 1  ← OverlayWindow (transparent canvas)
Normal window level           ← All other apps (Safari, Keynote, etc.)
```

While Draw ON is idle, `ignoresMouseEvents = true` and a session event tap withholds a
primary press only long enough to decide whether it is a drag or a click. Moving past a
small threshold starts a stroke immediately; holding still for half a second places a dot;
a quick press and release is replayed to the app underneath. The overlay therefore stays
click-through while strokes are driven by `HoldToDrawController` rather than by window
mouse capture.

If the event tap cannot be installed (for example Accessibility is denied), Draw ON uses
direct capture (`ignoresMouseEvents = false`) so drawing still works. The HUD shows
**Draw: ON** in orange, hold `⌃` to draw without the mouse button, `⌥` restores normal mouse
control, and the app retries the tap so it can return to controller-driven drawing once
permission is granted.

Learn mode draws an opaque canvas surface inside the full-screen transparent overlay, keeping
the touch-receiving view available even when the mouse cursor leaves the visible canvas.
AppKit's normalized trackpad touch positions map over a drawing area sized to the reported
trackpad aspect ratio, and Force Touch pressure events vary pen width. Mouse and trackpad
strokes are isolated so one input source cannot move or finish the other's stroke. The pointer
is confined to the canvas by default with the system cursor hidden. Option temporarily releases
confinement and passes mouse input through to other apps except over the draggable header and
resize grip. Escape persistently releases confinement without leaving Learn mode; switching
modes and returning to Learn relocks it.

### Save Note pipeline

1. Snapshot visible strokes and source metadata.
2. Capture the screen below the overlay without hiding the HUD or interrupting drawing, then composite the strokes into one PNG (long edge capped at 4096 px).
3. Run Vision OCR at `.accurate` with language correction on a downscaled capture, falling back to `.fast` only when nothing is recognized. PNG encoding runs concurrently with OCR.
4. Derive annotation facts from stroke geometry only — no model is involved in deciding what was highlighted, boxed, circled, underlined, or pointed at.
5. Partition recognized text into the annotated/frontmost window and background windows, collapse exact duplicate lines, and drop symbol-only fragments from prose.
6. Immediately render and atomically write a complete deterministic note with key points, detected URL/file references, highlights, annotations, and the full transcript. The HUD shows **Saved** at this point.
7. If Apple Intelligence is available, ask `SystemLanguageModel` for a title, summary, key points, terms, questions, grounded references, tags, and freehand descriptions in the background. Quoted spans and references are validated against OCR or the window title.
8. Atomically rewrite the same Markdown file with the enriched sections; the filename and image never change. A timeout or failure leaves the deterministic note intact.

The PNG export path stays separate and unchanged, so existing **Save Drawing to Desktop**
output is not affected by note export.

## Distribution (Beta vs. Notarized Release)

Because App Sandbox blocks `NSScreenSaverWindowLevel`, this app is distributed outside the Mac App Store (direct `.dmg` download or GitHub Releases).

- **v0.2 beta (not notarized):** Users who download the `.dmg` can allow it via **System Settings → Privacy & Security → Open Anyway**, or build directly from source in Xcode.
- **Permission testing:** Build the DMG with a stable signing identity (Apple Development or Developer ID). An ad-hoc DMG still runs locally, but every rebuild changes its code identity, and macOS will keep asking for Accessibility and Screen Recording. Restart the app after granting either permission.
- **Notarized release (with Apple Developer account):** Sign with a Developer ID Application certificate and run:
  `xcrun notarytool submit OverlayDrawing.dmg --apple-id ... --wait`
