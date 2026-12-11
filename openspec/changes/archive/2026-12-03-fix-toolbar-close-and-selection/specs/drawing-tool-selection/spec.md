## Purpose

Defines how the toolbar communicates which drawing tool is selected, so the active tool stays identifiable at all times, including while drawing and while another app is focused.

## ADDED Requirements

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

### Requirement: Tool highlight distinguishes the eraser

The eraser SHALL be highlighted like any other tool when selected, so the user can confirm destructive drawing mode before making a mark. Changing the color while the eraser is selected SHALL return the selection to a non-destructive ink tool.

#### Scenario: Eraser selection is visible
- **WHEN** the user selects the eraser
- **THEN** the eraser is the highlighted tool and no ink tool appears selected

#### Scenario: Color change leaves eraser mode
- **WHEN** the eraser is selected and the user changes the drawing color
- **THEN** the selection moves to the pen and the eraser is no longer highlighted
