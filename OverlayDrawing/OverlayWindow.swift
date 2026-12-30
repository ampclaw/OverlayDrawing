import AppKit

/// What the toolbar should say about Draw ON.
enum OverlayHoldStatus: Equatable {
    case off
    case idle
    case arming
    case drawing
    case directFallback(reason: String)
    case unavailable(reason: String)
}

private final class CanvasHandleView: NSView {
    var onDrag: ((CGPoint) -> Void)?
    private var lastMouseLocation: CGPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        lastMouseLocation = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        let current = NSEvent.mouseLocation
        if let lastMouseLocation {
            onDrag?(CGPoint(x: current.x - lastMouseLocation.x,
                            y: current.y - lastMouseLocation.y))
        }
        lastMouseLocation = current
    }

    override func mouseUp(with event: NSEvent) {
        lastMouseLocation = nil
    }
}

private final class CanvasHandleWindow: NSPanel {
    let handleView = CanvasHandleView(frame: .zero)

    init() {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        handleView.autoresizingMask = [.width, .height]
        contentView = handleView
    }

    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeKey: Bool { false }
}

/// A borderless, transparent NSPanel that floats above all other windows.
///
/// Draw ON is click-through. While a session event tap is available, pressing
/// and holding the primary button for half a second starts a stroke through
/// `HoldToDrawController`; ordinary clicks, drags, and scrolling reach the app
/// underneath. If the tap cannot be installed, Draw ON falls back to direct
/// mouse capture so drawing remains available.
///
/// Holding ⌥ (Option) or ⌃ (Control) temporarily suspends drawing so the user
/// can click or scroll the app underneath.
class OverlayWindow: NSPanel {

    /// True when the user has explicitly enabled drawing (via toggle).
    private(set) var isDrawingEnabled = false

    /// True while Option/Esc passthrough is active.
    var isPassThroughActive: Bool {
        if isWriteModeEnabled { return isWritePointerUnlocked }
        return modifierOverrideActive
    }

    /// True when Draw ON is using direct mouse capture because hold-to-draw
    /// monitoring is unavailable.
    private(set) var isDirectFallback = false
    /// True when Write mode maps trackpad and mouse input to the canvas.
    private(set) var isWriteModeEnabled = false

    /// Current hold gesture state, mirrored to the toolbar.
    private(set) var holdStatus: OverlayHoldStatus = .off
    /// While true, holding Control draws without holding the mouse button.
    private(set) var controlDrawArmed = false
    var onControlDrawChanged: ((Bool) -> Void)?

    /// Called when mouse access changes through pass-through or Write-mode unlocking.
    var onPassThroughChanged: ((_ isPassThrough: Bool) -> Void)?

    /// Called whenever hold-to-draw availability or gesture phase changes.
    var onHoldStatusChanged: ((_ status: OverlayHoldStatus) -> Void)?

    /// Called whenever Draw ON/OFF changes, regardless of which control did it.
    var onDrawingModeChanged: ((_ enabled: Bool) -> Void)?
    private(set) var canvasView: CanvasView!
    private(set) var cursorView: DrawingCursorView!
    private var holdController: HoldToDrawController!
    private var canvasMoveHandleWindow: CanvasHandleWindow!
    private var canvasResizeHandleWindow: CanvasHandleWindow!

    private var flagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var writePointerMonitorGlobal: Any?
    private var writePointerMonitorLocal: Any?
    private var modifierPollTimer: Timer?
    private var modifierOverrideActive = false
    private var writePointerUnlockedByEscape = false
    private var writeTrackpadStrokeActive = false
    private var savedTabletCanvasRect: CGRect?

