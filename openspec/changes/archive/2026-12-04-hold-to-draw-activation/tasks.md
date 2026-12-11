## 1. Gesture Model and Canvas Hooks

- [x] 1.1 Add a `HoldToDrawConfiguration` value with a 1.0 s activation threshold, 6 pt movement tolerance, and 30 Hz feedback tick interval; keep it in one place for tuning.
- [x] 1.2 Add a `HoldToDrawState` model covering `idle`, `arming(startPoint:startedAt:)`, and `drawing(lastPoint:)`, plus explicit cancellation reasons (release, movement, mode change, display refit, Option override, tap failure).
- [x] 1.3 Add controller-driven stroke APIs to `CanvasView` (`beginControllerStroke(at:)`, `extendControllerStroke(to:)`, `finishControllerStroke()`, `cancelControllerStroke()`) that reuse the existing tool logic, including shape-tool anchors and highlighter behavior.
- [x] 1.4 Make controller-driven stroke updates coalesce safely without dropping the final point, and ensure `mouseDragged`/`mouseUp` behavior is unchanged for the existing direct-input path.
- [x] 1.5 Ensure an in-progress controller stroke is committed when drawing mode turns off, and discarded when arming is cancelled before activation.

## 2. Event Tap and Activation Controller

- [x] 2.1 Create `OverlayDrawing/HoldToDrawController.swift` and register it in the Xcode target (PBX file reference, group, and Sources build phase).
- [x] 2.2 Install a session `CGEvent` tap while Draw ON is active, observing left mouse down/drag/up plus tap-disabled notices, and remove it when Draw ON turns off or the app terminates.
- [x] 2.3 Mark and recognize synthetic replay events with a private `eventSourceUserData` value so replayed events pass through without re-entering the hold state machine.
- [x] 2.4 Withhold the initial primary mouse-down while arming; replay the original down plus up on an early release so short clicks keep normal click semantics.
- [x] 2.5 On movement beyond 6 pt before the threshold, replay the original down followed by the latest drag position, then pass all subsequent events through as a normal drag.
- [x] 2.6 On a stationary 1.0 s hold, switch to drawing state without replaying the gesture, and suppress subsequent drag/up events from the application underneath.
- [x] 2.7 Drive the hold timer on the main run loop in `.common` mode, update cursor progress at 30 Hz, and guarantee activation fires even when no further mouse events arrive.
- [x] 2.8 Convert Quartz global coordinates into overlay view coordinates for both progress and active stroke points, including secondary-display arrangements.
- [x] 2.9 Re-enable the tap on `tapDisabledByTimeout`/`tapDisabledByUserInput`; after repeated failures, report hold-to-draw as unavailable and keep the overlay click-through.
- [x] 2.10 Add exclusion hit-testing so presses on the toolbar HUD, app-owned windows, the menu-bar strip, or outside the overlay bounds pass through and never start arming; refresh excluded rects when those windows move, show, or hide.
- [x] 2.11 Wire `HoldToDrawController` into `OverlayWindow.setDrawingMode` so enabling Draw ON installs the tap and disabling it cancels arming, commits an active stroke, and removes the tap.
- [x] 2.12 Handle Option and mode lifecycle interruptions: Option ends an active stroke and returns to idle; turning mode off or refitting the overlay to another display cancels arming and clears cursor feedback.
- [x] 2.13 Keep `OverlayWindow.ignoresMouseEvents` true in idle and drawing states, and do not rely on mid-gesture `CanvasView.mouseDown` delivery for hold-activated strokes.
- [x] 2.14 Expose activation callbacks/state from the controller to the overlay/toolbar without blocking the tap callback.

## 3. Cursor Feedback

