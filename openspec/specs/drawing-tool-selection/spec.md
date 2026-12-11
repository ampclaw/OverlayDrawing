# drawing-tool-selection Specification

## Purpose

Defines how the toolbar communicates which drawing tool is selected, so the active tool stays identifiable at all times, including while drawing and while another app is focused.

## Requirements

### Requirement: Selected tool stays visibly highlighted

The toolbar SHALL keep exactly one drawing tool visually marked as selected at all times. The selected tool's highlight MUST remain visible while a stroke is in progress, after the overlay becomes key or non-key, and while the application is inactive, instead of depending on the button's key-window appearance.

#### Scenario: Selecting a tool highlights it
- **WHEN** the user selects a drawing tool
- **THEN** that tool is the only one shown as selected

#### Scenario: Highlight survives drawing
- **WHEN** the user starts and finishes a stroke with a selected tool
- **THEN** that tool remains visibly selected before, during, and after the stroke

#### Scenario: Highlight survives focus changes
- **WHEN** the drawing window gains or loses key focus, or another application becomes active
- **THEN** the selected tool's highlight stays visible

#### Scenario: Keyboard tool change updates highlight
- **WHEN** the user presses a tool shortcut key (1–6) while drawing mode is on
- **THEN** the corresponding tool becomes the highlighted selection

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

### Requirement: Highlighter selection is visible and color changes do not switch tools

The highlighter SHALL be highlighted like any other tool when selected. Changing the drawing color while the highlighter is selected MUST keep the highlighter selected so the user can pick a highlight color without losing the tool.

#### Scenario: Highlighter selection is visible
- **WHEN** the user selects the highlighter
- **THEN** the highlighter is the highlighted tool and no other tool appears selected

#### Scenario: Color change keeps highlighter selected
- **WHEN** the highlighter is selected and the user changes the drawing color
- **THEN** the highlighter remains the selected tool and subsequent strokes use the new color

#### Scenario: Re-selecting highlighter resets its color
- **WHEN** the user has changed the highlighter color and then selects the highlighter again
- **THEN** the active stroke color resets to classic highlighter yellow
