## Purpose

Keeps Draw ON click-through for ordinary pointer use and activates drawing only after a deliberate, stationary hold on the primary mouse button.

## ADDED Requirements

### Requirement: Draw ON preserves normal pointer interaction until activation

While hold-to-draw monitoring is active and no hold gesture is arming or active, the system SHALL pass ordinary primary-button clicks, drags, and scrolling through to the application beneath the overlay. It MUST NOT create or preview a stroke for these interactions.

#### Scenario: Short click reaches the app underneath
- **WHEN** drawing mode is ON and the user presses and releases the primary button before the hold threshold
- **THEN** the application underneath receives the click and no mark is added to the overlay

#### Scenario: Ordinary drag reaches the app underneath
- **WHEN** drawing mode is ON and the user presses the primary button and moves the pointer beyond the movement tolerance before the hold threshold
- **THEN** the application underneath receives the drag and no stroke is started

#### Scenario: Scrolling still passes through
- **WHEN** drawing mode is ON and the user scrolls or swipes with two fingers
- **THEN** the application underneath scrolls and the overlay content is unchanged

### Requirement: A stationary hold activates drawing after one second

When drawing mode is ON and the user presses the primary button and holds it stationary within the movement tolerance for at least 1 continuous second, the system SHALL begin drawing at the pointer position and capture subsequent primary-button movement until release. The activation threshold MUST default to 1.0 second and the movement tolerance MUST be small enough to distinguish a deliberate hold from a drag.

#### Scenario: Hold crosses the threshold
- **WHEN** the user presses the primary button, keeps the pointer within the movement tolerance, and holds for 1 second
- **THEN** drawing becomes active at the pointer and subsequent pointer movement produces a stroke

#### Scenario: Highlighter uses the hold activation
- **WHEN** the highlighter is selected and the user performs a qualifying hold
- **THEN** a translucent highlighter stroke begins at the pointer instead of an opaque pen stroke

#### Scenario: Drawing activation captures the gesture
- **WHEN** drawing becomes active after a qualifying hold
- **THEN** the application underneath does not receive the remaining drag and mouse-up events for that gesture

#### Scenario: Hold at the edge of tolerance still activates
- **WHEN** the pointer stays within the movement tolerance for the full 1-second hold
- **THEN** drawing activates normally

### Requirement: Releasing an active drawing commits the stroke and restores click-through

When a stroke has been started by the hold gesture, releasing the primary button SHALL finish the stroke using the current tool's normal rules, end drawing capture, restore click-through idle behavior, and remove the active drawing cursor effect.

#### Scenario: Release commits the stroke
- **WHEN** the user releases the primary button while drawing is active
- **THEN** the stroke is committed to the canvas and the overlay returns to click-through idle mode

#### Scenario: Release without movement still produces a mark
- **WHEN** the user activates drawing by holding and releases without moving the pointer
- **THEN** the selected tool produces its normal stationary mark, such as a pen dot, and returns to click-through idle mode

### Requirement: Hold activation can be cancelled without creating a stroke

The system SHALL cancel hold activation and leave the interaction to the application underneath when the hold is released before the threshold, when the pointer moves beyond the movement tolerance before the threshold, or when the gesture is interrupted by a mode change or other input.

#### Scenario: Release before the threshold cancels activation
- **WHEN** the user releases the primary button before 1 second has elapsed
- **THEN** no stroke is created and no drawing capture begins

#### Scenario: Movement before the threshold cancels activation
- **WHEN** the pointer moves beyond the movement tolerance before 1 second has elapsed
- **THEN** the hold is cancelled and the interaction continues as a normal drag for the application underneath

#### Scenario: Mode change cancels a pending hold
- **WHEN** drawing mode is turned off or the overlay is refitted to another display while a hold is arming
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
- **WHEN** the user releases the modifiers and then performs a qualifying 1-second hold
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
