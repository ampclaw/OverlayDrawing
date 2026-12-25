import Foundation
import CoreGraphics
import CoreText
import Vision
import NaturalLanguage

/// On-device text recognition built on Vision. OCR is the only source of exact
/// text in a note; the language model is never trusted to transcribe it.
enum TextRecognitionService {

    /// Confidence below which a line is considered unreliable in a focus region.
    static let lowConfidenceThreshold: Float = 0.35

    /// Vision's accurate engine becomes dramatically slower on very large
    /// Retina captures. 2400 px keeps text crisp while making OCR finish in
    /// well under a second on a typical screen.
    static let maximumRecognitionDimension: CGFloat = 2400

    static func recognize(image: CGImage, focusRegions: [CGRect] = []) -> OCRResult {
        // Normalized coordinates are unaffected by downscaling, so focus
        // regions and annotation matching still line up with the full capture.
        let workingImage = ImageUtilities.downscaled(image,
                                                     maxDimension: maximumRecognitionDimension)
        var lines: [OCRLine] = []
        var usedAccurate = false
        var lastError: Error?

        do {
            // Notes are written in the background, so prefer Vision's accurate
            // engine and its language correction. This noticeably reduces the
            // garbled fragments that make a knowledge note hard to reuse.
            lines = try recognize(image: workingImage, level: .accurate)
            usedAccurate = !lines.isEmpty
        } catch {
            lastError = error
        }

        if lines.isEmpty {
            // Accurate found nothing or failed (e.g. model asset issue on some systems):
            // try accurate without language correction, then fast.
            do {
                let plain = try recognize(image: workingImage, level: .accurate, usesLanguageCorrection: false)
                if !plain.isEmpty {
                    lines = plain
                    usedAccurate = true
                    lastError = nil
                }
            } catch {
                if lastError == nil { lastError = error }
            }
            if lines.isEmpty {
                do {
                    let fast = try recognize(image: workingImage, level: .fast)
                    if !fast.isEmpty {
                        lines = fast
                        usedAccurate = false
                        lastError = nil
                    }
                } catch {
                    if lastError == nil { lastError = error }
                }
            }
        } else {
            let regions = mergedRegions(focusRegions)
            for region in regions where !hasConfidentText(in: region, lines: lines) {
                guard let crop = crop(image: workingImage, normalizedRect: region),
                      let cropLines = try? recognize(image: crop, level: .accurate) else { continue }
                usedAccurate = true
                let mapped = cropLines.map { line -> OCRLine in
                    let box = line.boundingBox
                    let fullBox = CGRect(
                        x: region.minX + box.minX * region.width,
                        y: region.minY + box.minY * region.height,
                        width: box.width * region.width,
                        height: box.height * region.height
                    )
                    return OCRLine(id: 0,
                                   text: line.text,
                                   confidence: line.confidence,
                                   boundingBox: fullBox,
                                   language: line.language)
                }
                lines.removeAll { line in
                    region.contains(CGPoint(x: line.boundingBox.midX,
                                            y: line.boundingBox.midY))
                }
                lines.append(contentsOf: mapped)
            }
        }

        if lines.isEmpty, let lastError {
            let detail = (lastError as NSError).localizedDescription
            let message = detail.isEmpty ? "Text recognition failed." : "Text recognition failed: \(detail)"
            return OCRResult(lines: [],
                             dominantLanguage: nil,
                             usedAccurateFallback: false,
                             failureMessage: message)
        }

        let sorted = sortReadingOrder(lines)
        let renumbered = sorted.enumerated().map { index, line in
            OCRLine(id: index,
                    text: line.text,
                    confidence: line.confidence,
                    boundingBox: line.boundingBox,
                    language: line.language)
        }
        let transcript = renumbered.map(\.text).joined(separator: "\n")
        return OCRResult(lines: renumbered,
                         dominantLanguage: dominantLanguage(for: transcript),
                         usedAccurateFallback: usedAccurate,
                         failureMessage: nil)
    }

