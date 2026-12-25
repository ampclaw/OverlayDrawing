import AppKit
import CoreGraphics

// MARK: - Configuration and models

/// Tunable values for the hold-to-draw gesture.
struct HoldToDrawConfiguration {
    /// A stationary press must last this long before drawing begins. Dragging
    /// starts a stroke immediately, without waiting for this interval.
    var activationInterval: TimeInterval = 0.5
    /// Moving the pointer this far turns the press into a stroke. Small hand
    /// movement below this value is treated as a click and passed through.
    var movementTolerance: CGFloat = 8.0
    /// Cursor feedback update rate while arming or drawing.
    var feedbackInterval: TimeInterval = 1.0 / 30.0
    /// Number of timeout notices tolerated before reporting hold-to-draw unavailable.
    var maximumTapFailures = 5
}

/// The externally visible phase of the hold gesture.
enum HoldToDrawGesturePhase: Equatable {
    case idle
    case arming
    case drawing
}

/// Detailed internal state, including the anchor data needed to finish a gesture.
enum HoldToDrawState: Equatable {
    case idle
    case arming(startPoint: CGPoint, startedAt: TimeInterval)
    case drawing(lastPoint: CGPoint)

    var phase: HoldToDrawGesturePhase {
        switch self {
        case .idle: return .idle
        case .arming: return .arming
        case .drawing: return .drawing
        }
    }
}

/// Why an in-progress arming gesture was abandoned.
enum HoldToDrawCancellationReason: String {
    case release
    case movement
    case modeChange
    case displayRefit
    case modifierOverride
    case tapFailure
}

/// Result of trying to turn hold-to-draw on.
enum HoldToDrawActivationResult {
    case holdToDraw
    case directFallback(reason: String)
}

protocol HoldToDrawControllerDelegate: AnyObject {
    func holdToDrawController(_ controller: HoldToDrawController,
                              didChange phase: HoldToDrawGesturePhase)
    func holdToDrawController(_ controller: HoldToDrawController,
                              didRequireFallback reason: String)
    func holdToDrawController(_ controller: HoldToDrawController,
                              didBecomeUnavailable reason: String)
    func holdToDrawControllerDidRecover(_ controller: HoldToDrawController)
}

// MARK: - Controller

/// Intercepts primary-button gestures with a session event tap while Draw ON.
///
/// A press is withheld until it resolves:
/// - moving beyond the drag threshold → start drawing immediately
/// - stationary for the hold threshold → start drawing (useful for dots)
/// - releasing before either → replay the original press so the click reaches
///   the app underneath
///
/// This keeps taps, clicks, and scrolling click-through while an ordinary
/// press-and-drag draws right away, which is what trackpad users expect.
/// The controller never flips `OverlayWindow.ignoresMouseEvents`; it drives the
/// canvas directly so the overlay can stay click-through the whole time.
final class HoldToDrawController {

    let configuration: HoldToDrawConfiguration
    weak var delegate: HoldToDrawControllerDelegate?
    weak var overlay: OverlayWindow?
    weak var canvas: CanvasView?
    weak var cursorView: DrawingCursorView?

    private(set) var state: HoldToDrawState = .idle
    private(set) var isActive = false
    private(set) var lastCancellationReason: HoldToDrawCancellationReason?

    var isTapInstalled: Bool { tap != nil }

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var feedbackTimer: Timer?
    private var recoveryTimer: Timer?

    /// The physical down event withheld while a gesture is arming.
    private var pendingDownEvent: CGEvent?
    private var lastPoint: CGPoint = .zero
    private var drawingStartedAt: TimeInterval = 0

    /// Set while ⌥ is held (the user asked for immediate pass-through).
    private var passThroughOverride = false
    /// Set while a gesture that was already delivered to the app must stay there.
    private var gesturePassThrough = false
    /// When true, holding Control draws without holding the mouse button.
    private var ctrlDrawArmed = false
    /// True when the current stroke was started by holding Control.
    private var ctrlDrawing = false

    private var tapFailureCount = 0
    private var lastFailureReason: String?

    private static let syntheticMarker: Int64 = 0x4F44_484C // "ODHL"

    init(overlay: OverlayWindow,
         canvas: CanvasView,
         cursorView: DrawingCursorView,
         configuration: HoldToDrawConfiguration = HoldToDrawConfiguration()) {
        self.overlay = overlay
        self.canvas = canvas
        self.cursorView = cursorView
        self.configuration = configuration
    }

