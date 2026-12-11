## Why

In Draw ON mode the overlay currently captures every mouse event, so the user cannot click, drag, or scroll the app underneath without toggling drawing off or holding Option. That makes annotating a live app clumsy and causes accidental marks when the user meant to interact with the app. Drawing should be available without stealing normal pointer input.

## What Changes

- **BREAKING** (behavioral): Draw ON no longer captures the first click immediately. The overlay stays click-through for normal clicks, drags, and scrolling until the user performs the hold gesture.
- Pressing and holding the primary mouse button stationary for 1 second activates drawing at the pointer and starts a stroke. Releasing commits the stroke and returns the overlay to click-through idle.
- Releasing before 1 second, or moving the pointer beyond a small movement tolerance, cancels activation. The interaction stays a normal click/drag for the app underneath.
- While the hold is arming, show a cursor effect that fills over the 1-second threshold. While drawing, show a brush cursor effect that reflects the selected color, width, and tool so the user can see the active drawing state; the highlighter uses its normal translucent, wider appearance.
- Keep the existing Option-key temporary pass-through behavior and all current drawing tools, including the highlighter, plus hotkeys, fade, undo, clear, and export behavior.
- Drawing activation remains scoped to the primary mouse button; scroll, right-click, and other input continue to pass through.

## Capabilities

### New Capabilities
- `hold-to-draw-activation`: Long-press gesture that turns Draw ON into a click-through mode until a stationary 1-second hold activates drawing.
- `drawing-cursor-feedback`: Visual cursor feedback for the hold-arming progress and the active drawing cursor.

### Modified Capabilities
- `drawing-tool-selection`: Replace “the next click draws immediately” with “a short click passes through normally; a qualifying hold starts drawing.” Tool highlight behavior and highlighter color behavior remain unchanged.
- `highlighting-tool`: Highlighter strokes are created when a hold-to-draw gesture activates, while translucent selected-color rendering remains unchanged.

## Impact

- `OverlayDrawing/OverlayWindow.swift`: own the hold-to-draw state machine, event monitors, activation timer, and pass-through transitions.
- `OverlayDrawing/CanvasView.swift`: expose stroke start/update/end entry points for gesture activation and render the cursor effects; highlighter behavior is reused unchanged.
- `OverlayDrawing/ToolbarPanel.swift`: reflect the armed/holding/drawing state and surface a "hold to draw" hint.
- `OverlayDrawing/AppDelegate.swift`: keep status item, menu, and accessibility setup in sync with the new activation state.
- Accessibility permission continues to be required because activation needs event monitoring.
- No new dependencies or project targets; AppKit only. Existing `⌘⇧D`, `Esc`, `⌥`, tool shortcuts, and export flow are unchanged.
