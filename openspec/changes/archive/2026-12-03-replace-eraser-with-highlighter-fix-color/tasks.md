## 1. Color Selection Fix

- [x] 1.1 Present the macOS color panel above the overlay when the color well is used while drawing mode is on.
- [x] 1.2 Confirm the picker receives clicks and the chosen color updates the active stroke color without leaving drawing mode.

## 2. Remove Eraser, Add Highlighter

- [x] 2.1 Replace the eraser tool enum case with a highlighter case and remove eraser-specific state/rendering paths.
- [x] 2.2 Replace the toolbar's ⌫ erase button with a highlighter button, updating tags, tooltips, and selection behavior.
- [x] 2.3 Update keyboard shortcut mapping so the same slot selects the highlighter instead of the eraser.
- [x] 2.4 Implement translucent highlighter rendering using the selected color and a wider brush tied to the size control.
- [x] 2.5 Ensure changing color while the highlighter is selected keeps the highlighter active and uses the new color.
- [x] 2.6 When the highlighter is selected, reset the active color to classic highlighter yellow; allow color-well changes afterward until highlighter is reselected.

## 3. Documentation and Verification

- [x] 3.1 Update README and welcome text to describe the highlighter, color picker behavior, and eraser removal.
- [x] 3.2 Build the app successfully with the Xcode project.
- [x] 3.3 Manually verify: color picker opens/selects while drawing; highlighter draws translucent wide strokes in the chosen color; no eraser button/shortcut remains; tool highlight, first-click drawing, and pass-through are unchanged.
- [x] 3.4 Run strict OpenSpec validation for the change.
