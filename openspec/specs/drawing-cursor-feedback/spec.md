# drawing-cursor-feedback Specification

## Purpose

Gives the pointer a visible arming and drawing state so users can tell when a hold will start drawing and when the overlay is actively capturing input.

## Requirements

### Requirement: Holding shows activation progress at the pointer

While drawing mode is ON and a primary-button hold is arming, the system SHALL display a cursor effect at the pointer that visibly progresses toward the 0.5-second activation threshold. The effect MUST disappear when the hold is cancelled and MUST transition to the active drawing cursor when activation succeeds.

#### Scenario: Hold begins
- **WHEN** the user presses the primary button in Draw ON idle mode
- **THEN** a progress cursor effect appears at the pointer and advances for the duration of the hold

#### Scenario: Hold is cancelled
- **WHEN** the user releases before the hold threshold without crossing the movement tolerance
- **THEN** the progress effect disappears immediately and the standard pointer remains usable

#### Scenario: Hold activates drawing
- **WHEN** the hold reaches the activation threshold
- **THEN** the progress effect changes into the active drawing cursor without leaving a stale effect behind

### Requirement: Active drawing uses a brush cursor that reflects current settings

While drawing is active (hold-activated or direct fallback), the system SHALL show a brush cursor at the pointer whose ring or outline reflects the current stroke color and width, and whose appearance distinguishes the highlighter from opaque ink tools. For the highlighter, the cursor MUST reflect its wider translucent brush width and selected color. If the system pointer is hidden during active drawing, it MUST be restored when drawing ends.

#### Scenario: Brush cursor reflects color and width
- **WHEN** drawing is active
- **THEN** the cursor effect uses the selected stroke color and a size corresponding to the selected line width

#### Scenario: Highlighter is visually distinct
- **WHEN** the highlighter tool is selected and drawing is active
- **THEN** the cursor effect is visually distinguishable from opaque ink tools while still indicating the highlighter's wider brush width

#### Scenario: Tool or size changes while drawing
- **WHEN** the user changes the tool, color, or stroke width while drawing remains active
- **THEN** the cursor effect updates to match the new settings before the next stroke segment is drawn

#### Scenario: Drawing ends
- **WHEN** the user releases the primary button or drawing mode is turned off
- **THEN** the brush cursor effect is removed and the standard system pointer is restored

#### Scenario: Direct fallback still shows a brush cursor
- **WHEN** hold-to-draw is unavailable and the user draws in direct fallback mode
- **THEN** the brush cursor reflects the current color, width, and tool while the button is down and is removed on release

### Requirement: Cursor feedback is display-only and never interferes with input

The cursor effect SHALL be visual feedback only. It MUST NOT capture mouse events, alter the application underneath, or appear in exported PNG output.

#### Scenario: Idle click-through has no cursor effect
- **WHEN** drawing mode is ON but no hold is arming or active
- **THEN** no custom arming or brush cursor effect is shown and pointer input passes through normally

#### Scenario: Export excludes cursor feedback
- **WHEN** the user exports a drawing while a cursor effect is visible
- **THEN** the exported PNG contains the screen content and strokes but not the cursor effect

### Requirement: Cursor feedback resets safely

The system SHALL clear the cursor effect and restore the standard pointer whenever drawing ends, drawing mode is turned off, the overlay moves to another display, the app loses active drawing state, or Accessibility permission becomes unavailable.

#### Scenario: Mode turn-off clears effects
- **WHEN** drawing mode is turned off during hold arming or active drawing
- **THEN** the progress or brush cursor effect is removed and the standard pointer is restored

#### Scenario: Display change clears effects
- **WHEN** the overlay is refitted to a different display while a cursor effect is visible
- **THEN** the effect is cleared rather than left at stale coordinates

### Requirement: Cursor feedback respects reduced-motion preference

When the system Reduce Motion preference is enabled, the cursor feedback SHALL avoid pulsing or animating motion and SHALL use a steady visual progress indicator instead.

#### Scenario: Reduce Motion is enabled
- **WHEN** the user holds to activate drawing with Reduce Motion enabled
- **THEN** the cursor effect shows progress without pulsing or moving animations
