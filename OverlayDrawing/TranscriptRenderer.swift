import Foundation

/// Renders the standalone Markdown transcript. Pure: all facts arrive already
/// normalized, which keeps the output stable and testable. Recognized speech is
/// the only source of transcript text — nothing is summarized or rewritten.
enum TranscriptRenderer {

    static let generator = "OverlayDrawing"
    static let baseSlugSuffix = "audio-transcript"

    struct Input {
        let session: TranscriptSession
        let title: String
        let createdAt: Date
        let timeZone: TimeZone

        init(session: TranscriptSession,
             title: String = "Audio transcript",
             createdAt: Date? = nil,
             timeZone: TimeZone = .autoupdatingCurrent) {
            self.session = session
            self.title = title
            self.createdAt = createdAt ?? session.startedAt
            self.timeZone = timeZone
        }
    }

    // MARK: - Naming

    /// `<local timestamp>-audio-transcript`, without a file extension.
    static func baseStem(createdAt: Date,
                         timeZone: TimeZone = .autoupdatingCurrent) -> String {
        "\(NoteSlug.timestampPrefix(createdAt, timeZone: timeZone))-\(baseSlugSuffix)"
    }

    // MARK: - Render

    static func render(_ input: Input) -> String {
        var parts: [String] = []
        parts.append(frontmatter(input: input))
        parts.append("# \(inlineText(input.title))")
        parts.append("_Recorded and transcribed on this Mac. Audio never left the device._")
        parts.append(metadataSummary(session: input.session))

        if !input.session.missingSources.isEmpty {
            let names = input.session.missingSources.map(\.label).joined(separator: ", ")
            parts.append("_Not captured: \(names). Check the matching permission or audio device._")
        }

        parts.append(transcriptSection(session: input.session))

        return parts
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            + "\n"
    }

    // MARK: - Frontmatter

    private static func frontmatter(input: Input) -> String {
        var rows: [String] = ["---"]
        rows.append("title: \(MarkdownNoteRenderer.yamlQuoted(input.title))")
        rows.append("created: \(MarkdownNoteRenderer.yamlQuoted(MarkdownNoteRenderer.iso8601(input.createdAt, timeZone: input.timeZone)))")
        rows.append("note_type: \"transcript\"")
        rows.append("duration: \(MarkdownNoteRenderer.yamlQuoted(TranscriptDuration.clock(input.session.duration)))")
        rows.append("duration_seconds: \(Int(input.session.duration.rounded()))")
        if let language = input.session.languageIdentifier, !language.isEmpty {
            rows.append("language: \(MarkdownNoteRenderer.yamlQuoted(language))")
        }
        rows.append("sources:")
        if input.session.capturedSources.isEmpty {
            rows.append("  []")
        } else {
            for source in input.session.capturedSources {
                rows.append("  - \(MarkdownNoteRenderer.yamlQuoted(source.label))")
            }
        }
        if !input.session.missingSources.isEmpty {
            rows.append("missing_sources:")
            for source in input.session.missingSources {
                rows.append("  - \(MarkdownNoteRenderer.yamlQuoted(source.label))")
            }
        }
        rows.append("generator: \(MarkdownNoteRenderer.yamlQuoted(generator))")
        rows.append("transcription: \"on-device\"")
        rows.append("---")
        return rows.joined(separator: "\n")
    }

    private static func metadataSummary(session: TranscriptSession) -> String {
        let duration = TranscriptDuration.spoken(session.duration)
        let sources = session.capturedSources.isEmpty
            ? "no audio sources"
            : session.capturedSources.map(\.label).joined(separator: ", ")
        return "**Duration:** \(duration) · **Sources:** \(sources)"
    }

    // MARK: - Body

    private static func transcriptSection(session: TranscriptSession) -> String {
        var blocks: [String] = ["## Transcript"]

        let entries = session.entries.filter { !$0.trimmedText.isEmpty }
        guard !entries.isEmpty else {
            blocks.append("_No speech was detected in this recording._")
            return blocks.joined(separator: "\n\n")
        }

        for entry in entries {
            let text = inlineText(entry.trimmedText)
            blocks.append("- **[\(entry.clockText)] \(entry.source.label):** \(text)")
        }
        return blocks.joined(separator: "\n")
    }

    // MARK: - Helpers

    private static func inlineText(_ text: String) -> String {
        let collapsed = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.isEmpty ? "—" : MarkdownNoteRenderer.htmlEscaped(collapsed)
    }
}
