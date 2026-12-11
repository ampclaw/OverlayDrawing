import Foundation

// MARK: - Sources

/// The two independent audio sources a transcription session can capture.
enum TranscriptAudioSource: String, Codable, CaseIterable {
    case microphone
    case systemAudio

    /// Human-readable label used in the saved transcript.
    var label: String {
        switch self {
        case .microphone: return "Microphone"
        case .systemAudio: return "System audio"
        }
    }

    /// ASCII-safe identifier used in temporary file names.
    var slug: String {
        switch self {
        case .microphone: return "microphone"
        case .systemAudio: return "system-audio"
        }
    }

    /// Stable display and merge order.
    var sortIndex: Int {
        switch self {
        case .microphone: return 0
        case .systemAudio: return 1
        }
    }

    /// Returns the known sources in canonical order, dropping duplicates.
    static func ordered(_ sources: [TranscriptAudioSource]) -> [TranscriptAudioSource] {
        allCases.filter { sources.contains($0) }
    }
}

// MARK: - Entries

/// One recognized span of speech. `startTime` and `endTime` are absolute offsets
/// from the start of the recording, in seconds, so entries from the microphone
/// and system audio can be merged onto one timeline.
struct TranscriptEntry: Equatable {
    let source: TranscriptAudioSource
    let text: String
    let startTime: TimeInterval
    let endTime: TimeInterval
    let confidence: Float?

    init(source: TranscriptAudioSource,
         text: String,
         startTime: TimeInterval,
         duration: TimeInterval = 0,
         confidence: Float? = nil) {
        self.source = source
        self.text = text
        self.startTime = max(0, startTime)
        self.endTime = max(self.startTime, self.startTime + max(0, duration))
        self.confidence = confidence
    }

    var clockText: String { TranscriptDuration.clock(startTime) }

    var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Utterance grouping

    /// Groups word-level recognizer segments into readable utterances. A new
    /// entry starts after a pause, at sentence punctuation, or when a phrase
    /// grows too long, so the transcript reads in sentences instead of one
    /// bullet per word.
    static func grouped(_ segments: [RecognizedSegment],
                        source: TranscriptAudioSource,
                        chunkOffset: TimeInterval,
                        pause: TimeInterval = 0.8,
                        maximumWords: Int = 40,
                        maximumDuration: TimeInterval = 25) -> [TranscriptEntry] {
        var entries: [TranscriptEntry] = []
        var texts: [String] = []
        var wordCount = 0
        var start: TimeInterval?
        var end: TimeInterval = 0
        var confidences: [Float] = []

        func flush() {
            if let start, !texts.isEmpty {
                let confidence: Float? = confidences.isEmpty
                    ? nil
                    : confidences.reduce(0, +) / Float(confidences.count)
                entries.append(TranscriptEntry(source: source,
                                               text: texts.joined(separator: " "),
                                               startTime: start,
                                               duration: max(0, end - start),
                                               confidence: confidence))
            }
            texts = []
            wordCount = 0
            start = nil
            end = 0
            confidences = []
        }

        for segment in segments.sorted(by: { $0.startTime < $1.startTime }) {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            let segmentStart = chunkOffset + max(0, segment.startTime)
            let segmentEnd = segmentStart + max(0, segment.duration)
            let addedWords = text.split(whereSeparator: \.isWhitespace).count

            if let currentStart = start {
                let longPause = segmentStart - end > pause
                let tooLong = segmentEnd - currentStart > maximumDuration
                let tooManyWords = wordCount + addedWords > maximumWords
                if longPause || tooLong || tooManyWords {
                    flush()
                }
            }

            if start == nil { start = segmentStart }
            texts.append(text)
            wordCount += addedWords
            end = max(end, segmentEnd)
            if let confidence = segment.confidence {
                confidences.append(confidence)
            }

            if let last = text.last, ".!?".contains(last) {
                flush()
            }
        }

        flush()
        return entries
    }

    // MARK: - Echo suppression

    /// Drops microphone entries that substantially repeat a system-audio entry
    /// within a short window. Speakers leak into the microphone, which would
    /// otherwise put every sentence in the transcript twice. Microphone-only
    /// speech has no matching system-audio entry and is kept unchanged.
    static func removingEcho(_ entries: [TranscriptEntry],
                             window: TimeInterval = 1.5,
                             threshold: Double = 0.6) -> [TranscriptEntry] {
        let systemEntries = entries.filter { $0.source == .systemAudio }
        guard !systemEntries.isEmpty else { return entries }

        let systemTokenSets = systemEntries.map { (entry: $0, tokens: tokens(in: $0.text)) }

        return entries.filter { entry in
            guard entry.source == .microphone else { return true }

            let microphoneTokens = tokens(in: entry.text)
            guard !microphoneTokens.isEmpty else { return true }

            for candidate in systemTokenSets {
                let system = candidate.entry
                let overlapsInTime = entry.startTime <= system.endTime + window
                    && system.startTime <= entry.endTime + window
                guard overlapsInTime else { continue }

                let shared = microphoneTokens.filter { candidate.tokens.contains($0) }.count
                let ratio = Double(shared) / Double(microphoneTokens.count)
                if ratio >= threshold {
                    return false
                }
            }
            return true
        }
    }

