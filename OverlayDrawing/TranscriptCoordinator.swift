import Foundation

// MARK: - Service boundaries

/// The capture surface the coordinator needs. The live implementation is
/// `AudioCaptureController`; tests substitute a fake that yields chunks.
protocol AudioCapturing: AnyObject {
    var onChunk: ((TranscriptChunk) -> Void)? { get set }
    func start(capturedSources: [TranscriptAudioSource],
               sessionDirectory: URL) async throws -> [TranscriptAudioSource]
    func stop() async
}

/// Every side effect of a transcription session, gathered so the coordinator’s
/// state machine can be exercised without permissions, hardware, or panels.
struct TranscriptDependencies {
    var resolveFolder: () throws -> URL
    var preparePermissions: () async -> Void
    var plan: () async -> TranscriptSourcePlan
    var blockingMessage: (TranscriptSourcePlan) -> String?
    var makeCapture: () -> AudioCapturing
    var transcriber: SpeechTranscribing
    var locale: () -> Locale
    var now: () -> Date
    var createSession: (Date) throws -> URL
    var writeManifest: (TranscriptManifest, URL) throws -> Void
    var removeChunk: (TranscriptChunk, URL) -> Void
    var removeSession: (URL) -> Void
    var baseStem: (Date) -> String
    var uniqueStem: (String, URL) -> String
    var writeTranscript: (String, String, URL) throws -> URL
}

/// Monotonic token so a completing task can tell whether a newer session has
/// already replaced it.
struct TranscriptGeneration {
    private(set) var value = 0

    @discardableResult
    mutating func advance() -> Int {
        value += 1
        return value
    }

    func isCurrent(_ token: Int) -> Bool {
        token == value
    }
}

/// Owns the transcription lifecycle: permissions, the temporary session, audio
/// capture, sequential on-device recognition, Markdown rendering, and storage.
/// All user-visible state changes happen on the main actor; capture and
/// recognition run on background queues.
@MainActor
final class TranscriptCoordinator {

    // MARK: - Public state

    private(set) var state: TranscriptState = .idle {
        didSet { onStateChanged?(state) }
    }

    var onStateChanged: ((TranscriptState) -> Void)?
    var onElapsedChanged: ((TimeInterval) -> Void)?
    var onSaved: ((URL) -> Void)?
    var onFailure: ((String) -> Void)?

    /// True when the HUD/menu control should start a session.
    var canStart: Bool {
        switch state {
        case .idle, .saved, .failed: return true
        case .preparing, .recording, .transcribing: return false
        }
    }

    /// True when the HUD/menu control should stop the active session.
    var canStop: Bool {
        if case .recording = state { return true }
        return false
    }

    // MARK: - Dependencies

    private let deps: TranscriptDependencies

    init(dependencies: TranscriptDependencies) {
        self.deps = dependencies
    }

    // MARK: - Session state

    private var generation = TranscriptGeneration()
    private var startedAt: Date?
    private var sessionFolder: URL?
    private var sessionDirectory: URL?
    private var capturedSources: [TranscriptAudioSource] = []
    private(set) var missingSources: [TranscriptAudioSource] = []
    private var capture: AudioCapturing?
    private var sink: ChunkSink?
    private var manifest: TranscriptManifest?
    private var recognitionTask: Task<[TranscriptEntry], Error>?
    private var elapsedTimer: Timer?
    private var lastElapsed: TimeInterval = 0
    private var resetWorkItem: DispatchWorkItem?

    // MARK: - Launch cleanup

    /// Removes audio left by an interrupted previous run. Safe to call at
    /// launch; there is no recovery path that keeps raw audio.
    static func cleanupStaleRecordings(rootDirectory: URL? = nil) {
        TranscriptTempStore.cleanupStaleSessions(rootDirectory: rootDirectory)
    }

    // MARK: - Toggle

    func toggle() {
        if canStop {
            stop()
        } else if canStart {
            start()
        }
    }

    // MARK: - Start

