import AVFoundation
import XCTest

// MARK: - Fakes

private final class FakeCapture: AudioCapturing {
    var onChunk: ((TranscriptChunk) -> Void)?
    var sourcesToStart: [TranscriptAudioSource] = [.microphone]
    private(set) var startedSources: [TranscriptAudioSource] = []
    private(set) var startCount = 0
    private(set) var stopCount = 0
    var startError: Error?

    func start(capturedSources: [TranscriptAudioSource],
               sessionDirectory: URL) async throws -> [TranscriptAudioSource] {
        startCount += 1
        if let startError { throw startError }
        startedSources = capturedSources
        return sourcesToStart
    }

    func stop() async {
        stopCount += 1
    }

    func emit(_ chunk: TranscriptChunk) {
        onChunk?(chunk)
    }
}

private final class FakeTranscriber: SpeechTranscribing {
    var onDeviceSupported = true
    var segments: [RecognizedSegment] = [
        RecognizedSegment(text: "hello world", startTime: 0.5, duration: 1.2, confidence: 0.9),
    ]
    var error: Error?
    private(set) var requestedFiles: [URL] = []

    func supportsOnDevice(locale: Locale) -> Bool { onDeviceSupported }

    func transcribe(fileURL: URL, locale: Locale) async throws -> [RecognizedSegment] {
        if let error { throw error }
        requestedFiles.append(fileURL)
        return segments
    }
}

// MARK: - Models and formatting

final class TranscriptModelTests: XCTestCase {

    func testSourceLabelsAndOrdering() {
        XCTAssertEqual(TranscriptAudioSource.microphone.label, "Microphone")
        XCTAssertEqual(TranscriptAudioSource.systemAudio.label, "System audio")
        XCTAssertEqual(TranscriptAudioSource.ordered([.systemAudio, .microphone]),
                       [.microphone, .systemAudio])
        XCTAssertEqual(TranscriptAudioSource.ordered([.systemAudio, .systemAudio]),
                       [.systemAudio])
    }

    func testDurationFormatting() {
        XCTAssertEqual(TranscriptDuration.clock(0), "00:00")
        XCTAssertEqual(TranscriptDuration.clock(65), "01:05")
        XCTAssertEqual(TranscriptDuration.clock(3_661), "1:01:01")
        XCTAssertEqual(TranscriptDuration.clock(-5), "00:00")

        XCTAssertEqual(TranscriptDuration.spoken(0), "0 seconds")
        XCTAssertEqual(TranscriptDuration.spoken(1), "1 second")
        XCTAssertEqual(TranscriptDuration.spoken(61), "1 minute 1 second")
        XCTAssertEqual(TranscriptDuration.spoken(3_661), "1 hour 1 minute 1 second")
    }

    func testEntryMergeOrdersByTimeThenSource() {
        let entries = [
            TranscriptEntry(source: .systemAudio, text: "b", startTime: 1),
            TranscriptEntry(source: .microphone, text: "a", startTime: 1),
            TranscriptEntry(source: .microphone, text: "early", startTime: 0.5),
        ]
        XCTAssertEqual(TranscriptEntry.merged(entries).map(\.text), ["early", "a", "b"])
    }

    func testEntryClampsNegativeOffsets() {
        let entry = TranscriptEntry(source: .microphone, text: "x", startTime: -3, duration: -2)
        XCTAssertEqual(entry.startTime, 0)
        XCTAssertEqual(entry.endTime, 0)
    }

    func testGroupingMergesWordsAndSplitsOnPauseAndPunctuation() {
        let segments = [
            RecognizedSegment(text: "Step", startTime: 0, duration: 0.2, confidence: 0.8),
            RecognizedSegment(text: "one", startTime: 0.2, duration: 0.2, confidence: 0.9),
            RecognizedSegment(text: "is", startTime: 0.4, duration: 0.2, confidence: nil),
            RecognizedSegment(text: "ready.", startTime: 0.6, duration: 0.2, confidence: 0.7),
            RecognizedSegment(text: "Now", startTime: 0.8, duration: 0.2, confidence: 0.9),
            RecognizedSegment(text: "pause", startTime: 2.5, duration: 0.3, confidence: 0.9),
        ]

        let entries = TranscriptEntry.grouped(segments,
                                              source: .microphone,
                                              chunkOffset: 45)
        XCTAssertEqual(entries.map(\.text), ["Step one is ready.", "Now", "pause"])
        XCTAssertEqual(entries[0].startTime, 45, accuracy: 0.001)
        XCTAssertEqual(entries[0].endTime, 45.8, accuracy: 0.001)
        XCTAssertEqual(entries[1].startTime, 45.8, accuracy: 0.001)
        XCTAssertEqual(entries[2].startTime, 47.5, accuracy: 0.001)
    }

