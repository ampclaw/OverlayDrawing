import Foundation
import CoreGraphics

#if canImport(FoundationModels)
import FoundationModels
#endif

struct EnrichmentInput {
    let sourceApp: String
    let windowTitle: String?
    let displayName: String
    let ocr: OCRResult
    let annotations: [Annotation]
    let composite: CGImage?
    var windowFrame: CGRect? = nil
}

/// Optional semantic enrichment with Apple's on-device Foundation Models.
/// Everything here is gated by availability, and every quotation is validated
/// against OCR before it can reach a note.
enum NoteEnricher {

    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return SystemLanguageModel.default.isAvailable
        }
        #endif
        return false
    }

    static func prewarm() {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.isAvailable else { return }
            let session = LanguageModelSession(instructions: Self.instructions)
            session.prewarm()
        }
        #endif
    }

    static func enrich(_ input: EnrichmentInput) async -> EnrichmentOutcome {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return await enrich26(input)
        }
        #endif
        return .unavailable("Apple Intelligence requires macOS 26 or later.")
    }

    // MARK: - macOS 26+

    #if canImport(FoundationModels)

    @available(macOS 26.0, *)
    private static func enrich26(_ input: EnrichmentInput) async -> EnrichmentOutcome {
        let model = SystemLanguageModel.default
        guard model.isAvailable else {
            return .unavailable("Apple Intelligence is unavailable or turned off.")
        }

        if let language = input.ocr.dominantLanguage, !isLanguageSupported(language) {
            return .unavailable("The on-device model does not support the detected language.")
        }

        let text = await budgetedPrompt(for: input)
        let images = enrichmentImages(for: input)
        let prompt = makePrompt(text: text, images: images)
        let session = LanguageModelSession(instructions: instructions)
        session.prewarm()

        do {
            let response = try await withTimeout(seconds: 30) {
                try await session.respond(to: prompt,
                                          generating: GeneratedNoteEnrichment.self)
            }
            let content = response.content

            let sanitizedSummary = NoteTextSanitizer.removingInvalidQuotations(
                from: content.summary,
                ocrText: input.ocr.transcript
            )
            guard !sanitizedSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .failed("The on-device model did not return a usable summary.")
            }

            var descriptions: [String: String] = [:]
            let knownIDs = Set(input.annotations.map(\.id))
            for raw in content.annotationNotes {
                guard let separator = raw.firstIndex(of: ":") else { continue }
                let id = raw[..<separator].trimmingCharacters(in: .whitespacesAndNewlines)
                let description = raw[raw.index(after: separator)...]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard knownIDs.contains(id), !description.isEmpty else { continue }
                let sanitized = NoteTextSanitizer.removingInvalidQuotations(
                    from: description,
                    ocrText: input.ocr.transcript
                )
                guard !sanitized.isEmpty else { continue }
                descriptions[id] = sanitized
            }

            let title = content.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let tags = NoteTextSanitizer.sanitizedTags(content.tags)
            let keyPoints = NoteTextSanitizer.cleanedList(content.keyPoints,
                                                          limit: 6,
                                                          maxLength: 240,
                                                          ocrText: input.ocr.transcript)
            let questions = NoteTextSanitizer.cleanedList(content.questions,
                                                          limit: 3,
                                                          maxLength: 200,
                                                          ocrText: input.ocr.transcript)
            var terms = sanitizedTerms(content.terms, ocrText: input.ocr.transcript)
            let metadataTerms = Set([input.sourceApp,
                                     input.displayName,
                                     input.windowTitle ?? ""]
                .filter { !$0.isEmpty }
                .map(NoteTextSanitizer.normalizeForComparison))
            terms = terms.filter { term in
                let key = NoteTextSanitizer.normalizeForComparison(term.term)
                guard !metadataTerms.contains(key) else { return false }
                return !key.contains("built-in display")
            }
            let references = NoteTextSanitizer.sanitizedReferences(
                content.references,
                ocrText: input.ocr.transcript,
                windowTitle: input.windowTitle
            )
            return .success(NoteEnrichment(title: title,
                                           summary: sanitizedSummary,
                                           keyPoints: keyPoints,
                                           terms: terms,
                                           questions: questions,
                                           tags: tags,
                                           annotationDescriptions: descriptions,
                                           references: references))
        } catch is EnrichmentTimeout {
            return .failed("The on-device model timed out.")
        } catch {
            return .failed("The on-device model could not generate a summary.")
        }
    }

    @available(macOS 26.0, *)
    static func sanitizedTerms(_ raw: [String], ocrText: String) -> [NoteTerm] {
        // The model sometimes treats the format hint as a category field and
        // returns "app: X". Recover the visible name and drop the label.
        let categoryLabels: Set<String> = [
            "app", "application", "file", "folder", "command", "tool", "concept",
            "window", "display", "process", "setting", "term", "entity",
        ]
        var seen = Set<String>()
        var result: [NoteTerm] = []

        for item in raw {
            let cleaned = NoteTextSanitizer.removingInvalidQuotations(from: item, ocrText: ocrText)
            let parts = cleaned.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: true)
            var term = (parts.first.map(String.init) ?? cleaned)
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            var detail = parts.count > 1
                ? parts[1].components(separatedBy: .whitespacesAndNewlines)
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                : ""

            let lowercasedTerm = term.lowercased()
            if categoryLabels.contains(lowercasedTerm), !detail.isEmpty {
                term = detail
                detail = ""
            }
            guard !term.isEmpty, term.count >= 2 else { continue }

            let key = NoteTextSanitizer.normalizeForComparison(term)
            guard seen.insert(key).inserted else { continue }
            result.append(NoteTerm(term: String(term.prefix(60)), detail: String(detail.prefix(200))))
            if result.count >= 6 { break }
        }
        return result
    }

    @available(macOS 26.0, *)
    private static func isLanguageSupported(_ identifier: String) -> Bool {
        let model = SystemLanguageModel.default
        let supported = Set(model.supportedLanguages.compactMap { $0.languageCode?.identifier })
        guard !supported.isEmpty else { return true }

        let code = Locale(identifier: identifier).language.languageCode?.identifier
            ?? identifier.split(separator: "-").first.map(String.init)
            ?? identifier
        return supported.contains(code)
    }

    @available(macOS 26.0, *)
    private static func makePrompt(text: String, images: [EnrichmentImage]) -> Prompt {
        Prompt {
            text
            #if OVERLAY_IMAGE_ENRICHMENT
            if #available(macOS 27.0, *) {
                for image in images {
                    "\nImage: \(image.label)\n"
                    Attachment(image.image, orientation: .up)
                }
            }
            #endif
        }
    }

    @available(macOS 26.0, *)
    private static func enrichmentImages(for input: EnrichmentInput) -> [EnrichmentImage] {
        var images: [EnrichmentImage] = []
        if let composite = input.composite {
            images.append(EnrichmentImage(label: "Full annotated screen",
                                          image: ImageUtilities.downscaled(composite,
                                                                           maxDimension: 1600)))
        }
        for annotation in input.annotations {
            guard let crop = annotation.freehandCrop else { continue }
            images.append(EnrichmentImage(label: "Freehand annotation \(annotation.id)",
                                          image: crop))
        }
        return images
    }

    // MARK: - Prompt

    private static let instructions = """
    You turn an annotated screenshot into a compact, accurate knowledge-base note.
    Ground every statement in the recognized text or the visible marks.
    Use recognized text as the only source for exact quotations. Never put invented text inside quotation marks.
    Write everything else in your own words.
    Prefer text from the annotated window; treat text from other windows as background context.
    Write a descriptive title in sentence case, a one-sentence takeaway, three to six key points, up to eight key terms with short explanations, and up to four open questions or next steps that the screen genuinely raises.
    Write each key point as a complete sentence in your own words; do not paste truncated OCR line fragments.
    For terms, use the visible name itself as the term (for example "OverlayDrawing.app: the app being tested"); never use a category label such as app, file, command, tool, or concept as the term.
    If the screen shows a book title, article or page title, document name, web address, or similar reference, list it as a reference using the exact visible wording. Never invent a title or URL.
    Return an empty list when a section has nothing useful; do not pad.
    Tags are short and lowercase. Only describe handwriting you can read confidently, and say when a mark is unclear.
    """

    @available(macOS 26.0, *)
    private static func budgetedPrompt(for input: EnrichmentInput) async -> String {
        var excerpt = transcriptExcerpt(for: input)
        var text = composePrompt(for: input, excerpt: excerpt)

        if #available(macOS 26.4, *) {
            while !excerpt.isEmpty {
                let tokens = (try? await SystemLanguageModel.default.tokenCount(for: text)) ?? 0
                if tokens <= 3500 { break }
                excerpt.removeLast()
                text = composePrompt(for: input, excerpt: excerpt)
            }
        }
        return text
    }

    /// Bounded list of `[id] text` rows for the model prompt. Primary-window
    /// text comes first so the model focuses on what the user annotated.
    /// Internal so the budget behavior can be tested without loading the model.
    static func transcriptExcerpt(for input: EnrichmentInput) -> [String] {
        let layout = NoteTextLayout.make(lines: input.ocr.lines,
                                         windowFrame: input.windowFrame,
                                         annotations: input.annotations)
        var result: [String] = []
        var characterCount = 0
        let limit = 2400

        for line in (layout.primary + layout.secondary).prefix(60) {
            let rendered = "[\(line.id)] \(line.text)"
            if characterCount + rendered.count > limit { break }
            result.append(rendered)
            characterCount += rendered.count + 1
        }
        return result
    }

    private static func composePrompt(for input: EnrichmentInput, excerpt: [String]) -> String {
        let layout = NoteTextLayout.make(lines: input.ocr.lines,
                                         windowFrame: input.windowFrame,
                                         annotations: input.annotations)
        let primaryIDs = Set(layout.primary.map(\.id))

        // The window title is useful grounding for reference detection, but the
        // capture device (app name, display) is deliberately not part of the
        // note, so it is not part of the prompt either.
        var parts: [String] = []
        if let windowTitle = input.windowTitle, !windowTitle.isEmpty {
            parts.append("Window title: \(windowTitle)")
        }

        let referencedIDs = Set(input.annotations.flatMap { annotation -> [Int] in
            var ids = annotation.lineIDs
            if let tail = annotation.tailLineID { ids.append(tail) }
            if let head = annotation.headLineID { ids.append(head) }
            return ids
        })
        let referenced = input.ocr.lines.filter { referencedIDs.contains($0.id) }
        if !referenced.isEmpty {
            parts.append("Text covered by annotations:")
            for line in referenced {
                parts.append("[\(line.id)] \(line.text)")
            }
        }

        if !input.annotations.isEmpty {
            parts.append("Annotations:")
            for annotation in input.annotations {
                var fact = "- \(annotation.id): \(annotation.kind.rawValue), \(annotation.colorLabel)"
                if let tail = annotation.tailLineID { fact += ", tail line [\(tail)]" }
                if let head = annotation.headLineID { fact += ", head line [\(head)]" }
                if !annotation.lineIDs.isEmpty {
                    fact += ", lines [\(annotation.lineIDs.map(String.init).joined(separator: ", "))]"
                }
                parts.append(fact)
            }
        }

        let primaryExcerpt = excerpt.filter { line in
            guard let id = Int(line.dropFirst().prefix { $0 != "]" }) else { return false }
            return primaryIDs.contains(id)
        }
        let secondaryExcerpt = excerpt.filter { line in
            guard let id = Int(line.dropFirst().prefix { $0 != "]" }) else { return false }
            return !primaryIDs.contains(id)
        }

        if !primaryExcerpt.isEmpty {
            parts.append("Primary text (the annotated window):")
            parts.append(contentsOf: primaryExcerpt)
        }
        if !secondaryExcerpt.isEmpty {
            parts.append("Background text from other visible windows:")
            parts.append(contentsOf: secondaryExcerpt)
        }

        parts.append("""
        Write the response as:
        - title: a descriptive sentence-case title of at most 8 words
        - summary: a one-sentence takeaway, no invented quotations
        - keyPoints: 3-6 short factual bullets, each a complete sentence in your own words; do not paste truncated OCR line fragments
        - terms: up to 6 visible terms, apps, files, commands, or concepts, formatted as "visible name: short detail"; never use a category label such as app, file, command, tool, or concept as the term
        - questions: up to 3 genuine open questions or next steps, or an empty list
        - references: up to 4 relevant titles or links visible in the text or window title, formatted as "book: exact title", "article: exact title", "document: exact name", or "web: https://..."; only include what is actually visible
        - tags: 3-6 lowercase tags
        - annotationNotes: one entry per freehand annotation, formatted as "annotation-1: description"
        """)
        return parts.joined(separator: "\n")
    }

    // MARK: - Timeout

    private struct EnrichmentTimeout: Error {}

    private static func withTimeout<T>(seconds: Double,
                                       operation: @escaping () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw EnrichmentTimeout()
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else {
                throw EnrichmentTimeout()
            }
            return result
        }
    }

    #endif
}

#if canImport(FoundationModels)
struct EnrichmentImage {
    let label: String
    let image: CGImage
}
#endif

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
private struct GeneratedNoteEnrichment {
    @Guide(description: "A descriptive, sentence-case note title of at most 8 words.")
    var title: String

    @Guide(description: "A one-sentence takeaway in your own words. Do not invent quotations.")
    var summary: String

    @Guide(description: "Three to six short factual key points grounded in the primary text, each a complete sentence in your own words.")
    var keyPoints: [String]

    @Guide(description: "Up to six visible terms, apps, files, commands, or concepts, formatted as 'visible name: short detail'. Never use a category label such as app, file, command, tool, or concept as the term.")
    var terms: [String]

    @Guide(description: "Up to three genuine open questions or next steps, or an empty list.")
    var questions: [String]

    @Guide(description: "Up to four relevant titles or links visible in the text or window title, formatted as 'book: exact title', 'article: exact title', 'document: exact name', or 'web: https://...'. Only include references you can actually read; never invent a title or URL.")
    var references: [String]

    @Guide(description: "Three to six lowercase tags.")
    var tags: [String]

    @Guide(description: "One description per freehand annotation, formatted as 'annotation-1: description'.")
    var annotationNotes: [String]
}
#endif
