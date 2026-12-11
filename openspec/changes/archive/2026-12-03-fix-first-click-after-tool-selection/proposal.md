## Why

After selecting a drawing tool, the very next mouse press over the canvas often does not draw — the user has to click a second time. The click is being consumed to move key focus back to the overlay after the toolbar handled the tool selection, so drawing feels one click behind.

## What Changes

- Stop the toolbar from taking key focus for ordinary button clicks so selecting a tool does not pull focus away from the drawing canvas.
- Allow the canvas to receive the first mouse press even when its window has to become key, so that press draws instead of only activating the overlay.
- Keep the selected-tool highlight and existing pass-through behavior unchanged.
- Add regression checks for drawing immediately after selecting a tool by click and by keyboard shortcut.

## Capabilities

### New Capabilities

<!-- No new capabilities. -->

### Modified Capabilities

- `drawing-tool-selection`: selecting a tool must leave the canvas ready to draw on the very next click; the first press after selection must not be swallowed by focus changes.

## Impact

- `OverlayDrawing/ToolbarPanel.swift`: toolbar key-focus behavior.
- `OverlayDrawing/CanvasView.swift`: first-mouse handling for the drawing surface.
- No new dependencies, permissions, persistence, or export changes.
