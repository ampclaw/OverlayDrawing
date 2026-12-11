import AppKit
import XCTest

final class MarkdownRenderingTests: XCTestCase {

    // MARK: - Escaping

    func testYAMLQuotesEscapeSpecialCharacters() {
        XCTAssertEqual(MarkdownNoteRenderer.yamlQuoted("a: b # c"), "\"a: b # c\"")
        XCTAssertEqual(MarkdownNoteRenderer.yamlQuoted("say \"hi\""), "\"say \\\"hi\\\"\"")
        XCTAssertEqual(MarkdownNoteRenderer.yamlQuoted("line\nbreak"), "\"line\\nbreak\"")
        XCTAssertEqual(MarkdownNoteRenderer.yamlQuoted("back\\slash"), "\"back\\\\slash\"")
    }

    func testHTMLEscapingProtectsTranscript() {
        XCTAssertEqual(MarkdownNoteRenderer.htmlEscaped("<script>&</details>"),
                       "&lt;script&gt;&amp;&lt;/details&gt;")
    }

    func testISO8601UsesOffset() {
        XCTAssertEqual(MarkdownNoteRenderer.iso8601(TestFixtures.date(), timeZone: TestFixtures.utc),
                       "2025-12-06T05:46:40Z")
    }

    // MARK: - Full note

