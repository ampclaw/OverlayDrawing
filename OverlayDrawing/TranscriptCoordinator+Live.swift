import Foundation

/// Production wiring for the transcription pipeline. Kept apart from the state
/// machine so the coordinator compiles and tests without AppKit permission
/// prompts, folder panels, or audio hardware.
extension TranscriptCoordinator {
    convenience init() {
        self.init(dependencies: .live)
    }
}

extension TranscriptDependencies {

    @MainActor
    static var live: TranscriptDependencies {
        TranscriptDependencies(
            resolveFolder: { try NoteStorage.resolveFolder() },
            preparePermissions: {
                // Request the two permissions that gate recognition. Screen
                // Recording is reused for system audio and never prompted here.
                if TranscriptPermissions.microphoneStatus() == .notDetermined {
                    _ = await TranscriptPermissions.requestMicrophoneAccess()
                }
                if TranscriptPermissions.speechRecognitionStatus() == .notDetermined {
                    _ = await TranscriptPermissions.requestSpeechRecognitionAccess()
                }
            },
            plan: {
                TranscriptSourcePlan.make(
                    microphoneGranted: TranscriptPermissions.microphoneStatus().isGranted,
                    speechGranted: TranscriptPermissions.speechRecognitionStatus().isGranted,
                    onDeviceSupported: TranscriptPermissions.onDeviceSupported(
                        locale: TranscriptPermissions.preferredLocale()
                    ),
                    systemAudioAvailable: TranscriptPermissions.systemAudioAvailable()
                )
            },
            blockingMessage: { TranscriptPermissions.blockingMessage(plan: $0) },
            makeCapture: { AudioCaptureController() },
            transcriber: SFSpeechFileTranscriber(),
            locale: { TranscriptPermissions.preferredLocale() },
            now: { Date() },
            createSession: { try TranscriptTempStore.createSession(startedAt: $0) },
            writeManifest: { try TranscriptTempStore.writeManifest($0, in: $1) },
            removeChunk: { TranscriptTempStore.removeChunk($0, in: $1) },
            removeSession: { TranscriptTempStore.removeSession($0) },
            baseStem: { TranscriptRenderer.baseStem(createdAt: $0) },
            uniqueStem: { NoteStorage.uniqueMarkdownStem(base: $0, in: $1) },
            writeTranscript: { try NoteStorage.writeStandaloneMarkdown($0, stem: $1, to: $2) }
        )
    }
}