    init() {
        let screen = Self.screenForCursor()

        super.init(
            contentRect: screen,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = NSWindow.Level(
            rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 1
        )

        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true   // start in pass-through
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let canvas = CanvasView(frame: NSRect(origin: .zero, size: screen.size))
        canvas.autoresizingMask = [.width, .height]
        let cursor = DrawingCursorView(frame: canvas.bounds)
        cursor.autoresizingMask = [.width, .height]
        cursor.canvas = canvas
        canvas.addSubview(cursor)
        canvas.cursorView = cursor

        contentView = canvas
        canvasView = canvas
        cursorView = cursor

        holdController = HoldToDrawController(overlay: self,
                                              canvas: canvas,
                                              cursorView: cursor)
        holdController.delegate = self
        canvasMoveHandleWindow = CanvasHandleWindow()
        canvasResizeHandleWindow = CanvasHandleWindow()
        canvasMoveHandleWindow.handleView.onDrag = { [weak self] delta in
            self?.canvasView.moveTabletCanvasByHandle(by: delta)
        }
        canvasResizeHandleWindow.handleView.onDrag = { [weak self] delta in
            self?.canvasView.resizeTabletCanvasByHandle(by: delta)
        }
        canvas.onTabletCanvasRectChanged = { [weak self] _ in
            self?.updateWriteCanvasHandleWindows()
        }
        canvas.onTrackpadStrokeActiveChanged = { [weak self] active in
            guard let self, self.isWriteModeEnabled else { return }
            self.writeTrackpadStrokeActive = active
            self.updateWritePointerState()
        }

        setupModifierMonitors()
    }

    override var canBecomeKey: Bool { isDrawingEnabled }

    /// Returns the usable screen rect for the display containing the mouse cursor,
    /// leaving the macOS menu bar uncovered when visible so the user can always
    /// reach the menu bar icon to toggle off or quit.
    private static func screenForCursor() -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
        guard let screen else {
            return NSRect(x: 0, y: 0, width: 1440, height: 875)
        }
        var rect = screen.frame
        let topLimit = screen.visibleFrame.maxY
        if topLimit < rect.maxY {
            rect.size.height = max(100, topLimit - rect.minY)
        }
        return rect
    }

    /// Resizes and repositions the overlay to cover whichever display the cursor is on.
    func fitToActiveScreen() {
        let target = Self.screenForCursor()
        if frame != target {
            holdController?.handleDisplayChange()
            setFrame(target, display: true)
            contentView?.frame = NSRect(origin: .zero, size: target.size)
        }
    }

    deinit {
        removeModifierMonitors()
        stopWritePointerMonitoring()
        modifierPollTimer?.invalidate()
    }

    // MARK: - Drawing mode toggle

    /// Called by the toolbar / hotkey to turn drawing on or off.
    func setDrawingMode(_ enabled: Bool) {
        guard enabled != isDrawingEnabled else { return }

        if enabled {
            fitToActiveScreen()
            isDrawingEnabled = true
            isDirectFallback = false
            modifierOverrideActive = false
            startModifierPolling()

            switch holdController.activate() {
            case .holdToDraw:
                isDirectFallback = false
                ignoresMouseEvents = true
                publishStatus(.idle)
            case .directFallback(let reason):
                enterDirectFallback(reason: reason)
            }

            orderFrontRegardless()
            applyModifierStateFromSystem()
            onDrawingModeChanged?(true)
        } else {
            if isWriteModeEnabled {
                setWriteModeEnabled(false)
            }
            isDrawingEnabled = false
            holdController.deactivate()
            finishDirectStrokeIfNeeded()
            isDirectFallback = false
            ignoresMouseEvents = true
            stopModifierPolling()
            modifierOverrideActive = false
            if controlDrawArmed {
                controlDrawArmed = false
                onControlDrawChanged?(false)
            }
            onPassThroughChanged?(false)
            publishStatus(.off)
            onDrawingModeChanged?(false)
        }
    }

    /// Retries tap installation while Draw ON is active. Called when the app
    /// becomes active so granting Accessibility works without a restart.
    func retryHoldActivationIfNeeded() {
        guard isDrawingEnabled else { return }
        holdController.retryIfNeeded()
    }

    func setControlDrawArmed(_ armed: Bool) {
        guard isDrawingEnabled, !isWriteModeEnabled else {
            if controlDrawArmed {
                controlDrawArmed = false
                holdController.setControlDrawArmed(false)
                onControlDrawChanged?(false)
            }
            return
        }
        guard controlDrawArmed != armed else { return }
        controlDrawArmed = armed
        holdController.setControlDrawArmed(armed)
        onControlDrawChanged?(armed)
    }

    func setWriteModeEnabled(_ enabled: Bool) {
        guard enabled != isWriteModeEnabled else { return }
        if enabled {
            if !isDrawingEnabled {
                setDrawingMode(true)
            }
            guard isDrawingEnabled else { return }
            holdController.deactivate()
            if controlDrawArmed {
                controlDrawArmed = false
                onControlDrawChanged?(false)
            }
            isDirectFallback = false
            writePointerUnlockedByEscape = false
            writeTrackpadStrokeActive = false
            isWriteModeEnabled = true
            canvasView.isWriteModeEnabled = true
            enterTabletCanvasSurface()
            acceptsMouseMovedEvents = true
            makeKeyAndOrderFront(nil)
            updateWritePointerState()
        } else {
            isWriteModeEnabled = false
            writePointerUnlockedByEscape = false
            writeTrackpadStrokeActive = false
            stopWritePointerMonitoring()
            canvasView.isWriteModeEnabled = false
            canvasView.isPointerConfinementEnabled = false
            cursorView.setWritePointerHidden(false)
            acceptsMouseMovedEvents = false
            leaveTabletCanvasSurface()
            if isDrawingEnabled {
                switch holdController.activate() {
                case .holdToDraw:
                    isDirectFallback = false
                    holdController.setPassThrough(modifierOverrideActive)
                    ignoresMouseEvents = true
                    publishStatus(.idle)
                case .directFallback(let reason):
                    enterDirectFallback(reason: reason)
                }
            } else {
                ignoresMouseEvents = true
            }
            onPassThroughChanged?(modifierOverrideActive)
            updateWriteCanvasHandleWindows()
            resignKey()
        }
    }