    func start() {
        guard canStart else { return }

        resetWorkItem?.cancel()
        resetWorkItem = nil
        let generation = self.generation.advance()

        state = .preparing

        Task { [weak self] in
            guard let self, self.generation.isCurrent(generation) else { return }

            var createdDirectory: URL?

            do {
                // The folder prompt is the only foreground step and appears
                // before recording, matching first-use Save Note behavior.
                let folder = try self.deps.resolveFolder()
                self.sessionFolder = folder

                await self.deps.preparePermissions()
                guard self.generation.isCurrent(generation) else { return }

                let plan = await self.deps.plan()
                guard self.generation.isCurrent(generation) else { return }

                if let message = self.deps.blockingMessage(plan) {
                    throw TranscriptCoordinatorError.unavailable(message)
                }

                let started = self.deps.now()
                let directory = try self.deps.createSession(started)
                createdDirectory = directory

                self.startedAt = started
                self.sessionDirectory = directory
                self.capturedSources = []
                self.missingSources = plan.missingSources

                let capture = self.deps.makeCapture()
                self.capture = capture

                let sink = ChunkSink()
                self.sink = sink
                capture.onChunk = { [weak self, weak sink] chunk in
                    sink?.yield(chunk)
                    Task { @MainActor [weak self] in
                        self?.recordChunkInManifest(chunk, directory: directory)
                    }
                }
                self.beginRecognition(stream: sink.stream,
                                      directory: directory,
                                      generation: generation)

                let actual = try await capture.start(capturedSources: plan.capturedSources,
                                                     sessionDirectory: directory)
                guard self.generation.isCurrent(generation) else { return }

                self.capturedSources = actual
                self.missingSources = TranscriptAudioSource.allCases.filter { !actual.contains($0) }
                self.state = .recording(startedAt: started)
                self.startTimer()

                let manifest = TranscriptManifest(sessionID: directory.lastPathComponent,
                                                  startedAt: started,
                                                  capturedSources: actual,
                                                  missingSources: self.missingSources,
                                                  chunks: sink.snapshot(),
                                                  sourceOffsets: [:])
                self.manifest = manifest
                try? self.deps.writeManifest(manifest, directory)
            } catch NoteStorageError.cancelled {
                if let createdDirectory {
                    self.deps.removeSession(createdDirectory)
                }
                self.resetToIdle()
            } catch {
                self.fail(error, directory: createdDirectory)
            }
        }
    }

    private func beginRecognition(stream: AsyncStream<TranscriptChunk>,
                                  directory: URL,
                                  generation: Int) {
        let transcriber = deps.transcriber
        let locale = deps.locale()
        let sink = self.sink
        let removeChunk = deps.removeChunk

        recognitionTask = Task.detached(priority: .utility) {
            var entries: [TranscriptEntry] = []
            var processed = 0

            for await chunk in stream {
                let segments = try await transcriber.transcribe(fileURL: chunk.url(in: directory),
                                                                locale: locale)
                entries.append(contentsOf: TranscriptEntry.grouped(segments,
                                                                   source: chunk.source,
                                                                   chunkOffset: chunk.sessionOffset))
                removeChunk(chunk, directory)
                processed += 1
                let total = sink?.count ?? processed
                await MainActor.run { [weak self] in
                    self?.updateProgress(completed: processed,
                                         total: total,
                                         generation: generation)
                }
            }

            return TranscriptEntry.removingEcho(TranscriptEntry.merged(entries))
        }
    }

    private func updateProgress(completed: Int, total: Int, generation: Int) {
        guard self.generation.isCurrent(generation) else { return }
        if case .transcribing = state {
            state = .transcribing(completed: completed, total: max(total, completed))
        }
    }

    /// Keeps the on-disk manifest in step with the chunks that have closed, so
    /// a crash leaves a record of every temporary file. This only writes tiny
    /// JSON; the audio itself is already on disk.
    private func recordChunkInManifest(_ chunk: TranscriptChunk, directory: URL) {
        guard var manifest else { return }
        manifest.chunks.append(chunk)
        if manifest.sourceOffsets[chunk.source.rawValue] == nil {
            manifest.sourceOffsets[chunk.source.rawValue] = chunk.sessionOffset
        }
        self.manifest = manifest
        try? deps.writeManifest(manifest, directory)
    }

