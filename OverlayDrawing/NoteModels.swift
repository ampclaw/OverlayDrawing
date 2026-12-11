import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// MARK: - OCR

/// One recognized text line. `boundingBox` is normalized to the captured
/// screen with a bottom-left origin, matching Vision and AppKit canvas space.
struct OCRLine: Equatable {
    let id: Int
    let text: String
    let confidence: Float
    let boundingBox: CGRect
    let language: String?

    init(id: Int, text: String, confidence: Float, boundingBox: CGRect, language: String? = nil) {
        self.id = id
        self.text = text
        self.confidence = confidence
        self.boundingBox = boundingBox
        self.language = language
    }
}

struct OCRResult {
    let lines: [OCRLine]
    let dominantLanguage: String?
    let usedAccurateFallback: Bool
    let failureMessage: String?

    static let empty = OCRResult(lines: [],
                                 dominantLanguage: nil,
                                 usedAccurateFallback: false,
                                 failureMessage: nil)

    var transcript: String {
        lines.map(\.text).joined(separator: "\n")
    }
}

// MARK: - Annotations

enum AnnotationKind: String {
    case highlight
    case box
    case circle
    case arrow
    case underline
    case freehand
}

struct Annotation {
    let id: String
    var kind: AnnotationKind
    let color: NSColor
    let colorName: String?
    let colorHex: String
    var bounds: CGRect                 // normalized, bottom-left
    var lineIDs: [Int] = []            // matched OCR lines, reading order
    var tailLineID: Int?
    var headLineID: Int?
    var detail: String?
    var freehandCrop: CGImage?
    var modelDescription: String?

    var colorLabel: String {
        colorName ?? colorHex
    }
}

// MARK: - Capture

/// A snapshot of the screen plus the strokes that were visible when the user
/// invoked Save Note. The composite is produced before any asynchronous OCR or
/// model work begins.
struct CaptureBundle {
    let strokes: [Stroke]
    let screenFrame: CGRect
    let background: CGImage?
    let annotationLayer: CGImage?
    let composite: CGImage?
    let imagePixelSize: CGSize
    let sourceApp: String
    let windowTitle: String?
    let displayName: String
    /// Frontmost source window, normalized to the captured screen with a
    /// bottom-left origin. Used to separate the window the user annotated
    /// from unrelated text elsewhere on screen.
    let windowFrame: CGRect?
    let createdAt: Date
}

struct SourceMetadata {
    let sourceApp: String
    let windowTitle: String?
    let displayName: String
    let windowFrame: CGRect?
}

// MARK: - Text layout

/// Separates the text the user was annotating from unrelated text elsewhere on
/// screen and removes duplicate or very low-confidence OCR lines. The saved
/// image still shows the full screen; only the prose and transcript are
/// focused on the annotated window.
struct NoteTextLayout {
    let primaryRegion: CGRect?
    let primary: [OCRLine]
    let secondary: [OCRLine]

    var all: [OCRLine] { primary + secondary }

    static func make(lines: [OCRLine],
                     windowFrame: CGRect?,
                     annotations: [Annotation]) -> NoteTextLayout {
        let region = primaryRegion(windowFrame: windowFrame, annotations: annotations)
        let cleaned = deduplicated(lines)

        guard let region else {
            return NoteTextLayout(primaryRegion: nil, primary: cleaned, secondary: [])
        }

        var primary: [OCRLine] = []
        var secondary: [OCRLine] = []
        for line in cleaned {
            let center = CGPoint(x: line.boundingBox.midX, y: line.boundingBox.midY)
            let overlap = line.boundingBox.intersection(region)
            let boxArea = line.boundingBox.width * line.boundingBox.height
            let overlapArea = overlap.width * overlap.height
            let coverage = boxArea > 0 ? overlapArea / boxArea : 0
            if region.contains(center) || coverage >= 0.5 {
                primary.append(line)
            } else {
                secondary.append(line)
            }
        }
        return NoteTextLayout(primaryRegion: region, primary: primary, secondary: secondary)
    }

