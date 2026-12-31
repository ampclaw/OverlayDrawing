import AppKit

// MARK: - CanvasView

/// Transparent NSView that records strokes and shapes and redraws them.
class CanvasView: NSView {

    private enum TabletCanvasGesture {
        case moving(lastPoint: CGPoint)
        case resizing(handleOffset: CGPoint)
    }

    private enum WriteInputSource: Equatable {
        case mouse
        case trackpad
    }

    // MARK: State
    var strokes: [Stroke] = []
    private var currentStroke: Stroke?
    private var dragStart: CGPoint = .zero   // anchor for shape tools
    private var activeTrackpadTouch: NSObjectProtocol?
    private var activeWriteInput: WriteInputSource?
    private var trackpadGestureBlocked = false
    private var trackpadPressure: CGFloat?
    private var trackpadAspectRatio = TrackpadCoordinateMapper.fallbackAspectRatio
    private var tabletCanvasGesture: TabletCanvasGesture?
    private var isWarpingMouse = false

    var tabletCanvasRect: CGRect? {
        didSet {
            needsDisplay = true
            onTabletCanvasRectChanged?(tabletCanvasRect)
        }
    }
    var onTabletCanvasRectChanged: ((CGRect?) -> Void)?
    var tabletCanvasHeaderRect: CGRect? {
        tabletCanvasRect.map(tabletHeaderRect(in:))
    }
    var tabletCanvasResizeHandleRect: CGRect? {
        tabletCanvasRect.map(tabletResizeHandle(in:))
    }

    var isWriteModeEnabled = false {
        didSet {
            guard oldValue != isWriteModeEnabled else { return }
            if !isWriteModeEnabled {
                finishWriteStroke()
                activeTrackpadTouch = nil
                trackpadGestureBlocked = false
                trackpadPressure = nil
                tabletCanvasGesture = nil
                isPointerConfinementEnabled = false
            }
        }
    }
    var isPointerConfinementEnabled = false {
        didSet {
            if !oldValue, isPointerConfinementEnabled {
                confineMousePointerToCanvas()
            }
        }
    }

    /// Called after a stroke is committed (mouse up / controller finish).
    var onStrokeCommitted: ((Stroke) -> Void)?
    var onTrackpadStrokeActiveChanged: ((Bool) -> Void)?

    /// Every stroke currently visible, including an in-progress stroke.
    /// Used by the note exporter so a capture matches what the user sees.
    var visibleStrokes: [Stroke] {
        strokes + (currentStroke.map { [$0] } ?? [])
    }

    // Tool settings (mutated by ToolbarPanel)
    var currentColor: NSColor = .systemRed {
        didSet { cursorView?.refresh() }
    }
    var lineWidth: CGFloat = 3.0 {
        didSet { cursorView?.refresh() }
    }
    var currentTool: DrawingTool = .pen {
        didSet { cursorView?.refresh() }
    }

    /// Cursor overlay owned by the overlay window; kept weak to avoid a cycle.
    weak var cursorView: DrawingCursorView?

    /// Relevant width/colour for the active tool, shared with cursor feedback.
    var effectiveBrushWidth: CGFloat {
        currentTool == .highlighter ? max(lineWidth * 5, 12) : lineWidth
    }

    var effectiveBrushColor: NSColor {
        currentTool == .highlighter
            ? currentColor.withAlphaComponent(0.4)
            : currentColor
    }

    // Controller-driven stroke coalescing
    private var pendingControllerPoint: CGPoint?
    private var controllerFlushScheduled = false

    // Fade-out settings
    var fadeOutEnabled: Bool = false
    var fadeOutDelay: TimeInterval = 5.0     // seconds before a stroke disappears
    private var fadeTimer: Timer?

    // MARK: Init

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        allowedTouchTypes = [.indirect]
        wantsRestingTouches = true
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Drawing

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // Clear to transparent
        ctx.clear(bounds)

        if let tabletCanvasRect {
            drawTabletCanvas(tabletCanvasRect, in: ctx)
            ctx.saveGState()
            ctx.clip(to: tabletDrawingRect(in: tabletCanvasRect))
        }

