# OverlayDrawing — macOS Transparent Drawing Overlay

![OverlayDrawing demo](docs/demo.gif)

A lightweight, native Swift/AppKit menu-bar utility that lets you draw on top of any macOS app (Safari, Keynote, Xcode, Zoom, Loom) while screen sharing.

## Highlights

- **Global toggle (`⌘⇧D`) & `Esc` to exit** — start or stop annotating from any app
- **Normal mouse by default** — with Draw ON, ordinary clicks, drags, and scrolling reach the app underneath
- **Hold to draw** — press and hold the primary button stationary for 1 second to start a stroke
- **Hold `⌥`/`⌃` to restore mouse** — temporarily scroll or click apps underneath without turning drawing off
- **Auto-fade laser mode** — strokes disappear automatically after 1–60 seconds
- **6 tools (`1`–`6` keys)** — Catmull-Rom smoothed Pen, Line, Rectangle, Circle, Arrow, and Highlighter
- **Floating HUD** — color picker, stroke size slider, Undo (`⌘Z`), Clear, minimize (`—`), and quit (`✕`); hide or restore the HUD from the menu bar
- **Active display detection** — automatically opens on whichever monitor your cursor is on
- **1-click PNG export** — composites your annotations with the screen underneath and saves to Desktop

## Files

| File | Purpose |
|------|---------|
| `OverlayDrawing/main.swift` | Explicit NSApplication entry point |
| `OverlayDrawing/AppDelegate.swift` | Menu bar item, global hotkeys (`⌘⇧D`, `Esc`, `1`–`6`), Accessibility prompt |
| `OverlayDrawing/OverlayWindow.swift` | Transparent `NSPanel` above all windows, mode switching, `⌥`/`⌃` pass-through, direct fallback |
| `OverlayDrawing/HoldToDrawController.swift` | Session event tap, 1-second hold state machine, event replay, permission recovery |
| `OverlayDrawing/DrawingCursorView.swift` | Non-interactive hold-progress arc and brush cursor |
| `OverlayDrawing/CanvasView.swift` | Stroke capture, Catmull-Rom smoothing, highlighter, auto-fade, PNG export |
| `OverlayDrawing/ToolbarPanel.swift` | Floating HUD — draw toggle, color, size, tools, fade, undo/clear |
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
   xcodebuild -project OverlayDrawing.xcodeproj -scheme OverlayDrawing -configuration Release -derivedDataPath build CODE_SIGN_IDENTITY="-" build
   ```
3. Grant **Accessibility** access when prompted (required for the global `⌘⇧D` hotkey and hold-to-draw). If it is unavailable, Draw ON falls back to direct drawing and the HUD shows **Draw: ON** in orange.

## Usage

- The app has **no Dock icon** — it lives in your menu bar (`✏️`, turns to `🖊️` while drawing).
- Press **`⌘⇧D`** from any app to turn drawing ON; press **`Esc`** or **`⌘⇧D`** to stop.
- With Draw ON, clicks, drags, and scrolling pass through to the app underneath.
- Press and hold the primary mouse button **stationary for 1 second** to start drawing at the pointer. Release to commit the stroke. Releasing early or moving beyond the 6 pt tolerance leaves the interaction as a normal click/drag.
- Hold **`⌥ Option`** or **`⌃ Control`** while drawing is ON to click or scroll underneath immediately.
- Press **`1`–`6`** while drawing is ON to switch tools (Pen, Line, Rectangle, Circle, Arrow, Highlighter), or **`⌘Z`** to undo.
- Click the **color well** to pick any stroke color; the picker stays above the overlay while drawing.
- Click **`💾`** in the HUD (or **Save Drawing to Desktop** in the menu) to export a composited PNG.

## Architecture Notes

```
NSScreenSaverWindowLevel + 2  ← ToolbarPanel (HUD)
NSScreenSaverWindowLevel + 1  ← OverlayWindow (transparent canvas)
Normal window level           ← All other apps (Safari, Keynote, etc.)
```

While Draw ON is idle, `ignoresMouseEvents = true` and a session event tap withholds a
primary press only long enough to decide whether it is a 1-second hold. Short clicks and
early drags are replayed to the app underneath, and qualifying holds are suppressed from
it before drawing begins. The overlay therefore stays click-through while strokes are
driven by `HoldToDrawController` rather than by window mouse capture.

If the event tap cannot be installed (for example Accessibility is denied), Draw ON uses
direct capture (`ignoresMouseEvents = false`) so drawing still works. The HUD shows
**Draw: ON** in orange, `⌥`/`⌃` restores normal mouse control, and the app retries the tap so
it can return to hold-to-draw mode once permission is granted.

## Distribution (Unsigned Beta vs. Notarized Release)

Because App Sandbox blocks `NSScreenSaverWindowLevel`, this app is distributed outside the Mac App Store (direct `.dmg` download or GitHub Releases).

- **Unsigned v0.1 beta:** Users who download the `.dmg` can allow it via **System Settings → Privacy & Security → Open Anyway**, or build directly from source in Xcode.
- **Notarized release (with Apple Developer account):** Sign with a Developer ID Application certificate and run:
  `xcrun notarytool submit OverlayDrawing.dmg --apple-id ... --wait`