    func testGroupingLimitsVeryLongUtterances() {
        let segments = (0..<60).map { index in
            RecognizedSegment(text: "word\(index)",
                              startTime: Double(index) * 0.1,
                              duration: 0.1,
                              confidence: nil)
        }
        let entries = TranscriptEntry.grouped(segments,
                                              source: .systemAudio,
                                              chunkOffset: 0,
                                              maximumWords: 10)
        XCTAssertGreaterThan(entries.count, 1)
        for entry in entries {
            XCTAssertLessThanOrEqual(entry.text.split(whereSeparator: \.isWhitespace).count, 10)
        }
    }

    func testEchoSuppressionDropsMicrophoneDuplicatesOnly() {
        let system = TranscriptEntry(source: .systemAudio,
                                     text: "clone the repository to your local machine",
                                     startTime: 10,
                                     duration: 3)
        let micEcho = TranscriptEntry(source: .microphone,
                                      text: "clone the repo to your local machine",
                                      startTime: 10.2,
                                      duration: 3)
        let micFar = TranscriptEntry(source: .microphone,
                                     text: "clone the repository to your local machine",
                                     startTime: 40,
                                     duration: 3)
        let micOnly = TranscriptEntry(source: .microphone,
                                      text: "can you hear me",
                                      startTime: 30,
                                      duration: 1)
        let systemOther = TranscriptEntry(source: .systemAudio,
                                          text: "next slide",
                                          startTime: 31,
                                          duration: 1)

        let filtered = TranscriptEntry.removingEcho([micOnly, micEcho, micFar, system, systemOther])

        XCTAssertEqual(filtered.count, 4)
        XCTAssertFalse(filtered.contains(micEcho))
        XCTAssertTrue(filtered.contains(micOnly))
        XCTAssertTrue(filtered.contains(micFar))
        XCTAssertTrue(filtered.contains(system))
    }

    func testSessionDeduplicatesSourcesAndDetectsSpeech() {
        let silent = TranscriptSession(startedAt: TestFixtures.date(),
                                       duration: 10,
                                       capturedSources: [.systemAudio, .microphone, .microphone],
                                       missingSources: [],
                                       entries: [])
        XCTAssertEqual(silent.capturedSources, [.microphone, .systemAudio])
        XCTAssertFalse(silent.hasSpeech)

        let spoken = TranscriptSession(startedAt: TestFixtures.date(),
                                       duration: 10,
                                       capturedSources: [.microphone],
                                       missingSources: [.systemAudio],
                                       entries: [TranscriptEntry(source: .microphone,
                                                                 text: " hi ",
                                                                 startTime: 1)])
        XCTAssertTrue(spoken.hasSpeech)
        XCTAssertEqual(spoken.missingSources, [.systemAudio])
    }

    func testSourcePlanDegradesToAvailableSources() {
        let both = TranscriptSourcePlan.make(microphoneGranted: true,
                                             speechGranted: true,
                                             onDeviceSupported: true,
                                             systemAudioAvailable: true)
        XCTAssertTrue(both.canStart)
        XCTAssertEqual(both.capturedSources, [.microphone, .systemAudio])
        XCTAssertTrue(both.missingSources.isEmpty)

        let micOnly = TranscriptSourcePlan.make(microphoneGranted: true,
                                                speechGranted: true,
                                                onDeviceSupported: true,
                                                systemAudioAvailable: false)
        XCTAssertTrue(micOnly.canStart)
        XCTAssertEqual(micOnly.capturedSources, [.microphone])
        XCTAssertEqual(micOnly.missingSources, [.systemAudio])

        let nothing = TranscriptSourcePlan.make(microphoneGranted: false,
                                                speechGranted: true,
                                                onDeviceSupported: true,
                                                systemAudioAvailable: false)
        XCTAssertFalse(nothing.canStart)
        XCTAssertTrue(nothing.capturedSources.isEmpty)

        let noOnDevice = TranscriptSourcePlan.make(microphoneGranted: true,
                                                   speechGranted: true,
                                                   onDeviceSupported: false,
                                                   systemAudioAvailable: true)
        XCTAssertFalse(noOnDevice.canStart)
    }

