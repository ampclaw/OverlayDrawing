## 1. Toolbar Focus Behavior

- [x] 1.1 Configure the toolbar panel to become key only when a control genuinely needs key input, so clicking tool buttons does not move focus away from the canvas.
- [x] 1.2 Confirm the toolbar's buttons, color well, slider, stepper, and window controls still respond normally with that setting.

## 2. First-Click Drawing

- [x] 2.1 Accept the first mouse press on the drawing canvas so that press can start a stroke even when the overlay must become key.
- [x] 2.2 Confirm mouse-down/drag/up still create and commit strokes with the currently selected tool.

## 3. Verification

- [x] 3.1 Build the app successfully with the Xcode project.
- [x] 3.2 Manually verify: clicking a tool then drawing works on the first press; selecting a tool by shortcut then drawing works on the first press; selected-tool highlighting and Option pass-through are unchanged.
- [x] 3.3 Run strict OpenSpec validation for the change.
