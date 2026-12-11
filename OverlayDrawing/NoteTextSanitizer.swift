import Foundation

/// Validation helpers that keep model-authored prose honest. Quoted text is
/// only allowed when it appears verbatim in the OCR transcript.
enum NoteTextSanitizer {

    static func normalizeForComparison(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Removes any quoted span that does not appear in the OCR transcript.
    /// Removing the whole span is deliberate: a fabricated quotation is worse
    /// than a slightly shorter summary.
    static func removingInvalidQuotations(from text: String, ocrText: String) -> String {
        let normalizedOCR = normalizeForComparison(ocrText)
        guard !text.isEmpty else { return "" }

        let pattern = #"["“”«»]([^"“”«»\n]{1,400})["“”«»]"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return text
        }

        let nsText = text as NSString
        let matches = regex.matches(in: text, options: [],
                                    range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }

        let output = NSMutableString(string: text)
        var removedAny = false
        for match in matches.reversed() {
            guard match.numberOfRanges >= 2 else { continue }
            let inner = nsText.substring(with: match.range(at: 1))
            let normalizedInner = normalizeForComparison(inner)
            let isKnown = !normalizedInner.isEmpty && normalizedOCR.contains(normalizedInner)
            if !isKnown {
                output.replaceCharacters(in: match.range, with: "")
                removedAny = true
            }
        }

        // Only tidy spacing when a span was actually removed. Preserving the
        // original spacing of a valid quotation keeps it verbatim for copying.
        var result = String(output)
        if removedAny {
            while result.contains("  ") {
                result = result.replacingOccurrences(of: "  ", with: " ")
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Removes unreliable quotations and bounds each item, preserving order and
    /// dropping duplicates. Used for model-authored key points, questions, and
    /// term explanations.
    static func cleanedList(_ items: [String],
                            limit: Int,
                            maxLength: Int,
                            ocrText: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []

        for item in items {
            var value = removingInvalidQuotations(from: item, ocrText: ocrText)
            value = value
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            guard !value.isEmpty else { continue }

            if value.count > maxLength {
                value = String(value.prefix(maxLength))
                    .trimmingCharacters(in: .whitespaces) + "…"
            }
            guard value.count >= 3 else { continue }

            let key = normalizeForComparison(value)
            guard seen.insert(key).inserted else { continue }
            result.append(value)
            if result.count >= limit { break }
        }
        return result
    }

    // MARK: - References

    /// Model-proposed book/article/document titles and URLs survive only when
    /// the value can be found in the OCR text or the source window title. This
    /// keeps references grounded without asking the model to transcribe.
    static func sanitizedReferences(_ raw: [String],
                                    ocrText: String,
                                    windowTitle: String?) -> [NoteReference] {
        let context = normalizeForComparison(
            [ocrText, windowTitle ?? ""].joined(separator: "\n")
        )
        guard !context.isEmpty else { return [] }

        var seen = Set<String>()
        var result: [NoteReference] = []

        for item in raw {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            // A bare URL contains colons of its own ("https://…"), so it must
            // be treated as a whole value rather than split into kind/value.
            let looksLikeBareURL = trimmed.lowercased().hasPrefix("http")
            let parts = looksLikeBareURL
                ? []
                : trimmed.split(separator: ":",
                                maxSplits: 1,
                                omittingEmptySubsequences: true)
            let rawKind = parts.count > 1 ? String(parts[0]) : ""
            let rawValue = parts.count > 1 ? String(parts[1]) : trimmed
            let value = collapsedWhitespace(rawValue)
            guard value.count >= 2 else { continue }

            let kind = referenceKind(rawKind, value: value)
            if kind == .web {
                let candidate = trimmedWebValue(value)
                guard let url = normalizedURL(candidate),
                      context.contains(normalizeForComparison(url))
                        || context.contains(normalizeForComparison(candidate))
                else { continue }
                let key = "web:" + normalizeForComparison(url)
                guard seen.insert(key).inserted else { continue }
                result.append(NoteReference(kind: .web, title: url, url: url))
            } else {
                var title = value.trimmingCharacters(
                    in: CharacterSet(charactersIn: " .,;:!?()[]{}\"'")
                )
                title = repairedReferenceTitle(title, context: context)
                let key = kind.rawValue + ":" + normalizeForComparison(title)
                guard title.count >= 2,
                      isTitleLikeReference(title),
                      context.contains(normalizeForComparison(title)),
                      seen.insert(key).inserted
                else { continue }
                result.append(NoteReference(kind: kind, title: title))
            }

            if result.count >= 4 { break }
        }
        return result
    }

    /// High-value anchors that can be found without a model: URLs and file
    /// paths. They are rendered in a References section, not as terms.
    static func detectedReferences(in text: String) -> [NoteReference] {
        var seen = Set<String>()
        var result: [NoteReference] = []

        let urlPattern = #"https?://[^\s<>()\[\]{}"']+"#
        if let regex = try? NSRegularExpression(pattern: urlPattern) {
            let nsText = text as NSString
            for match in regex.matches(in: text,
                                       range: NSRange(location: 0, length: nsText.length)) {
                let candidate = trimmedWebValue(nsText.substring(with: match.range))
                guard let url = normalizedURL(candidate) else { continue }
                let key = "web:" + normalizeForComparison(url)
                guard seen.insert(key).inserted else { continue }
                result.append(NoteReference(kind: .web, title: url, url: url))
                if result.count >= 8 { return result }
            }
        }

        let pathPattern = #"(?<![A-Za-z0-9.:/])(?:~/|/)(?:[A-Za-z0-9._\-]+/)*[A-Za-z0-9._\-]+"#
        if let regex = try? NSRegularExpression(pattern: pathPattern) {
            let nsText = text as NSString
            for match in regex.matches(in: text,
                                       range: NSRange(location: 0, length: nsText.length)) {
                let value = nsText.substring(with: match.range)
                    .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)]}\"'"))
                guard value.count >= 3 else { continue }
                let key = "file:" + value
                guard seen.insert(key).inserted else { continue }
                result.append(NoteReference(kind: .file, title: value))
                if result.count >= 8 { return result }
            }
        }
        return result
    }

    /// Browser tabs and dense OCR often truncate a title with a trailing
    /// "… - R" fragment. If the visible prefix is present in the transcript,
    /// drop the fragment instead of rejecting an otherwise useful reference.
    private static func repairedReferenceTitle(_ title: String, context: String) -> String {
        guard let range = title.range(of: #"\s[-–—]\s\S{1,2}$"#,
                                      options: .regularExpression)
        else { return title }
        let prefix = String(title[..<range.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard prefix.count >= 3,
              context.contains(normalizeForComparison(prefix))
        else { return title }
        return prefix
    }

    /// Truncated OCR fragments make poor references even when the model found
    /// them in the transcript. Reject obvious fragments (unbalanced brackets,
    /// trailing ellipses, sentence punctuation) while keeping genuine titles.
    private static func isTitleLikeReference(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (3...120).contains(trimmed.count) else { return false }
        guard !trimmed.hasSuffix("..."), !trimmed.hasSuffix("…") else { return false }
        guard trimmed.range(of: #"[.,;:]$"#, options: .regularExpression) == nil else {
            return false
        }
        guard trimmed.range(of: #"\s[-–—]\s\S{1,2}$"#,
                           options: .regularExpression) == nil else {
            return false
        }

        let pairs: [(Character, Character)] = [("(", ")"), ("[", "]"), ("{", "}")]
        for (open, close) in pairs {
            let openCount = trimmed.filter { $0 == open }.count
            let closeCount = trimmed.filter { $0 == close }.count
            guard openCount == closeCount else { return false }
        }

        let alphanumerics = trimmed.unicodeScalars.reduce(into: 0) { count, scalar in
            if CharacterSet.alphanumerics.contains(scalar) { count += 1 }
        }
        return alphanumerics >= 3
    }

    private static func referenceKind(_ rawLabel: String,
                                      value: String) -> NoteReference.Kind {
        let label = rawLabel
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        if label.contains("book") || label.contains("ebook") { return .book }
        if label.contains("article") || label.contains("paper")
            || label.contains("page") || label.contains("post")
            || label.contains("blog") || label.contains("story") {
            return .article
        }
        if label.contains("file") || label.contains("folder")
            || label.contains("path") {
            return .file
        }
        if label.contains("document") || label.contains("doc")
            || label.contains("note") || label.contains("pdf") {
            return .document
        }
        if label.contains("web") || label.contains("url") || label.contains("link")
            || value.lowercased().hasPrefix("http") {
            return .web
        }
        return .related
    }

    private static func collapsedWhitespace(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func trimmedWebValue(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "<>()[]{}\"'.,;:!?"))
    }

    private static func normalizedURL(_ value: String) -> String? {
        var candidate = trimmedWebValue(value)
        guard !candidate.isEmpty else { return nil }
        if !candidate.lowercased().hasPrefix("http") {
            candidate = "https://" + candidate
        }
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty
        else { return nil }
        return url.absoluteString
    }

    static func sanitizedTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []

        for tag in tags {
            var value = tag
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .replacingOccurrences(of: "_", with: "-")

            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
            value = String(value.unicodeScalars.map { scalar -> Character in
                allowed.contains(scalar) ? Character(String(scalar)) : "-"
            })

            while value.contains("--") {
                value = value.replacingOccurrences(of: "--", with: "-")
            }
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            if value.count > 30 {
                value = String(value.prefix(30)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            }
            guard !value.isEmpty, !seen.contains(value) else { continue }
            seen.insert(value)
            result.append(value)
            if result.count == 8 { break }
        }

        return result
    }
}