- [x] 3.1 Create `OverlayDrawing/DrawingCursorView.swift` as a transparent, non-interactive subview pinned above `CanvasView`, and register it in the Xcode target.
- [x] 3.2 Render the arming effect at the press point with a ring and a 1-second progress arc driven by the controller's progress value.
- [x] 3.3 Render the active drawing cursor with a ring sized to the current line width, colored with the current stroke color, and a distinct wider translucent treatment for the highlighter.
- [x] 3.4 Add a soft pulse while drawing, driven by the 30 Hz feedback timer, and remove all animation when Reduce Motion is enabled while keeping a steady progress arc and ring.
- [x] 3.5 Hide the system pointer only while a stroke is active using a single balanced owner flag; restore it on stroke end, mode off, display change, tap failure, and app termination.
- [x] 3.6 Invalidate only the small cursor region during animation so the full canvas and stroke list are not redrawn every tick.
- [x] 3.7 Hide the cursor view around `CanvasView.exportToDisk`'s `cacheDisplay` call and restore it afterward so the effect never appears in exported PNGs.
- [x] 3.8 Update the cursor immediately when color, width, or tool changes during an active stroke.

## 4. Integration and UX

- [x] 4.1 Update `ToolbarPanel` to reflect armed, arming, drawing, and unavailable states, and add a "Hold to draw" tooltip/hint without breaking the existing layout.
- [x] 4.2 Keep the existing Draw toggle button, status-item title, menu actions, and hotkeys working with the new state machine; ensure the status item still reflects Draw ON versus OFF.
- [x] 4.3 Surface Accessibility/tap-unavailable guidance through the existing permission flow or toolbar hint, and do not silently fall back to legacy mouse capture.
- [x] 4.4 Update the welcome screen and README usage notes to explain that Draw ON is click-through, a stationary 1-second hold starts drawing, and ordinary clicks and drags behave normally.
- [x] 4.5 Verify the Xcode project builds with the new source files using the documented `xcodebuild` command and no new dependencies.

## 5. Verification

- [x] 5.1 Verify a short click on Finder, Safari, Xcode, and a text editor passes through and behaves normally with Draw ON, including immediately after selecting a tool.
- [x] 5.2 Verify a drag within the first second reaches the app for text selection or window movement, and that crossing 6 pt cancels arming.
- [x] 5.3 Verify scrolling and two-finger gestures pass through in Draw ON idle mode.
- [x] 5.4 Verify a stationary 1-second hold activates drawing, captures the gesture, and commits the stroke on release without the app underneath receiving a click.
- [x] 5.5 Verify a hold-and-release without movement produces the expected pen dot and returns to click-through idle.
- [x] 5.6 Verify arming cancellation on early release, movement, Option, Esc/Draw OFF, and display refit leaves no stray stroke or cursor effect.
- [x] 5.7 Verify the arming arc and brush cursor reflect color, width, selected tool, and highlighter state, and that the system pointer is restored after every exit path.
- [x] 5.8 Verify Reduce Motion removes pulsing, and that exported PNGs never include the cursor effect.
- [x] 5.9 Verify behavior with Accessibility permission denied, with secure input focused, with the tap disabled by timeout, and after rapid Draw ON/OFF toggling.
- [x] 5.10 Run `openspec validate hold-to-draw-activation --strict` and confirm the change remains valid after implementation.

## 6. Permission Recovery and Direct Fallback

- [x] 6.1 Distinguish missing-Accessibility from tap-creation failures and retry tap installation while Draw ON is active.
- [x] 6.2 Add a status-menu link to Accessibility settings and re-attempt installation when the app becomes active.
- [x] 6.3 Fall back to direct mouse capture when hold-to-draw cannot start so drawing remains usable, with a clear toolbar indicator.
- [x] 6.4 Switch back to click-through hold mode automatically when the tap becomes available, committing any direct stroke.
- [x] 6.5 Support ⌥ or ⌃ pass-through in both modes, including 20 Hz modifier polling when global monitors are unavailable.
- [x] 6.6 Show brush cursor feedback for direct fallback drawing.
- [x] 6.7 Re-verify the build and strict validation after the fallback changes.
