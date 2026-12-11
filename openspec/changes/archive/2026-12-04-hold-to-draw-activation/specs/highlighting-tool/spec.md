## MODIFIED Requirements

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
