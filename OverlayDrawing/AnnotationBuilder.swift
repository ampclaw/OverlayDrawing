import AppKit
import CoreGraphics

/// Converts strokes and OCR lines into deterministic annotations. No language
/// model participates in this step: highlight, box, arrow, underline, and
/// freehand meanings are derived from geometry alone.
enum AnnotationBuilder {

    // MARK: - Tuning

    static let highlightHorizontalCoverage: CGFloat = 0.25
    static let shapeOverlapFraction: CGFloat = 0.40
    static let arrowDistanceFactor: CGFloat = 1.5
    static let underlineCoverage: CGFloat = 0.50

    // MARK: - Public API

    static func focusRegions(for strokes: [Stroke], canvasSize: CGSize) -> [CGRect] {
        guard canvasSize.width > 0, canvasSize.height > 0 else { return [] }
        return strokes.map { stroke in
            normalizedRect(strokeBounds(stroke), in: canvasSize)
                .insetBy(dx: -0.02, dy: -0.02)
        }
    }

    static func build(strokes: [Stroke],
                      lines: [OCRLine],
                      canvasSize: CGSize,
                      image: CGImage?) -> [Annotation] {
        guard canvasSize.width > 0, canvasSize.height > 0 else { return [] }
        let medianHeight = medianLineHeight(lines)

        return strokes.enumerated().map { index, stroke in
            let bounds = normalizedRect(strokeBounds(stroke), in: canvasSize)
            let id = "annotation-\(index + 1)"
            let colorName = colorName(for: stroke.color)
            let hex = colorHex(for: stroke.color)

            var annotation = Annotation(id: id,
                                        kind: .freehand,
                                        color: stroke.color,
                                        colorName: colorName,
                                        colorHex: hex,
                                        bounds: bounds)

            if stroke.isHighlighter {
                annotation.kind = .highlight
                annotation.lineIDs = lines
                    .filter { highlightCovers(bounds: bounds,
                                              strokeWidth: stroke.lineWidth,
                                              canvasSize: canvasSize,
                                              line: $0) }
                    .map(\.id)
                if annotation.lineIDs.isEmpty {
                    annotation.detail = "Highlighted region without recognized text"
                }
                return annotation
            }

            switch stroke.shape {
            case .rectangle:
                annotation.kind = .box
                annotation.lineIDs = enclosedLines(inRect: bounds, lines: lines)
                if annotation.lineIDs.isEmpty {
                    annotation.detail = "Rectangle around an unlabeled region"
                }

            case .circle:
                annotation.kind = .circle
                annotation.lineIDs = enclosedLines(inEllipse: bounds, lines: lines)
                if annotation.lineIDs.isEmpty {
                    annotation.detail = "Circle around an unlabeled region"
                }

            case .arrow(let tail, let head):
                annotation.kind = .arrow
                let tailPoint = normalizedPoint(tail, in: canvasSize)
                let headPoint = normalizedPoint(head, in: canvasSize)
                let threshold = max(medianHeight * arrowDistanceFactor, 0.02)
                let tailMatch = nearestLine(to: tailPoint, lines: lines, maxDistance: threshold)
                let headMatch = nearestLine(to: headPoint, lines: lines, maxDistance: threshold)
                annotation.tailLineID = tailMatch?.id
                annotation.headLineID = headMatch?.id
                var ids: [Int] = []
                if let tailMatch { ids.append(tailMatch.id) }
                if let headMatch, headMatch.id != tailMatch?.id { ids.append(headMatch.id) }
                annotation.lineIDs = ids
                if ids.isEmpty {
                    annotation.detail = "Arrow between two unlabeled regions"
                }

            case .pen(let points):
                if let underlined = underlineLine(bounds: bounds,
                                                  lines: lines,
                                                  medianHeight: medianHeight) {
                    annotation.kind = .underline
                    annotation.lineIDs = [underlined.id]
                } else if isClosedShape(points: points, bounds: bounds,
                                        lines: lines, canvasSize: canvasSize) {
                    annotation.kind = .circle
                    annotation.lineIDs = enclosedLines(inEllipse: bounds, lines: lines)
                } else {
                    annotation.kind = .freehand
                    annotation.detail = "Freehand mark"
                    annotation.freehandCrop = image.flatMap {
                        ImageUtilities.crop($0, normalizedRect: bounds, padding: 0.02)
                    }
                }

            case .line:
                if let underlined = underlineLine(bounds: bounds,
                                                  lines: lines,
                                                  medianHeight: medianHeight) {
                    annotation.kind = .underline
                    annotation.lineIDs = [underlined.id]
                } else {
                    annotation.kind = .freehand
                    annotation.detail = "Straight line mark"
                    annotation.freehandCrop = image.flatMap {
                        ImageUtilities.crop($0, normalizedRect: bounds, padding: 0.02)
                    }
                }
            }

            return annotation
        }
    }

