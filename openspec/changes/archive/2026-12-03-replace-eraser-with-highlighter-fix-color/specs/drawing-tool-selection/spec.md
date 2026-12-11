## REMOVED Requirements

### Requirement: Tool highlight distinguishes the eraser
**Reason**: The eraser tool is being removed from the product; a highlighter tool replaces it.
**Migration**: Use the highlighter for emphasis and the Undo/Clear controls to remove mistakes.

## ADDED Requirements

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
