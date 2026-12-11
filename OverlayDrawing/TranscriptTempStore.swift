import Foundation

/// Owns the temporary directory for one transcription session and the small
/// JSON manifest beside the audio chunks. Raw audio lives only here and the
/// whole directory is removed on success, failure, or app relaunch.
enum TranscriptTempStore {

    static let rootDirectoryName = "OverlayDrawingTranscription"
    static let manifestFileName = "manifest.json"

    static func rootDirectory(fileManager: FileManager = .default) -> URL {
        fileManager.temporaryDirectory
            .appendingPathComponent(rootDirectoryName, isDirectory: true)
    }

    static func manifestURL(in sessionDirectory: URL) -> URL {
        sessionDirectory.appendingPathComponent(manifestFileName)
    }

    /// Creates a fresh session directory and writes its initial manifest.
    static func createSession(startedAt: Date,
                              directoryName: String = UUID().uuidString,
                              rootDirectory: URL? = nil,
                              fileManager: FileManager = .default) throws -> URL {
        let root = rootDirectory ?? self.rootDirectory(fileManager: fileManager)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

        let session = root.appendingPathComponent(directoryName, isDirectory: true)
        try fileManager.createDirectory(at: session, withIntermediateDirectories: true)

        let manifest = TranscriptManifest(sessionID: directoryName,
                                          startedAt: startedAt,
                                          capturedSources: [],
                                          missingSources: [],
                                          chunks: [],
                                          sourceOffsets: [:])
        try writeManifest(manifest, in: session, fileManager: fileManager)
        return session
    }

    static func writeManifest(_ manifest: TranscriptManifest,
                              in sessionDirectory: URL,
                              fileManager: FileManager = .default) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        let data = try encoder.encode(manifest)
        try data.write(to: manifestURL(in: sessionDirectory), options: .atomic)
    }

    static func readManifest(in sessionDirectory: URL,
                             fileManager: FileManager = .default) throws -> TranscriptManifest {
        let data = try Data(contentsOf: manifestURL(in: sessionDirectory))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(TranscriptManifest.self, from: data)
    }

    /// Session directories currently present under the root. Used by launch
    /// cleanup and by tests.
    static func sessionDirectories(rootDirectory: URL? = nil,
                                   fileManager: FileManager = .default) -> [URL] {
        let root = rootDirectory ?? self.rootDirectory(fileManager: fileManager)
        guard let entries = try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return entries.filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
    }

    /// Removes every leftover session directory. Called at launch so audio from
    /// an interrupted run never lingers.
    @discardableResult
    static func cleanupStaleSessions(rootDirectory: URL? = nil,
                                     fileManager: FileManager = .default) -> [URL] {
        let removed = sessionDirectories(rootDirectory: rootDirectory, fileManager: fileManager)
        for directory in removed {
            try? fileManager.removeItem(at: directory)
        }
        return removed
    }

    static func removeSession(_ sessionDirectory: URL,
                              fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: sessionDirectory)
    }

    static func removeChunk(_ chunk: TranscriptChunk,
                            in sessionDirectory: URL,
                            fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: chunk.url(in: sessionDirectory))
    }
}
