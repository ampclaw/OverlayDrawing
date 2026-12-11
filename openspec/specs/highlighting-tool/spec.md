# highlighting-tool Specification

## Purpose

Defines the highlighting tool so users can emphasize screen content with translucent, color-matched strokes without obscuring the underlying material.

## Requirements

### Requirement: Highlighter draws translucent strokes in the selected color

The highlighter tool SHALL draw strokes that are visibly translucent and tinted by the currently selected color, so underlying content remains readable. Highlighter strokes MUST be wider than the normal pen stroke at the same size setting.

#### Scenario: Highlighter stroke is translucent
- **WHEN** the user draws with the highlighter tool over existing content
- **THEN** the stroke appears in the selected color with transparency and the content underneath remains visible

#### Scenario: Highlighter defaults to classic yellow
- **WHEN** the user selects the highlighter tool
- **THEN** the active stroke color resets to a classic highlighter yellow instead of the previously picked color

#### Scenario: Highlighter uses the selected color
- **WHEN** the user changes the selected color and then draws with the highlighter
- **THEN** the new highlighter stroke uses that selected color

#### Scenario: Highlighter width scales with size
- **WHEN** the user adjusts the stroke size control while using the highlighter
- **THEN** the highlighter stroke width changes accordingly while remaining wider than the normal pen at the same setting

### Requirement: Highlighter is a selectable tool

The highlighter SHALL be available as a selectable drawing tool in the toolbar and by keyboard shortcut, and its selection SHALL follow the same visibility rules as other tools. When drawing is activated by a qualifying hold-to-draw gesture, the highlighter SHALL create its normal translucent, selected-color stroke instead of an opaque pen, shape, or other tool stroke.

#### Scenario: Selecting the highlighter
- **WHEN** the user clicks the highlighter tool button or presses its shortcut key
- **THEN** the highlighter becomes the active tool and is visibly highlighted

#### Scenario: Drawing with the highlighter after a qualifying hold
- **WHEN** the highlighter is active and a hold-to-draw gesture activates drawing
- **THEN** a highlighter stroke is created instead of a pen or shape stroke

#### Scenario: Short click does not draw with the highlighter
- **WHEN** the highlighter is active and the user short-clicks over the canvas before the hold threshold
- **THEN** the click passes through normally and no highlighter stroke is created
