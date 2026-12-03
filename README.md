# OverlayDrawing — macOS Transparent Drawing Overlay

![OverlayDrawing preview](docs/og-preview.png)

A lightweight, native Swift/AppKit menu-bar utility that lets you draw on top of any macOS app (Safari, Keynote, Xcode, Zoom, Loom) while screen sharing.

## Highlights

- **Global toggle (`⌘⇧D`) & `Esc` to exit** — start or stop annotating from any app
- **Hold `⌥ Option` click-through** — temporarily scroll or click apps underneath without turning drawing off
- **Auto-fade laser mode** — strokes disappear automatically after 1–60 seconds
- **6 tools (`1`–`6` keys)** — Catmull-Rom smoothed Pen, Line, Rectangle, Circle, Arrow, and Eraser
- **Floating HUD** — color picker, stroke size slider, Undo (`⌘Z`), Clear, minimize (`—`), and hide (`✕`)
- **Active display detection** — automatically opens on whichever monitor your cursor is on
- **1-click PNG export** — composites your annotations with the screen underneath and saves to Desktop

## Files

| File | Purpose |
|------|---------|
| `OverlayDrawing/main.swift` | Explicit NSApplication entry point |
| `OverlayDrawing/AppDelegate.swift` | Menu bar item, global hotkeys (`⌘⇧D`, `Esc`, `1`–`6`), Accessibility prompt |
| `OverlayDrawing/OverlayWindow.swift` | Transparent `NSPanel` above all windows + `⌥` pass-through |
| `OverlayDrawing/CanvasView.swift` | Stroke capture, Catmull-Rom smoothing, eraser, auto-fade, PNG export |
| `OverlayDrawing/ToolbarPanel.swift` | Floating HUD — draw toggle, color, size, tools, fade, undo/clear |
| `OverlayDrawing/WelcomeWindow.swift` | First-launch onboarding window |
| `OverlayDrawing/Assets.xcassets` | Native macOS `AppIcon` asset catalog |
| `OverlayDrawing/Info.plist` | `LSUIElement` + sandbox disabled (required for `screenSaverWindow` level) |
| `docs/index.html` | Static landing page with interactive canvas preview (GitHub Pages) |
| `docs/og-preview.png` | Social preview / Open Graph banner |
| `LAUNCH.md` | Step-by-step beta launch & validation checklist |

## Build & Run from Source

1. Open `OverlayDrawing.xcodeproj` in Xcode (macOS 13.0+ target).
2. Build & Run (`⌘R`), or run via CLI:
   ```bash
   xcodebuild -project OverlayDrawing.xcodeproj -scheme OverlayDrawing -configuration Release -derivedDataPath build CODE_SIGN_IDENTITY="-" build
   ```
3. Grant **Accessibility** access when prompted (required for the global `⌘⇧D` hotkey).

## Usage

- The app has **no Dock icon** — it lives in your menu bar (`✏️`, turns to `🖊️` while drawing).
- Press **`⌘⇧D`** from any app to start drawing; press **`Esc`** or **`⌘⇧D`** to stop.
- Hold **`⌥ Option`** while drawing is ON to click or scroll underneath.
- Press **`1`–`6`** while drawing is ON to switch tools (Pen, Line, Rectangle, Circle, Arrow, Eraser), or **`⌘Z`** to undo.
- Click **`💾`** in the HUD (or **Save Drawing to Desktop** in the menu) to export a composited PNG.

## Architecture Notes

```
NSScreenSaverWindowLevel + 2  ← ToolbarPanel (HUD)
NSScreenSaverWindowLevel + 1  ← OverlayWindow (transparent canvas)
Normal window level           ← All other apps (Safari, Keynote, etc.)
```

`ignoresMouseEvents = true` → drawing is OFF (or `⌥` held), clicks pass through to apps below.  
`ignoresMouseEvents = false` → drawing is ON, canvas captures mouse input.

## Distribution (Unsigned Beta vs. Notarized Release)

Because App Sandbox blocks `NSScreenSaverWindowLevel`, this app is distributed outside the Mac App Store (direct `.dmg` download or GitHub Releases).

- **Unsigned v0.1 beta:** Users who download the `.dmg` can allow it via **System Settings → Privacy & Security → Open Anyway**, or build directly from source in Xcode.
- **Notarized release (with Apple Developer account):** Sign with a Developer ID Application certificate and run:
  `xcrun notarytool submit OverlayDrawing.dmg --apple-id ... --wait`