    private static func tokens(in text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Chronological order, then microphones before system audio, then the
    /// original insertion order. A stable sort keeps chunk boundaries readable.
    static func merged(_ entries: [TranscriptEntry]) -> [TranscriptEntry] {
        entries.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.startTime != rhs.element.startTime {
                    return lhs.element.startTime < rhs.element.startTime
                }
                if lhs.element.source != rhs.element.source {
                    return lhs.element.source.sortIndex < rhs.element.source.sortIndex
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}

// MARK: - Session

/// Everything needed to render one transcript file.
struct TranscriptSession: Equatable {
    let startedAt: Date
    let duration: TimeInterval
    let capturedSources: [TranscriptAudioSource]
    let missingSources: [TranscriptAudioSource]
    let entries: [TranscriptEntry]
    let languageIdentifier: String?

    init(startedAt: Date,
         duration: TimeInterval,
         capturedSources: [TranscriptAudioSource],
         missingSources: [TranscriptAudioSource] = [],
         entries: [TranscriptEntry],
         languageIdentifier: String? = nil) {
        self.startedAt = startedAt
        self.duration = max(0, duration)
        self.capturedSources = TranscriptAudioSource.ordered(capturedSources)
        self.missingSources = TranscriptAudioSource.ordered(missingSources)
        self.entries = TranscriptEntry.merged(entries)
        self.languageIdentifier = languageIdentifier
    }

    var hasSpeech: Bool {
        entries.contains { !$0.trimmedText.isEmpty }
    }
}

// MARK: - Duration formatting

enum TranscriptDuration {
    /// `mm:ss`, or `h:mm:ss` once the recording passes an hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    /// Human-readable duration used in frontmatter and the body summary.
    static func spoken(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        guard total >= 60 else {
            return total == 1 ? "1 second" : "\(total) seconds"
        }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60

        var parts: [String] = []
        if hours > 0 {
            parts.append(hours == 1 ? "1 hour" : "\(hours) hours")
        }
        if minutes > 0 {
            parts.append(minutes == 1 ? "1 minute" : "\(minutes) minutes")
        }
        if secs > 0 {
            parts.append(secs == 1 ? "1 second" : "\(secs) seconds")
        }
        return parts.joined(separator: " ")
    }
}

// MARK: - Manifest

/// One closed audio chunk written to the temporary session directory.
struct TranscriptChunk: Codable, Equatable, Identifiable {
    let source: TranscriptAudioSource
    let index: Int
    /// Absolute offset of the chunk's first sample from the session start.
    let sessionOffset: TimeInterval
    let duration: TimeInterval
    let fileName: String

    var id: String { "\(source.rawValue)-\(index)" }

    func url(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName)
    }
}

/// Small on-disk record of a live session. It lets the app find and remove
/// stale recordings after a crash without retaining anything after success.
struct TranscriptManifest: Codable, Equatable {
    var sessionID: String
    var startedAt: Date
    var capturedSources: [TranscriptAudioSource]
    var missingSources: [TranscriptAudioSource]
    var chunks: [TranscriptChunk]
    /// Source raw value → offset of its first captured sample, in seconds.
    var sourceOffsets: [String: TimeInterval]

    func chunks(for source: TranscriptAudioSource) -> [TranscriptChunk] {
        chunks.filter { $0.source == source }.sorted { $0.index < $1.index }
    }
}

// MARK: - Recognition state

/// User-visible transcript pipeline state, mirrored into the HUD.
enum TranscriptState: Equatable {
    case idle
    case preparing
    case recording(startedAt: Date)
    case transcribing(completed: Int, total: Int)
    case saved(URL)
    case failed(String)

    var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }

    var isBusy: Bool {
        switch self {
        case .preparing, .recording, .transcribing: return true
        case .idle, .saved, .failed: return false
        }
    }

    var allowsOpeningSavedTranscript: Bool {
        if case .saved = self { return true }
        return false
    }
}

// MARK: - Source planning

/// Pure decision of what can be captured. Kept free of AVFoundation and
/// ScreenCaptureKit so it can be unit tested without hardware or permissions.
struct TranscriptSourcePlan: Equatable {
    let useMicrophone: Bool
    let useSystemAudio: Bool
    let speechReady: Bool
    let onDeviceReady: Bool

    var canStart: Bool {
        guard speechReady, onDeviceReady else { return false }
        return useMicrophone || useSystemAudio
    }

    var capturedSources: [TranscriptAudioSource] {
        var sources: [TranscriptAudioSource] = []
        if useMicrophone { sources.append(.microphone) }
        if useSystemAudio { sources.append(.systemAudio) }
        return sources
    }

    var missingSources: [TranscriptAudioSource] {
        TranscriptAudioSource.allCases.filter { !capturedSources.contains($0) }
    }

    static func make(microphoneGranted: Bool,
                     speechGranted: Bool,
                     onDeviceSupported: Bool,
                     systemAudioAvailable: Bool) -> TranscriptSourcePlan {
        TranscriptSourcePlan(useMicrophone: microphoneGranted,
                             useSystemAudio: systemAudioAvailable,
                             speechReady: speechGranted,
                             onDeviceReady: onDeviceSupported)
    }
}