    func testGenerationTokenAdvancesAndInvalidatesOlderWork() {
        var generation = TranscriptGeneration()
        let first = generation.advance()
        XCTAssertTrue(generation.isCurrent(first))

        let second = generation.advance()
        XCTAssertFalse(generation.isCurrent(first))
        XCTAssertTrue(generation.isCurrent(second))
    }
}

// MARK: - Temp storage

final class TranscriptTempStoreTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TranscriptTempStoreTests-\(UUID().uuidString)",
                                    isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testSessionRoundTripsManifestAndCleansUp() throws {
        let session = try TranscriptTempStore.createSession(startedAt: TestFixtures.date(),
                                                            directoryName: "session-a",
                                                            rootDirectory: root)
        let chunk = TranscriptChunk(source: .microphone,
                                    index: 0,
                                    sessionOffset: 12,
                                    duration: 45,
                                    fileName: "microphone-0.caf")
        let manifest = TranscriptManifest(sessionID: "session-a",
                                          startedAt: TestFixtures.date(),
                                          capturedSources: [.microphone],
                                          missingSources: [.systemAudio],
                                          chunks: [chunk],
                                          sourceOffsets: ["microphone": 12])
        try TranscriptTempStore.writeManifest(manifest, in: session)

        let read = try TranscriptTempStore.readManifest(in: session)
        XCTAssertEqual(read, manifest)
        XCTAssertEqual(read.chunks(for: .microphone), [chunk])

        XCTAssertEqual(TranscriptTempStore.sessionDirectories(rootDirectory: root).count, 1)
        let removed = TranscriptTempStore.cleanupStaleSessions(rootDirectory: root)
        XCTAssertEqual(removed.count, 1)
        XCTAssertTrue(TranscriptTempStore.sessionDirectories(rootDirectory: root).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: session.path))
    }
}

// MARK: - Chunk rotation

final class AudioChunkRotationTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AudioChunkRotationTests-\(UUID().uuidString)",
                                    isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testWriterRotatesAtTargetDurationAndReportsOffsets() throws {
        var chunks: [TranscriptChunk] = []
        let writer = PCMChunkWriter(source: .microphone,
                                    sessionDirectory: directory,
                                    sessionOffset: { 0 }) { chunk in
            chunks.append(chunk)
        }

        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                                 sampleRate: AudioCaptureController.targetSampleRate,
                                                 channels: 1,
                                                 interleaved: false))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        buffer.frameLength = 16_000

        // 46 one-second buffers cross the 45-second boundary exactly once.
        for second in 0..<46 {
            writer.append(buffer, sessionOffset: TimeInterval(second))
        }
        writer.finish()

        XCTAssertEqual(chunks.count, 2)
        XCTAssertEqual(chunks[0].sessionOffset, 0, accuracy: 0.01)
        XCTAssertEqual(chunks[0].duration, 45, accuracy: 0.1)
        XCTAssertEqual(chunks[1].sessionOffset, 45, accuracy: 0.01)
        XCTAssertEqual(chunks[1].duration, 1, accuracy: 0.1)

        for chunk in chunks {
            XCTAssertTrue(FileManager.default.fileExists(atPath: chunk.url(in: directory).path))
        }
    }

    func testEmptyWriterProducesNoChunks() throws {
        var chunks: [TranscriptChunk] = []
        let writer = PCMChunkWriter(source: .systemAudio,
                                    sessionDirectory: directory,
                                    sessionOffset: { 0 }) { chunk in
            chunks.append(chunk)
        }
        writer.finish()
        XCTAssertTrue(chunks.isEmpty)
    }
}

