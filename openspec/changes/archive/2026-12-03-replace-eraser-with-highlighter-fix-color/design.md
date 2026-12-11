## Context

See `proposal.md` for motivation. The overlay and toolbar sit at very high window levels to cover apps underneath. `NSColorWell` opens `NSColorPanel`, a normal-level window, which ends up behind the overlay; even though the overlay is transparent, it still captures clicks while drawing is enabled. The current tool enum includes `.eraser`, mapped to toolbar tag/shortcut `6`, with special blend-mode rendering and a color-change reset to pen.

## Goals / Non-Goals

**Goals:**

- Make the system color picker visible and interactive while drawing mode is on.
- Remove the eraser tool entirely from UI, shortcuts, and rendering.
- Add a highlighter that renders translucent, color-tinted, wide strokes.
- Keep the highlight/color-change behavior consistent with existing selection rules.

**Non-Goals:**

- Building a custom color palette UI.
- Changing fade, undo, clear, export, or pass-through behavior.
- Adding a second highlight color separate from the selected stroke color.
- Changing stroke smoothing (Catmull-Rom) or shape geometry.

## Decisions

- **Raise the color panel above the overlay while drawing.** Configure `NSColorPanel.shared` to a window level above the overlay when the color well opens, and restore its normal level when closing. Alternative: replace `NSColorWell` with a custom palette — rejected as a larger redesign with more controls to maintain.
- **Replace eraser with highlighter in the tool enum, toolbar, and shortcut map.** Reuse the existing `6` slot and tag so the toolbar layout stays stable; remove eraser-specific `isEraser` state and `.clear` blend rendering. Alternative: keep eraser and add a 7th tool — rejected because the user explicitly wants it removed.
- **Render highlighter as translucent ink.** Use the selected color with alpha (approximately 35–45%) and a brush width multiplier over the size setting; composite normally so underlying content stays visible. Alternative: keep it opaque but wide — rejected because emphasis should not hide underlying content.
- **Keep highlighter selected when the color changes.** Only the removed eraser had the “color change switches to pen” rule; highlighter uses the color-change path to update its color in place.

## Risks / Trade-offs

- **Raised color panel could cover the toolbar** → place it just above the overlay but below the toolbar, or order it front when opened; verify it does not obscure the HUD controls.
- **Removing eraser removes the only direct erase affordance** → users can undo strokes or clear the canvas; document migration in the spec/README.
- **Translucent strokes can overlap and darken** → keep opacity moderate and use source-over compositing; overlapping highlights naturally intensify, which is expected marker behavior.
- **Existing saved states or tests referencing eraser** → none persisted; tool enum and shortcut mapping are updated together.
