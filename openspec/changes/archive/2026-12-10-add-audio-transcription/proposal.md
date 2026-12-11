## Why

The app can turn an annotated screen into a Markdown note, but it cannot capture the spoken context that usually accompanies a meeting, lecture, or video. Users must switch to a separate recorder and transcriber, losing the link between what they saw and what was said. A Transcribe control should capture the microphone and system audio and save an on-device text transcript beside the existing notes.

## What Changes

- Add a **Transcribe** control to the HUD and menu bar with `⌃⌥⌘T` to start and stop recording.
- Record both the default microphone and Mac system audio at the same time, using existing Screen Recording access for system audio.
- Transcribe fully on-device with Apple's Speech framework. There is no cloud fallback: if on-device recognition is unavailable, the operation fails with an actionable message rather than sending audio off the Mac.
- On stop, write a standalone Markdown transcript into the remembered notes folder. The file uses the Mac-local timestamp naming convention, records duration and captured audio sources, and lists timestamped lines labelled **Microphone** or **System audio**.
- Reuse the existing first-use notes-folder prompt and remembered folder. The first transcription may ask for the folder before recording starts.
- Show recording elapsed time and transcription progress in the existing non-blocking status pill, then confirm the save with an **Open** link. Add **Open Last Transcript** to the menu bar after the pill clears.
- Degrade gracefully when one source is unavailable: keep recording the other source, label the saved sources, and report the missing source in the note. If neither source can be captured, fail without writing a partial file.
- Do not retain raw audio after transcription. Temporary recordings are removed on success, failure, or cancellation.
- Request microphone and speech-recognition permission with clear on-device usage strings.
- Add no breaking changes to drawing, PNG export, or the existing Save Note flow.

## Capabilities

### New Capabilities

- `audio-transcription`: On-device microphone and system-audio recording, speech-to-text transcription, standalone Markdown transcript storage, HUD/menu controls, permissions, progress, and privacy behavior.

### Modified Capabilities

None.

## Impact

- **UI:** `ToolbarPanel` gains a Transcribe button, recording timer, transcription status, and transcript Open link. `AppDelegate` gains a menu item, `⌃⌥⌘T` hotkey, and Open Last Transcript action. The HUD may be widened to fit the new control without shrinking existing buttons.
- **New services:** audio capture for microphone and system audio, on-device speech recognition with chunking for long recordings, transcript sentence/segment merging, Markdown rendering, and atomic transcript storage.
- **Existing code:** `NoteStorage` gains a standalone Markdown write path that shares folder resolution and collision handling; `Info.plist` gains `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription`; Welcome, README, docs, and DMG read-me describe the feature.
- **Frameworks:** AVFoundation for microphone capture and audio I/O, ScreenCaptureKit for system audio, Speech for on-device transcription.
- **Permissions:** Microphone, Speech Recognition, and existing Screen Recording for system audio. Denial or missing hardware must not crash the app or block drawing.
- **Privacy:** Audio and transcripts stay on the Mac, temporary audio is deleted, and no transcript or audio is logged or uploaded.
- **Compatibility:** Recording and transcription target macOS 13+. On-device locale support varies; unsupported locales fail clearly rather than using a network model.
