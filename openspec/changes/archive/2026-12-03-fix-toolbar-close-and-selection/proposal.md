## Why

Two toolbar behaviors currently mislead the user. The HUD's close (✕) button only hides the toolbar, leaving a menu-bar-only app running with no visible controls; users expect a close button to quit. Separately, the selected tool's highlight disappears as soon as drawing starts, so the user loses confirmation of which tool or eraser is active.

## What Changes

- The HUD close (✕) button terminates the application instead of hiding the toolbar.
- Add a **Hide Toolbar** item to the menu-bar menu so hiding the toolbar remains available without overloading the close button.
- Keep the selected tool visibly highlighted while drawing, after the canvas becomes key, and while the toolbar is inactive.
- Make the tool highlight independent of window-key appearance by using persistent button selection state plus an explicit selection treatment.
- Stop forcing the overlay canvas to become key on mouse-down when it is not needed for drawing.
- Update tooltips and onboarding/README text to match the new close behavior.

## Capabilities

### New Capabilities

- `toolbar-window-controls`: how the HUD's close and minimize controls behave, including quitting the app and preserving toolbar hiding through the menu.
- `drawing-tool-selection`: how the currently selected drawing tool is indicated and kept visible regardless of window focus or active drawing.

### Modified Capabilities

<!-- No existing main specs; no modified capabilities. -->

## Impact

- `OverlayDrawing/ToolbarPanel.swift`: close action, tool button selection state and rendering, tooltips.
- `OverlayDrawing/AppDelegate.swift`: menu item for hiding the toolbar, termination path.
- `OverlayDrawing/CanvasView.swift`: remove the unnecessary `makeKey()` call if focus stealing is confirmed as the cause of the lost highlight.
- `README.md` and `OverlayDrawing/WelcomeWindow.swift`: describe close-to-quit and the new Hide Toolbar menu item.
- No new dependencies, permissions, or persistence changes.
