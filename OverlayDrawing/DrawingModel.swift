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
    var pressureSamples: [CGFloat]? = nil
    var createdAt: Date = Date()  // used for fade-out timer
    var isSearchHighlight: Bool = false

    static func pressureAdjustedLineWidth(baseWidth: CGFloat, pressure: CGFloat) -> CGFloat {
        let normalizedPressure = min(max(pressure, 0), 1)
        return baseWidth * (0.2 + normalizedPressure * 0.8)
    }
}

enum TrackpadCoordinateMapper {
    static let fallbackAspectRatio: CGFloat = 1.6
    static let canvasHeaderHeight: CGFloat = 34
    static let canvasInset: CGFloat = 1
    static let canvasChromeHeight: CGFloat = canvasHeaderHeight + canvasInset * 2

    static func point(normalizedPosition: CGPoint, in bounds: CGRect) -> CGPoint {
        let x = min(max(normalizedPosition.x, 0), 1)
        let y = min(max(normalizedPosition.y, 0), 1)
        return CGPoint(x: bounds.minX + x * bounds.width,
                       y: bounds.minY + y * bounds.height)
    }

    static func canvasSize(aspectRatio: CGFloat,
                           maximumSize: CGSize,
                           headerHeight: CGFloat = canvasHeaderHeight) -> CGSize {
        let inset = canvasInset * 2
        let ratio = aspectRatio.isFinite && aspectRatio > 0
            ? aspectRatio
            : fallbackAspectRatio
        let drawingWidth = min(max(maximumSize.width - inset, 0),
                               max(maximumSize.height - headerHeight - inset, 0) * ratio)
        return CGSize(width: drawingWidth + inset,
                      height: drawingWidth / ratio + headerHeight + inset)
    }
}
