## Context

The overlay is a full-screen, click-through `NSPanel` containing a custom `CanvasView`; Draw ON currently flips `ignoresMouseEvents` to false so the panel captures every pointer event. That gives reliable drawing but blocks the app underneath. The app already requires Accessibility for global hotkeys and prompts for it at launch, and it targets macOS 13 with AppKit only. See `proposal.md` for motivation and `specs/` for the behavior contract.

The hard constraint is event routing: if the app underneath receives the initial mouse-down, macOS may keep delivering the drag and mouse-up to that app's window tracking loop even after the overlay becomes visible to hit-testing. Simply flipping `ignoresMouseEvents` after a timer therefore cannot guarantee clean drawing or clean app behavior.

## Goals / Non-Goals

**Goals:**
- Make the 1-second hold decision before the app underneath sees the gesture, so a qualifying hold never leaks a click, drag, or mouse-up into the app.
- Preserve ordinary click timing for short clicks by replaying the withheld press at release rather than delaying it for the full hold window.
- Keep overlay drawing, cursor feedback, and accessibility behavior independent of the app underneath.
- Degrade safely when the event tap is unavailable, disabled, or blocked by secure input.

**Non-Goals:**
- Changing the drawing tools, stroke rendering, smoothing, fade, undo, clear, export, or hotkey behavior.
- Supporting touch, stylus pressure, or non-primary mouse buttons as drawing inputs.
- Adding a preferences UI for the hold duration; 1 second is fixed for this change.
- Making the overlay work across multiple displays simultaneously, or adding a new test target.

## Decisions

### 1. Use a session event tap with delayed pass-through, not window capture

Install a `CGEvent` tap while Draw ON is enabled. Until a gesture is resolved, the tap withholds the primary mouse-down instead of delivering it to the app underneath. It then resolves the gesture in one of three ways:

- **Released before 1 s, no meaningful movement:** replay the original down and up events. The app sees a normal click at release time; click timing for ordinary clicks is not extended by the hold window.
- **Moved beyond tolerance before 1 s:** replay the original down followed by the current drag, then pass all later events through untouched. The app sees a normal drag/selection that began at the original press point; the only delay is the few milliseconds needed to cross the tolerance.
- **Held stationary for 1 s:** suppress the gesture from the app entirely and activate drawing. No replay occurs, so the app never gets a click, drag, or stuck pressed state from the hold.

This is preferred over the simpler approaches:

- **Global monitors plus flipping `ignoresMouseEvents`:** rejected because the initial down already reached the app and the app's tracking loop may continue to own the drag/up. It cannot satisfy the "app receives no remaining gesture" requirement.
- **Letting the overlay capture immediately and replaying short interactions:** rejected because every ordinary click would have to wait up to 1 s to learn whether it is a hold.
- **Requiring a modifier for drawing:** rejected because it does not deliver the requested hold gesture.

The tap is installed only while Draw ON is active and removed when drawing mode turns off, so system-wide exposure is bounded to the period the user explicitly enabled.

### 2. Resolve the gesture on the main run loop

The tap source and the 30 Hz hold/progress timer run on the main run loop. The callback does only O(1) state work: compare movement, suppress or pass the event, append a drawing point, and request display. No UI is presented synchronously from the callback.

This is simpler than a dedicated tap thread and avoids lock-protected sharing of AppKit state. The trade-off is that a stalled main thread can delay tap callbacks and cause the system to disable the tap; the controller handles `tapDisabledByTimeout` and `tapDisabledByUserInput` by re-enabling the tap, and shows an unavailable state if it cannot recover. If profiling shows main-thread stalls, the tap can move to a dedicated thread later without changing the state machine or the public API.

### 3. State machine and thresholds

A single controller owns the gesture state:

```text
idle -> arming(startPoint, downEvent, startedAt)
arming -> drawing          (1.0 s elapsed, movement <= 6 pt)
arming -> idle             (release before 1 s; replay down+up)
arming -> idle             (movement > 6 pt; replay down+drag)
drawing -> idle            (primary up; commit stroke, stop effect)
any -> idle                (mode off, display change, Option override)
```

- Only `.leftMouseDown`, `.leftMouseDragged`, `.leftMouseUp`, and tap-disabled notices are intercepted.
- The activation threshold is 1.0 second and the movement tolerance is 6 points; both live in one configuration struct so they are easy to tune and test.
- The timer uses `RunLoop.Mode.common` so it continues during mouse tracking.
- Coordinates are converted from the tap's Quartz global space to AppKit screen/view space once, on the main thread, before being handed to the canvas.
- Drawing points are throttled/coalesced if the main queue is behind; intermediate points may be dropped, but stroke continuity is preserved by always keeping the latest point.

### 4. Keep the overlay click-through and draw via controller callbacks

While Draw ON is idle, `ignoresMouseEvents` stays true. Activation does not hand the gesture to `CanvasView.mouseDown`; the controller calls new canvas entry points to begin, extend, and finish a stroke. This keeps the overlay transparent to the system and avoids relying on mid-gesture window hit-testing. The existing `NSEvent`-based canvas handlers remain for the legacy/override paths and for tool behavior.

The overlay window stays non-activating where possible; making it key is not required for drawing, which avoids disturbing the frontmost app's focus. `Option` during an active stroke ends the stroke and returns to idle, preserving the existing escape hatch now that idle is already click-through.

### 5. Cursor effect is a lightweight subview, hidden from export