    // MARK: - Highlight passages

    /// Groups every line covered by any highlighter into passages. Lines are
    /// merged across strokes, deduplicated, kept in OCR reading order, and
    /// split when the reading order jumps or two lines are vertically distant.
    static func highlightPassages(annotations: [Annotation],
                                  lines: [OCRLine]) -> [[OCRLine]] {
        let highlightedIDs = Set(annotations
            .filter { $0.kind == .highlight }
            .flatMap(\.lineIDs))
        guard !highlightedIDs.isEmpty else { return [] }

        let ordered = lines
            .filter { highlightedIDs.contains($0.id) }
            .sorted { $0.id < $1.id }
        guard !ordered.isEmpty else { return [] }

        let medianHeight = medianLineHeight(ordered)
        var passages: [[OCRLine]] = []
        var current: [OCRLine] = [ordered[0]]

        for line in ordered.dropFirst() {
            guard let previous = current.last else { break }
            let idGap = line.id - previous.id
            let verticalGap = max(previous.boundingBox.minY - line.boundingBox.maxY,
                                  line.boundingBox.minY - previous.boundingBox.maxY)
            let adjacent = idGap == 1 && verticalGap <= max(medianHeight * 2, 0.03)
            if adjacent {
                current.append(line)
            } else {
                passages.append(current)
                current = [line]
            }
        }
        if !current.isEmpty {
            passages.append(current)
        }
        return passages
    }

    // MARK: - Geometry

    static func normalizedPoint(_ point: CGPoint, in size: CGSize) -> CGPoint {
        guard size.width > 0, size.height > 0 else { return .zero }
        return CGPoint(x: point.x / size.width, y: point.y / size.height)
    }

    static func normalizedRect(_ rect: CGRect, in size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        let standardized = rect.standardized
        return CGRect(x: standardized.minX / size.width,
                      y: standardized.minY / size.height,
                      width: standardized.width / size.width,
                      height: standardized.height / size.height)
    }

