# hold-to-draw-activation Specification

## Purpose

Keeps Draw ON click-through for quick clicks and scrolling while letting an ordinary press-and-drag start a stroke immediately. A deliberate stationary hold can also place a dot or begin a stroke.

## Requirements

### Requirement: Draw ON preserves clicks and scrolling while drags draw

While hold-to-draw monitoring is active and no gesture is arming or drawing, the system SHALL pass ordinary primary-button clicks and scrolling through to the application beneath the overlay. It MUST NOT create or preview a stroke for a quick click. Pressing the primary button and moving beyond the movement tolerance SHALL start a stroke immediately rather than passing the drag through.

#### Scenario: Short click reaches the app underneath
- **WHEN** drawing mode is ON and the user presses and releases the primary button without moving beyond the movement tolerance
- **THEN** the application underneath receives the click and no mark is added to the overlay

#### Scenario: Ordinary drag starts a stroke
- **WHEN** drawing mode is ON and the user presses the primary button and moves the pointer beyond the movement tolerance
- **THEN** a stroke starts immediately at the press point and captures the remaining pointer movement

#### Scenario: Scrolling still passes through
- **WHEN** drawing mode is ON and the user scrolls or swipes with two fingers
- **THEN** the application underneath scrolls and the overlay content is unchanged

### Requirement: A stationary hold activates drawing after half a second

When drawing mode is ON and the user presses the primary button and holds it stationary within the movement tolerance for at least 0.5 continuous seconds, the system SHALL begin drawing at the pointer position and capture subsequent primary-button movement until release. The activation threshold MUST default to 0.5 seconds and the movement tolerance MUST be small enough to distinguish a deliberate hold from a drag.

#### Scenario: Hold crosses the threshold
- **WHEN** the user presses the primary button, keeps the pointer within the movement tolerance, and holds for 0.5 seconds
- **THEN** drawing becomes active at the pointer and subsequent pointer movement produces a stroke

#### Scenario: Highlighter uses the hold activation
- **WHEN** the highlighter is selected and the user performs a qualifying hold
- **THEN** a translucent highlighter stroke begins at the pointer instead of an opaque pen stroke

#### Scenario: Drawing activation captures the gesture
- **WHEN** drawing becomes active after a qualifying hold
- **THEN** the application underneath does not receive the remaining drag and mouse-up events for that gesture

#### Scenario: Hold at the edge of tolerance still activates
- **WHEN** the pointer stays within the movement tolerance for the full 0.5-second hold
- **THEN** drawing activates normally

### Requirement: Releasing an active drawing commits the stroke and restores click-through

When a stroke has been started by the hold gesture, releasing the primary button SHALL finish the stroke using the current tool's normal rules, end drawing capture, restore click-through idle behavior, and remove the active drawing cursor effect.

#### Scenario: Release commits the stroke
- **WHEN** the user releases the primary button while drawing is active
- **THEN** the stroke is committed to the canvas and the overlay returns to click-through idle mode

#### Scenario: Release without movement still produces a mark
- **WHEN** the user activates drawing by holding and releases without moving the pointer
- **THEN** the selected tool produces its normal stationary mark, such as a pen dot, and returns to click-through idle mode

### Requirement: An unfinished press can be cancelled without creating a stroke

The system SHALL cancel a pending press and leave the interaction to the application underneath when the press is released before it becomes a drag or completes the hold threshold, or when the gesture is interrupted by a mode change or other input.

#### Scenario: Release before drawing cancels activation
- **WHEN** the user presses and releases the primary button without crossing the movement tolerance or completing the 0.5-second hold
- **THEN** no stroke is created and the click reaches the application underneath

#### Scenario: Movement starts drawing instead of cancelling
- **WHEN** the pointer moves beyond the movement tolerance
- **THEN** a stroke begins immediately instead of being cancelled

#### Scenario: Mode change cancels a pending press
- **WHEN** drawing mode is turned off or the overlay is refitted to another display while a press is pending
- **THEN** the pending activation is cancelled without creating a stroke

### Requirement: Modifier pass-through override remains compatible with hold-to-draw

Holding Option (⌥) or Control (⌃) SHALL continue to provide an immediate pass-through override. While a stroke is active, pressing either modifier SHALL end the stroke and return the overlay to click-through behavior; releasing the modifiers SHALL leave the overlay in click-through idle mode until a new hold gesture qualifies. The override SHALL also work while Draw ON uses the direct-drawing fallback.

#### Scenario: Modifier interrupts an active stroke
- **WHEN** the user presses ⌥ or ⌃ while a hold-activated stroke is in progress
- **THEN** the current stroke is finished and further pointer input passes through to the application underneath

#### Scenario: Modifier pass-through in direct mode
- **WHEN** hold-to-draw is unavailable, Draw ON is using direct drawing, and the user holds ⌥ or ⌃
- **THEN** clicks, drags, and scrolling reach the application underneath until the modifier is released

#### Scenario: Modifiers do not block later activation
- **WHEN** the user releases the modifiers and then performs a qualifying 0.5-second hold
- **THEN** drawing activates normally

### Requirement: Hold-to-draw failure falls back to direct drawing

The hold gesture depends on Accessibility permission and a session event tap. If that monitoring cannot be installed, the system SHALL keep Draw ON usable by falling back to direct mouse capture so the user can still draw, SHALL clearly indicate that the hold gesture is unavailable, and SHALL keep the modifier pass-through override available so ordinary pointer interaction remains reachable without turning Draw OFF. It MUST NOT leave the overlay click-through with no way to draw.

#### Scenario: Missing Accessibility permission
- **WHEN** drawing mode is ON and Accessibility permission is unavailable
- **THEN** drawing remains available in direct mode, the toolbar indicates hold-to-draw is unavailable, and holding ⌥ or ⌃ lets clicks, drags, and scrolling reach the application underneath

#### Scenario: Permission granted later
- **WHEN** the user grants Accessibility while Draw ON is active
- **THEN** the system installs monitoring and returns to click-through hold-to-draw without requiring an app restart

### Requirement: Draw mode turn-off safely finalizes any active drawing

Turning drawing mode off while a hold is arming SHALL cancel the pending activation without a stroke. Turning drawing mode off while a stroke is active SHALL commit the in-progress stroke so existing work is not lost, then remove all drawing capture and cursor effects.

#### Scenario: Turning off during active drawing preserves the mark
- **WHEN** the user turns drawing mode off while a hold-activated stroke is in progress
- **THEN** the in-progress stroke is committed and drawing capture and cursor feedback end
