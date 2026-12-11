## MODIFIED Requirements

### Requirement: Selecting a tool leaves drawing ready for the next click

After a tool is selected, the drawing canvas SHALL remain ready to draw once a qualifying hold-to-draw gesture activates. The next primary-button press over the canvas MUST NOT be consumed solely to restore focus: it SHALL either pass through as a normal click or, when held for the activation threshold, start a stroke using the newly selected tool. The system MUST NOT require a preliminary click just to restore focus.

#### Scenario: Short click after selecting a tool passes through
- **WHEN** the user selects a tool by clicking its toolbar button and then presses and releases the primary button over the canvas before the hold threshold
- **THEN** the click passes through normally and no stroke is created

#### Scenario: Short click after a tool shortcut passes through
- **WHEN** the user selects a tool with a keyboard shortcut (1–6) and then short-clicks over the canvas
- **THEN** the click passes through normally and no stroke is created

#### Scenario: Hold after tool selection draws with that tool
- **WHEN** the user selects a tool and then performs a qualifying hold-to-draw gesture over the canvas
- **THEN** a stroke with the newly selected tool begins on activation

#### Scenario: Focus change does not consume the gesture
- **WHEN** the overlay is not the key window because the toolbar handled the tool-selection click
- **THEN** the next press over the canvas either passes through or starts a hold-activated stroke without an extra focus-restoring click