    deinit {
        feedbackTimer?.invalidate()
        recoveryTimer?.invalidate()
        teardownTap()
    }

    // MARK: Lifecycle

    /// Starts monitoring. Returns whether the tap is available or direct drawing
    /// must be used instead.
    func activate() -> HoldToDrawActivationResult {
        if isActive {
            return isTapInstalled
                ? .holdToDraw
                : .directFallback(reason: lastFailureReason ?? defaultFailureMessage())
        }

        isActive = true
        tapFailureCount = 0
        passThroughOverride = false
        gesturePassThrough = false

        if installTap() {
            return .holdToDraw
        }

        startRecoveryTimer()
        return .directFallback(reason: lastFailureReason ?? defaultFailureMessage())
    }

    /// Stops monitoring, removes the tap, and finalizes any gesture in progress.
    func deactivate() {
        guard isActive || tap != nil else { return }
        isActive = false
        recoveryTimer?.invalidate()
        recoveryTimer = nil
        teardownTap()

        switch state {
        case .arming:
            cancelArming(reason: .modeChange, replay: false, finalEvent: nil)
        case .drawing:
            finishDrawing()
        case .idle:
            break
        }

        pendingDownEvent = nil
        passThroughOverride = false
        gesturePassThrough = false
        ctrlDrawArmed = false
        ctrlDrawing = false
        tapFailureCount = 0
        lastFailureReason = nil
        lastPoint = .zero
        cursorView?.endDrawing()
    }

    /// Retries installation, for example after the user grants Accessibility.
    func retryIfNeeded() {
        guard isActive, tap == nil else { return }
        attemptRecovery()
    }

    /// Called when ⌥ or ⌃ is pressed or released.
    func setPassThrough(_ passThrough: Bool) {
        guard isActive, passThrough != passThroughOverride else { return }
        passThroughOverride = passThrough
        if passThrough {
            _ = interruptForPassThrough(reason: .modifierOverride, currentEvent: nil)
        }
    }

    /// The overlay was refitted to a display. Any pending gesture is abandoned.
    /// Hold-to-draw using the Control key (no mouse button required).
    /// When armed, mouse movement draws; releasing Control ends the stroke.
    func setControlDrawArmed(_ armed: Bool) {
        guard ctrlDrawArmed != armed else { return }
        ctrlDrawArmed = armed
        if !armed {
            if ctrlDrawing {
                finishDrawing()
                ctrlDrawing = false
            }
        } else {
            // If a normal hold gesture is arming, cancel it so Control takes over cleanly.
            if case .arming = state {
                cancelArming(reason: .modifierOverride, replay: true, finalEvent: nil)
            }
        }
    }

    var isControlDrawArmed: Bool { ctrlDrawArmed }

    func handleDisplayChange() {
        guard isActive else { return }
        switch state {
        case .arming:
            cancelArming(reason: .displayRefit, replay: false, finalEvent: nil)
        case .drawing:
            finishDrawing()
            ctrlDrawing = false
        case .idle:
            cursorView?.endDrawing()
        }
        gesturePassThrough = false
    }

    // MARK: Tap installation

    private func installTap() -> Bool {
        guard tap == nil else { return true }

        guard AXIsProcessTrusted() else {
            lastFailureReason = "Accessibility permission is required for hold-to-draw."
            return false
        }

        let mask = CGEventMask(1) << CGEventType.leftMouseDown.rawValue
            | CGEventMask(1) << CGEventType.leftMouseDragged.rawValue
            | CGEventMask(1) << CGEventType.leftMouseUp.rawValue
            | CGEventMask(1) << CGEventType.mouseMoved.rawValue
            | CGEventMask(1) << CGEventType.tapDisabledByTimeout.rawValue
            | CGEventMask(1) << CGEventType.tapDisabledByUserInput.rawValue

        let callback: CGEventTapCallBack = { proxy, type, event, userInfo in
            guard let userInfo else {
                return Unmanaged.passUnretained(event)
            }
            let controller = Unmanaged<HoldToDrawController>
                .fromOpaque(userInfo)
                .takeUnretainedValue()
            return controller.handle(type: type, event: event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            lastFailureReason = defaultFailureMessage()
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            lastFailureReason = "The input monitor could not be scheduled."
            return false
        }

        self.tap = tap
        self.runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        tapFailureCount = 0
        return true
    }

    private func teardownTap() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        runLoopSource = nil
        tap = nil
    }

