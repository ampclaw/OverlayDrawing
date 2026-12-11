import Foundation
import Speech

/// One recognized span returned by a speech engine.
struct RecognizedSegment: Equatable {
    let text: String
    let startTime: TimeInterval
    let duration: TimeInterval
    let confidence: Float?
}

/// Abstraction over on-device speech recognition so the capture pipeline can be
/// tested with a fake and migrated to a newer engine later.
protocol SpeechTranscribing {
    func supportsOnDevice(locale: Locale) -> Bool
    func transcribe(fileURL: URL, locale: Locale) async throws -> [RecognizedSegment]
}

/// `SFSpeechRecognizer` implementation. Every request requires on-device
/// recognition and the app never falls back to a network recognizer.
final class SFSpeechFileTranscriber: SpeechTranscribing {

    func supportsOnDevice(locale: Locale) -> Bool {
        SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition ?? false
    }

    func transcribe(fileURL: URL, locale: Locale) async throws -> [RecognizedSegment] {
        guard let recognizer = SFSpeechRecognizer(locale: locale) else {
            throw SpeechTranscriptionError.unsupportedLocale(locale.identifier)
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw SpeechTranscriptionError.onDeviceUnavailable
        }
        guard recognizer.isAvailable else {
            throw SpeechTranscriptionError.recognizerUnavailable
        }

        let request = SFSpeechURLRecognitionRequest(url: fileURL)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        request.addsPunctuation = true

        return try await withCheckedThrowingContinuation { continuation in
            let gate = RecognitionGate(continuation)

            let task = recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    gate.fail(error)
                    return
                }
                guard let result, result.isFinal else { return }

                let segments = result.bestTranscription.segments.map { segment in
                    RecognizedSegment(text: segment.substring,
                                      startTime: segment.timestamp,
                                      duration: segment.duration,
                                      confidence: segment.confidence)
                }
                gate.succeed(segments)
            }
            gate.task = task
        }
    }
}

/// Resumes a continuation at most once even if the recognizer reports both a
/// final result and an error.
private final class RecognitionGate {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<[RecognizedSegment], Error>?
    private var finished = false
    var task: SFSpeechRecognitionTask?

    init(_ continuation: CheckedContinuation<[RecognizedSegment], Error>) {
        self.continuation = continuation
    }

    func succeed(_ segments: [RecognizedSegment]) {
        finish(with: .success(segments))
    }

    func fail(_ error: Error) {
        finish(with: .failure(error))
    }

    private func finish(with result: Result<[RecognizedSegment], Error>) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, let continuation else { return }
        finished = true
        self.continuation = nil
        task = nil

        switch result {
        case .success(let segments): continuation.resume(returning: segments)
        case .failure(let error): continuation.resume(throwing: error)
        }
    }
}

enum SpeechTranscriptionError: LocalizedError {
    case unsupportedLocale(String)
    case onDeviceUnavailable
    case recognizerUnavailable

    var errorDescription: String? {
        switch self {
        case .unsupportedLocale(let identifier):
            return "The language \(identifier) has no on-device speech recognizer. Audio was not sent to a server. No transcript was written."
        case .onDeviceUnavailable:
            return "On-device speech recognition is unavailable. Audio was not sent to a server, and no transcript was written."
        case .recognizerUnavailable:
            return "The on-device speech recognizer is temporarily unavailable. No transcript was written."
        }
    }
}
