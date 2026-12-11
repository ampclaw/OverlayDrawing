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
