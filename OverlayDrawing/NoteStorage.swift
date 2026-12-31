import AppKit
import Foundation

// MARK: - Slug and filename

enum NoteSlug {

    static let maximumSlugLength = 40

    static func base(title: String,
                     createdAt: Date,
                     timeZone: TimeZone = .autoupdatingCurrent,
                     locale: Locale = Locale(identifier: "en_US_POSIX")) -> String {
        let timestamp = timestampPrefix(createdAt, timeZone: timeZone, locale: locale)
        return "\(timestamp)-\(slug(from: title, locale: locale))"
    }

    static func timestampPrefix(_ date: Date,
                                timeZone: TimeZone = .autoupdatingCurrent,
                                locale: Locale = Locale(identifier: "en_US_POSIX")) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return formatter.string(from: date)
    }

    /// ASCII-safe, lowercase, hyphen-separated, and bounded. Non-Latin titles
    /// are transliterated first; if that fails the slug falls back to `note`.
    static func slug(from title: String, locale: Locale = Locale(identifier: "en_US_POSIX")) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive],
                                   locale: locale)
        let latin = folded.applyingTransform(.toLatin, reverse: false) ?? folded
        let lowered = latin.lowercased()

        var result = ""
        var lastWasHyphen = false
        for scalar in lowered.unicodeScalars {
            let isLetter = scalar.value >= 97 && scalar.value <= 122
            let isDigit = scalar.value >= 48 && scalar.value <= 57
            if isLetter || isDigit {
                result.unicodeScalars.append(scalar)
                lastWasHyphen = false
            } else if !lastWasHyphen {
                result.append("-")
                lastWasHyphen = true
            }
        }

        result = result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if result.count > maximumSlugLength {
            let end = result.index(result.startIndex, offsetBy: maximumSlugLength)
            result = String(result[..<end])
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        }
        return result.isEmpty ? "note" : result
    }
}

// MARK: - Storage

enum NoteStorage {

    static let notesFolderDefaultsKey = "notesFolderPath"
    nonisolated(unsafe) static var demoFolderOverride: URL? = nil

    static var defaultNotesFolderURL: URL {
        FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OverlayDrawing Notes", isDirectory: true)
    }

    static func rememberedFolder() -> URL? {
        guard let path = UserDefaults.standard.string(forKey: notesFolderDefaultsKey),
              !path.isEmpty
        else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Returns the remembered folder when it can be written to, recreating it
    /// if it was removed. A nil result means the app should ask the user for a
    /// location (only expected on first use or when the remembered path is
    /// genuinely unusable).
    static func usableRememberedFolder() -> URL? {
        if let demo = demoFolderOverride {
            try? FileManager.default.createDirectory(at: demo, withIntermediateDirectories: true)
            return isWritableDirectory(demo) ? demo : nil
        }
        guard let remembered = rememberedFolder() else { return nil }
        if isWritableDirectory(remembered) {
            return remembered
        }

        if !FileManager.default.fileExists(atPath: remembered.path) {
            try? FileManager.default.createDirectory(at: remembered,
                                                     withIntermediateDirectories: true)
        }
        return isWritableDirectory(remembered) ? remembered : nil
    }

    static func remember(_ url: URL) {
        UserDefaults.standard.set(url.path, forKey: notesFolderDefaultsKey)
    }

    static func isWritableDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue
        else { return false }
        return FileManager.default.isWritableFile(atPath: url.path)
    }

    // MARK: - Folder resolution

    /// Returns the remembered folder, or asks for one. Throws when the user
    /// cancels or when the remembered folder is unusable.
    @MainActor
    static func resolveFolder() throws -> URL {
        if let remembered = usableRememberedFolder() {
            return remembered
        }

        if let remembered = rememberedFolder() {
            let alert = NSAlert()
            alert.messageText = "Notes Folder Unavailable"
            alert.informativeText = "The remembered notes folder “\(remembered.path)” is missing or not writable. Choose another folder to continue."
            alert.addButton(withTitle: "Choose Folder…")
            alert.addButton(withTitle: "Cancel")
            // AppKit normally puts alerts below the screen-saver-level overlay.
            alert.window.level = promptWindowLevel
            guard alert.runModal() == .alertFirstButtonReturn else {
                throw NoteStorageError.cancelled
            }
        }

        return try promptForFolder()
    }