    func releaseWritePointerConfinement() {
        guard isWriteModeEnabled else { return }
        guard !writePointerUnlockedByEscape else { return }
        writePointerUnlockedByEscape = true
        updateWritePointerState()
    }

    func resetWritePointerConfinement() {
        guard isWriteModeEnabled else { return }
        writePointerUnlockedByEscape = false
        updateWritePointerState()
    }

    private var isWritePointerUnlocked: Bool {
        (modifierOverrideActive || writePointerUnlockedByEscape) && !writeTrackpadStrokeActive
    }

    private func updateWritePointerState() {
        let pointerUnlocked = isWritePointerUnlocked
        cursorView.setWritePointerHidden(!pointerUnlocked)
        if pointerUnlocked {
            stopWritePointerMonitoring()
            canvasView.finishMouseInteractionForUnlock()
        } else {
            fitToActiveScreen()
            makeKeyAndOrderFront(nil)
            startWritePointerMonitoring()
        }
        canvasView.isPointerConfinementEnabled = !pointerUnlocked
        ignoresMouseEvents = pointerUnlocked
        if !pointerUnlocked {
            canvasView.confineMousePointerToCanvas()
        }
        updateWriteCanvasHandleWindows()
        onPassThroughChanged?(pointerUnlocked)
    }