    /// Loads Vision's text recognizer off the main thread so the first Save
    /// Note does not pay model warm-up latency. The accurate engine is warmed
    /// with a small rendered sample because it is the engine notes actually
    /// use; the fast engine is only a fallback.
    static func warmUp() {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil,
                                  width: 512,
                                  height: 128,
                                  bitsPerComponent: 8,
                                  bytesPerRow: 0,
                                  space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 512, height: 128))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))

        let font = CTFontCreateWithName("Helvetica" as CFString, 40, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                CGColor(red: 0, green: 0, blue: 0, alpha: 1),
        ]
        let sample = NSAttributedString(string: "Warm up text recognition",
                                        attributes: attributes)
        let line = CTLineCreateWithAttributedString(sample)
        ctx.textPosition = CGPoint(x: 12, y: 44)
        CTLineDraw(line, ctx)

        guard let image = ctx.makeImage() else { return }
        _ = try? recognize(image: image, level: .accurate)
    }

    // MARK: - Vision

    private static func recognize(image: CGImage,
                                  level: VNRequestTextRecognitionLevel,
                                  usesLanguageCorrection: Bool = true) throws -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = usesLanguageCorrection
        request.automaticallyDetectsLanguage = true
        // Use default revision to avoid pinning to a broken revision; Vision picks best available.

        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        try handler.perform([request])

        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return OCRLine(id: 0,
                           text: candidate.string,
                           confidence: candidate.confidence,
                           boundingBox: observation.boundingBox,
                           language: nil)
        }
    }

    /// Sorts lines for reading order: highest on screen first, then left to right.
    static func sortReadingOrder(_ lines: [OCRLine]) -> [OCRLine] {
        lines.sorted { lhs, rhs in
            let verticalDelta = lhs.boundingBox.maxY - rhs.boundingBox.maxY
            if abs(verticalDelta) > 0.005 {
                return verticalDelta > 0
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }
    }

    // MARK: - Focus-region fallback

    static func mergedRegions(_ regions: [CGRect]) -> [CGRect] {
        var result: [CGRect] = []
        for region in regions {
            let standardized = region.standardized
            guard standardized.width > 0, standardized.height > 0 else { continue }

            var merged = false
            for (index, existing) in result.enumerated() {
                if existing.intersects(standardized) {
                    result[index] = existing.union(standardized)
                    merged = true
                    break
                }
            }
            if !merged {
                result.append(standardized)
            }
        }

        // A union may make two regions overlap; merge once more.
        var stable = result
        var changed = true
        while changed {
            changed = false
            outer: for i in 0..<stable.count {
                for j in (i + 1)..<stable.count where stable[i].intersects(stable[j]) {
                    stable[i] = stable[i].union(stable[j])
                    stable.remove(at: j)
                    changed = true
                    break outer
                }
            }
        }
        return stable
    }

    static func hasConfidentText(in region: CGRect, lines: [OCRLine]) -> Bool {
        lines.contains { line in
            let intersects = line.boundingBox.intersects(region)
            guard intersects else { return false }
            let center = CGPoint(x: line.boundingBox.midX, y: line.boundingBox.midY)
            return line.confidence >= lowConfidenceThreshold
                && (region.contains(center) || region.contains(line.boundingBox))
        }
    }

    private static func crop(image: CGImage, normalizedRect: CGRect) -> CGImage? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let pixelRect = CGRect(x: normalizedRect.minX * width,
                               y: (1 - normalizedRect.maxY) * height,
                               width: normalizedRect.width * width,
                               height: normalizedRect.height * height)
            .integral
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard pixelRect.width >= 2, pixelRect.height >= 2 else { return nil }
        return image.cropping(to: pixelRect)
    }

    // MARK: - Language

    static func dominantLanguage(for text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        return recognizer.dominantLanguage?.rawValue
    }
}