    func testFullNoteContainsRequiredSections() {
        let lines = [
            TestFixtures.line(0, "First line: exact", y: 0.80),
            TestFixtures.line(1, "Second line with \"quotes\"", y: 0.75),
            TestFixtures.line(2, "Boxed term", x: 0.2, y: 0.55),
            TestFixtures.line(3, "Arrow target", x: 0.5, y: 0.30),
            TestFixtures.line(4, "</details><script>alert(1)</script>", y: 0.10),
        ]
        let ocr = OCRResult(lines: lines,
                            dominantLanguage: "en",
                            usedAccurateFallback: false,
                            failureMessage: nil)
        let annotations = [
            TestFixtures.annotation("a1", kind: .highlight,
                                    bounds: CGRect(x: 0.1, y: 0.74, width: 0.6, height: 0.11),
                                    lineIDs: [0, 1]),
            TestFixtures.annotation("a2", kind: .box,
                                    bounds: CGRect(x: 0.15, y: 0.5, width: 0.4, height: 0.12),
                                    lineIDs: [2]),
            TestFixtures.annotation("a3", kind: .arrow,
                                    bounds: CGRect(x: 0.2, y: 0.3, width: 0.3, height: 0.3),
                                    lineIDs: [2, 3], tail: 2, head: 3),
            TestFixtures.annotation("a4", kind: .underline,
                                    bounds: CGRect(x: 0.1, y: 0.71, width: 0.5, height: 0.01),
                                    lineIDs: [1]),
            TestFixtures.annotation("a5", kind: .freehand,
                                    bounds: CGRect(x: 0.7, y: 0.2, width: 0.2, height: 0.2),
                                    detail: "Freehand mark"),
        ]
        let enrichment = EnrichmentOutcome.success(NoteEnrichment(
            title: "Swift: \"Tasks\"",
            summary: "The screen explains concurrency and tasks.",
            tags: ["swift", "concurrency"],
            annotationDescriptions: ["a5": "An arrow-like scribble"]
        ))

        let markdown = MarkdownNoteRenderer.render(.init(
            bundle: TestFixtures.bundle(),
            ocr: ocr,
            annotations: annotations,
            enrichment: enrichment,
            imageRelativePath: "assets/2025-12-06-0546-swift-tasks.png",
            title: MarkdownNoteRenderer.resolvedTitle(ocr: ocr, enrichment: enrichment)
        ))

        XCTAssertTrue(markdown.contains("title: \"Swift: \\\"Tasks\\\"\""))
        XCTAssertFalse(markdown.contains("window:"))
        XCTAssertFalse(markdown.contains("display:"))
        XCTAssertFalse(markdown.contains("source:"))
        XCTAssertTrue(markdown.contains("tags:"))
        XCTAssertTrue(markdown.contains("  - \"swift\""))
        XCTAssertTrue(markdown.contains("ai: \"on-device\""))
        XCTAssertTrue(markdown.contains("# Swift: \"Tasks\""))
        XCTAssertTrue(markdown.contains("![Annotated screen](assets/2025-12-06-0546-swift-tasks.png)"))

        XCTAssertTrue(markdown.contains("Generated on-device with Apple Intelligence."))
        XCTAssertTrue(markdown.contains("> First line: exact"))
        XCTAssertTrue(markdown.contains("> Second line with \"quotes\""))
        XCTAssertTrue(markdown.contains("**Rectangle** (Red)"))
        XCTAssertTrue(markdown.contains("**Arrow** (Red)"))
        XCTAssertTrue(markdown.contains("from: Boxed term"))
        XCTAssertTrue(markdown.contains("to: Arrow target"))
        XCTAssertTrue(markdown.contains("**Underline** (Red)"))
        XCTAssertTrue(markdown.contains("_AI (on-device): An arrow-like scribble_"))
        XCTAssertFalse(markdown.contains("## Source"))
        XCTAssertTrue(markdown.contains("## Key points"))
        XCTAssertTrue(markdown.contains("OCR transcript (5 lines · 4 in the annotated window)"))
        XCTAssertTrue(markdown.contains("**Annotated window**"))
        XCTAssertTrue(markdown.contains("**Other visible windows**"))

        // The transcript must be escaped and there must be exactly one real
        // closing tag, owned by the details block.
        XCTAssertTrue(markdown.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        let closingTags = markdown.components(separatedBy: "</details>").count - 1
        XCTAssertEqual(closingTags, 1)
    }

    func testFallbackNoteWithoutAI() {
        let lines = [TestFixtures.line(0, "Only exact text", y: 0.5)]
        let ocr = OCRResult(lines: lines,
                            dominantLanguage: nil,
                            usedAccurateFallback: false,
                            failureMessage: nil)
        let annotations = [
            TestFixtures.annotation("a1", kind: .highlight,
                                    lineIDs: [0]),
        ]
        let markdown = MarkdownNoteRenderer.render(.init(
            bundle: TestFixtures.bundle(windowTitle: nil),
            ocr: ocr,
            annotations: annotations,
            enrichment: .unavailable("Apple Intelligence is turned off."),
            imageRelativePath: "assets/note.png",
            title: "Screen note"
        ))

        XCTAssertTrue(markdown.contains("ai: \"none\""))
        XCTAssertTrue(markdown.contains("_On-device AI summary unavailable: Apple Intelligence is turned off._"))
        XCTAssertTrue(markdown.contains("> Only exact text"))
        XCTAssertTrue(markdown.contains("## Annotations"))
        XCTAssertTrue(markdown.contains("_No shapes or freehand marks were drawn._"))
        XCTAssertFalse(markdown.contains("Generated on-device with Apple Intelligence."))
    }

    func testNoTextNoticeAndUnevenLineCounts() {
        let ocr = OCRResult(lines: [],
                            dominantLanguage: nil,
                            usedAccurateFallback: false,
                            failureMessage: nil)
        let markdown = MarkdownNoteRenderer.render(.init(
            bundle: TestFixtures.bundle(),
            ocr: ocr,
            annotations: [],
            enrichment: .unavailable("Unavailable"),
            imageRelativePath: "assets/note.png",
            title: "Screen note"
        ))

        XCTAssertTrue(markdown.contains("OCR transcript (0 lines)"))
        XCTAssertTrue(markdown.contains("_No text was recognized on this screen._"))
        XCTAssertTrue(markdown.contains("_No highlights were drawn._"))
        XCTAssertTrue(markdown.contains("_No shapes or freehand marks were drawn._"))
    }

    func testOCRFailureStillRendersNote() {
        let ocr = OCRResult(lines: [],
                            dominantLanguage: nil,
                            usedAccurateFallback: false,
                            failureMessage: "Text recognition failed.")
        let markdown = MarkdownNoteRenderer.render(.init(
            bundle: TestFixtures.bundle(),
            ocr: ocr,
            annotations: [],
            enrichment: .unavailable("Unavailable"),
            imageRelativePath: "assets/note.png",
            title: "Screen note"
        ))
        XCTAssertTrue(markdown.contains("_Text extraction was unavailable._"))
        XCTAssertTrue(markdown.contains("Text recognition failed."))
    }

    // MARK: - Titles

    func testTitleFallsBackToFirstOCRLine() {
        let ocr = OCRResult(lines: [TestFixtures.line(0, "  A very long first line that should become the title  ")],
                            dominantLanguage: nil,
                            usedAccurateFallback: false,
                            failureMessage: nil)
        let title = MarkdownNoteRenderer.resolvedTitle(ocr: ocr,
                                                       enrichment: .unavailable("no"))
        XCTAssertEqual(title, "A very long first line that should become the title")
    }

    func testTitleUsesAITitleWhenPresent() {
        let enrichment = EnrichmentOutcome.success(NoteEnrichment(title: "AI Title",
                                                                  summary: "S",
                                                                  tags: [],
                                                                  annotationDescriptions: [:]))
        let title = MarkdownNoteRenderer.resolvedTitle(ocr: .empty, enrichment: enrichment)
        XCTAssertEqual(title, "AI Title")
    }

    func testTitleIsSentenceCased() {
        let enrichment = EnrichmentOutcome.success(NoteEnrichment(title: "finder window list",
                                                                  summary: "S",
                                                                  tags: [],
                                                                  annotationDescriptions: [:]))
        let title = MarkdownNoteRenderer.resolvedTitle(ocr: .empty, enrichment: enrichment)
        XCTAssertEqual(title, "Finder window list")
    }

    func testTitleSkipsSymbolOnlyLines() {
        let ocr = OCRResult(lines: [
            TestFixtures.line(0, "•", y: 0.9),
            TestFixtures.line(1, "凶", y: 0.8),
            TestFixtures.line(2, "Applications", y: 0.7),
        ], dominantLanguage: nil, usedAccurateFallback: false, failureMessage: nil)
        let title = MarkdownNoteRenderer.resolvedTitle(ocr: ocr, enrichment: .unavailable("off"))
        XCTAssertEqual(title, "Applications")
    }

    func testTitleFallsBackToWindowTitle() {
        let ocr = OCRResult(lines: [TestFixtures.line(0, "•", y: 0.9)],
                            dominantLanguage: nil,
                            usedAccurateFallback: false,
                            failureMessage: nil)
        let title = MarkdownNoteRenderer.resolvedTitle(ocr: ocr,
                                                       enrichment: .unavailable("off"),
                                                       windowTitle: "Applications")
        XCTAssertEqual(title, "Applications")
    }

    // MARK: - Knowledge sections

    func testKnowledgeSectionsRenderFromEnrichment() {
        let markdown = MarkdownNoteRenderer.render(.init(
            bundle: TestFixtures.bundle(),
            ocr: .empty,
            annotations: [],
            enrichment: .success(NoteEnrichment(
                title: "finder window list",
                summary: "The Applications folder lists installed apps.",
                keyPoints: ["Okta Verify and Ollama are installed."],
                terms: [NoteTerm(term: "Okta Verify", detail: "an installed app")],
                questions: ["Which apps are unused?"],
                tags: ["finder"],
                annotationDescriptions: [:]
            )),
            imageRelativePath: "assets/note.png",
            title: "Finder window list"
        ))

        XCTAssertTrue(markdown.contains("# Finder window list"))
        XCTAssertTrue(markdown.contains("## Key points"))
        XCTAssertTrue(markdown.contains("- Okta Verify and Ollama are installed."))
        XCTAssertTrue(markdown.contains("## Terms & entities"))
        XCTAssertTrue(markdown.contains("**Okta Verify** — an installed app"))
        XCTAssertTrue(markdown.contains("## Open questions"))
        XCTAssertTrue(markdown.contains("- Which apps are unused?"))
    }

    func testPrimaryWindowSeparatesBackgroundText() {
        let lines = [
            TestFixtures.line(0, "Left primary", x: 0.05, y: 0.8, width: 0.2),
            TestFixtures.line(1, "Right background", x: 0.7, y: 0.8, width: 0.2),
        ]
        let ocr = OCRResult(lines: lines,
                            dominantLanguage: "en",
                            usedAccurateFallback: true,
                            failureMessage: nil)
        let markdown = MarkdownNoteRenderer.render(.init(
            bundle: TestFixtures.bundle(windowFrame: CGRect(x: 0, y: 0, width: 0.5, height: 1)),
            ocr: ocr,
            annotations: [],
            enrichment: .unavailable("off"),
            imageRelativePath: "assets/note.png",
            title: "Screen note"
        ))

        XCTAssertTrue(markdown.contains("1 in the annotated window"))
        XCTAssertTrue(markdown.contains("**Annotated window**"))
        XCTAssertTrue(markdown.contains("**Other visible windows**"))
    }

    func testDeterministicKeyPointsPreferAnnotatedLines() {
        let lines = [
            TestFixtures.line(0, "Background line", x: 0.7, y: 0.8, width: 0.2),
            TestFixtures.line(1, "Annotated line", x: 0.1, y: 0.5, width: 0.2),
        ]
        let ocr = OCRResult(lines: lines,
                            dominantLanguage: "en",
                            usedAccurateFallback: true,
                            failureMessage: nil)
        let annotations = [
            TestFixtures.annotation("a1", kind: .highlight,
                                    bounds: CGRect(x: 0.05, y: 0.45, width: 0.3, height: 0.1),
                                    lineIDs: [1]),
        ]
        let markdown = MarkdownNoteRenderer.render(.init(
            bundle: TestFixtures.bundle(windowFrame: CGRect(x: 0, y: 0, width: 0.5, height: 1)),
            ocr: ocr,
            annotations: annotations,
            enrichment: .unavailable("off"),
            imageRelativePath: "assets/note.png",
            title: "Screen note"
        ))

        XCTAssertTrue(markdown.contains("_Deterministic extract; on-device AI is off._"))
        XCTAssertTrue(markdown.contains("- Annotated line"))
    }

    func testDetectedReferencesListURLsAndPaths() {
        let lines = [
            TestFixtures.line(0, "Docs: https://example.com/docs", y: 0.8),
            TestFixtures.line(1, "Open ~/Downloads/notes.md", y: 0.7),
        ]
        let ocr = OCRResult(lines: lines,
                            dominantLanguage: "en",
                            usedAccurateFallback: true,
                            failureMessage: nil)
        let markdown = MarkdownNoteRenderer.render(.init(
            bundle: TestFixtures.bundle(),
            ocr: ocr,
            annotations: [],
            enrichment: .unavailable("off"),
            imageRelativePath: "assets/note.png",
            title: "Screen note"
        ))

        XCTAssertTrue(markdown.contains("## References"))
        XCTAssertTrue(markdown.contains("- **Web:** [https://example.com/docs](https://example.com/docs)"))
        XCTAssertTrue(markdown.contains("- **File:** `~/Downloads/notes.md`"))
        XCTAssertFalse(markdown.contains("## Terms & entities"))
    }

    func testModelReferencesMustAppearInOCRText() {
        let references = NoteTextSanitizer.sanitizedReferences(
            ["book: The Hidden Life of Trees",
             "article: A real page title",
             "web: https://example.com/real",
             "web: https://invented.example/fake",
             "document: Imaginary Document"],
            ocrText: "The Hidden Life of Trees\nA real page title\nhttps://example.com/real",
            windowTitle: "The Hidden Life of Trees"
        )

        XCTAssertEqual(references.map(\.title), [
            "The Hidden Life of Trees",
            "A real page title",
            "https://example.com/real",
        ])
    }

    func testModelReferencesRenderInReferencesSection() {
        let lines = [
            TestFixtures.line(0, "The Hidden Life of Trees", y: 0.8),
            TestFixtures.line(1, "https://example.com/book", y: 0.7),
        ]
        let ocr = OCRResult(lines: lines,
                            dominantLanguage: "en",
                            usedAccurateFallback: false,
                            failureMessage: nil)
        let enrichment = EnrichmentOutcome.success(NoteEnrichment(
            title: "The Hidden Life of Trees",
            summary: "A book page about trees.",
            tags: ["trees"],
            annotationDescriptions: [:],
            references: [
                NoteReference(kind: .book, title: "The Hidden Life of Trees"),
                NoteReference(kind: .web,
                              title: "https://example.com/book",
                              url: "https://example.com/book"),
            ]
        ))
        let markdown = MarkdownNoteRenderer.render(.init(
            bundle: TestFixtures.bundle(),
            ocr: ocr,
            annotations: [],
            enrichment: enrichment,
            imageRelativePath: "assets/note.png",
            title: "The Hidden Life of Trees"
        ))

        XCTAssertTrue(markdown.contains("## References"))
        XCTAssertTrue(markdown.contains("- **Book:** The Hidden Life of Trees"))
        XCTAssertTrue(markdown.contains(
            "- **Web:** [https://example.com/book](https://example.com/book)"
        ))
        XCTAssertFalse(markdown.contains("## Source"))
    }

    func testPendingEnrichmentStillRendersUsefulNote() {
        let lines = [TestFixtures.line(0, "Visible exact text", y: 0.5)]
        let ocr = OCRResult(lines: lines,
                            dominantLanguage: "en",
                            usedAccurateFallback: true,
                            failureMessage: nil)
        let markdown = MarkdownNoteRenderer.render(.init(
            bundle: TestFixtures.bundle(),
            ocr: ocr,
            annotations: [],
            enrichment: .pending(),
            imageRelativePath: "assets/note.png",
            title: "Screen note"
        ))

        XCTAssertTrue(markdown.contains("ai: \"none\""))
        XCTAssertFalse(markdown.contains("## Summary"))
        XCTAssertTrue(markdown.contains("- Visible exact text"))
        XCTAssertFalse(markdown.contains("_Deterministic extract; on-device AI is off._"))
    }

    func testDuplicateOCRLinesAreCollapsed() {
        let lines = [
            TestFixtures.line(0, "Same line", y: 0.8),
            TestFixtures.line(1, "Same line", y: 0.4),
            TestFixtures.line(2, "Different line", y: 0.1),
        ]
        let cleaned = NoteTextLayout.deduplicated(lines)
        XCTAssertEqual(cleaned.map(\.text), ["Same line", "Different line"])
    }
}