Add a `DrawingCursorView` as a transparent, non-interactive subview above the canvas:

- Arming: a ring at the press point with an arc that fills over 1 second.
- Drawing: a ring sized to the current stroke width and colored with the current color; the highlighter uses a wider, translucent-tinted ring matching its brush width. A soft pulse ring runs while active.
- The view reads `CanvasView` settings at draw time, so color, width, and tool changes appear immediately.
- The system pointer is hidden only while a stroke is active, using one balanced `NSCursor.hide()`/`unhide()` owner flag; it is restored on every exit path, including app termination.
- The controller drives a 30 Hz timer only while arming or drawing; the view is static otherwise.
- `CanvasView.exportToDisk` hides the cursor view before `cacheDisplay` and restores it afterward, so exported PNGs contain only screen content and strokes.
- When `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` is true, the pulse is replaced by a steady ring and the progress arc remains as the only motion.
- Direct fallback drawing shows the same brush ring while the button is down (without the hold pulse), then hides it on release.

A subview is preferred over a separate cursor window because it inherits the overlay's coordinate space and window ordering, and over redrawing the full canvas because it limits invalidation to the small cursor area.

### 6. Exclude the toolbar, menu bar, and app-owned windows from arming

The event tap sees every click, including clicks on our own HUD and the menu bar. The controller keeps a lock-free/main-thread snapshot of exclusion rectangles (toolbar frame, welcome/other visible app windows) and the overlay bounds. Presses outside the overlay, in the menu-bar strip, or inside an app-owned window pass straight through and never start an arming timer. Exclusion rects are refreshed when those windows move, show, hide, or the overlay refits to a display.

### 7. Failure, permission, and fallback behavior

Creating an active tap requires Accessibility. Each Draw ON start checks permission and attempts the tap, reporting a specific reason (missing Accessibility versus tap creation failure) to the toolbar and using the existing permission prompt. A retry timer re-attempts installation while Draw ON is active, so granting permission while the app is running recovers without a restart. The status menu also links directly to System Settings → Privacy & Security → Accessibility.

If the tap still cannot be installed, Draw ON falls back to direct mouse capture so drawing works immediately instead of leaving the user unable to draw. The toolbar shows `Draw: ON` in orange with an explanatory tooltip, and the HUD toggle still turns drawing off. Option or Control remains the restore-mouse override; in direct mode the overlay flips `ignoresMouseEvents` for the modifier interval, and detection uses a 20 Hz poll of `NSEvent.modifierFlags` in addition to `flagsChanged` monitors because global key monitors also require Accessibility. When the tap becomes available again, any in-progress direct stroke is committed, cursor feedback is cleared, and the overlay switches back to click-through hold-to-draw.

Secure input (for example, password fields) may prevent the tap from observing events; in that case the events are not suppressed, so the app still behaves normally and drawing simply does not activate. It does not silently fall back to legacy capture while the tap is installed, because that would reintroduce the blocked-pointer problem.

## Risks / Trade-offs

- **Synthetic event replay may differ from a physical click** → preserve `clickState`, modifier flags, button number, and original timestamps as closely as possible; replay down before up/drag; manually verify Finder, Safari, Xcode, and a text editor, including double-clicks and drag-selection.
- **Event tap disabled under load or by the system** → re-enable on timeout/user-input notices, surface an unavailable state, and keep the overlay click-through; move tap work off the main run loop if stalls are observed.
- **Main-run-loop tap adds input latency if the callback blocks** → keep the callback O(1), never present UI or export from it, coalesce drawing points, and add a profiling check during QA.
- **Secure input hides events** → do not attempt suppression when events are unavailable; normal interaction is preserved and drawing is unavailable.
- **Replayed click may land after a long hold on a sensitive control** → because a qualifying hold is suppressed, the 1-second case never replays; only early release or early movement replays, which is the normal click/drag case.
- **Cursor hide/unhide imbalance can leave the system pointer hidden** → one owner flag, restore on all exits, and an application-termination hook.
- **Coordinate conversion can be wrong on external or arranged displays** → convert through the overlay's screen/view geometry and verify on a secondary display, including displays above or left of the main display.
- **Cursor effect leaking into exports** → hide the effect view around `cacheDisplay`; add a manual export check with the effect visible.
- **Accessibility permission missing** → hold-to-draw reports unavailable, retries installation when permission is granted, and Draw ON falls back to direct drawing with ⌥/⌃ pass-through so the user can always work.
- **Ad-hoc debug builds invalidate Accessibility grants** → every rebuild can require re-adding the app in System Settings; document this for source builds and keep the direct fallback usable until permission is restored.
- **Direct fallback could leave pass-through unreachable if global modifier monitors need Accessibility** → poll `NSEvent.modifierFlags` in addition to `flagsChanged`, and keep the HUD visible above the overlay so Draw OFF is always clickable.

## Migration Plan

No data or schema migration. Ship in the normal build; the change is gated by Draw ON and requires no preference changes. Rollback is a code revert, after which Draw ON returns to immediate window capture. If a quick operational switch is needed during beta, add a hidden `UserDefaults` bool (default true) around tap installation, but no UI is planned.

## Open Questions

- Should the 1-second threshold become user-configurable after beta? Deferred; the configuration struct isolates the value if it does.
- Should the toolbar show a numeric countdown in addition to the cursor arc? Deferred; the cursor effect is the primary feedback for this change.
