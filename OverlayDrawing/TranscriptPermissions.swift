import AVFoundation
import CoreGraphics
import Foundation
import Speech

/// Permission and availability preflight for transcription. Everything here is
/// on-device; the helpers only report what the system allows the app to do.
enum TranscriptPermissions {

    enum Status: Equatable {
        case notDetermined
        case granted
        case denied
        case restricted

        var isGranted: Bool { self == .granted }
    }

    // MARK: - Current status

    static func microphoneStatus() -> Status {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .denied
        }
    }

    static func speechRecognitionStatus() -> Status {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .denied
        }
    }

    /// Screen Recording already governs system-audio capture; this check never
    /// prompts, so a missing grant simply degrades the session to microphone.
    static func systemAudioAvailable() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    // MARK: - Requests

    @discardableResult
    static func requestMicrophoneAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    @discardableResult
    static func requestSpeechRecognitionAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    // MARK: - On-device locale

    static func preferredLocale() -> Locale {
        Locale.current
    }

    static func onDeviceSupported(locale: Locale) -> Bool {
        guard let recognizer = SFSpeechRecognizer(locale: locale) else { return false }
        return recognizer.supportsOnDeviceRecognition
    }

    // MARK: - Messaging

    /// A single actionable sentence for the first blocker, or nil when the
    /// session can start.
    static func blockingMessage(plan: TranscriptSourcePlan) -> String? {
        if !plan.speechReady {
            return "Speech Recognition permission is required. Enable OverlayDrawing in System Settings → Privacy & Security → Speech Recognition, then try again."
        }
        if !plan.onDeviceReady {
            let language = preferredLocale().identifier(.bcp47)
            return "On-device speech recognition is unavailable for \(language). Add the language or its on-device model in System Settings, or choose a supported system language. Audio is never sent to a server."
        }
        if !plan.canStart {
            return "No audio source can be captured. Allow microphone access or Screen Recording for system audio, then try again. No transcript was written."
        }
        return nil
    }
}
