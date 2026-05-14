# OverlayDrawing — macOS Transparent Drawing Overlay

A transparent "glass sheet" over your entire macOS desktop that lets you draw
on top of any app (Safari, Keynote, Excel, Finder) while screen sharing.

## Files

| File | Purpose |
|------|---------|
| `AppDelegate.swift` | App entry point, status bar menu, global hotkey ⌘⇧D |
| `OverlayWindow.swift` | Transparent NSPanel floating above all windows |
| `CanvasView.swift` | Stroke capture, Catmull-Rom smoothing, eraser, undo |
| `ToolbarPanel.swift` | Floating HUD — draw toggle, color, size, eraser |
| `Info.plist` | LSUIElement + sandbox disabled (required for window level) |

## Xcode Setup (required steps)

1. **Create a new macOS App** in Xcode (Swift, AppKit, no SwiftUI, no CoreData)
2. **Delete** the auto-generated `ViewController.swift` and `Main.storyboard`
3. **Add** all four `.swift` files and replace `Info.plist` with the one provided
4. In **Build Settings → Info.plist File**, confirm it points to `OverlayDrawing/Info.plist`
5. Under **Signing & Capabilities**, remove the **App Sandbox** entitlement entirely
   (required — sandboxed apps cannot use `NSScreenSaverWindowLevel`)
6. Set **Deployment Target** to macOS 13.0+
7. Build & Run (⌘R)

## Usage

- The app has **no Dock icon** — it lives in the menu bar (✏️)
- Press **⌘⇧D** or click the menu bar icon → "Toggle Drawing Mode" to start/stop drawing
- Use the floating **toolbar HUD** to:
  - Toggle drawing on/off
  - Pick a stroke color
  - Adjust stroke size
  - Activate the eraser
- **Right-click** the menu bar icon to Undo or Clear All

## Architecture Notes

```
NSScreenSaverWindowLevel + 2  ← ToolbarPanel (HUD)
NSScreenSaverWindowLevel + 1  ← OverlayWindow (transparent canvas)
Normal window level           ← All other apps (Safari, Keynote, etc.)
```

`ignoresMouseEvents = true`  → drawing is OFF, clicks pass through to apps below  
`ignoresMouseEvents = false` → drawing is ON, canvas captures all mouse input  

## Distribution

This app must be distributed **outside the Mac App Store** (direct download or
Notarized DMG) because App Sandbox blocks `NSScreenSaverWindowLevel`.
To notarize: `xcrun notarytool submit OverlayDrawing.dmg --apple-id ... --wait`
