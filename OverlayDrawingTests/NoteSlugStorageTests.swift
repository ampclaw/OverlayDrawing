import XCTest

final class NoteSlugStorageTests: XCTestCase {

    override func tearDown() {
        super.tearDown()
        UserDefaults.standard.removeObject(forKey: NoteStorage.notesFolderDefaultsKey)
    }

    // MARK: - Slugs

    func testSlugLowercasesAndSeparatesWords() {
        XCTAssertEqual(NoteSlug.slug(from: "  Swift: Concurrency & Task Groups!  "),
                       "swift-concurrency-task-groups")
    }

    func testSlugTransliteratesLatinCharacters() {
        XCTAssertEqual(NoteSlug.slug(from: "Café Déjà vu"), "cafe-deja-vu")
    }

    func testSlugFallsBackToNote() {
        XCTAssertEqual(NoteSlug.slug(from: "   "), "note")
        XCTAssertEqual(NoteSlug.slug(from: "!!! ???"), "note")
    }

    func testSlugIsBounded() {
        let long = String(repeating: "verylongword", count: 12)
        let slug = NoteSlug.slug(from: long)
        XCTAssertLessThanOrEqual(slug.count, NoteSlug.maximumSlugLength)
        XCTAssertFalse(slug.hasPrefix("-"))
        XCTAssertFalse(slug.hasSuffix("-"))
    }

    func testBaseUsesTimestampPrefix() {
        let date = TestFixtures.date()
        let base = NoteSlug.base(title: "Swift Concurrency",
                                 createdAt: date,
                                 timeZone: TestFixtures.utc)
        XCTAssertTrue(base.hasPrefix("2025-"))
        XCTAssertTrue(base.hasSuffix("-swift-concurrency"))
        XCTAssertEqual(base, "\(NoteSlug.timestampPrefix(date, timeZone: TestFixtures.utc))-swift-concurrency")
    }

    func testTimestampPrefixDefaultsToLocalComputerTime() {
        let date = Date(timeIntervalSince1970: 1_767_000_000)
        let local = Calendar(identifier: .gregorian)
            .dateComponents(in: TimeZone.autoupdatingCurrent, from: date)
        let expected = String(format: "%04d-%02d-%02d-%02d%02d",
                              local.year ?? 0,
                              local.month ?? 0,
                              local.day ?? 0,
                              local.hour ?? 0,
                              local.minute ?? 0)
        XCTAssertEqual(NoteSlug.timestampPrefix(date), expected)
    }

    // MARK: - Collisions

    func testUniqueStemAppendsNumericSuffix() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("NoteSlugStorageTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let assets = folder.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

        let base = "2025-12-01-0900-test"
        XCTAssertEqual(NoteStorage.uniqueStem(base: base, in: folder), base)

        try Data().write(to: folder.appendingPathComponent("\(base).md"))
        XCTAssertEqual(NoteStorage.uniqueStem(base: base, in: folder), "\(base)-2")

        try Data().write(to: folder.appendingPathComponent("\(base)-2.md"))
        try Data().write(to: assets.appendingPathComponent("\(base)-2.png"))
        XCTAssertEqual(NoteStorage.uniqueStem(base: base, in: folder), "\(base)-3")
    }

    // MARK: - Bundle writing

    func testWriteCreatesMarkdownAndAssetAtomically() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("NoteStorageWriteTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let stem = "2025-12-01-0900-test"
        let markdown = "# Test\n\nBody\n"
        let image = Data([0x89, 0x50, 0x4E, 0x47])
        let url = try NoteStorage.write(markdown: markdown,
                                        imagePNG: image,
                                        stem: stem,
                                        to: folder)

        XCTAssertEqual(url.lastPathComponent, "\(stem).md")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), markdown)
        let imageURL = folder.appendingPathComponent("assets/\(stem).png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: imageURL.path))
        XCTAssertEqual(try Data(contentsOf: imageURL), image)
    }

    func testRememberedFolderRoundTrip() {
        let url = URL(fileURLWithPath: "/tmp/OverlayDrawingTestNotes", isDirectory: true)
        NoteStorage.remember(url)
        XCTAssertEqual(NoteStorage.rememberedFolder()?.standardizedFileURL,
                       url.standardizedFileURL)
    }

    func testUsableRememberedFolderRecreatesMissingDirectory() throws {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("NoteStorageRememberTests-\(UUID().uuidString)")
        let folder = parent.appendingPathComponent("OverlayDrawing Notes", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)

        NoteStorage.remember(folder)
        let usable = NoteStorage.usableRememberedFolder()

        XCTAssertEqual(usable?.standardizedFileURL, folder.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
    }
}
