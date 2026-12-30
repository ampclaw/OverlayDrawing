import AppKit

/// Transparent overlay that draws the hold progress and active brush cursor.
/// It deliberately ignores hit-testing so it never captures pointer input.
final class DrawingCursorView: NSView {

    private enum Mode {
        case hidden
        case arming(progress: Double)
        case drawing
    }

    weak var canvas: CanvasView?

    private var mode: Mode = .hidden
    private var center: CGPoint = .zero
    private var pulseTime: TimeInterval = 0
    private var cursorHidden = false
    private var hidesCursorForStroke = false
    private var hidesCursorForWriteLock = false
    private var lastRingRect: CGRect = .null

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        // Keep the cursor in its own layer: `draw` clears its dirty region, and
        // a shared backing store would erase the canvas strokes underneath.
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if cursorHidden {
            NSCursor.unhide()
        }
    }

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // MARK: - State changes

    func beginArming(at point: CGPoint) {
        mode = .arming(progress: 0)
        center = point
        pulseTime = 0
        invalidateRing()
    }

    func updateArming(progress: Double) {
        guard case .arming = mode else { return }
        mode = .arming(progress: min(max(progress, 0), 1))
        invalidateRing()
    }

    func beginDrawing(at point: CGPoint) {
        mode = .drawing
        center = point
        pulseTime = 0
        setSystemCursorHidden(true)
        invalidateRing()
    }

    func updateDrawingPoint(_ point: CGPoint) {
        guard case .drawing = mode else { return }
        center = point
        invalidateRing()
    }

    func updatePulse(_ time: TimeInterval) {
        guard case .drawing = mode else { return }
        pulseTime = time
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            invalidateRing()
        }
    }

    func endDrawing() {
        let oldRing = lastRingRect
        mode = .hidden
        lastRingRect = .null
        setSystemCursorHidden(false)
        if !oldRing.isNull {
            setNeedsDisplay(oldRing.insetBy(dx: -6, dy: -6))
        }
    }

    func refresh() {
        guard case .hidden = mode else {
            invalidateRing()
            return
        }
    }

    func setWritePointerHidden(_ hidden: Bool) {
        hidesCursorForWriteLock = hidden
        updateSystemCursorVisibility()
    }

    /// Re-applies cursor hiding after display/screen transitions.
    func resyncSystemCursor() {
        guard hidesCursorForStroke || hidesCursorForWriteLock else { return }
        if cursorHidden {
            // Balance hide count before re-hiding to avoid drift.
            NSCursor.unhide()
            cursorHidden = false
        }
        updateSystemCursorVisibility()
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(dirtyRect)

        switch mode {
        case .hidden:
            return
        case .arming(let progress):
            drawArming(progress: progress)
        case .drawing:
            drawBrush()
        }
    }

    private func drawArming(progress: Double) {
        let radius: CGFloat = 18
        let ringRect = CGRect(x: center.x - radius, y: center.y - radius,
                              width: radius * 2, height: radius * 2)

        let ring = NSBezierPath(ovalIn: ringRect)
        ring.lineWidth = 1.5
        NSColor.white.withAlphaComponent(0.85).setStroke()
        ring.stroke()

        let arc = NSBezierPath()
        let start: CGFloat = -90
        let end = start + 360 * CGFloat(min(max(progress, 0), 1))
        arc.appendArc(withCenter: center, radius: radius,
                      startAngle: start, endAngle: end, clockwise: false)
        arc.lineWidth = 3
        (canvas?.effectiveBrushColor ?? .systemBlue)
            .withAlphaComponent(0.9)
            .setStroke()
        arc.stroke()
    }

    private func drawBrush() {
        let width = canvas?.effectiveBrushWidth ?? 3
        let color = canvas?.effectiveBrushColor ?? .systemRed
        let highlighter = canvas?.currentTool == .highlighter
        let radius = max(width / 2 + 8, 14)
        let rect = CGRect(x: center.x - radius, y: center.y - radius,
                          width: radius * 2, height: radius * 2)

        if highlighter {
            let fill = NSBezierPath(ovalIn: rect)
            color.withAlphaComponent(0.16).setFill()
            fill.fill()

            let ring = NSBezierPath(ovalIn: rect)
            ring.lineWidth = 2
            ring.setLineDash([4, 3], count: 2, phase: 0)
            color.withAlphaComponent(0.75).setStroke()
            ring.stroke()
        } else {
            let ring = NSBezierPath(ovalIn: rect)
            ring.lineWidth = 2
            color.withAlphaComponent(0.9).setStroke()
            ring.stroke()
        }

        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let pulseRadius = radius + 3 + 3 * CGFloat(sin(pulseTime * 4))
        let pulseRect = CGRect(x: center.x - pulseRadius, y: center.y - pulseRadius,
                               width: pulseRadius * 2, height: pulseRadius * 2)
        let pulse = NSBezierPath(ovalIn: pulseRect)
        pulse.lineWidth = 1
        color.withAlphaComponent(0.35).setStroke()
        pulse.stroke()
    }

    // MARK: - Helpers

    private func ringRect(at point: CGPoint) -> CGRect {
        let radius: CGFloat
        switch mode {
        case .hidden:
            return .null
        case .arming:
            radius = 24
        case .drawing:
            let width = canvas?.effectiveBrushWidth ?? 3
            radius = max(width / 2 + 12, 18)
        }
        return CGRect(x: point.x - radius, y: point.y - radius,
                      width: radius * 2, height: radius * 2)
    }

    private func invalidateRing() {
        let old = lastRingRect
        let new = ringRect(at: center)
        lastRingRect = new
        let dirty = old.isNull ? new : old.union(new)
        guard !dirty.isNull else { return }
        setNeedsDisplay(dirty.insetBy(dx: -6, dy: -6))
    }

    private func setSystemCursorHidden(_ hidden: Bool) {
        hidesCursorForStroke = hidden
        updateSystemCursorVisibility()
    }

    private func updateSystemCursorVisibility() {
        let shouldHide = hidesCursorForStroke || hidesCursorForWriteLock
        guard shouldHide != cursorHidden else { return }
        cursorHidden = shouldHide
        if shouldHide {
            NSCursor.hide()
        } else {
            NSCursor.unhide()
        }
    }
}