        let all = strokes + (currentStroke.map { [$0] } ?? [])
        for stroke in all {
            ctx.saveGState()
            ctx.setBlendMode(.normal)
            renderStroke(stroke, in: ctx)
            ctx.restoreGState()
        }

        if tabletCanvasRect != nil {
            ctx.restoreGState()
        }
    }

    private func renderStroke(_ stroke: Stroke, in ctx: CGContext) {
        StrokeRenderer.draw(stroke, in: ctx)
    }

    // MARK: Mouse Events

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        // The toolbar is a separate panel; if it became key, the canvas may be
        // in a non-key overlay. Drawing is the intended action for a primary
        // press over the canvas, so do not consume that press as window activation.
        true
    }

    override func mouseDown(with event: NSEvent) {
        if isWriteModeEnabled {
            if activeWriteInput == .trackpad {
                updateTrackpadPressure(from: event)
                return
            }
            guard let canvasRect = tabletCanvasRect else { return }
            let rawPoint = convert(event.locationInWindow, from: nil)
            guard canvasRect.contains(rawPoint) else { return }
            let point = clampedPoint(rawPoint, to: canvasRect)
            if beginTabletCanvasGesture(at: point) {
                return
            }
            updateTrackpadPressure(from: event)
            guard activeWriteInput == nil else { return }
            activeWriteInput = .mouse
            let drawingPoint = clampedPoint(
                point,
                to: tabletCanvasRect.map(tabletDrawingRect(in:)) ?? bounds
            )
            startStroke(at: drawingPoint, pressure: trackpadPressure)
            cursorView?.beginDrawing(at: drawingPoint)
            return
        }
        // Drawing is pointer-driven and hotkeys are handled by global/local
        // monitors, so the canvas does not need to steal key focus here. Not
        // calling makeKey() also keeps the HUD's tool highlight stable.
        let pt = convert(event.locationInWindow, from: nil)
        startStroke(at: pt)
        cursorView?.beginDrawing(at: pt)
    }

    override func mouseDragged(with event: NSEvent) {
        if isWriteModeEnabled {
            let rawPoint = convert(event.locationInWindow, from: nil)
            switch tabletCanvasGesture {
            case .moving(let lastPoint):
                confineMouse(to: rawPoint)
                let point = clampedPoint(rawPoint, to: tabletCanvasRect ?? bounds)
                moveTabletCanvas(by: CGPoint(x: point.x - lastPoint.x,
                                             y: point.y - lastPoint.y))
                tabletCanvasGesture = .moving(lastPoint: point)
            case .resizing(let handleOffset):
                resizeTabletCanvas(to: rawPoint, handleOffset: handleOffset)
                if let rect = tabletCanvasRect {
                    let target = clampedPoint(rawPoint, to: rect.insetBy(dx: 1, dy: 1))
                    confineMouse(to: rawPoint)
                    if hypot(target.x - rawPoint.x, target.y - rawPoint.y) > 1 {
                        tabletCanvasGesture = .resizing(
                            handleOffset: CGPoint(x: rect.maxX - target.x,
                                                  y: target.y - rect.minY)
                        )
                    }
                }
            case nil:
                confineMouse(to: rawPoint)
                let point = clampedPoint(rawPoint, to: tabletCanvasRect ?? bounds)
                updateTrackpadPressure(from: event)
                if activeWriteInput == .mouse {
                    let drawingPoint = clampedPoint(
                        point,
                        to: tabletCanvasRect.map(tabletDrawingRect(in:)) ?? bounds
                    )
                    extendStroke(to: drawingPoint, pressure: trackpadPressure)
                    cursorView?.updateDrawingPoint(drawingPoint)
                }
            }
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        extendStroke(to: pt)
        cursorView?.updateDrawingPoint(pt)
    }

    override func mouseUp(with event: NSEvent) {
        if isWriteModeEnabled {
            tabletCanvasGesture = nil
            updateTrackpadPressure(from: event)
            if activeWriteInput == .mouse {
                finishWriteStroke()
            }
            confineMousePointerToCanvas()
            return
        }
        commitStroke()
        cursorView?.endDrawing()
    }

    override func mouseMoved(with event: NSEvent) {
        guard isWriteModeEnabled else { return }
        confineMouse(to: convert(event.locationInWindow, from: nil))
    }

    override func pressureChange(with event: NSEvent) {
        guard isWriteModeEnabled else { return }
        updateTrackpadPressure(from: event)
    }

    override func touchesBegan(with event: NSEvent) {
        guard isWriteModeEnabled,
              activeWriteInput != .mouse else { return }
        let touches = event.touches(matching: .touching, in: self)
        guard touches.count == 1, let touch = touches.first else {
            finishTrackpadStroke()
            activeTrackpadTouch = nil
            trackpadGestureBlocked = true
            return
        }

        updateTrackpadAspect(from: touch.deviceSize)
        trackpadPressure = nil
        activeTrackpadTouch = touch.identity
        trackpadGestureBlocked = false
        beginTrackpadStroke(at: trackpadPoint(for: touch),
                            pressure: trackpadPressure)
    }

    override func touchesMoved(with event: NSEvent) {
        guard isWriteModeEnabled,
              activeWriteInput == .trackpad,
              !trackpadGestureBlocked else { return }
        let touches = event.touches(matching: .touching, in: self)
        guard touches.count == 1 else {
            if touches.count > 1 {
                finishTrackpadStroke()
                activeTrackpadTouch = nil
                trackpadGestureBlocked = true
            }
            return
        }
        guard let activeTrackpadTouch,
              let touch = touches.first(where: { $0.identity.isEqual(activeTrackpadTouch) }) else {
            return
        }

        extendTrackpadStroke(to: trackpadPoint(for: touch),
                             pressure: trackpadPressure)
    }

    override func touchesEnded(with event: NSEvent) {
        guard isWriteModeEnabled else { return }
        let endedTouches = event.touches(matching: .ended, in: self)
        if let activeTrackpadTouch,
           endedTouches.contains(where: { $0.identity.isEqual(activeTrackpadTouch) }) {
            finishTrackpadStroke()
            self.activeTrackpadTouch = nil
            trackpadPressure = nil
        }
        if event.touches(matching: .touching, in: self).isEmpty {
            trackpadGestureBlocked = false
        }
    }

    override func touchesCancelled(with event: NSEvent) {
        guard isWriteModeEnabled else { return }
        finishTrackpadStroke()
        activeTrackpadTouch = nil
        trackpadGestureBlocked = false
        trackpadPressure = nil
    }

    private func trackpadPoint(for touch: NSTouch) -> CGPoint {
        TrackpadCoordinateMapper.point(normalizedPosition: touch.normalizedPosition,
                                       in: tabletCanvasRect.map(tabletDrawingRect(in:))
                                           ?? bounds)
    }

    func confineMousePointerToCanvas() {
        guard let current = window?.mouseLocationOutsideOfEventStream else { return }
        confineMouse(to: convert(current, from: nil))
    }

    func finishMouseInteractionForUnlock() {
        if activeWriteInput == .mouse {
            finishWriteStroke()
        }
        tabletCanvasGesture = nil
    }

    private func confineMouse(to point: CGPoint) {
        guard isWriteModeEnabled, isPointerConfinementEnabled,
              !isWarpingMouse, let window,
              let tabletCanvasRect else { return }
        let target = clampedPoint(point, to: tabletCanvasRect.insetBy(dx: 1, dy: 1))
        guard hypot(target.x - point.x, target.y - point.y) > 1 else { return }
        let screenPoint = window.convertPoint(toScreen: target)
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? screenPoint.y
        let quartzPoint = CGPoint(x: screenPoint.x,
                                  y: primaryHeight - screenPoint.y)
        isWarpingMouse = true
        let result = CGWarpMouseCursorPosition(quartzPoint)
        DispatchQueue.main.async { [weak self] in self?.isWarpingMouse = false }
        if result != .success {
            NSLog("Could not confine the Write-mode pointer: \(result.rawValue)")
        }
    }

    private func clampedPoint(_ point: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(x: min(max(point.x, rect.minX), rect.maxX),
                y: min(max(point.y, rect.minY), rect.maxY))
    }

    private func updateTrackpadAspect(from deviceSize: CGSize) {
        guard deviceSize.width.isFinite, deviceSize.height.isFinite,
              deviceSize.width > 0, deviceSize.height > 0 else { return }
        let ratio = deviceSize.width / deviceSize.height
        guard ratio.isFinite, (0.5...3.0).contains(ratio) else { return }
        trackpadAspectRatio = ratio
        guard let rect = tabletCanvasRect else { return }
        let size = TrackpadCoordinateMapper.canvasSize(aspectRatio: ratio,
                                                       maximumSize: rect.size)
        let fitted = CGRect(x: rect.midX - size.width / 2,
                            y: rect.midY - size.height / 2,
                            width: size.width,
                            height: size.height)
        tabletCanvasRect = CGRect(
            x: min(max(fitted.minX, bounds.minX), bounds.maxX - fitted.width),
            y: min(max(fitted.minY, bounds.minY), bounds.maxY - fitted.height),
            width: fitted.width,
            height: fitted.height
        )
    }

    private func beginTabletCanvasGesture(at point: CGPoint) -> Bool {
        guard let tabletCanvasRect else { return false }

        if tabletResizeHandle(in: tabletCanvasRect).contains(point) {
            pauseTrackpadStrokeForCanvasGesture()
            tabletCanvasGesture = .resizing(
                handleOffset: CGPoint(x: tabletCanvasRect.maxX - point.x,
                                      y: point.y - tabletCanvasRect.minY)
            )
            return true
        }
        if tabletHeaderRect(in: tabletCanvasRect).contains(point) {
            pauseTrackpadStrokeForCanvasGesture()
            tabletCanvasGesture = .moving(lastPoint: point)
            return true
        }
        return false
    }

    private func pauseTrackpadStrokeForCanvasGesture() {
        finishWriteStroke()
        activeTrackpadTouch = nil
        trackpadGestureBlocked = true
    }

    private func moveTabletCanvas(by delta: CGPoint) {
        guard let rect = tabletCanvasRect else { return }
        let moved = CGRect(
            x: min(max(rect.minX + delta.x, bounds.minX),
                   bounds.maxX - rect.width),
            y: min(max(rect.minY + delta.y, bounds.minY),
                   bounds.maxY - rect.height),
            width: rect.width,
            height: rect.height
        )
        let actualDelta = CGPoint(x: moved.minX - rect.minX,
                                  y: moved.minY - rect.minY)
        guard actualDelta != .zero else { return }
        tabletCanvasRect = moved
        strokes = strokes.map { translated($0, by: actualDelta) }
        if let currentStroke {
            self.currentStroke = translated(currentStroke, by: actualDelta)
        }
        dragStart.x += actualDelta.x
        dragStart.y += actualDelta.y
        needsDisplay = true
    }

    func moveTabletCanvasByHandle(by delta: CGPoint) {
        moveTabletCanvas(by: delta)
    }

    func resizeTabletCanvasByHandle(by delta: CGPoint) {
        guard let rect = tabletCanvasRect else { return }
        let available = CGSize(width: bounds.maxX - rect.minX,
                               height: rect.maxY - bounds.minY)
        let inset = TrackpadCoordinateMapper.canvasInset * 2
        let currentDrawingWidth = max(rect.width - inset, 0)
        let requestedByX = currentDrawingWidth + delta.x
        let requestedByY = currentDrawingWidth - delta.y * trackpadAspectRatio
        let requestedDrawingWidth = abs(delta.x) >= abs(delta.y * trackpadAspectRatio)
            ? requestedByX
            : requestedByY
        let maximumDrawingWidth = max(available.width - inset, 0)
        let minimumDrawingWidth = min(max(360 - inset, 0), maximumDrawingWidth)
        let requestedWidth = min(max(requestedDrawingWidth, minimumDrawingWidth),
                                 maximumDrawingWidth)
        let size = TrackpadCoordinateMapper.canvasSize(
            aspectRatio: trackpadAspectRatio,
            maximumSize: CGSize(width: requestedWidth + inset,
                                height: available.height)
        )
        tabletCanvasRect = CGRect(x: rect.minX,
                                  y: rect.maxY - size.height,
                                  width: size.width,
                                  height: size.height)
    }

    private func resizeTabletCanvas(to point: CGPoint, handleOffset: CGPoint) {
        guard let rect = tabletCanvasRect else { return }
        let available = CGSize(width: bounds.maxX - rect.minX,
                               height: rect.maxY - bounds.minY)
        let currentDrawingWidth = max(rect.width - TrackpadCoordinateMapper.canvasInset * 2, 0)
        let requestedByX = point.x + handleOffset.x - rect.minX
            - TrackpadCoordinateMapper.canvasInset * 2
        let requestedByY = (rect.maxY - (point.y - handleOffset.y)
                            - TrackpadCoordinateMapper.canvasChromeHeight)
            * trackpadAspectRatio
        let requestedDrawingWidth = abs(requestedByX - currentDrawingWidth)
                >= abs(requestedByY - currentDrawingWidth)
            ? requestedByX
            : requestedByY
        let maximumDrawingWidth = max(available.width - TrackpadCoordinateMapper.canvasInset * 2, 0)
        let minimumDrawingWidth = min(max(360 - TrackpadCoordinateMapper.canvasInset * 2, 0),
                                      maximumDrawingWidth)
        let requestedWidth = min(max(requestedDrawingWidth, minimumDrawingWidth),
                                 maximumDrawingWidth)
        let size = TrackpadCoordinateMapper.canvasSize(
            aspectRatio: trackpadAspectRatio,
            maximumSize: CGSize(width: requestedWidth + TrackpadCoordinateMapper.canvasInset * 2,
                                height: available.height)
        )
        tabletCanvasRect = CGRect(x: rect.minX,
                                  y: rect.maxY - size.height,
                                  width: size.width,
                                  height: size.height)
    }

    private func translated(_ stroke: Stroke, by delta: CGPoint) -> Stroke {
        var result = stroke
        switch stroke.shape {
        case .pen(let points):
            result.shape = .pen(points.map {
                CGPoint(x: $0.x + delta.x, y: $0.y + delta.y)
            })
        case .line(let start, let end):
            result.shape = .line(
                CGPoint(x: start.x + delta.x, y: start.y + delta.y),
                CGPoint(x: end.x + delta.x, y: end.y + delta.y)
            )
        case .rectangle(let rect):
            result.shape = .rectangle(rect.offsetBy(dx: delta.x, dy: delta.y))
        case .circle(let rect):
            result.shape = .circle(rect.offsetBy(dx: delta.x, dy: delta.y))
        case .arrow(let tail, let head):
            result.shape = .arrow(
                CGPoint(x: tail.x + delta.x, y: tail.y + delta.y),
                CGPoint(x: head.x + delta.x, y: head.y + delta.y)
            )
        }
        return result
    }

    private func drawTabletCanvas(_ rect: CGRect, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setFillColor(NSColor.textBackgroundColor.cgColor)
        ctx.fill(rect)

        let header = tabletHeaderRect(in: rect)
        ctx.setFillColor(NSColor.windowBackgroundColor.cgColor)
        ctx.fill(header)
        ctx.setStrokeColor(NSColor.separatorColor.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
        ctx.move(to: CGPoint(x: rect.minX, y: header.minY))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: header.minY))
        ctx.strokePath()

        let handle = tabletResizeHandle(in: rect)
        ctx.setLineWidth(1.5)
        for offset in stride(from: 6.0, through: 12.0, by: 3.0) {
            ctx.move(to: CGPoint(x: handle.maxX - offset,
                                 y: handle.minY + 1))
            ctx.addLine(to: CGPoint(x: handle.maxX - 1,
                                    y: handle.minY + offset))
        }
        ctx.strokePath()
        ctx.restoreGState()

        let title = NSAttributedString(
            string: "Learn",
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.labelColor,
            ]
        )
        title.draw(at: CGPoint(x: rect.minX + 12,
                               y: header.midY - 7))
    }

    private func tabletDrawingRect(in rect: CGRect) -> CGRect {
        let inset = TrackpadCoordinateMapper.canvasInset
        let headerHeight = min(TrackpadCoordinateMapper.canvasHeaderHeight, rect.height)
        return CGRect(x: rect.minX + inset,
                      y: rect.minY + inset,
                      width: max(0, rect.width - inset * 2),
                      height: max(0, rect.height - headerHeight - inset * 2))
    }

    private func tabletHeaderRect(in rect: CGRect) -> CGRect {
        let height = min(TrackpadCoordinateMapper.canvasHeaderHeight, rect.height)
        return CGRect(x: rect.minX, y: rect.maxY - height,
                      width: rect.width, height: height)
    }

    private func tabletResizeHandle(in rect: CGRect) -> CGRect {
        CGRect(x: rect.maxX - 22, y: rect.minY,
               width: 22, height: 22)
    }

    private func updateTrackpadPressure(from event: NSEvent) {
        guard event.type == .leftMouseDown
                || event.type == .leftMouseDragged
                || event.type == .leftMouseUp
                || event.type == .pressure else {
            return
        }
        if event.type == .pressure, event.stage != 1 { return }
        if event.type != .pressure, event.pressure == 0 { return }
        trackpadPressure = CGFloat(min(max(event.pressure, 0), 1))
    }

    private func beginTrackpadStroke(at point: CGPoint, pressure: CGFloat?) {
        activeWriteInput = .trackpad
        onTrackpadStrokeActiveChanged?(true)
        startStroke(at: point, pressure: pressure)
        cursorView?.beginDrawing(at: point)
    }

    private func extendTrackpadStroke(to point: CGPoint, pressure: CGFloat?) {
        guard activeWriteInput == .trackpad else { return }
        extendStroke(to: point, pressure: pressure)
        cursorView?.updateDrawingPoint(point)
    }

    private func finishTrackpadStroke() {
        guard activeWriteInput == .trackpad else { return }
        finishWriteStroke()
    }

    private func finishWriteStroke() {
        guard currentStroke != nil || activeWriteInput != nil else { return }
        let finishedMouseStroke = activeWriteInput == .mouse
        let finishedTrackpadStroke = activeWriteInput == .trackpad
        commitStroke()
        activeWriteInput = nil
        if finishedTrackpadStroke {
            onTrackpadStrokeActiveChanged?(false)
        }
        if finishedMouseStroke {
            trackpadPressure = nil
        }
        cursorView?.endDrawing()
    }

    // MARK: Controller stroke API

    /// Starts a stroke on behalf of the hold-to-draw controller.
    func beginControllerStroke(at pt: CGPoint) {
        pendingControllerPoint = nil
        controllerFlushScheduled = false
        startStroke(at: pt)
    }

    /// Queues a controller point and coalesces updates to at most one per run loop.
    func extendControllerStroke(to pt: CGPoint) {
        pendingControllerPoint = pt
        guard !controllerFlushScheduled else { return }
        controllerFlushScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.flushPendingControllerPoint()
        }
    }

    /// Applies the final pending point, then commits the stroke.
    func finishControllerStroke() {
        flushPendingControllerPoint()
        commitStroke()
    }

    /// Discards a controller stroke that never activated.
    func cancelControllerStroke() {
        pendingControllerPoint = nil
        controllerFlushScheduled = false
        discardStroke()
    }

    private func flushPendingControllerPoint() {
        controllerFlushScheduled = false
        guard let pt = pendingControllerPoint else { return }
        pendingControllerPoint = nil
        extendStroke(to: pt)
    }

    private func startStroke(at pt: CGPoint, pressure: CGFloat? = nil) {
        dragStart = pt

        switch currentTool {
        case .pen:
            currentStroke = Stroke(shape: .pen([pt]),
                                   color: currentColor,
                                   lineWidth: lineWidth,
                                   isHighlighter: false,
                                   pressureSamples: pressure.map { [$0] })
        case .highlighter:
            currentStroke = Stroke(shape: .pen([pt]),
                                   color: effectiveBrushColor,
                                   lineWidth: effectiveBrushWidth,
                                   isHighlighter: true,
                                   pressureSamples: pressure.map { [$0] })
        case .line:
            currentStroke = Stroke(shape: .line(pt, pt),
                                   color: currentColor,
                                   lineWidth: lineWidth,
                                   isHighlighter: false)
        case .rectangle:
            currentStroke = Stroke(shape: .rectangle(CGRect(origin: pt, size: .zero)),
                                   color: currentColor,
                                   lineWidth: lineWidth,
                                   isHighlighter: false)
        case .circle:
            currentStroke = Stroke(shape: .circle(CGRect(origin: pt, size: .zero)),
                                   color: currentColor,
                                   lineWidth: lineWidth,
                                   isHighlighter: false)
        case .arrow:
            currentStroke = Stroke(shape: .arrow(pt, pt),
                                   color: currentColor,
                                   lineWidth: lineWidth,
                                   isHighlighter: false)
        }
        needsDisplay = true
    }

    private func extendStroke(to pt: CGPoint, pressure: CGFloat? = nil) {
        guard var stroke = currentStroke else { return }

        switch stroke.shape {
        case .pen(let points):
            stroke.shape = .pen(points + [pt])
            if let pressureSamples = stroke.pressureSamples {
                stroke.pressureSamples = pressureSamples + [pressure ?? pressureSamples.last ?? 1]
            } else if let pressure {
                stroke.pressureSamples = Array(repeating: 1, count: points.count) + [pressure]
            }
        case .line:
            stroke.shape = .line(dragStart, pt)
        case .rectangle:
            stroke.shape = .rectangle(rectFrom(dragStart, pt))
        case .circle:
            stroke.shape = .circle(rectFrom(dragStart, pt))
        case .arrow:
            stroke.shape = .arrow(dragStart, pt)
        }

        currentStroke = stroke
        needsDisplay = true
    }

    private func commitStroke() {
        if let stroke = currentStroke {
            strokes.append(stroke)
            if fadeOutEnabled {
                scheduleFadeTimer()
            }
            onStrokeCommitted?(stroke)
        }
        currentStroke = nil
        needsDisplay = true
    }

    private func discardStroke() {
        currentStroke = nil
        needsDisplay = true
    }

    /// Builds a normalized CGRect from two arbitrary corner points.
    private func rectFrom(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
               width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    // MARK: - Demo injection

    /// Injects a completed stroke programmatically (used by demo mode). Goes through
    /// the same stroke model/render path as user drawing.
    func injectStroke(tool: DrawingTool, color: NSColor, lineWidth: CGFloat, points: [CGPoint]) {
        guard !points.isEmpty else { return }
        let start = points[0]
        let end = points.last ?? start
        let shape: Stroke.Shape
        switch tool {
        case .pen, .highlighter:
            shape = .pen(points)
        case .line:
            shape = .line(start, end)
        case .rectangle:
            shape = .rectangle(CGRect(x: min(start.x,end.x), y: min(start.y,end.y), width: abs(end.x-start.x), height: abs(end.y-start.y)))
        case .circle:
            shape = .circle(CGRect(x: min(start.x,end.x), y: min(start.y,end.y), width: abs(end.x-start.x), height: abs(end.y-start.y)))
        case .arrow:
            shape = .arrow(start, end)
        }
        let isHighlighter = (tool == .highlighter)
        let stroke = Stroke(shape: shape,
                            color: isHighlighter ? color.withAlphaComponent(0.35) : color,
                            lineWidth: isHighlighter ? max(lineWidth * 4, 14) : lineWidth,
                            isHighlighter: isHighlighter,
                            pressureSamples: nil,
                            createdAt: Date())
        strokes.append(stroke)
        needsDisplay = true
        if fadeOutEnabled { scheduleFadeTimer() }
        onStrokeCommitted?(stroke)
    }

    // MARK: Actions

    func undo() {
        guard !strokes.isEmpty else { return }
        strokes.removeLast()
        needsDisplay = true
    }

    func clearAll() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        strokes.removeAll()
        needsDisplay = true
    }

    // MARK: Fade-out timer

    /// Schedules (or reschedules) a repeating tick that removes strokes whose
    /// age exceeds `fadeOutDelay`. The timer fires frequently enough to feel
    /// responsive but not so often it wastes CPU.
    private func scheduleFadeTimer() {
        guard fadeTimer == nil else { return }   // already running
        // Fire every 0.25 s — fine-grained enough for a smooth feel
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 0.25,
                                         repeats: true) { [weak self] _ in
            self?.purgeFadedStrokes()
        }
    }

    private func purgeFadedStrokes() {
        let cutoff = Date().addingTimeInterval(-fadeOutDelay)
        let before = strokes.count
        strokes.removeAll { $0.createdAt < cutoff }
        if strokes.count != before {
            needsDisplay = true
        }
        // Stop the timer when nothing is left to expire
        if strokes.isEmpty {
            fadeTimer?.invalidate()
            fadeTimer = nil
        }
    }

    /// Called by the toolbar when fade-out is toggled on/off.
    func setFadeOut(enabled: Bool) {
        fadeOutEnabled = enabled
        if !enabled {
            fadeTimer?.invalidate()
            fadeTimer = nil
        } else if !strokes.isEmpty {
            // Start timer for any strokes already on canvas
            scheduleFadeTimer()
        }
    }

    // MARK: Export

    /// Composites a screenshot of everything beneath the overlay with the
    /// canvas strokes on top, then saves the result as a PNG on the Desktop.
    func exportToDisk() {
        let overlayWin = window
        // Find all our floating panels to hide them
        let floatingWins = NSApp.windows.filter {
            $0.level.rawValue >= Int(CGWindowLevelForKey(.screenSaverWindow))
        }

        // Hide overlay + toolbar
        floatingWins.forEach { $0.orderOut(nil) }

        // Wait two run-loop cycles for the windows to actually disappear
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }

            // Capture all windows below our overlay using CGWindowListCreateImage.
            // Convert AppKit bottom-left screen frame to Quartz top-left coordinates
            // so secondary displays capture the right region.
            let screenBounds = overlayWin?.frame ?? NSScreen.main?.frame ?? self.bounds
            let primaryHeight = NSScreen.screens.first?.frame.height ?? screenBounds.height
            let cgScreenBounds = CGRect(x: screenBounds.minX,
                                        y: primaryHeight - screenBounds.maxY,
                                        width: screenBounds.width,
                                        height: screenBounds.height)

            let screenshot = CGWindowListCreateImage(
                cgScreenBounds,
                .optionOnScreenBelowWindow,
                CGWindowID(overlayWin?.windowNumber ?? 0),
                [.bestResolution]
            )

            // Bring windows back
            floatingWins.forEach { $0.orderFrontRegardless() }

            // Render canvas strokes into a bitmap without the cursor overlay.
            self.cursorView?.isHidden = true
            defer { self.cursorView?.isHidden = false }
            guard let canvasRep = self.bitmapImageRepForCachingDisplay(in: self.bounds) else { return }
            self.cacheDisplay(in: self.bounds, to: canvasRep)

            // Composite
            let size = screenBounds.size
            let output = NSImage(size: size)
            output.lockFocus()

            if let cg = screenshot {
                // CGWindowListCreateImage returns a flipped image; draw it correctly
                let bgImage = NSImage(cgImage: cg, size: size)
                bgImage.draw(in: NSRect(origin: .zero, size: size))
            }
            canvasRep.draw(in: NSRect(origin: .zero, size: size))
            output.unlockFocus()

            // Encode to PNG
            guard let tiff = output.tiffRepresentation,
                  let bmp = NSBitmapImageRep(data: tiff),
                  let png = bmp.representation(using: .png, properties: [:]) else { return }

            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let name = "OverlayDrawing_\(fmt.string(from: Date())).png"
            let url = FileManager.default
                .urls(for: .desktopDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(name)

            do {
                try png.write(to: url)
                NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: "")
            } catch {
                let alert = NSAlert()
                alert.messageText = "Export Failed"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }
}
