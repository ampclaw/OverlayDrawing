import XCTest

final class EnrichmentSanitizerTests: XCTestCase {

    // MARK: - Quotation validation

    func testKnownQuotationSurvivesValidation() {
        let output = NoteTextSanitizer.removingInvalidQuotations(
            from: "The article says \"real text\" clearly.",
            ocrText: "Some real text appears here."
        )
        XCTAssertTrue(output.contains("\"real text\""))
    }

    func testFabricatedQuotationIsRemoved() {
        let output = NoteTextSanitizer.removingInvalidQuotations(
            from: "It says \"invented quote\" and also \"real text\".",
            ocrText: "Some real text appears here."
        )
        XCTAssertFalse(output.contains("invented quote"))
        XCTAssertTrue(output.contains("\"real text\""))
    }

    func testCurlyQuotationIsValidated() {
        let output = NoteTextSanitizer.removingInvalidQuotations(
            from: "It says “made up words” here.",
            ocrText: "Nothing matching appears."
        )
        XCTAssertFalse(output.contains("made up words"))
    }

    func testWhitespaceNormalizationMatchesQuotation() {
        let output = NoteTextSanitizer.removingInvalidQuotations(
            from: "It says \"real    text\" here.",
            ocrText: "Some real\ntext appears here."
        )
        XCTAssertTrue(output.contains("real    text"))
    }

    // MARK: - Tags

    func testTagsAreLowercasedSanitizedAndDeduplicated() {
        let tags = NoteTextSanitizer.sanitizedTags([
            "  Swift Concurrency  ",
            "swift-concurrency",
            "Hello, World!",
            "",
            "UPPER_CASE",
            "a--b",
            "123",
        ])
        XCTAssertEqual(tags, [
            "swift-concurrency",
            "hello-world",
            "upper-case",
            "a-b",
            "123",
        ])
    }

    func testTagsAreLimitedToEight() {
        let tags = NoteTextSanitizer.sanitizedTags((1...20).map { "tag-\($0)" })
        XCTAssertEqual(tags.count, 8)
    }

    // MARK: - Outcome selection

    func testOutcomeAvailability() {
        let success = EnrichmentOutcome.success(NoteEnrichment(title: "T",
                                                               summary: "S",
                                                               tags: [],
                                                               annotationDescriptions: [:]))
        XCTAssertTrue(success.usedAI)
        XCTAssertNil(success.failureReason)

        let unavailable = EnrichmentOutcome.unavailable("off")
        XCTAssertFalse(unavailable.usedAI)
        XCTAssertEqual(unavailable.failureReason, "off")

        let failed = EnrichmentOutcome.failed("timeout")
        XCTAssertFalse(failed.usedAI)
        XCTAssertEqual(failed.failureReason, "timeout")
    }

    // MARK: - Prompt budgeting

    func testTranscriptExcerptIsBoundedByCharactersAndLineCount() {
        let lines = (0..<200).map { index in
            TestFixtures.line(index,
                              "line \(index) " + String(repeating: "x", count: 120),
                              y: 0.9 - Double(index) * 0.001)
        }
        let ocr = OCRResult(lines: lines,
                            dominantLanguage: "en",
                            usedAccurateFallback: false,
                            failureMessage: nil)
        let input = EnrichmentInput(sourceApp: "Safari",
                                    windowTitle: "Window",
                                    displayName: "Display",
                                    ocr: ocr,
                                    annotations: [],
                                    composite: nil)
        let excerpt = NoteEnricher.transcriptExcerpt(for: input)
        XCTAssertLessThanOrEqual(excerpt.count, 80)
        let characters = excerpt.reduce(0) { $0 + $1.count + 1 }
        XCTAssertLessThanOrEqual(characters, 3000)
        XCTAssertFalse(excerpt.isEmpty)
    }

    // MARK: - References

    func testBareModelURLIsTreatedAsWebReference() {
        let references = NoteTextSanitizer.sanitizedReferences(
            ["https://example.com/article"],
            ocrText: "Read https://example.com/article for details",
            windowTitle: nil
        )
        XCTAssertEqual(references.count, 1)
        XCTAssertEqual(references.first?.kind, .web)
        XCTAssertEqual(references.first?.url, "https://example.com/article")
    }

    func testReferencesAreLimitedToFour() {
        let raw = (1...6).map { "web: https://example.com/\($0)" }
        let ocr = (1...6).map { "https://example.com/\($0)" }.joined(separator: "\n")
        let references = NoteTextSanitizer.sanitizedReferences(raw,
                                                               ocrText: ocr,
                                                               windowTitle: nil)
        XCTAssertEqual(references.count, 4)
    }

    func testTruncatedAndFragmentedReferencesAreCleaned() {
        let references = NoteTextSanitizer.sanitizedReferences(
            ["book: The Hidden Life of Trees - R",
             "document: Saved¿' in one run (includes enrichment"],
            ocrText: """
            The Hidden Life of Trees - R...
            Saved¿' in one run (includes enrichment).
            """,
            windowTitle: nil
        )
        XCTAssertEqual(references.map(\.title), ["The Hidden Life of Trees"])
    }

    // MARK: - Term sanitization

    func testCategoryLabelsBecomeTheVisibleTerm() {
        guard #available(macOS 26.0, *) else { return }
        let terms = NoteEnricher.sanitizedTerms(
            ["app: OverlayDrawing",
             "file: OverlayDrawing.xcodeproj",
             "command: xcodebuild"],
            ocrText: "OverlayDrawing OverlayDrawing.xcodeproj xcodebuild"
        )
        XCTAssertEqual(terms.map(\.term), ["OverlayDrawing", "OverlayDrawing.xcodeproj", "xcodebuild"])
        XCTAssertTrue(terms.allSatisfy { $0.detail.isEmpty })
    }

    func testDuplicateTermsAreCollapsed() {
        guard #available(macOS 26.0, *) else { return }
        let terms = NoteEnricher.sanitizedTerms(
            ["xcodebuild: the build tool", "Xcodebuild: the build tool"],
            ocrText: "xcodebuild"
        )
        XCTAssertEqual(terms.count, 1)
        XCTAssertEqual(terms.first?.term, "xcodebuild")
    }
}