    private func defaultFailureMessage() -> String {
        if !AXIsProcessTrusted() {
            return "Accessibility permission is required for hold-to-draw."
        }
        return "The input monitor could not be started."
    }

    private func startRecoveryTimer() {
        guard recoveryTimer == nil else { return }
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.attemptRecovery()
        }
        RunLoop.main.add(timer, forMode: .common)
        recoveryTimer = timer
    }

    private func attemptRecovery() {
        guard isActive, tap == nil else { return }
        guard installTap() else { return }

        recoveryTimer?.invalidate()
        recoveryTimer = nil
        delegate?.holdToDrawControllerDidRecover(self)
    }

    private func handleTapDisabled(_ type: CGEventType) {
        // The tap may have missed a release while disabled, so never leave a
        // stroke or arming effect dangling.
        cancelForTapFailure()

        // Secure input (password fields and similar) disables taps by user
        // input. Re-enable quietly and keep the overlay click-through; drawing
        // simply will not activate until those events are observable again.
        if type == .tapDisabledByUserInput {
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }

        tapFailureCount += 1
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }

        guard tapFailureCount >= configuration.maximumTapFailures else { return }

        teardownTap()
        cancelForTapFailure()
        startRecoveryTimer()

        let reason = "The input monitor was disabled repeatedly."
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isActive else { return }
            self.delegate?.holdToDrawController(self, didBecomeUnavailable: reason)
        }
    }

    private func cancelForTapFailure() {
        switch state {
        case .arming:
            // The withheld down never reached the app. Replay it so a click
            // that was interrupted by the tap being disabled is not lost; the
            // physical up will pass through normally once the tap is off.
            cancelArming(reason: .tapFailure, replay: true, finalEvent: nil)
        case .drawing:
            finishDrawing()
        case .idle:
            break
        }
        gesturePassThrough = false
        pendingDownEvent = nil
    }

    // MARK: Event handling

    private func handle(type: CGEventType,
                        event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            handleTapDisabled(type)
            return Unmanaged.passUnretained(event)

        case .leftMouseDown, .leftMouseDragged, .leftMouseUp, .mouseMoved:
            break

        default:
            return Unmanaged.passUnretained(event)
        }

        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticMarker {
            if type == .leftMouseUp {
                gesturePassThrough = false
            }
            return Unmanaged.passUnretained(event)
        }

        guard isActive else { return Unmanaged.passUnretained(event) }

        if passThroughOverride || gesturePassThrough {
            if type == .leftMouseUp {
                gesturePassThrough = false
            }
            return Unmanaged.passUnretained(event)
        }

        // A flags monitor normally reports ⌥/⌃ first, but the event itself is
        // the authoritative fallback if the monitor is unavailable.
        if hasPassThroughModifier(event.flags) {
            let consumed = interruptForPassThrough(reason: .modifierOverride,
                                                  currentEvent: event)
            if type == .leftMouseUp {
                gesturePassThrough = false
            }
            return consumed ? nil : Unmanaged.passUnretained(event)
        }

        switch type {
        case .leftMouseDown:
            return handleDown(event)
        case .leftMouseDragged:
            return handleDragged(event)
        case .leftMouseUp:
            return handleUp(event)
        case .mouseMoved:
            return handleMoved(event)
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func handleDown(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        tapFailureCount = 0

        // While Control is held we draw by movement, not by mouse button.
        if ctrlDrawArmed {
            return nil
        }

        guard case .idle = state else {
            gesturePassThrough = true
            return Unmanaged.passUnretained(event)
        }

        let screenPoint = appKitScreenPoint(for: event)
        guard !shouldPassThrough(screenPoint: screenPoint) else {
            gesturePassThrough = true
            return Unmanaged.passUnretained(event)
        }

        let point = viewPoint(for: event)
        let now = ProcessInfo.processInfo.systemUptime
        pendingDownEvent = event
        lastPoint = point

        setState(.arming(startPoint: point, startedAt: now))
        cursorView?.beginArming(at: point)
        startFeedbackTimer()
        return nil
    }

    private func handleDragged(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        switch state {
        case .arming(let startPoint, let startedAt):
            let point = viewPoint(for: event)
            let dx = point.x - startPoint.x
            let dy = point.y - startPoint.y
            let distance = sqrt(dx * dx + dy * dy)

            // A normal press-and-drag starts a stroke right away. Without this,
            // trackpad users had to hold perfectly still for a second before
            // any movement would draw, and ordinary drags passed through to
            // the app underneath.
            if distance > configuration.movementTolerance {
                startDrawing(from: startPoint, at: point)
                return nil
            }

            lastPoint = point
            let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
            let progress = min(max(elapsed / configuration.activationInterval, 0), 1)
            cursorView?.updateArming(progress: progress)
            activateIfReady(now: ProcessInfo.processInfo.systemUptime)
            return nil

        case .drawing:
            let point = viewPoint(for: event)
            lastPoint = point
            canvas?.extendControllerStroke(to: point)
            cursorView?.updateDrawingPoint(point)
            return nil

        case .idle:
            return Unmanaged.passUnretained(event)
        }
    }

    private func handleUp(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        switch state {
        case .arming:
            cancelArming(reason: .release, replay: true, finalEvent: event)
            return nil
        case .drawing:
            if ctrlDrawArmed && ctrlDrawing {
                // Control-draw ends on Control release, not mouse up.
                return nil
            }
            finishDrawing()
            return nil
        case .idle:
            // Swallow button release that corresponds to a swallowed ctrl-armed click.
            if ctrlDrawArmed { return nil }
            return Unmanaged.passUnretained(event)
        }
    }

    /// In ink-lock mode the mouse moves with no button held; extend the stroke.
    /// While Control is held, mouse movement draws without a mouse button.
    private func handleMoved(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        guard ctrlDrawArmed else {
            return Unmanaged.passUnretained(event)
        }
        guard isActive, !passThroughOverride, !gesturePassThrough else {
            return Unmanaged.passUnretained(event)
        }
        if hasPassThroughModifier(event.flags) { return Unmanaged.passUnretained(event) }

        let screenPoint = appKitScreenPoint(for: event)
        guard !shouldPassThrough(screenPoint: screenPoint) else {
            return Unmanaged.passUnretained(event)
        }
        let point = viewPoint(for: event)
        switch state {
        case .idle:
            // Start drawing on movement while Control is held.
            lastPoint = point
            pendingDownEvent = nil
            drawingStartedAt = ProcessInfo.processInfo.systemUptime
            canvas?.beginControllerStroke(at: point)
            cursorView?.beginDrawing(at: point)
            setState(.drawing(lastPoint: point))
            ctrlDrawing = true
            startFeedbackTimer()
            return nil
        case .drawing:
            guard ctrlDrawing else { return Unmanaged.passUnretained(event) }
            lastPoint = point
            canvas?.extendControllerStroke(to: point)
            cursorView?.updateDrawingPoint(point)
            return nil
        case .arming:
            // Control takes precedence; cancel arming and start a ctrl stroke.
            cancelArming(reason: .modifierOverride, replay: true, finalEvent: nil)
            lastPoint = point
            pendingDownEvent = nil
            drawingStartedAt = ProcessInfo.processInfo.systemUptime
            canvas?.beginControllerStroke(at: point)
            cursorView?.beginDrawing(at: point)
            setState(.drawing(lastPoint: point))
            ctrlDrawing = true
            startFeedbackTimer()
            return nil
        }
    }

    // MARK: Gesture resolution

    private func activateIfReady(now: TimeInterval) {
        guard case .arming(let startPoint, let startedAt) = state else { return }
        guard now - startedAt >= configuration.activationInterval else { return }

        startDrawing(from: startPoint, at: lastPoint)
    }

    /// Begins a stroke at the press location and carries it to the current
    /// pointer location. Used both when a drag crosses the movement threshold
    /// and when a stationary press completes the hold interval.
    private func startDrawing(from startPoint: CGPoint, at point: CGPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        pendingDownEvent = nil
        drawingStartedAt = now
        lastPoint = point

        canvas?.beginControllerStroke(at: startPoint)
        if abs(point.x - startPoint.x) > 0.01 || abs(point.y - startPoint.y) > 0.01 {
            canvas?.extendControllerStroke(to: point)
        }
        cursorView?.beginDrawing(at: point)
        setState(.drawing(lastPoint: point))
    }

    private func finishDrawing() {
        pendingDownEvent = nil
        canvas?.finishControllerStroke()
        cursorView?.endDrawing()
        stopFeedbackTimer()
        setState(.idle)
    }

    private func cancelArming(reason: HoldToDrawCancellationReason,
                              replay: Bool,
                              finalEvent: CGEvent?) {
        let downEvent = pendingDownEvent
        pendingDownEvent = nil
        lastCancellationReason = reason
        stopFeedbackTimer()
        cursorView?.endDrawing()
        setState(.idle)

        guard replay, let downEvent else { return }
        post(downEvent)
        if let finalEvent {
            post(finalEvent)
        }
    }

    /// Ends any active gesture when a pass-through modifier is held. Returns
    /// true when the current event was already replayed and must be suppressed.
    private func interruptForPassThrough(reason: HoldToDrawCancellationReason,
                                         currentEvent: CGEvent?) -> Bool {
        switch state {
        case .arming:
            cancelArming(reason: reason, replay: true, finalEvent: currentEvent)
            gesturePassThrough = true
            return currentEvent != nil

        case .drawing:
            if ctrlDrawArmed && ctrlDrawing {
                finishDrawing()
                ctrlDrawing = false
            } else {
                finishDrawing()
            }
            gesturePassThrough = true
            return true

        case .idle:
            if currentEvent != nil {
                gesturePassThrough = true
            }
            return false
        }
    }

    private func setState(_ newState: HoldToDrawState) {
        let oldPhase = state.phase
        state = newState
        let newPhase = newState.phase
        guard oldPhase != newPhase else { return }
        delegate?.holdToDrawController(self, didChange: newPhase)
    }

    // MARK: Feedback timer

    private func startFeedbackTimer() {
        stopFeedbackTimer()
        let timer = Timer(timeInterval: configuration.feedbackInterval,
                          repeats: true) { [weak self] _ in
            self?.feedbackTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        feedbackTimer = timer
    }

    private func stopFeedbackTimer() {
        feedbackTimer?.invalidate()
        feedbackTimer = nil
    }

    private func feedbackTick() {
        let now = ProcessInfo.processInfo.systemUptime

        switch state {
        case .arming(_, let startedAt):
            let elapsed = now - startedAt
            let progress = min(max(elapsed / configuration.activationInterval, 0), 1)
            cursorView?.updateArming(progress: progress)
            activateIfReady(now: now)

        case .drawing:
            cursorView?.updatePulse(now - drawingStartedAt)

        case .idle:
            stopFeedbackTimer()
        }
    }

    // MARK: Event replay

    private func post(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: Self.syntheticMarker)
        event.post(tap: .cghidEventTap)
    }

    private func hasPassThroughModifier(_ flags: CGEventFlags) -> Bool {
        // Option restores mouse. Control is reserved for ink-lock toggle.
        flags.contains(.maskAlternate)
    }

    // MARK: Coordinate conversion

    /// Quartz global coordinates have their origin at the top-left of the main
    /// display; AppKit screen coordinates have their origin at the bottom-left.
    private func appKitScreenPoint(for event: CGEvent) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        return CGPoint(x: event.location.x, y: primaryHeight - event.location.y)
    }

    private func viewPoint(for event: CGEvent) -> CGPoint {
        guard let overlay, let canvas else { return .zero }
        let screenPoint = appKitScreenPoint(for: event)
        let windowPoint = overlay.convertPoint(fromScreen: screenPoint)
        return canvas.convert(windowPoint, from: nil)
    }

    // MARK: Exclusion hit testing

    private func shouldPassThrough(screenPoint: CGPoint) -> Bool {
        guard let overlay else { return true }

        // Outside the overlay is always the app underneath.
        guard overlay.frame.contains(screenPoint) else { return true }

        // The overlay leaves the menu bar uncovered; never arm there.
        if isInMenuBar(screenPoint) { return true }

        // The HUD and any other app-owned window remain fully interactive.
        for window in NSApp.windows where window !== overlay {
            guard window.isVisible, !window.isMiniaturized else { continue }
            if window.frame.contains(screenPoint) { return true }
        }

        return false
    }

    private func isInMenuBar(_ screenPoint: CGPoint) -> Bool {
        for screen in NSScreen.screens {
            guard screen.frame.contains(screenPoint) else { continue }
            if screenPoint.y > screen.visibleFrame.maxY {
                return true
            }
        }
        return false
    }
}
