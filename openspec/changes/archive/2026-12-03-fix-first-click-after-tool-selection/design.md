## Context

See `proposal.md` for motivation. The overlay is a borderless `NSPanel` that becomes key while drawing is enabled. The toolbar is a separate non-activating `NSPanel` floating above it. Clicking a toolbar button can make the toolbar key, so the overlay is no longer key when the user returns to the canvas. AppKit normally uses the first click on an inactive window to focus it and does not forward that click to the view, which is the extra-click symptom.

## Goals / Non-Goals

**Goals:**

- Make the first press after tool selection draw with the selected tool.
- Keep the toolbar responsive without letting it steal key focus for ordinary button clicks.
- Keep the fix local to toolbar focus behavior and canvas first-click handling.

**Non-Goals:**

- Changing tool selection, highlighting, drawing tools, or stroke rendering.
- Changing pass-through behavior, global hotkeys, or activation policy.
- Redesigning the toolbar or adding persistence.

## Decisions

- **Make the toolbar key only when a control needs it.** Set `becomesKeyOnlyIfNeeded` on the toolbar panel so clicking tool buttons does not move key focus away from the canvas. Alternative: force the overlay to become key after every tool selection — rejected because it adds a focus round-trip and can race with the button action.
- **Accept the first mouse press on the canvas.** Override first-mouse acceptance so the canvas still receives the press if it must become key. This is the direct AppKit mechanism for making an inactive window's first click act normally, and it covers focus changes from other causes. Alternative: only fix toolbar key behavior — rejected as fragile because any future control that takes key focus would reintroduce the bug.
- **Do not require an activation click to draw.** With drawing enabled, a click over the canvas is always intended as a stroke, so forwarding the first press matches the product's interaction model.

## Risks / Trade-offs

- **First-mouse acceptance could draw when the click was intended only to focus the overlay** → With drawing mode on, the overlay deliberately captures canvas clicks, so treating the press as a stroke is the expected behavior.
- **Toolbar controls that need key focus could become harder to use** → `becomesKeyOnlyIfNeeded` still lets the toolbar become key when a control genuinely needs it; the toolbar has no text-entry controls today.
- **Regression in pass-through or tool highlighting** → Both behaviors are unchanged; verify drawing after tool selection, Option pass-through, and highlight persistence manually.