    static func strokeBounds(_ stroke: Stroke) -> CGRect {
        switch stroke.shape {
        case .pen(let points):
            guard let first = points.first else { return .zero }
            var minX = first.x, maxX = first.x
            var minY = first.y, maxY = first.y
            for point in points.dropFirst() {
                minX = min(minX, point.x); maxX = max(maxX, point.x)
                minY = min(minY, point.y); maxY = max(maxY, point.y)
            }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)

        case .line(let start, let end), .arrow(let start, let end):
            return CGRect(x: min(start.x, end.x),
                          y: min(start.y, end.y),
                          width: abs(end.x - start.x),
                          height: abs(end.y - start.y))

        case .rectangle(let rect), .circle(let rect):
            return rect.standardized
        }
    }

    static func medianLineHeight(_ lines: [OCRLine]) -> CGFloat {
        guard !lines.isEmpty else { return 0.02 }
        let heights = lines.map { $0.boundingBox.height }.sorted()
        return heights[heights.count / 2]
    }

    // MARK: - Matching

    static func highlightCovers(bounds: CGRect,
                                strokeWidth: CGFloat,
                                canvasSize: CGSize,
                                line: OCRLine) -> Bool {
        guard bounds.width > 0, canvasSize.height > 0 else { return false }
        let padding = max(strokeWidth / max(canvasSize.height, 1) / 2, 0.002)
        let verticalOverlap = min(bounds.maxY + padding, line.boundingBox.maxY)
            - max(bounds.minY - padding, line.boundingBox.minY)
        guard verticalOverlap > 0 else { return false }

        let horizontalOverlap = min(bounds.maxX, line.boundingBox.maxX)
            - max(bounds.minX, line.boundingBox.minX)
        guard horizontalOverlap > 0, line.boundingBox.width > 0 else { return false }
        return horizontalOverlap / line.boundingBox.width >= highlightHorizontalCoverage
    }

    static func enclosedLines(inRect rect: CGRect, lines: [OCRLine]) -> [Int] {
        lines.filter { line in
            let center = CGPoint(x: line.boundingBox.midX, y: line.boundingBox.midY)
            if rect.contains(center) { return true }
            return overlapFraction(line.boundingBox, rect) >= shapeOverlapFraction
        }
        .map(\.id)
    }

    static func enclosedLines(inEllipse rect: CGRect, lines: [OCRLine]) -> [Int] {
        guard rect.width > 0, rect.height > 0 else { return [] }
        let centerX = rect.midX
        let centerY = rect.midY
        let radiusX = rect.width / 2
        let radiusY = rect.height / 2

        return lines.filter { line in
            let center = CGPoint(x: line.boundingBox.midX, y: line.boundingBox.midY)
            let normalizedX = (center.x - centerX) / radiusX
            let normalizedY = (center.y - centerY) / radiusY
            if normalizedX * normalizedX + normalizedY * normalizedY <= 1 {
                return true
            }
            return overlapFraction(line.boundingBox, rect) >= shapeOverlapFraction * 1.25
        }
        .map(\.id)
    }

    static func nearestLine(to point: CGPoint,
                            lines: [OCRLine],
                            maxDistance: CGFloat) -> OCRLine? {
        var best: (line: OCRLine, distance: CGFloat)?
        for line in lines {
            let distance = distance(from: point, to: line.boundingBox)
            guard distance <= maxDistance else { continue }
            if best == nil || distance < best!.distance {
                best = (line, distance)
            }
        }
        return best?.line
    }

    static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(max(rect.minX - point.x, 0), point.x - rect.maxX)
        let dy = max(max(rect.minY - point.y, 0), point.y - rect.maxY)
        return sqrt(dx * dx + dy * dy)
    }

    static func underlineLine(bounds: CGRect,
                              lines: [OCRLine],
                              medianHeight: CGFloat) -> OCRLine? {
        guard bounds.width > 0.01 else { return nil }

        let isFlat = bounds.height <= max(0.012, bounds.width * 0.35)
        guard isFlat else { return nil }

        var best: (line: OCRLine, distance: CGFloat)?
        for line in lines {
            let horizontalOverlap = min(bounds.maxX, line.boundingBox.maxX)
                - max(bounds.minX, line.boundingBox.minX)
            guard horizontalOverlap > 0, line.boundingBox.width > 0 else { continue }
            guard horizontalOverlap / line.boundingBox.width >= underlineCoverage else { continue }

            let lineBottom = line.boundingBox.minY
            let lowerLimit = lineBottom - max(medianHeight * 0.8, 0.02)
            let upperLimit = lineBottom + line.boundingBox.height * 0.2
            guard bounds.midY <= upperLimit, bounds.midY >= lowerLimit else { continue }

            let distance = abs(bounds.midY - lineBottom)
            if best == nil || distance < best!.distance {
                best = (line, distance)
            }
        }
        return best?.line
    }

    // MARK: - Helpers

    static func overlapFraction(_ line: CGRect, _ shape: CGRect) -> CGFloat {
        let intersection = line.intersection(shape)
        guard !intersection.isNull, line.width > 0, line.height > 0 else { return 0 }
        return (intersection.width * intersection.height) / (line.width * line.height)
    }

    private static func isClosedShape(points: [CGPoint],
                                      bounds: CGRect,
                                      lines: [OCRLine],
                                      canvasSize: CGSize) -> Bool {
        guard points.count >= 5, bounds.width > 0.03, bounds.height > 0.02 else { return false }
        guard let first = points.first, let last = points.last else { return false }
        let firstPoint = normalizedPoint(first, in: canvasSize)
        let lastPoint = normalizedPoint(last, in: canvasSize)
        let diagonal = sqrt(bounds.width * bounds.width + bounds.height * bounds.height)
        let gap = sqrt(pow(firstPoint.x - lastPoint.x, 2)
            + pow(firstPoint.y - lastPoint.y, 2))
        guard gap <= max(diagonal * 0.25, 0.02) else { return false }

        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        return lines.contains { $0.boundingBox.contains(center) }
    }

    // MARK: - Color

    static func colorName(for color: NSColor) -> String? {
        guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
        let r = srgb.redComponent
        let g = srgb.greenComponent
        let b = srgb.blueComponent

        // Match AppKit's dynamic system colors first. Their sRGB values are not
        // the pure primaries (systemRed is #FF4245 on older macOS versions and
        // #FF383C on macOS 27), so a nearest-name lookup against pure RGB would
        // otherwise miss or misclassify them.
        let systemColors: [(String, NSColor)] = [
            ("Red", .systemRed),
            ("Orange", .systemOrange),
            ("Yellow", .systemYellow),
            ("Green", .systemGreen),
            ("Blue", .systemBlue),
            ("Purple", .systemPurple),
            ("Pink", .systemPink),
            ("Brown", .systemBrown),
            ("Gray", .systemGray),
        ]
        for (name, systemColor) in systemColors {
            guard let candidate = systemColor.usingColorSpace(.sRGB) else { continue }
            let distance = sqrt(pow(r - candidate.redComponent, 2)
                + pow(g - candidate.greenComponent, 2)
                + pow(b - candidate.blueComponent, 2))
            if distance <= 0.08 {
                return name
            }
        }

        let names: [(String, CGFloat, CGFloat, CGFloat)] = [
            ("Red", 1.0, 0.0, 0.0),
            ("Orange", 1.0, 0.58, 0.0),
            ("Yellow", 1.0, 0.92, 0.23),
            ("Green", 0.0, 0.78, 0.0),
            ("Blue", 0.0, 0.48, 1.0),
            ("Purple", 0.58, 0.0, 0.83),
            ("Pink", 1.0, 0.41, 0.71),
            ("Brown", 0.65, 0.45, 0.30),
            ("Black", 0.0, 0.0, 0.0),
            ("White", 1.0, 1.0, 1.0),
            ("Gray", 0.5, 0.5, 0.5),
        ]

        var best: (name: String, distance: CGFloat)?
        for (name, nr, ng, nb) in names {
            let distance = sqrt(pow(r - nr, 2) + pow(g - ng, 2) + pow(b - nb, 2))
            if best == nil || distance < best!.distance {
                best = (name, distance)
            }
        }
        guard let best, best.distance <= 0.32 else { return nil }
        return best.name
    }

    static func colorHex(for color: NSColor) -> String {
        guard let srgb = color.usingColorSpace(.sRGB) else { return "#000000" }
        let r = Int((srgb.redComponent * 255).rounded())
        let g = Int((srgb.greenComponent * 255).rounded())
        let b = Int((srgb.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
