## 1. Foundations

- [x] 1.1 Add `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` to `Info.plist`, stating that audio is transcribed on-device and never uploaded.
- [x] 1.2 Define transcript models for source, entry, session, duration, captured sources, and recognition state.
- [x] 1.3 Add a permission helper that reports microphone, speech-recognition, screen-recording, and on-device locale availability with actionable messages.
- [x] 1.4 Add a per-session temporary directory, a JSON manifest, and stale-session cleanup at launch.
- [x] 1.5 Add unit tests for transcript models, duration formatting, source labels, and manifest cleanup.

## 2. Audio Capture

- [x] 2.1 Implement microphone capture with an `AVAudioEngine` input tap converted to 16 kHz mono 16-bit PCM.
- [x] 2.2 Implement system-audio capture with a `ScreenCaptureKit` stream that enables audio, excludes the app's own audio, and converts sample buffers to the same PCM format.
- [x] 2.3 Implement roughly 45-second chunk rotation per source, with session and source offsets written to the manifest.
- [x] 2.4 Implement degraded capture so microphone-only or system-audio-only sessions start, continue, and record the missing source.
- [x] 2.5 Add unit tests for chunk rotation, absolute offset math, and source-degradation decisions using fake buffers.
- [x] 2.6 Manually verify microphone capture, system-audio capture, and both sources together on real hardware.

## 3. On-Device Transcription

- [x] 3.1 Add a `SpeechTranscribing` abstraction and an `SFSpeechRecognizer` implementation with `requiresOnDeviceRecognition = true`.
- [x] 3.2 Preflight the preferred locale and `supportsOnDeviceRecognition` before recording; refuse with a clear message when unavailable.
- [x] 3.3 Implement a sequential chunk recognition queue that transcribes rotated chunks while recording continues.
- [x] 3.4 Convert recognized segments into transcript entries with absolute timestamps and source labels.
- [x] 3.5 Merge entries by absolute start time and source after the queue drains, preserving chunk-boundary order.
- [x] 3.6 Report chunk progress and propagate recognition errors without writing a partial transcript.
- [x] 3.7 Add unit tests for queue ordering, offset conversion, merge ordering, and failure propagation.
- [x] 3.8 Manually verify an on-device recording longer than two chunks and confirm the timeline is continuous.

## 4. Transcript Rendering And Storage

- [x] 4.1 Implement a Markdown transcript renderer with stable frontmatter, local-offset timestamp, duration, sources, on-device marker, and timestamped entries.
- [x] 4.2 Render a clear no-speech message while still recording duration and captured sources.
- [x] 4.3 Add YAML escaping and HTML-safe body escaping for transcript text and metadata.
- [x] 4.4 Extend `NoteStorage` with an atomic standalone Markdown write path that reuses folder resolution and unique stems.
- [x] 4.5 Name transcripts `<local timestamp>-audio-transcript.md` and append a numeric suffix on collision.
- [x] 4.6 Add unit tests for frontmatter escaping, timestamp rendering, no-speech output, naming, and collision handling.

## 5. Coordinator And Lifecycle

- [x] 5.1 Implement a `TranscriptCoordinator` state machine covering idle, preparing, recording, transcribing, saved, and failed.
- [x] 5.2 Keep transcription independent from note saving, with a generation token so stale work cannot overwrite newer HUD state.
- [x] 5.3 Wire the recording timer, chunk progress, saved-file URL, failure reporting, and Open action.
- [x] 5.4 Delete temp chunks incrementally after recognition and remove the whole session directory on success, failure, or launch cleanup.
- [x] 5.5 Add unit tests for state transitions, permission gating, generation handling, and cleanup with fake services.

## 6. HUD And Menu

- [x] 6.1 Widen the HUD from 512 to 560 points, move the window controls, and keep every existing control at its current size.
- [x] 6.2 Add a transcript status pill on the third row for Recording, Transcribing, Transcript saved, and Transcription failed.
- [x] 6.3 Add the Transcribe button with idle, recording, and transcribing states, elapsed time, and a stop action.
- [x] 6.4 Add the transcript Open link and a separate Open Last Transcript menu item with correct enablement.
- [x] 6.5 Add Start Transcription / Stop Transcription to the menu bar and wire the `⌃⌥⌘T` shortcut.
- [ ] 6.6 Verify the note status pill and transcript status pill can overlap without one clearing the other.
- [ ] 6.7 Manually verify drawing, hold-to-draw, auto-fade, PNG export, and Save Note all remain usable during recording.

## 7. Documentation And Validation

- [x] 7.1 Document the Transcribe control, permissions, on-device behavior, transcript format, and shortcut in README, Welcome, docs, and the DMG read-me.
- [x] 7.2 Run the unit test suite, Release build, and `openspec validate --strict`.
- [ ] 7.3 Manually verify permissions denied, unsupported locale, microphone-only, system-only, no speech, special characters, Open link, Open Last Transcript, and app-quit cleanup.
- [x] 7.4 Build the DMG, install the signed app in `/Applications`, and verify its signature and binary hash.

## 8. Privacy Audit

- [x] 8.1 Confirm no network request can carry audio, recognized text, or transcript content.
- [x] 8.2 Confirm raw audio is never persisted after success or failure and stale sessions are removed at launch.
- [x] 8.3 Confirm audio and transcript content are not written to logs or crash messages.
