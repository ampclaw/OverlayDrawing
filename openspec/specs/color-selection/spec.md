# color-selection Specification

## Purpose

Makes the color picker usable while the drawing overlay is active, so users can choose any stroke color instead of being stuck with the default.

## Requirements

### Requirement: Color picker is usable above the overlay

When the user opens the toolbar's color control while drawing mode is enabled, the system SHALL present the color picker above the overlay and toolbar so its options are visible and clickable. The overlay MUST NOT block pointer interaction with the color picker.

#### Scenario: Open the color picker
- **WHEN** the user clicks the color well in the toolbar while drawing mode is on
- **THEN** the color picker appears above the overlay with its color options visible

#### Scenario: Choose a color
- **WHEN** the color picker is open and the user selects a color
- **THEN** the picker receives the click normally and the chosen color becomes the active stroke color

#### Scenario: Return to drawing
- **WHEN** the user closes the color picker
- **THEN** drawing mode remains enabled and new strokes use the chosen color