    /// Prompts sit above the overlay window so the first-use folder picker is
    /// never hidden behind the transparent drawing surface.
    private static var promptWindowLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 5)
    }

    @MainActor
    static func promptForFolder() throws -> URL {
        let fallback = defaultNotesFolderURL
        if !FileManager.default.fileExists(atPath: fallback.path) {
            try? FileManager.default.createDirectory(at: fallback,
                                                     withIntermediateDirectories: true)
        }

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Save Notes Here"
        panel.message = "Choose a folder for OverlayDrawing Markdown notes. The app remembers it. Summaries use on-device Apple Intelligence when available, and notes still save without it."
        panel.directoryURL = isWritableDirectory(fallback)
            ? fallback
            : FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        panel.level = promptWindowLevel

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else {
            throw NoteStorageError.cancelled
        }
        guard isWritableDirectory(url) else {
            throw NoteStorageError.notWritable(url)
        }
        remember(url)
        return url
    }

    // MARK: - Naming

    /// Finds a stem whose `.md` and `assets/<stem>.png` do not already exist.
    static func uniqueStem(base: String, in folder: URL) -> String {
        let fileManager = FileManager.default
        let assets = folder.appendingPathComponent("assets", isDirectory: true)
        var candidate = base
        var suffix = 2

        while true {
            let markdownExists = fileManager.fileExists(
                atPath: folder.appendingPathComponent("\(candidate).md").path
            )
            let imageExists = fileManager.fileExists(
                atPath: assets.appendingPathComponent("\(candidate).png").path
            )
            if !markdownExists && !imageExists {
                return candidate
            }
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }
    }

    /// Finds a stem whose `.md` does not already exist. Used by standalone
    /// transcripts, which never create an image asset.
    static func uniqueMarkdownStem(base: String, in folder: URL) -> String {
        let fileManager = FileManager.default
        var candidate = base
        var suffix = 2

        while true {
            let markdownExists = fileManager.fileExists(
                atPath: folder.appendingPathComponent("\(candidate).md").path
            )
            if !markdownExists {
                return candidate
            }
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }
    }

    // MARK: - Write

    /// Atomically writes a standalone Markdown file with no image asset. Used
    /// for audio transcripts, which are independent of knowledge notes.
    @discardableResult
    static func writeStandaloneMarkdown(_ markdown: String,
                                        stem: String,
                                        to folder: URL) throws -> URL {
        guard isWritableDirectory(folder) else {
            throw NoteStorageError.notWritable(folder)
        }

        let markdownURL = folder.appendingPathComponent("\(stem).md")
        let temporary = folder.appendingPathComponent(".\(stem)-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }

        do {
            try Data(markdown.utf8).write(to: temporary, options: .atomic)
            try FileManager.default.moveItem(at: temporary, to: markdownURL)
        } catch {
            throw NoteStorageError.writeFailed(error)
        }
        return markdownURL
    }

    @discardableResult
    static func write(markdown: String,
                      imagePNG: Data,
                      stem: String,
                      to folder: URL) throws -> URL {
        let fileManager = FileManager.default
        guard isWritableDirectory(folder) else {
            throw NoteStorageError.notWritable(folder)
        }

        let assets = folder.appendingPathComponent("assets", isDirectory: true)
        do {
            try fileManager.createDirectory(at: assets, withIntermediateDirectories: true)
        } catch {
            throw NoteStorageError.cannotCreateAssets(error)
        }

        let markdownURL = folder.appendingPathComponent("\(stem).md")
        let imageURL = assets.appendingPathComponent("\(stem).png")
        let identifier = UUID().uuidString
        let temporaryMarkdown = folder.appendingPathComponent(".\(stem)-\(identifier).tmp")
        let temporaryImage = assets.appendingPathComponent(".\(stem)-\(identifier).tmp")

        defer {
            try? fileManager.removeItem(at: temporaryMarkdown)
            try? fileManager.removeItem(at: temporaryImage)
        }

        do {
            try imagePNG.write(to: temporaryImage, options: .atomic)
            try Data(markdown.utf8).write(to: temporaryMarkdown, options: .atomic)
        } catch {
            throw NoteStorageError.writeFailed(error)
        }

        do {
            try fileManager.moveItem(at: temporaryImage, to: imageURL)
        } catch {
            throw NoteStorageError.writeFailed(error)
        }

        do {
            try fileManager.moveItem(at: temporaryMarkdown, to: markdownURL)
        } catch {
            try? fileManager.removeItem(at: imageURL)
            throw NoteStorageError.writeFailed(error)
        }

        return markdownURL
    }

    /// Replaces the Markdown body after background enrichment. The image and
    /// filename stay untouched, and the atomic write prevents a half-written
    /// note from being opened while the rewrite is in progress.
    static func writeMarkdown(_ markdown: String,
                              stem: String,
                              to folder: URL) throws {
        guard isWritableDirectory(folder) else {
            throw NoteStorageError.notWritable(folder)
        }
        let markdownURL = folder.appendingPathComponent("\(stem).md")
        do {
            try Data(markdown.utf8).write(to: markdownURL, options: .atomic)
        } catch {
            throw NoteStorageError.writeFailed(error)
        }
    }
}

// MARK: - Errors

enum NoteStorageError: LocalizedError {
    case cancelled
    case notWritable(URL)
    case cannotCreateAssets(Error)
    case writeFailed(Error)
    case imageEncodingFailed

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return "Note export was cancelled."
        case .notWritable(let url):
            return "The notes folder “\(url.path)” is not writable."
        case .cannotCreateAssets(let error):
            return "The assets folder could not be created: \(error.localizedDescription)"
        case .writeFailed(let error):
            return "The note could not be written: \(error.localizedDescription)"
        case .imageEncodingFailed:
            return "The captured image could not be encoded as PNG."
        }
    }
}
