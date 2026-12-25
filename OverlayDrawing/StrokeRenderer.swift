import AppKit
import CoreGraphics

/// Draws strokes into any CGContext using the same geometry as `CanvasView`.
/// Keeping this separate lets the note exporter render annotations at native
/// pixel scale without touching the live view or its cursor overlay.
enum StrokeRenderer {

    static func draw(_ strokes: [Stroke], in ctx: CGContext) {
        for stroke in strokes {
            draw(stroke, in: ctx)
        }
    }

    static func draw(_ stroke: Stroke, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }

        let color = stroke.color.cgColor
        ctx.setBlendMode(.normal)
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(stroke.lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch stroke.shape {
        case .pen(let points):
            guard !points.isEmpty else { return }
            if points.count == 1 {
                let width = stroke.pressureSamples?.first.map {
                    Stroke.pressureAdjustedLineWidth(baseWidth: stroke.lineWidth,
                                                     pressure: $0)
                } ?? stroke.lineWidth
                let radius = max(width / 2, 1.5)
                ctx.fillEllipse(in: CGRect(x: points[0].x - radius,
                                           y: points[0].y - radius,
                                           width: radius * 2,
                                           height: radius * 2))
            } else if let pressureSamples = stroke.pressureSamples,
                      pressureSamples.count == points.count {
                for index in 1 ..< points.count {
                    let pressure = (pressureSamples[index - 1] + pressureSamples[index]) / 2
                    ctx.setLineWidth(Stroke.pressureAdjustedLineWidth(baseWidth: stroke.lineWidth,
                                                                       pressure: pressure))
                    ctx.move(to: points[index - 1])
                    ctx.addLine(to: points[index])
                    ctx.strokePath()
                }
            } else {
                ctx.setLineWidth(stroke.lineWidth)
                ctx.addPath(smoothPath(from: points))
                ctx.strokePath()
            }

        case .line(let start, let end):
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.strokePath()

        case .rectangle(let rect):
            ctx.stroke(rect)

        case .circle(let rect):
            ctx.strokeEllipse(in: rect)

        case .arrow(let tail, let head):
            drawArrow(from: tail, to: head, in: ctx, lineWidth: stroke.lineWidth)
        }
    }

    // MARK: - Helpers

    private static func drawArrow(from tail: CGPoint, to head: CGPoint,
                                  in ctx: CGContext, lineWidth: CGFloat) {
        ctx.move(to: tail)
        ctx.addLine(to: head)
        ctx.strokePath()

        let angle = atan2(head.y - tail.y, head.x - tail.x)
        let headLength = max(lineWidth * 4, 14)
        let spread = CGFloat.pi / 6

        let p1 = CGPoint(x: head.x - headLength * cos(angle - spread),
                         y: head.y - headLength * sin(angle - spread))
        let p2 = CGPoint(x: head.x - headLength * cos(angle + spread),
                         y: head.y - headLength * sin(angle + spread))

        ctx.move(to: head)
        ctx.addLine(to: p1)
        ctx.move(to: head)
        ctx.addLine(to: p2)
        ctx.strokePath()
    }

    private static func smoothPath(from points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        path.move(to: points[0])

        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }

        for index in 1 ..< points.count - 1 {
            let previous = points[index - 1]
            let current = points[index]
            let next = points[index + 1]

            let control1 = CGPoint(x: previous.x + (current.x - previous.x) * 0.5,
                                   y: previous.y + (current.y - previous.y) * 0.5)
            let control2 = CGPoint(x: current.x - (next.x - previous.x) * 0.15,
                                   y: current.y - (next.y - previous.y) * 0.15)
            path.addCurve(to: current, control1: control1, control2: control2)
        }

        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }
}