    /// Prefers the drawn marks when the user made any, since they point at the
    /// content that matters. With no marks, the frontmost source window is the
    /// best signal. With neither, every line is treated as primary.
    static func primaryRegion(windowFrame: CGRect?,
                              annotations: [Annotation]) -> CGRect? {
        if let first = annotations.first {
            var union = first.bounds.standardized
            for annotation in annotations.dropFirst() {
                union = union.union(annotation.bounds.standardized)
            }
            return clamped(union.insetBy(dx: -0.06, dy: -0.05))
        }
        if let windowFrame {
            let normalized = windowFrame.standardized
            guard normalized.width > 0, normalized.height > 0 else { return nil }
            return clamped(normalized)
        }
        return nil
    }

    private static func clamped(_ rect: CGRect) -> CGRect {
        let bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        let intersection = rect.intersection(bounds)
        guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
            return bounds
        }
        return intersection
    }

    /// Collapses exact duplicate lines (common when windows overlap or the same
    /// label appears twice) and discards unreliably low-confidence fragments.
    static func deduplicated(_ lines: [OCRLine]) -> [OCRLine] {
        var result: [OCRLine] = []
        var seen = Set<String>()

        for line in lines {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if line.confidence < 0.25 && !result.isEmpty { continue }

            let key = NoteTextSanitizer.normalizeForComparison(text)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            result.append(OCRLine(id: line.id,
                                  text: text,
                                  confidence: line.confidence,
                                  boundingBox: line.boundingBox,
                                  language: line.language))
        }

        if result.isEmpty {
            return lines.filter {
                !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
        return result
    }
}

// MARK: - Enrichment

/// A term, app, file, command, or concept visible on screen.
struct NoteTerm: Equatable {
    let term: String
    let detail: String
}

/// A useful source the note points back to, such as a book or page title, a
/// document name, or a URL that appeared on screen. References replace the old
/// app/display "Source" block: they describe the material, not the capture
/// device.
struct NoteReference: Equatable {
    enum Kind: String {
        case book
        case article
        case document
        case web
        case file
        case related
    }

    let kind: Kind
    let title: String
    /// Only set for web references.
    let url: String?

    init(kind: Kind, title: String, url: String? = nil) {
        self.kind = kind
        self.title = title
        self.url = url
    }
}

/// Plain model output that can be used on every deployment target.
struct NoteEnrichment {
    let title: String
    let summary: String
    let keyPoints: [String]
    let terms: [NoteTerm]
    let questions: [String]
    let tags: [String]
    /// Annotation ID → one-sentence description.
    let annotationDescriptions: [String: String]
    /// Relevant book/page/document titles and links visible on screen.
    let references: [NoteReference]

    init(title: String,
         summary: String,
         keyPoints: [String] = [],
         terms: [NoteTerm] = [],
         questions: [String] = [],
         tags: [String],
         annotationDescriptions: [String: String],
         references: [NoteReference] = []) {
        self.title = title
        self.summary = summary
        self.keyPoints = keyPoints
        self.terms = terms
        self.questions = questions
        self.tags = tags
        self.annotationDescriptions = annotationDescriptions
        self.references = references
    }
}

struct EnrichmentOutcome {
    let enrichment: NoteEnrichment?
    let failureReason: String?
    /// True while a fast deterministic note is on disk and its on-device
    /// summary is still being generated.
    let isPending: Bool

    init(enrichment: NoteEnrichment?, failureReason: String?, isPending: Bool = false) {
        self.enrichment = enrichment
        self.failureReason = failureReason
        self.isPending = isPending
    }

    var usedAI: Bool { enrichment != nil }

    static func unavailable(_ reason: String) -> EnrichmentOutcome {
        EnrichmentOutcome(enrichment: nil, failureReason: reason)
    }

    static func failed(_ reason: String) -> EnrichmentOutcome {
        EnrichmentOutcome(enrichment: nil, failureReason: reason)
    }

    static func pending() -> EnrichmentOutcome {
        EnrichmentOutcome(enrichment: nil, failureReason: nil, isPending: true)
    }

    static func success(_ enrichment: NoteEnrichment) -> EnrichmentOutcome {
        EnrichmentOutcome(enrichment: enrichment, failureReason: nil)
    }
}

// MARK: - Image helpers

enum ImageUtilities {

    /// Downscales an image so its longest edge is at most `maxDimension`.
    /// Returns the original image when it is already small enough.
    static func downscaled(_ image: CGImage, maxDimension: CGFloat) -> CGImage {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let longest = max(width, height)
        guard longest > maxDimension else { return image }

        let scale = maxDimension / longest
        let newWidth = max(1, Int((width * scale).rounded()))
        let newHeight = max(1, Int((height * scale).rounded()))

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil,
                                  width: newWidth,
                                  height: newHeight,
                                  bitsPerComponent: 8,
                                  bytesPerRow: 0,
                                  space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }

        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
        return ctx.makeImage() ?? image
    }

    /// Returns true when the central area of an image is (nearly) a single
    /// color. macOS returns an almost flat privacy placeholder when Screen
    /// Recording access is unavailable, so this distinguishes that placeholder
    /// from a real screenshot.
    static func isNearlyUniform(_ image: CGImage,
                                grid: Int = 24,
                                tolerance: Int = 2,
                                minimumFraction: Double = 0.99) -> Bool {
        guard image.width > 0, image.height > 0 else { return true }

        let size = max(4, grid)
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let base = buffer.baseAddress,
                  let context = CGContext(data: base,
                                          width: size,
                                          height: size,
                                          bitsPerComponent: 8,
                                          bytesPerRow: size * 4,
                                          space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        guard drew else { return false }

        // Ignore a 10% border so menu-bar or dock fragments in a privacy
        // placeholder do not defeat the check.
        let inset = max(1, size / 10)
        var counts: [UInt32: Int] = [:]
        var sampled: [(r: Int, g: Int, b: Int)] = []
        sampled.reserveCapacity((size - inset * 2) * (size - inset * 2))
        for y in inset..<(size - inset) {
            for x in inset..<(size - inset) {
                let index = (y * size + x) * 4
                let r = Int(pixels[index])
                let g = Int(pixels[index + 1])
                let b = Int(pixels[index + 2])
                let key = UInt32(r << 16 | g << 8 | b)
                counts[key, default: 0] += 1
                sampled.append((r, g, b))
            }
        }
        guard let mode = counts.max(by: { $0.value < $1.value })?.key else {
            return false
        }
        let modeR = Int((mode >> 16) & 0xFF)
        let modeG = Int((mode >> 8) & 0xFF)
        let modeB = Int(mode & 0xFF)
        let matches = sampled.reduce(into: 0) { total, pixel in
            if abs(pixel.r - modeR) <= tolerance,
               abs(pixel.g - modeG) <= tolerance,
               abs(pixel.b - modeB) <= tolerance {
                total += 1
            }
        }
        return Double(matches) / Double(sampled.count) >= minimumFraction
    }

    static func pngData(from image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Crops a normalized, bottom-left rectangle out of a CGImage.
    static func crop(_ image: CGImage, normalizedRect: CGRect, padding: CGFloat = 0) -> CGImage? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)

        let expanded = normalizedRect.insetBy(dx: -padding, dy: -padding)
        let clamped = CGRect(x: max(0, expanded.minX),
                             y: max(0, expanded.minY),
                             width: min(1, expanded.maxX) - max(0, expanded.minX),
                             height: min(1, expanded.maxY) - max(0, expanded.minY))
        guard clamped.width > 0, clamped.height > 0 else { return nil }

        // CGImage cropping uses top-left pixel coordinates.
        let pixelRect = CGRect(x: clamped.minX * width,
                               y: (1 - clamped.maxY) * height,
                               width: clamped.width * width,
                               height: clamped.height * height)
            .integral
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard pixelRect.width >= 1, pixelRect.height >= 1 else { return nil }
        return image.cropping(to: pixelRect)
    }
}
