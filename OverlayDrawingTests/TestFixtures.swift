import AppKit
import XCTest

// Shared fixtures for the note-export logic tests. These tests compile the
// pure service files directly into the test bundle, so no app launch is needed.

enum TestFixtures {

    static let utc = TimeZone(secondsFromGMT: 0)!

    static func date(_ seconds: TimeInterval = 1_765_000_000) -> Date {
        Date(timeIntervalSince1970: seconds)
    }

    static func line(_ id: Int,
                     _ text: String,
                     x: CGFloat = 0.1,
                     y: CGFloat = 0.5,
                     width: CGFloat = 0.5,
                     height: CGFloat = 0.05,
                     confidence: Float = 0.9) -> OCRLine {
        OCRLine(id: id,
                text: text,
                confidence: confidence,
                boundingBox: CGRect(x: x, y: y, width: width, height: height))
    }

    static func bundle(createdAt: Date = date(),
                       sourceApp: String = "Safari",
                       windowTitle: String? = "Swift: Tasks #1",
                       displayName: String = "Built-in Retina Display",
                       windowFrame: CGRect? = nil) -> CaptureBundle {
        CaptureBundle(strokes: [],
                      screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                      background: nil,
                      annotationLayer: nil,
                      composite: nil,
                      imagePixelSize: CGSize(width: 2880, height: 1800),
                      sourceApp: sourceApp,
                      windowTitle: windowTitle,
                      displayName: displayName,
                      windowFrame: windowFrame,
                      createdAt: createdAt)
    }

    static func annotation(_ id: String,
                           kind: AnnotationKind,
                           bounds: CGRect = CGRect(x: 0.1, y: 0.5, width: 0.5, height: 0.05),
                           lineIDs: [Int] = [],
                           tail: Int? = nil,
                           head: Int? = nil,
                           detail: String? = nil) -> Annotation {
        Annotation(id: id,
                   kind: kind,
                   color: .systemRed,
                   colorName: "Red",
                   colorHex: "#FF0000",
                   bounds: bounds,
                   lineIDs: lineIDs,
                   tailLineID: tail,
                   headLineID: head,
                   detail: detail)
    }
}