// MARK: - Rendering, naming, storage

final class TranscriptRenderingTests: XCTestCase {

    func testFrontmatterIsStableAndEscaped() {
        let entry = TranscriptEntry(source: .microphone,
                                    text: "hello",
                                    startTime: 5,
                                    duration: 1)
        let session = TranscriptSession(startedAt: TestFixtures.date(),
                                        duration: 65,
                                        capturedSources: [.systemAudio, .microphone],
                                        missingSources: [],
                                        entries: [entry],
                                        languageIdentifier: "en-US")
        let markdown = TranscriptRenderer.render(.init(session: session,
                                                       title: "Standup: \"Q4\"",
                                                       createdAt: TestFixtures.date(),
                                                       timeZone: TestFixtures.utc))

        XCTAssertTrue(markdown.hasPrefix("---\n"))
        XCTAssertTrue(markdown.contains("title: \"Standup: \\\"Q4\\\"\""))
        XCTAssertTrue(markdown.contains("created: \"2025-12-06T05:46:40Z\""))
        XCTAssertTrue(markdown.contains("note_type: \"transcript\""))
        XCTAssertTrue(markdown.contains("duration: \"01:05\""))
        XCTAssertTrue(markdown.contains("duration_seconds: 65"))
        XCTAssertTrue(markdown.contains("  - \"Microphone\"\n  - \"System audio\""))
        XCTAssertTrue(markdown.contains("language: \"en-US\""))
        XCTAssertTrue(markdown.contains("generator: \"OverlayDrawing\""))
        XCTAssertTrue(markdown.contains("transcription: \"on-device\""))
        XCTAssertTrue(markdown.contains("- **[00:05] Microphone:** hello"))
    }

    func testNoSpeechStillRecordsDurationAndSources() {
        let session = TranscriptSession(startedAt: TestFixtures.date(),
                                        duration: 3,
                                        capturedSources: [.microphone],
                                        missingSources: [.systemAudio],
                                        entries: [])
        let markdown = TranscriptRenderer.render(.init(session: session,
                                                       createdAt: TestFixtures.date(),
                                                       timeZone: TestFixtures.utc))
        XCTAssertTrue(markdown.contains("_No speech was detected in this recording._"))
        XCTAssertTrue(markdown.contains("**Duration:** 3 seconds · **Sources:** Microphone"))
        XCTAssertTrue(markdown.contains("Not captured: System audio"))
        XCTAssertTrue(markdown.contains("missing_sources:"))
    }

    func testBodyEscapesHTML() {
        let entry = TranscriptEntry(source: .systemAudio,
                                    text: "<script>&</script>",
                                    startTime: 0)
        let session = TranscriptSession(startedAt: TestFixtures.date(),
                                        duration: 1,
                                        capturedSources: [.systemAudio],
                                        entries: [entry])
        let markdown = TranscriptRenderer.render(.init(session: session,
                                                       createdAt: TestFixtures.date(),
                                                       timeZone: TestFixtures.utc))
        XCTAssertTrue(markdown.contains("&lt;script&gt;&amp;&lt;/script&gt;"))
        XCTAssertFalse(markdown.contains("<script>"))
    }

    func testNamingAndCollisionSuffix() throws {
        let stem = TranscriptRenderer.baseStem(createdAt: TestFixtures.date(),
                                                timeZone: TestFixtures.utc)
        XCTAssertEqual(stem, "2025-12-06-0546-audio-transcript")

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("TranscriptNaming-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        XCTAssertEqual(NoteStorage.uniqueMarkdownStem(base: stem, in: folder), stem)
        try Data().write(to: folder.appendingPathComponent("\(stem).md"))
        XCTAssertEqual(NoteStorage.uniqueMarkdownStem(base: stem, in: folder), "\(stem)-2")
    }

    func testStandaloneWriteCreatesNoAssetsFolder() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("TranscriptWrite-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let url = try NoteStorage.writeStandaloneMarkdown("# Transcript\n",
                                                          stem: "2025-12-06-0546-audio-transcript",
                                                          to: folder)
        XCTAssertEqual(url.lastPathComponent, "2025-12-06-0546-audio-transcript.md")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "# Transcript\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("assets").path))
        let contents = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(contents, ["2025-12-06-0546-audio-transcript.md"])
    }
}