    private func startWritePointerMonitoring() {
        guard writePointerMonitorGlobal == nil, writePointerMonitorLocal == nil else { return }
        let handler: (NSEvent) -> Void = { [weak self] _ in
            self?.handleWritePointerMove()
        }
        writePointerMonitorGlobal = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged], handler: handler)
        writePointerMonitorLocal = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]) { [weak self] event in
            self?.handleWritePointerMove()
            return event
        }
    }

    private func stopWritePointerMonitoring() {
        if let writePointerMonitorGlobal { NSEvent.removeMonitor(writePointerMonitorGlobal); self.writePointerMonitorGlobal = nil }
        if let writePointerMonitorLocal { NSEvent.removeMonitor(writePointerMonitorLocal); self.writePointerMonitorLocal = nil }
    }

    private func handleWritePointerMove() {
        guard isWriteModeEnabled, !isWritePointerUnlocked else { return }
        let before = frame
        fitToActiveScreen()
        if frame != before {
            // Moving across displays can make macOS show the system cursor again.
            cursorView.resyncSystemCursor()
        }
        canvasView.confineMousePointerToCanvas()
        cursorView.setWritePointerHidden(true)
    }

    private func updateWriteCanvasHandleWindows() {
        guard isWriteModeEnabled, isWritePointerUnlocked,
              let headerRect = canvasView.tabletCanvasHeaderRect,
              let resizeRect = canvasView.tabletCanvasResizeHandleRect else {
            canvasMoveHandleWindow.orderOut(nil)
            canvasResizeHandleWindow.orderOut(nil)
            return
        }

        canvasMoveHandleWindow.setFrame(convertToScreen(headerRect), display: true)
        canvasResizeHandleWindow.setFrame(convertToScreen(resizeRect), display: true)
        canvasMoveHandleWindow.ignoresMouseEvents = false
        canvasResizeHandleWindow.ignoresMouseEvents = false
        canvasMoveHandleWindow.orderFrontRegardless()
        canvasResizeHandleWindow.orderFrontRegardless()
    }

    private func enterTabletCanvasSurface() {
        let bounds = canvasView.bounds
        let maximumSize = CGSize(width: min(980, bounds.width * 0.82),
                                 height: min(700, bounds.height * 0.82))
        let size = TrackpadCoordinateMapper.canvasSize(
            aspectRatio: TrackpadCoordinateMapper.fallbackAspectRatio,
            maximumSize: maximumSize
        )
        let target = savedTabletCanvasRect ?? CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        canvasView.tabletCanvasRect = target
    }

    private func leaveTabletCanvasSurface() {
        savedTabletCanvasRect = canvasView.tabletCanvasRect
        canvasView.tabletCanvasRect = nil
    }

    /// Restores taps, timers, monitors, and the system pointer before quitting.
    func shutdown() {
        if isDrawingEnabled {
            setDrawingMode(false)
        } else {
            holdController?.deactivate()
            cursorView?.endDrawing()
        }
        stopModifierPolling()
        stopWritePointerMonitoring()
        removeModifierMonitors()
    }

    private func publishStatus(_ status: OverlayHoldStatus) {
        guard holdStatus != status else { return }
        holdStatus = status
        onHoldStatusChanged?(status)
    }

    private func enterDirectFallback(reason: String) {
        isDirectFallback = true
        ignoresMouseEvents = modifierOverrideActive
        publishStatus(.directFallback(reason: reason))
    }

    private func finishDirectStrokeIfNeeded() {
        guard isDirectFallback else { return }
        canvasView.finishControllerStroke()
        cursorView.endDrawing()
    }

    // MARK: - ⌥/⌃ pass-through

    private func setupModifierMonitors() {
        // Global key monitors require Accessibility; polling below covers the
        // direct-fallback case where those monitors are unavailable.
        let handler: (NSEvent) -> Void = { [weak self] _ in
            DispatchQueue.main.async {
                self?.pollModifiers()
            }
        }

        flagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged,
                                                         handler: handler)
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            handler(event)
            return event
        }
    }

    private func removeModifierMonitors() {
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
            self.flagsMonitor = nil
        }
        if let localFlagsMonitor {
            NSEvent.removeMonitor(localFlagsMonitor)
            self.localFlagsMonitor = nil
        }
    }

    private func startModifierPolling() {
        stopModifierPolling()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.pollModifiers()
        }
        RunLoop.main.add(timer, forMode: .common)
        modifierPollTimer = timer
    }

    private func stopModifierPolling() {
        modifierPollTimer?.invalidate()
        modifierPollTimer = nil
    }

    private func applyModifierStateFromSystem() {
        let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Option temporarily releases mouse confinement.
        let optionHeld = flags.contains(.option)
        handleModifierOverride(held: optionHeld)

        // Hold Control (alone, no Option/Command/Shift) to draw without holding mouse.
        let controlOnly = flags.contains(.control)
            && !flags.contains(.option)
            && !flags.contains(.command)
            && !flags.contains(.shift)
        setControlDrawArmed(controlOnly && isDrawingEnabled
                            && !isWriteModeEnabled && !modifierOverrideActive)
    }

    private func pollModifiers() {
        applyModifierStateFromSystem()
    }

    private func handleModifierOverride(held: Bool) {
        guard isDrawingEnabled else { return }
        guard held != modifierOverrideActive else { return }
        modifierOverrideActive = held

        if isWriteModeEnabled {
            updateWritePointerState()
        } else if isDirectFallback {
            if held {
                // A direct stroke cannot continue once the overlay lets events
                // through, so commit it now.
                canvasView.finishControllerStroke()
                cursorView.endDrawing()
            }
            ignoresMouseEvents = held
            onPassThroughChanged?(held)
        } else {
            holdController.setPassThrough(held)
            ignoresMouseEvents = true
            onPassThroughChanged?(held)
        }
    }

    // MARK: - Layout

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }
}

// MARK: - HoldToDrawControllerDelegate

extension OverlayWindow: HoldToDrawControllerDelegate {

    func holdToDrawController(_ controller: HoldToDrawController,
                              didChange phase: HoldToDrawGesturePhase) {
        guard isDrawingEnabled, !isDirectFallback else { return }

        switch phase {
        case .idle:
            publishStatus(.idle)
        case .arming:
            publishStatus(.arming)
        case .drawing:
            publishStatus(.drawing)
        }
    }

    func holdToDrawController(_ controller: HoldToDrawController,
                              didRequireFallback reason: String) {
        guard isDrawingEnabled else { return }
        enterDirectFallback(reason: reason)
    }

    func holdToDrawController(_ controller: HoldToDrawController,
                              didBecomeUnavailable reason: String) {
        guard isDrawingEnabled else { return }

        // Runtime tap failures must not turn into direct capture: that would
        // reintroduce the blocked-pointer behavior while secure input or load
        // is preventing observation. Stay click-through and retry instead.
        isDirectFallback = false
        ignoresMouseEvents = true
        publishStatus(.unavailable(reason: reason))
    }

    func holdToDrawControllerDidRecover(_ controller: HoldToDrawController) {
        guard isDrawingEnabled else { return }

        finishDirectStrokeIfNeeded()
        isDirectFallback = false
        ignoresMouseEvents = true
        holdController.setPassThrough(modifierOverrideActive)
        publishStatus(.idle)
    }
}