    // MARK: - Stop

    func stop() {
        guard case .recording(let started) = state else { return }
        guard let folder = sessionFolder, let directory = sessionDirectory else { return }

        resetTimer()
        state = .transcribing(completed: 0, total: sink?.count ?? 0)
        let generation = self.generation.value

        Task { [weak self] in
            guard let self else { return }

            // Flushing the writers yields every remaining chunk before the
            // stream finishes, so recognition sees the complete timeline.
            await self.capture?.stop()
            self.capture?.onChunk = nil
            self.sink?.finish()

            do {
                let entries = try await self.recognitionTask?.value ?? []
                guard self.generation.isCurrent(generation) else { return }

                let ended = self.deps.now()
                let session = TranscriptSession(startedAt: started,
                                                duration: ended.timeIntervalSince(started),
                                                capturedSources: self.capturedSources,
                                                missingSources: self.missingSources,
                                                entries: entries,
                                                languageIdentifier: self.deps.locale().identifier(.bcp47))
                let markdown = TranscriptRenderer.render(.init(session: session,
                                                               title: "Audio transcript",
                                                               createdAt: started))
                let base = self.deps.baseStem(started)
                let stem = self.deps.uniqueStem(base, folder)
                let url = try self.deps.writeTranscript(markdown, stem, folder)

                self.deps.removeSession(directory)
                self.finishSession()
                self.state = .saved(url)
                self.onSaved?(url)
                self.scheduleReset(after: 6)
            } catch {
                self.fail(error, directory: directory)
            }
        }
    }

    // MARK: - Timer

    private func startTimer() {
        resetTimer()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.publishElapsed()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        elapsedTimer = timer
        publishElapsed()
    }

    private func resetTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }

    private func publishElapsed() {
        guard let startedAt, case .recording = state else { return }
        let elapsed = max(0, deps.now().timeIntervalSince(startedAt))
        lastElapsed = elapsed
        onElapsedChanged?(elapsed)
    }

    // MARK: - Terminal states

    private func scheduleReset(after delay: TimeInterval) {
        resetWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if case .saved = self.state {
                self.state = .idle
            } else if case .failed = self.state {
                self.state = .idle
            }
        }
        resetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func resetToIdle() {
        resetTimer()
        finishSession()
        state = .idle
    }

    private func finishSession() {
        resetTimer()
        capture?.onChunk = nil
        capture = nil
        sink = nil
        manifest = nil
        recognitionTask = nil
        sessionFolder = nil
        sessionDirectory = nil
        startedAt = nil
        capturedSources = []
        missingSources = []
    }

    // MARK: - Failure

    private func fail(_ error: Error, directory: URL?) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription

        if let directory {
            deps.removeSession(directory)
        } else if let sessionDirectory {
            deps.removeSession(sessionDirectory)
        }

        resetTimer()
        sink?.finish()
        finishSession()
        state = .failed(message)
        onFailure?(message)
        scheduleReset(after: 6)
    }
}

// MARK: - Chunk sink

/// Thread-safe hand-off between the audio writers and the recognition stream.
/// Audio callbacks yield chunks from background queues; the AsyncStream keeps
/// them in order, and the snapshot is used for progress and the manifest.
private final class ChunkSink {
    let stream: AsyncStream<TranscriptChunk>
    private let continuation: AsyncStream<TranscriptChunk>.Continuation
    private let lock = NSLock()
    private var stored: [TranscriptChunk] = []

    init() {
        var captured: AsyncStream<TranscriptChunk>.Continuation!
        let stream = AsyncStream<TranscriptChunk> { captured = $0 }
        self.stream = stream
        self.continuation = captured
    }

    func yield(_ chunk: TranscriptChunk) {
        lock.lock()
        stored.append(chunk)
        lock.unlock()
        continuation.yield(chunk)
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return stored.count
    }

    func snapshot() -> [TranscriptChunk] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func finish() {
        continuation.finish()
    }
}

// MARK: - Errors

enum TranscriptCoordinatorError: LocalizedError {
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message): return message
        }
    }
}
