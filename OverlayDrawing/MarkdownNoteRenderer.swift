import Foundation

/// Renders the deterministic Markdown note. The renderer is pure: all facts
/// arrive in already-normalized form, which keeps the note stable and testable.
enum MarkdownNoteRenderer {

    struct Input {
        let bundle: CaptureBundle
        let ocr: OCRResult
        let annotations: [Annotation]
        let enrichment: EnrichmentOutcome
        let imageRelativePath: String
        let title: String
    }

    // MARK: - Render

    static func render(_ input: Input) -> String {
        let lines = input.ocr.lines
        let lineByID = Dictionary(uniqueKeysWithValues: lines.map { ($0.id, $0) })
        let layout = NoteTextLayout.make(lines: lines,
                                         windowFrame: input.bundle.windowFrame,
                                         annotations: input.annotations)
        let tags = input.enrichment.enrichment?.tags ?? []
        let aiUsed = input.enrichment.usedAI

        var parts: [String] = []

        parts.append(frontmatter(input: input, tags: tags, aiUsed: aiUsed))
        parts.append("# \(input.title)")
        parts.append("")
        parts.append("![Annotated screen](\(input.imageRelativePath))")
        parts.append("")

        parts.append(summarySection(input: input))
        parts.append(keyPointsSection(input: input, layout: layout))
        parts.append(termsSection(input: input))
        parts.append(questionsSection(input: input))
        parts.append(highlightsSection(input: input, lineByID: lineByID))
        parts.append(annotationsSection(input: input, lineByID: lineByID))
        parts.append(referencesSection(input: input, layout: layout))
        parts.append(transcriptSection(ocr: input.ocr, layout: layout))

        return parts
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            + "\n"
    }

    // MARK: - Title

    static func resolvedTitle(ocr: OCRResult,
                              enrichment: EnrichmentOutcome,
                              windowTitle: String? = nil) -> String {
        if let rawTitle = enrichment.enrichment?.title {
            let title = rawTitle
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !title.isEmpty, isMeaningfulText(title) {
                return truncated(sentenceCased(title), limit: 80)
            }
        }

        if let firstLine = ocr.lines.map(\.text).first(where: { isMeaningfulText($0) }) {
            let collapsed = firstLine
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !collapsed.isEmpty {
                return truncated(sentenceCased(collapsed), limit: 80)
            }
        }

        if let windowTitle {
            let collapsed = windowTitle
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if isMeaningfulText(collapsed) {
                return truncated(sentenceCased(collapsed), limit: 80)
            }
        }

        return "Screen note"
    }

    /// Symbols, bullets, and single glyphs make poor note titles.
    static func isMeaningfulText(_ text: String) -> Bool {
        let alphanumerics = text.unicodeScalars.reduce(into: 0) { count, scalar in
            if CharacterSet.alphanumerics.contains(scalar) { count += 1 }
        }
        return alphanumerics >= 2
    }

    /// The model often returns an all-lowercase title. Capitalizing the first
    /// letter keeps headings readable without touching acronyms or proper nouns.
    static func sentenceCased(_ text: String) -> String {
        guard let first = text.first, first.isLetter, first.isLowercase else { return text }
        return first.uppercased() + text.dropFirst()
    }

    // MARK: - Frontmatter

    private static func frontmatter(input: Input, tags: [String], aiUsed: Bool) -> String {
        var rows: [String] = ["---"]
        rows.append("title: \(yamlQuoted(input.title))")
        rows.append("created: \(yamlQuoted(iso8601(input.bundle.createdAt)))")
        rows.append("note_type: \"knowledge\"")
        if tags.isEmpty {
            rows.append("tags: []")
        } else {
            rows.append("tags:")
            for tag in tags {
                rows.append("  - \(yamlQuoted(tag))")
            }
        }
        rows.append("generator: \"OverlayDrawing\"")
        rows.append("ai: \(yamlQuoted(aiUsed ? "on-device" : "none"))")
        rows.append("---")
        return rows.joined(separator: "\n")
    }

