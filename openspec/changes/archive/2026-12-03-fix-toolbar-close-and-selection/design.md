## Context

See `proposal.md` for the motivation. The HUD is a non-activating `NSPanel` that floats above other apps while the overlay canvas handles drawing. Today the close control calls the same hide path the menu uses, and tool selection is drawn only through `bezelColor`/`contentTintColor`, which a non-key, inactive panel can render without a visible selection. The canvas also calls `makeKey()` on mouse-down, which changes the key-window appearance right as a stroke starts.

## Goals / Non-Goals

**Goals:**

- Make the ✕ control match its conventional meaning by quitting the app.
- Preserve toolbar hiding through an explicit menu action.
- Keep the active tool visibly selected regardless of key focus, app activation, or an in-progress stroke.
- Keep the change small and confined to the toolbar, menu, and canvas focus behavior.

**Non-Goals:**

- Redesigning the toolbar layout or tool set.
- Changing drawing, undo, clear, fade, or export behavior.
- Changing the overlay's click-through or Option pass-through behavior.
- Adding persistence for tool selection across launches.

## Decisions

- **Close quits, menu hides.** Wire the ✕ action to `NSApp.terminate` and add a dedicated Hide Toolbar menu item. Alternative: keep ✕ as hide and rely on the menu only — rejected because the user explicitly expects the close control to quit.
- **Selection uses button state plus an explicit visual treatment.** Make tool buttons selectable and set `state` for the selected tool, backed by a high-contrast fill/tint that does not depend on the window being key. Alternative: rely on `bezelColor` alone — rejected because the inactive non-activating panel may not draw it reliably.
- **Single selection path.** All entry points (mouse, keyboard 1–6, color-change exit from eraser) call the same `selectTool` routine so exactly one button is marked selected.
- **Do not steal key focus for drawing.** If the canvas does not need `makeKey()` to receive the stroke, remove it; otherwise keep it and make the highlight independent. The fallback keeps behavior correct either way.

## Risks / Trade-offs

- **Users who relied on ✕ to hide the toolbar** → expose Hide Toolbar in the menu and document it in the README/welcome text.
- **`NSButton.state` alone can still look subtle on an inactive panel** → pair state with a fill/tint treatment and verify visually while another app is focused.
- **Removing `makeKey()` could affect keyboard focus** → drawing is pointer-driven and hotkeys are handled by global/local monitors, so key focus is not required; verify manually before keeping the removal.
