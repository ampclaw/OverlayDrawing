## 1. Close-to-Quit and Menu Hide

- [x] 1.1 Change the toolbar close (✕) action to terminate the application instead of hiding the toolbar.
- [x] 1.2 Update the close control's tooltip and the toolbar class comment to describe quitting.
- [x] 1.3 Add a "Hide Toolbar" item to the status-bar menu wired to a hide action that keeps the app running.
- [x] 1.4 Confirm "Show Toolbar" still restores a hidden toolbar in its full expanded form and at its previous position.
- [x] 1.5 Confirm the minimize (—) control still collapses and expands the toolbar without quitting or hiding it.

## 2. Persistent Tool Highlight

- [x] 2.1 Make each tool button use a selectable state so selection does not rely on the window being key.
- [x] 2.2 Update tool selection to mark exactly one tool as selected and clear the rest, using a visible treatment that works when the app is inactive.
- [x] 2.3 Keep the selected tool highlighted while a stroke is in progress and after it completes.
- [x] 2.4 Remove any unnecessary focus/key change on canvas mouse-down that could drop the toolbar highlight, or make the highlight independent of that change.
- [x] 2.5 Ensure keyboard tool shortcuts (1–6) go through the same selection path so the highlight stays in sync.
- [x] 2.6 Confirm the eraser shows the same selected treatment as ink tools, and that changing color while the eraser is selected returns to the pen.

## 3. Documentation and Verification

- [x] 3.1 Update README and welcome/help text to describe close-to-quit and the Hide Toolbar menu action.
- [x] 3.2 Build the app successfully with the Xcode project.
- [x] 3.3 Manually verify: ✕ quits, Hide Toolbar hides without quitting, Show Toolbar restores, and the selected tool stays highlighted during drawing and while another app is focused.
- [x] 3.4 Run strict OpenSpec validation for the change.
