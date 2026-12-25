import AppKit
import XCTest

final class AnnotationGeometryTests: XCTestCase {

    // MARK: - Coordinate normalization

    func testNormalizedPointAndRect() {
        let size = CGSize(width: 200, height: 100)
        let point = AnnotationBuilder.normalizedPoint(CGPoint(x: 50, y: 25), in: size)
        XCTAssertEqual(point.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(point.y, 0.25, accuracy: 0.0001)

        let rect = AnnotationBuilder.normalizedRect(CGRect(x: 20, y: 10, width: 100, height: 50),
                                                    in: size)
        XCTAssertEqual(rect.minX, 0.1, accuracy: 0.0001)
        XCTAssertEqual(rect.minY, 0.1, accuracy: 0.0001)
        XCTAssertEqual(rect.width, 0.5, accuracy: 0.0001)
        XCTAssertEqual(rect.height, 0.5, accuracy: 0.0001)
    }

    func testTrackpadCoordinatesMapAcrossCanvasAndClampToBounds() {
        let bounds = CGRect(x: 10, y: 20, width: 200, height: 100)
        XCTAssertEqual(TrackpadCoordinateMapper.point(normalizedPosition: .zero,
                                                      in: bounds),
                       CGPoint(x: 10, y: 20))
        XCTAssertEqual(TrackpadCoordinateMapper.point(normalizedPosition: CGPoint(x: 0.5, y: 0.25),
                                                      in: bounds),
                       CGPoint(x: 110, y: 45))
        XCTAssertEqual(TrackpadCoordinateMapper.point(normalizedPosition: CGPoint(x: 2, y: -1),
                                                      in: bounds),
                       CGPoint(x: 210, y: 20))
    }

    func testTrackpadCanvasPreservesDeviceAspectRatioWithinAvailableSize() {
        for maximumSize in [CGSize(width: 800, height: 500),
                            CGSize(width: 800, height: 300)] {
            let size = TrackpadCoordinateMapper.canvasSize(aspectRatio: 1.8,
                                                           maximumSize: maximumSize)
            XCTAssertLessThanOrEqual(size.width, maximumSize.width)
            XCTAssertLessThanOrEqual(size.height, maximumSize.height)
            XCTAssertEqual((size.width - TrackpadCoordinateMapper.canvasInset * 2)
                            / (size.height - TrackpadCoordinateMapper.canvasChromeHeight),
                           1.8,
                           accuracy: 0.0001)
        }
    }

    func testPressureAdjustsPenWidthAndClampsInput() {
        XCTAssertEqual(Stroke.pressureAdjustedLineWidth(baseWidth: 10, pressure: 0),
                       2, accuracy: 0.0001)
        XCTAssertEqual(Stroke.pressureAdjustedLineWidth(baseWidth: 10, pressure: 0.5),
                       6, accuracy: 0.0001)
        XCTAssertEqual(Stroke.pressureAdjustedLineWidth(baseWidth: 10, pressure: 1),
                       10, accuracy: 0.0001)
        XCTAssertEqual(Stroke.pressureAdjustedLineWidth(baseWidth: 10, pressure: 2),
                       10, accuracy: 0.0001)
    }

    // MARK: - Reading order

    func testReadingOrderSortsTopToBottomThenLeftToRight() {
        let lines = [
            TestFixtures.line(0, "bottom", x: 0.1, y: 0.1),
            TestFixtures.line(1, "top-right", x: 0.6, y: 0.8),
            TestFixtures.line(2, "top-left", x: 0.1, y: 0.8),
        ]
        let sorted = TextRecognitionService.sortReadingOrder(lines)
        XCTAssertEqual(sorted.map(\.text), ["top-left", "top-right", "bottom"])
    }

    // MARK: - Highlight matching

    func testHighlighterCoverageMatchesIntersectingLine() {
        let line = TestFixtures.line(0, "highlighted",
                                     x: 0.2, y: 0.4, width: 0.5, height: 0.05)
        let stroke = CGRect(x: 0.2, y: 0.415, width: 0.3, height: 0.02)
        XCTAssertTrue(AnnotationBuilder.highlightCovers(bounds: stroke,
                                                        strokeWidth: 12,
                                                        canvasSize: CGSize(width: 1440, height: 900),
                                                        line: line))
    }

    func testHighlighterCoverageIgnoresDistantLine() {
        let line = TestFixtures.line(0, "elsewhere",
                                     x: 0.2, y: 0.8, width: 0.5, height: 0.05)
        let stroke = CGRect(x: 0.2, y: 0.1, width: 0.3, height: 0.02)
        XCTAssertFalse(AnnotationBuilder.highlightCovers(bounds: stroke,
                                                         strokeWidth: 12,
                                                         canvasSize: CGSize(width: 1440, height: 900),
                                                         line: line))
    }

    func testHighlightPassagesMergeStrokesAndSplitDistantLines() {
        let lines = [
            TestFixtures.line(0, "first", x: 0.1, y: 0.80, width: 0.4, height: 0.04),
            TestFixtures.line(1, "second", x: 0.1, y: 0.75, width: 0.4, height: 0.04),
            TestFixtures.line(2, "between", x: 0.1, y: 0.60, width: 0.4, height: 0.04),
            TestFixtures.line(3, "third", x: 0.1, y: 0.20, width: 0.4, height: 0.04),
        ]
        let annotations = [
            TestFixtures.annotation("a1", kind: .highlight, lineIDs: [0, 1]),
            TestFixtures.annotation("a2", kind: .highlight, lineIDs: [1, 3]),
        ]
        let passages = AnnotationBuilder.highlightPassages(annotations: annotations,
                                                           lines: lines)
        XCTAssertEqual(passages.map { $0.map(\.id) }, [[0, 1], [3]])
    }

    // MARK: - Shape matching

    func testRectangleEnclosesLineByCenter() {
        let line = TestFixtures.line(4, "inside", x: 0.2, y: 0.4, width: 0.3, height: 0.05)
        let shape = CGRect(x: 0.1, y: 0.3, width: 0.5, height: 0.3)
        XCTAssertEqual(AnnotationBuilder.enclosedLines(inRect: shape, lines: [line]), [4])
    }

    func testEllipseEnclosesCenteredLine() {
        let line = TestFixtures.line(2, "inside", x: 0.3, y: 0.45, width: 0.2, height: 0.05)
        let shape = CGRect(x: 0.1, y: 0.3, width: 0.6, height: 0.4)
        XCTAssertEqual(AnnotationBuilder.enclosedLines(inEllipse: shape, lines: [line]), [2])
    }

    func testNearestLineUsesDistance() {
        let near = TestFixtures.line(1, "near", x: 0.1, y: 0.5, width: 0.2, height: 0.05)
        let far = TestFixtures.line(2, "far", x: 0.8, y: 0.5, width: 0.1, height: 0.05)
        let match = AnnotationBuilder.nearestLine(to: CGPoint(x: 0.32, y: 0.52),
                                                  lines: [near, far],
                                                  maxDistance: 0.2)
        XCTAssertEqual(match?.id, 1)
    }

    func testArrowMatchesTailAndHeadLines() {
        let tail = TestFixtures.line(0, "tail", x: 0.10, y: 0.30, width: 0.20, height: 0.05)
        let head = TestFixtures.line(1, "head", x: 0.55, y: 0.30, width: 0.20, height: 0.05)
        let stroke = Stroke(shape: .arrow(CGPoint(x: 200, y: 162.5),
                                          CGPoint(x: 650, y: 162.5)),
                            color: .systemRed,
                            lineWidth: 3,
                            isHighlighter: false)
        let annotations = AnnotationBuilder.build(strokes: [stroke],
                                                  lines: [tail, head],
                                                  canvasSize: CGSize(width: 1000, height: 500),
                                                  image: nil)
        XCTAssertEqual(annotations.first?.kind, .arrow)
        XCTAssertEqual(annotations.first?.tailLineID, 0)
        XCTAssertEqual(annotations.first?.headLineID, 1)
        XCTAssertEqual(annotations.first?.lineIDs, [0, 1])
    }

    // MARK: - Underline

    func testUnderlineBelowLineIsDetected() {
        let line = TestFixtures.line(0, "underlined",
                                     x: 0.2, y: 0.50, width: 0.5, height: 0.05)
        let stroke = CGRect(x: 0.2, y: 0.46, width: 0.5, height: 0.01)
        let match = AnnotationBuilder.underlineLine(bounds: stroke,
                                                    lines: [line],
                                                    medianHeight: 0.05)
        XCTAssertEqual(match?.id, 0)
    }

    func testUnderlineAboveLineIsNotDetected() {
        let line = TestFixtures.line(0, "text",
                                     x: 0.2, y: 0.30, width: 0.5, height: 0.05)
        let stroke = CGRect(x: 0.2, y: 0.50, width: 0.5, height: 0.01)
        XCTAssertNil(AnnotationBuilder.underlineLine(bounds: stroke,
                                                     lines: [line],
                                                     medianHeight: 0.05))
    }

    // MARK: - Color

    func testCommonColorGetsNameAndHex() {
        XCTAssertEqual(AnnotationBuilder.colorName(for: .systemRed), "Red")
        // The hex records the actual sRGB value of the AppKit system color,
        // which is not the pure primary #FF0000 and shifts between macOS
        // releases (#FF4245 on older systems, #FF383C on macOS 27).
        guard let srgb = NSColor.systemRed.usingColorSpace(.sRGB) else {
            return XCTFail("systemRed could not be converted to sRGB")
        }
        let expected = String(format: "#%02X%02X%02X",
                              Int((srgb.redComponent * 255).rounded()),
                              Int((srgb.greenComponent * 255).rounded()),
                              Int((srgb.blueComponent * 255).rounded()))
        XCTAssertEqual(AnnotationBuilder.colorHex(for: .systemRed), expected)
    }
}
