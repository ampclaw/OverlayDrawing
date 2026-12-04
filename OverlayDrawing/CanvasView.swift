import AppKit

// MARK: - Tool

enum DrawingTool {
    case pen
    case line
    case rectangle
    case circle
    case arrow
    case highlighter
}

// MARK: - Stroke model

struct Stroke {
    enum Shape {
        case pen([CGPoint])       // freehand — list of points
        case line(CGPoint, CGPoint)
        case rectangle(CGRect)
        case circle(CGRect)       // bounding rect
        case arrow(CGPoint, CGPoint)
    }

    var shape: Shape
    var color: NSColor
    var lineWidth: CGFloat
    var isHighlighter: Bool
    var createdAt: Date = Date()  // used for fade-out timer
}

// MARK: - CanvasView

/// Transparent NSView that records strokes and shapes and redraws them.
class CanvasView: NSView {

    // MARK: State
    var strokes: [Stroke] = []
    private var currentStroke: Stroke?
    private var dragStart: CGPoint = .zero   // anchor for shape tools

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
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Drawing

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // Clear to transparent
        ctx.clear(bounds)

        let all = strokes + (currentStroke.map { [$0] } ?? [])
        for stroke in all {
            ctx.saveGState()
            ctx.setBlendMode(.normal)
            renderStroke(stroke, in: ctx)
            ctx.restoreGState()
        }
    }

    private func renderStroke(_ stroke: Stroke, in ctx: CGContext) {
        let color = stroke.color.cgColor
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(stroke.lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch stroke.shape {
        case .pen(let points):
            guard !points.isEmpty else { return }
            if points.count == 1 {
                // dot
                let r = max(stroke.lineWidth / 2, 1.5)
                ctx.fillEllipse(in: CGRect(x: points[0].x - r, y: points[0].y - r,
                                           width: r * 2, height: r * 2))
            } else {
                let path = smoothCGPath(from: points)
                ctx.addPath(path)
                ctx.strokePath()
            }

        case .line(let a, let b):
            ctx.move(to: a)
            ctx.addLine(to: b)
            ctx.strokePath()

        case .rectangle(let rect):
            ctx.stroke(rect)

        case .circle(let rect):
            ctx.strokeEllipse(in: rect)

        case .arrow(let tail, let head):
            drawArrow(from: tail, to: head, in: ctx, lineWidth: stroke.lineWidth)
        }
    }

    // MARK: Arrow helper

    private func drawArrow(from tail: CGPoint, to head: CGPoint,
                            in ctx: CGContext, lineWidth: CGFloat) {
        // Shaft
        ctx.move(to: tail)
        ctx.addLine(to: head)
        ctx.strokePath()

        // Arrowhead
        let angle = atan2(head.y - tail.y, head.x - tail.x)
        let headLen = max(lineWidth * 4, 14.0)
        let spread: CGFloat = .pi / 6   // 30°

        let p1 = CGPoint(x: head.x - headLen * cos(angle - spread),
                         y: head.y - headLen * sin(angle - spread))
        let p2 = CGPoint(x: head.x - headLen * cos(angle + spread),
                         y: head.y - headLen * sin(angle + spread))

        ctx.move(to: head)
        ctx.addLine(to: p1)
        ctx.move(to: head)
        ctx.addLine(to: p2)
        ctx.strokePath()
    }

    // MARK: Smooth path (Catmull-Rom)

    private func smoothCGPath(from points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        path.move(to: points[0])

        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }

        for i in 1 ..< points.count - 1 {
            let prev = points[i - 1]
            let curr = points[i]
            let next = points[i + 1]

            let cp1 = CGPoint(x: prev.x + (curr.x - prev.x) * 0.5,
                              y: prev.y + (curr.y - prev.y) * 0.5)
            let cp2 = CGPoint(x: curr.x - (next.x - prev.x) * 0.15,
                              y: curr.y - (next.y - prev.y) * 0.15)
            path.addCurve(to: curr, control1: cp1, control2: cp2)
        }
        path.addLine(to: points.last!)
        return path
    }

    // MARK: Mouse Events

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        // The toolbar is a separate panel; if it became key, the canvas may be
        // in a non-key overlay. Drawing is the intended action for a primary
        // press over the canvas, so do not consume that press as window activation.
        true
    }

    override func mouseDown(with event: NSEvent) {
        // Drawing is pointer-driven and hotkeys are handled by global/local
        // monitors, so the canvas does not need to steal key focus here. Not
        // calling makeKey() also keeps the HUD's tool highlight stable.
        let pt = convert(event.locationInWindow, from: nil)
        startStroke(at: pt)
        cursorView?.beginDrawing(at: pt)
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        extendStroke(to: pt)
        cursorView?.updateDrawingPoint(pt)
    }

    override func mouseUp(with event: NSEvent) {
        commitStroke()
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

    private func startStroke(at pt: CGPoint) {
        dragStart = pt

        switch currentTool {
        case .pen:
            currentStroke = Stroke(shape: .pen([pt]),
                                   color: currentColor,
                                   lineWidth: lineWidth,
                                   isHighlighter: false)
        case .highlighter:
            currentStroke = Stroke(shape: .pen([pt]),
                                   color: effectiveBrushColor,
                                   lineWidth: effectiveBrushWidth,
                                   isHighlighter: true)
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

    private func extendStroke(to pt: CGPoint) {
        guard var stroke = currentStroke else { return }

        switch stroke.shape {
        case .pen(let points):
            stroke.shape = .pen(points + [pt])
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
