## Why

Color picking feels broken because the macOS color panel can open behind the always-on-top overlay, so users cannot see or choose colors (it always looks “stuck on red”). Also the Erase tool is rarely useful in practice, and users want a highlighter that draws translucent, emphasized strokes using the selected color instead.

## What Changes

- Fix color selection: when the user opens the color well, the color panel is presented above the overlay and can be used normally.
- Remove the Eraser tool from the toolbar, hotkeys, and any related behavior.
- Add a **Highlighter** tool that draws translucent strokes using the currently selected color (thicker/wider than a normal pen) with shape support consistent with existing tools (pen-style freehand emphasis and/or the same shape primitives as pen where applicable).
- Update tool order/shortcut keys to reflect the new tool set.
- Update README and in-app help text to describe highlighter instead of eraser.

## Capabilities

### New Capabilities

- `highlighting-tool`: behavior of the highlighter tool (translucent, selected color, stroke width/appearance rules, tool selection and keyboard shortcut).
- `color-selection`: the color picker must be visible and usable above the overlay so users can actually choose stroke colors.

### Modified Capabilities

- `drawing-tool-selection`: tool list changes (remove eraser, add highlighter) and clarify highlight behavior for highlighter; color changes must not force the active tool away.

## Impact

- `OverlayDrawing/ToolbarPanel.swift`: remove eraser button, add highlighter button, adjust tag mapping, ensure color panel presentation works with floating panels.
- `OverlayDrawing/CanvasView.swift`: replace eraser tool/logic with highlighter rendering (translucent blend), remove eraser-specific code paths.
- `OverlayDrawing/AppDelegate.swift`: update keyboard shortcut mapping for tools.
- `README.md`, `OverlayDrawing/WelcomeWindow.swift`: copy updates.
- No new external dependencies.