    static func yamlQuoted(_ value: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(value.count + 2)
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\":
                escaped += "\\\\"
            case "\"":
                escaped += "\\\""
            case "\n":
                escaped += "\\n"
            case "\r":
                escaped += "\\r"
            case "\t":
                escaped += "\\t"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    escaped += String(format: "\\u%04X", scalar.value)
                } else {
                    escaped.unicodeScalars.append(scalar)
                }
            }
        }
        return "\"\(escaped)\""
    }

    // MARK: - Summary

    private static func summarySection(input: Input) -> String {
        // The fast draft is a valid deterministic note. It deliberately has no
        // summary section so quitting before enrichment cannot leave a stale
        // "summary pending" promise in the saved file.
        if input.enrichment.isPending {
            return ""
        }
        if let enrichment = input.enrichment.enrichment {
            let summary = enrichment.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !summary.isEmpty else {
                return "## Summary\n\n_No on-device summary was generated._"
            }
            return """
            ## Summary

            _Generated on-device with Apple Intelligence._

            \(summary)
            """
        }

        let reason = input.enrichment.failureReason ?? "On-device AI is unavailable."
        return """
        ## Summary

        _On-device AI summary unavailable: \(reason)_
        """
    }

    // MARK: - Key points

    private static func keyPointsSection(input: Input, layout: NoteTextLayout) -> String {
        var blocks: [String] = ["## Key points"]

        if let enrichment = input.enrichment.enrichment, !enrichment.keyPoints.isEmpty {
            blocks.append(enrichment.keyPoints.map { "- \(inlineText($0))" }
                .joined(separator: "\n"))
            return blocks.joined(separator: "\n\n")
        }

        let points = deterministicPoints(input: input, layout: layout)
        guard !points.isEmpty else {
            blocks.append("_No key points could be extracted from the recognized text._")
            return blocks.joined(separator: "\n\n")
        }

        if !input.enrichment.usedAI && !input.enrichment.isPending {
            blocks.append("_Deterministic extract; on-device AI is off._")
        }
        blocks.append(points.map { "- \(inlineText($0))" }.joined(separator: "\n"))
        return blocks.joined(separator: "\n\n")
    }

    private static func deterministicPoints(input: Input, layout: NoteTextLayout) -> [String] {
        let annotatedIDs = Set(input.annotations.flatMap(\.lineIDs))
        var seen = Set<String>()
        var points: [String] = []

        func add(_ text: String) {
            let collapsed = inlineText(text)
            guard collapsed.count >= 3, isMeaningfulText(collapsed) else { return }
            let key = NoteTextSanitizer.normalizeForComparison(collapsed)
            guard seen.insert(key).inserted else { return }
            points.append(truncated(collapsed, limit: 180))
        }

        for line in layout.primary where annotatedIDs.contains(line.id) {
            add(line.text)
            if points.count >= 5 { break }
        }
        if points.count < 5 {
            for line in layout.primary {
                add(line.text)
                if points.count >= 5 { break }
            }
        }
        if points.isEmpty {
            for line in layout.secondary {
                add(line.text)
                if points.count >= 5 { break }
            }
        }
        return Array(points.prefix(5))
    }

    // MARK: - Terms

    private static func termsSection(input: Input) -> String {
        guard let enrichment = input.enrichment.enrichment,
              !enrichment.terms.isEmpty
        else { return "" }

        var rows: [String] = ["## Terms & entities"]
        for term in enrichment.terms {
            let name = inlineText(term.term)
            guard !name.isEmpty else { continue }
            let detail = term.detail.trimmingCharacters(in: .whitespacesAndNewlines)
            if detail.isEmpty {
                rows.append("- **\(name)**")
            } else {
                rows.append("- **\(name)** — \(inlineText(detail))")
            }
        }
        return rows.count > 1 ? rows.joined(separator: "\n") : ""
    }

    // MARK: - References

    /// Relevant material the note points back to. This replaces the old
    /// app/display "Source" block: a book title, article/page title, document
    /// name, URL, or file path is useful; which display was captured is not.
    private static func referencesSection(input: Input, layout: NoteTextLayout) -> String {
        let text = layout.all.map(\.text).joined(separator: "\n")
        let detected = NoteTextSanitizer.detectedReferences(in: text)
        let modelReferences = input.enrichment.enrichment?.references ?? []
        let references = mergedReferences(modelReferences + detected)
        guard !references.isEmpty else { return "" }

        var rows: [String] = ["## References"]
        for reference in references {
            let label = referenceLabel(reference.kind)
            switch reference.kind {
            case .web:
                let url = reference.url ?? reference.title
                rows.append("- **\(label):** [\(inlineText(reference.title))](\(url))")
            case .file:
                rows.append("- **\(label):** `\(reference.title)`")
            default:
                rows.append("- **\(label):** \(inlineText(reference.title))")
            }
        }
        return rows.joined(separator: "\n")
    }

    private static func mergedReferences(_ references: [NoteReference]) -> [NoteReference] {
        var seen = Set<String>()
        var result: [NoteReference] = []
        for reference in references {
            let normalized = NoteTextSanitizer.normalizeForComparison(
                reference.url ?? reference.title
            )
            let key = reference.kind == .web ? "web:\(normalized)" : normalized
            guard !normalized.isEmpty, seen.insert(key).inserted else { continue }
            result.append(reference)
            if result.count >= 8 { break }
        }
        return result
    }

    private static func referenceLabel(_ kind: NoteReference.Kind) -> String {
        switch kind {
        case .book: return "Book"
        case .article: return "Article"
        case .document: return "Document"
        case .web: return "Web"
        case .file: return "File"
        case .related: return "Related"
        }
    }

    // MARK: - Questions

    private static func questionsSection(input: Input) -> String {
        guard let questions = input.enrichment.enrichment?.questions,
              !questions.isEmpty else { return "" }

        var blocks: [String] = ["## Open questions"]
        blocks.append(questions.map { "- \(inlineText($0))" }.joined(separator: "\n"))
        return blocks.joined(separator: "\n\n")
    }

    // MARK: - Highlights

    private static func highlightsSection(input: Input, lineByID: [Int: OCRLine]) -> String {
        let highlightAnnotations = input.annotations.filter { $0.kind == .highlight }
        let passages = AnnotationBuilder.highlightPassages(annotations: input.annotations,
                                                           lines: input.ocr.lines)

        var blocks: [String] = ["## Highlights"]
        if passages.isEmpty {
            if highlightAnnotations.isEmpty {
                blocks.append("_No highlights were drawn._")
            } else {
                for annotation in highlightAnnotations {
                    blocks.append("- Highlighted region without recognized text (\(annotation.colorLabel)).")
                }
            }
            return blocks.joined(separator: "\n\n")
        }

        let colors = highlightColors(annotations: highlightAnnotations, lineByID: lineByID)
        for (index, passage) in passages.enumerated() {
            let quoted = passage
                .map { "> \($0.text)" }
                .joined(separator: "\n")
            blocks.append(quoted)
            if index == 0, !colors.isEmpty {
                blocks.append("_Highlight color: \(colors.joined(separator: ", "))._")
            }
        }
        return blocks.joined(separator: "\n\n")
    }

    private static func highlightColors(annotations: [Annotation],
                                        lineByID: [Int: OCRLine]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for annotation in annotations where !annotation.lineIDs.isEmpty {
            let label = annotation.colorLabel
            if seen.insert(label).inserted {
                result.append(label)
            }
        }
        return result
    }

    // MARK: - Annotations

    private static func annotationsSection(input: Input, lineByID: [Int: OCRLine]) -> String {
        let annotations = input.annotations.filter { $0.kind != .highlight }
        guard !annotations.isEmpty else {
            return "## Annotations\n\n_No shapes or freehand marks were drawn._"
        }

        let descriptions = input.enrichment.enrichment?.annotationDescriptions ?? [:]
        var rows: [String] = ["## Annotations"]

        for annotation in annotations {
            var row = "- **\(kindLabel(annotation.kind))** (\(annotation.colorLabel))"
            let matched = annotation.lineIDs.compactMap { lineByID[$0] }

            switch annotation.kind {
            case .box:
                row += matched.isEmpty
                    ? ": encloses an unlabeled region."
                    : ": encloses \(matched.count) recognized line\(matched.count == 1 ? "" : "s")."
            case .circle:
                row += matched.isEmpty
                    ? ": circles an unlabeled region."
                    : ": circles \(matched.count) recognized line\(matched.count == 1 ? "" : "s")."
            case .underline:
                row += matched.isEmpty
                    ? ": underlines an unlabeled region."
                    : ": underlines the following text."
            case .arrow:
                row += arrowDescription(annotation: annotation, lineByID: lineByID)
            case .freehand:
                if let detail = annotation.detail, !detail.isEmpty {
                    row += ": \(detail)."
                } else {
                    row += ": freehand mark."
                }
            case .highlight:
                break
            }

            if !matched.isEmpty, annotation.kind != .arrow {
                let quoted = matched
                    .map { "  > \($0.text)" }
                    .joined(separator: "\n")
                row += "\n" + quoted
            }

            if annotation.kind == .arrow {
                if let tail = annotation.tailLineID.flatMap({ lineByID[$0] }) {
                    row += "\n  > from: \(tail.text)"
                }
                if let head = annotation.headLineID.flatMap({ lineByID[$0] }),
                   annotation.headLineID != annotation.tailLineID {
                    row += "\n  >\n  > to: \(head.text)"
                }
            }

            if let aiDescription = descriptions[annotation.id], !aiDescription.isEmpty {
                row += "\n  _AI (on-device): \(aiDescription)_"
            }

            rows.append(row)
        }

        return rows.joined(separator: "\n\n")
    }

    private static func arrowDescription(annotation: Annotation,
                                         lineByID: [Int: OCRLine]) -> String {
        let tail = annotation.tailLineID.flatMap { lineByID[$0] }
        let head = annotation.headLineID.flatMap { lineByID[$0] }
        if let tail, let head, tail.id != head.id {
            return ": points from line \(tail.id) to line \(head.id)."
        }
        if tail != nil {
            return ": points away from line \(tail!.id)."
        }
        if head != nil {
            return ": points to line \(head!.id)."
        }
        return ": connects two unlabeled regions."
    }

    private static func kindLabel(_ kind: AnnotationKind) -> String {
        switch kind {
        case .highlight: return "Highlight"
        case .box: return "Rectangle"
        case .circle: return "Circle"
        case .arrow: return "Arrow"
        case .underline: return "Underline"
        case .freehand: return "Freehand"
        }
    }

    // MARK: - Transcript

    private static func transcriptSection(ocr: OCRResult, layout: NoteTextLayout) -> String {
        let primary = layout.primary
        let secondary = layout.secondary
        let total = primary.count + secondary.count
        let countText = "\(total) line\(total == 1 ? "" : "s")"
        let summary = secondary.isEmpty
            ? "OCR transcript (\(countText))"
            : "OCR transcript (\(countText) · \(primary.count) in the annotated window)"
        let header = "<details>\n<summary>\(summary)</summary>"

        let notice: String
        var bodyParts: [String] = []

        if let failure = ocr.failureMessage {
            notice = "_Text extraction was unavailable._"
            bodyParts.append(failure)
        } else if total == 0 {
            notice = "_No text was recognized on this screen._"
        } else {
            notice = "_Recognized text in reading order; exact duplicate lines are collapsed._"

            if !primary.isEmpty {
                let label = secondary.isEmpty ? "" : "**Annotated window**\n\n"
                let text = htmlEscaped(primary.map(\.text).joined(separator: "\n"))
                bodyParts.append(label + "<pre>\n\(text)\n</pre>")
            }
            if !secondary.isEmpty {
                let text = htmlEscaped(secondary.map(\.text).joined(separator: "\n"))
                bodyParts.append("**Other visible windows**\n\n<pre>\n\(text)\n</pre>")
            }
        }

        var pieces = [header, notice]
        pieces.append(contentsOf: bodyParts)
        pieces.append("</details>")
        return pieces.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func htmlEscaped(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: - Helpers

    static func iso8601(_ date: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime, .withColonSeparatorInTimeZone]
        return formatter.string(from: date)
    }

    private static func inlineText(_ text: String) -> String {
        let collapsed = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.isEmpty ? "—" : collapsed
    }

    private static func truncated(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let end = text.index(text.startIndex, offsetBy: limit)
        return String(text[..<end]).trimmingCharacters(in: .whitespaces) + "…"
    }
}