// MARK: - Coordinator state machine

final class TranscriptCoordinatorTests: XCTestCase {

    private var root: URL!
    private var folder: URL!
    private var capture: FakeCapture!
    private var transcriber: FakeTranscriber!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TranscriptCoordinatorRoot-\(UUID().uuidString)",
                                    isDirectory: true)
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("TranscriptCoordinatorFolder-\(UUID().uuidString)",
                                    isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        capture = FakeCapture()
        transcriber = FakeTranscriber()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: folder)
    }

    @MainActor
    private func makeCoordinator(plan: TranscriptSourcePlan = .make(microphoneGranted: true,
                                                                    speechGranted: true,
                                                                    onDeviceSupported: true,
                                                                    systemAudioAvailable: true),
                                 blockingMessage: String? = nil,
                                 resolveError: Error? = nil) -> (TranscriptCoordinator, StateRecorder) {
        let capture = self.capture!
        let transcriber = self.transcriber!
        let root = self.root!
        let folder = self.folder!

        let dependencies = TranscriptDependencies(
            resolveFolder: {
                if let resolveError { throw resolveError }
                return folder
            },
            preparePermissions: {},
            plan: { plan },
            blockingMessage: { _ in blockingMessage },
            makeCapture: { capture },
            transcriber: transcriber,
            locale: { Locale(identifier: "en-US") },
            now: { Date() },
            createSession: { try TranscriptTempStore.createSession(startedAt: $0,
                                                                   rootDirectory: root) },
            writeManifest: { try TranscriptTempStore.writeManifest($0, in: $1) },
            removeChunk: { _, _ in },
            removeSession: { TranscriptTempStore.removeSession($0) },
            baseStem: { TranscriptRenderer.baseStem(createdAt: $0, timeZone: TestFixtures.utc) },
            uniqueStem: { NoteStorage.uniqueMarkdownStem(base: $0, in: $1) },
            writeTranscript: { try NoteStorage.writeStandaloneMarkdown($0, stem: $1, to: $2) }
        )

        let coordinator = TranscriptCoordinator(dependencies: dependencies)
        let recorder = StateRecorder()
        coordinator.onStateChanged = { recorder.record($0) }
        return (coordinator, recorder)
    }

    @MainActor
    func testStartRecordStopSavesTranscript() async throws {
        let (coordinator, recorder) = makeCoordinator()

        coordinator.start()
        try await waitUntil { recorder.contains { if case .recording = $0 { return true }; return false } }

        let chunk = TranscriptChunk(source: .microphone,
                                    index: 0,
                                    sessionOffset: 0,
                                    duration: 1,
                                    fileName: "microphone-0.caf")
        capture.emit(chunk)
        coordinator.stop()

        try await waitUntil { recorder.contains { if case .saved = $0 { return true }; return false } }

        guard case .saved(let url) = recorder.states.last(where: {
            if case .saved = $0 { return true }; return false
        }) else {
            return XCTFail("expected saved state")
        }

        XCTAssertTrue(url.lastPathComponent.hasSuffix("-audio-transcript.md"))
        let markdown = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(markdown.contains("hello world"))
        XCTAssertTrue(markdown.contains("- **[00:00] Microphone:** hello world"))
        XCTAssertTrue(markdown.contains("language: \"en-US\""))
        XCTAssertEqual(capture.stopCount, 1)
        XCTAssertEqual(transcriber.requestedFiles.count, 1)
        XCTAssertTrue(TranscriptTempStore.sessionDirectories(rootDirectory: root).isEmpty)
        XCTAssertEqual(coordinator.state, .saved(url))
        XCTAssertTrue(coordinator.canStart)
    }

    @MainActor
    func testRecognitionFailureWritesNoTranscriptAndCleansUp() async throws {
        transcriber.error = SpeechTranscriptionError.onDeviceUnavailable
        let (coordinator, recorder) = makeCoordinator()

        coordinator.start()
        try await waitUntil { recorder.contains { if case .recording = $0 { return true }; return false } }
        capture.emit(TranscriptChunk(source: .microphone,
                                     index: 0,
                                     sessionOffset: 0,
                                     duration: 1,
                                     fileName: "microphone-0.caf"))
        coordinator.stop()

        try await waitUntil {
            recorder.contains {
                if case .failed = $0 { return true }
                return false
            }
        }

        let folderContents = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(folderContents.isEmpty)
        XCTAssertTrue(TranscriptTempStore.sessionDirectories(rootDirectory: root).isEmpty)
    }

    @MainActor
    func testPermissionBlockerFailsWithoutCreatingSession() async throws {
        let plan = TranscriptSourcePlan.make(microphoneGranted: false,
                                             speechGranted: false,
                                             onDeviceSupported: true,
                                             systemAudioAvailable: false)
        let (coordinator, recorder) = makeCoordinator(plan: plan,
                                                      blockingMessage: "Speech Recognition permission is required.")

        coordinator.start()
        try await waitUntil {
            recorder.contains {
                if case .failed = $0 { return true }
                return false
            }
        }

        XCTAssertEqual(coordinator.state, .failed("Speech Recognition permission is required."))
        XCTAssertTrue(TranscriptTempStore.sessionDirectories(rootDirectory: root).isEmpty)
        XCTAssertTrue(capture.startedSources.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @MainActor
    func testFolderCancellationReturnsToIdle() async throws {
        let (coordinator, recorder) = makeCoordinator(resolveError: NoteStorageError.cancelled)

        coordinator.start()
        try await waitUntil { recorder.contains { $0 == .idle } && recorder.states.count > 1 }

        XCTAssertEqual(coordinator.state, .idle)
        XCTAssertTrue(recorder.states.contains(.preparing))
        XCTAssertTrue(TranscriptTempStore.sessionDirectories(rootDirectory: root).isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @MainActor
    func testDegradedCaptureRecordsMissingSource() async throws {
        capture.sourcesToStart = [.systemAudio]
        let (coordinator, recorder) = makeCoordinator()

        coordinator.start()
        try await waitUntil { recorder.contains { if case .recording = $0 { return true }; return false } }
        capture.emit(TranscriptChunk(source: .systemAudio,
                                     index: 0,
                                     sessionOffset: 0,
                                     duration: 1,
                                     fileName: "system-audio-0.caf"))
        coordinator.stop()
        try await waitUntil { recorder.contains { if case .saved = $0 { return true }; return false } }

        guard case .saved(let url) = coordinator.state else {
            return XCTFail("expected saved state")
        }
        let markdown = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(markdown.contains("  - \"System audio\""))
        XCTAssertTrue(markdown.contains("missing_sources:"))
        XCTAssertTrue(markdown.contains("  - \"Microphone\""))
    }

    @MainActor
    func testLaunchCleanupRemovesStaleSessions() throws {
        _ = try TranscriptTempStore.createSession(startedAt: TestFixtures.date(),
                                                  directoryName: "stale-a",
                                                  rootDirectory: root)
        _ = try TranscriptTempStore.createSession(startedAt: TestFixtures.date(),
                                                  directoryName: "stale-b",
                                                  rootDirectory: root)
        XCTAssertEqual(TranscriptTempStore.sessionDirectories(rootDirectory: root).count, 2)

        TranscriptCoordinator.cleanupStaleRecordings(rootDirectory: root)
        XCTAssertTrue(TranscriptTempStore.sessionDirectories(rootDirectory: root).isEmpty)
    }

    /// Polls the recorder until the condition holds or the timeout expires.
    @MainActor
    private func waitUntil(timeout: TimeInterval = 5,
                           _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("timed out waiting for state")
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

/// Collects coordinator states on the main actor for assertions.
@MainActor
private final class StateRecorder {
    private(set) var states: [TranscriptState] = []

    func record(_ state: TranscriptState) {
        states.append(state)
    }

    func contains(_ predicate: (TranscriptState) -> Bool) -> Bool {
        states.contains(where: predicate)
    }
}
