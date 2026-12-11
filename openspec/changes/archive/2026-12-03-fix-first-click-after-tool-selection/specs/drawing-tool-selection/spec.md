## ADDED Requirements

### Requirement: Selecting a tool leaves drawing ready for the next click

After a tool is selected, the drawing canvas SHALL be ready to draw on the very next primary-button press. The first press over the canvas MUST produce a stroke using the newly selected tool; the system MUST NOT require a preliminary click just to restore focus.

#### Scenario: Draw immediately after clicking a tool
- **WHEN** the user selects a tool by clicking its toolbar button and then presses the primary button over the canvas
- **THEN** a stroke with that tool begins on the first press

#### Scenario: Draw immediately after a tool shortcut
- **WHEN** the user selects a tool with a keyboard shortcut (1–6) and then presses the primary button over the canvas
- **THEN** a stroke with that tool begins on the first press

#### Scenario: Focus change does not consume the click
- **WHEN** the overlay is not the key window because the toolbar handled the tool-selection click
- **THEN** the next press over the canvas both focuses the overlay and starts a stroke, without an extra click
