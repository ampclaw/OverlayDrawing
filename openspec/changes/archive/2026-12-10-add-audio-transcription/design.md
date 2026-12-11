## Context

See `proposal.md` for motivation and `specs/audio-transcription/spec.md` for behavior. The app is a menu-bar `LSUIElement` overlay with a floating HUD, a two-phase note exporter, and a remembered notes folder. It already asks for Screen Recording to capture the screen and uses on-device Vision/Foundation Models for notes. It has no audio pipeline, microphone usage string, or speech-recognition usage string today.

The existing deployment target is macOS 13.0. `ScreenCaptureKit` system-audio capture and `SFSpeechRecognizer` on-device recognition are available there; the new `SpeechAnalyzer` APIs are not, so the first implementation uses the older Speech APIs behind a small abstraction.

## Goals / Non-Goals

**Goals:**

- Capture microphone and system audio concurrently without adding echo cancellation or a real-time mixer.
- Keep all audio and recognized text local, with an explicit refusal when on-device recognition is unavailable.
- Save a standalone, portable Markdown transcript quickly and atomically in the existing notes folder.
- Keep recording and transcription off the main thread and visible through non-blocking HUD status.
- Bound temporary storage and post-stop waiting time for long recordings.

**Non-Goals:**

- Cloud transcription, translation, summarization, or speaker diarization.
- Persisting raw audio after a transcript is written.
- Real-time captions while recording.
- A transcript editor, search UI, or transcript library inside the app.
- Language selection UI; the preferred system language is used.
- Changing the existing knowledge-note format or the Save Note pipeline.

## Decisions

### 1. Record microphone and system audio as two independent sources

Use `AVAudioEngine` input taps for the microphone and a `ScreenCaptureKit` `SCStream` audio output for system audio. Write each source to its own temporary chunk files instead of mixing them live.

- **Why:** the two sources have different formats and clocks, and a live mixer plus echo cancellation adds substantial failure modes. Independent recording lets each source succeed or degrade on its own.
- **Alternative considered:** `AVAudioMixerNode` mixing microphone and converted `SCStream` buffers. Rejected because buffer format conversion, timing alignment, and echo handling would dominate the implementation.
- **Alignment:** each source records its first-sample offset from a shared session start. Entries are merged by `startOffset + chunkOffset + segmentTimestamp`. This is accurate enough for readable chronological transcripts, not sample-accurate synchronization.

### 2. Transcribe on-device with `SFSpeechRecognizer`

Set `requiresOnDeviceRecognition = true` on every recognition request and refuse to run when `supportsOnDeviceRecognition` is false for the preferred locale.

- **Why:** the app's privacy contract is on-device only, and the spec forbids cloud fallback. `SFSpeechRecognizer` is the only on-device speech API that supports the macOS 13 deployment floor.
- **Alternative considered:** `SpeechAnalyzer` / `SpeechTranscriber` on macOS 26+. Deferred; the recognizer sits behind a `SpeechTranscribing` protocol so a newer implementation can replace it later without changing the pipeline.
- **Locale:** use `Locale.current`; if that locale is unsupported or has no on-device model, show an actionable error before recording. Do not silently switch languages.

### 3. Rotate audio into chunks and transcribe while recording

Rotate each source into roughly 45-second PCM chunks. When a chunk closes, enqueue it for sequential on-device recognition. When recording stops, transcribe only the final open chunks and wait for the queue to drain.

- **Why:** `SFSpeechRecognizer` requests are bounded, long files increase memory and post-stop latency, and this keeps temporary disk use to a couple of chunks per source instead of the whole meeting.
- **Storage format:** 16 kHz mono 16-bit PCM in temporary CAF files. This is accepted by Speech, needs no lossy encoder, and keeps conversion simple.
- **Ordering:** every chunk carries source, index, session offset, and duration. Recognized word segments are grouped into utterances, then entries are sorted by absolute start time and source before rendering. Microphone utterances that substantially repeat a nearby system-audio utterance are dropped to suppress speaker echo; microphone-only speech is kept.
- **Progress:** the HUD shows the number of completed chunks while recording continues, and "Transcribing…" for the final chunks after stop.

### 4. Use a temporary session directory and delete aggressively

Create one temporary directory per session under the system temporary directory. Write a small JSON manifest with session start, source offsets, chunk files, and source status. Delete each chunk as soon as its transcript entry is persisted in memory. On success, failure, or app relaunch, remove the whole session directory.

- **Why:** raw audio is the most sensitive artifact. Deleting per chunk keeps the window small and makes crash cleanup deterministic.
- **Manifest:** lets the app identify stale recordings on launch and supports future recovery without adding it now.

### 5. Save a standalone Markdown transcript through `NoteStorage`

Reuse `NoteStorage.resolveFolder()`, `NoteSlug`, and the unique-stem collision rule. Add a Markdown-only atomic write path that does not create an `assets/` image.

- **Filename:** `<local timestamp>-audio-transcript.md`, with a numeric suffix on collision.
- **Frontmatter:** `title`, `created` with local offset, `note_type: "transcript"`, `duration`, `sources`, `generator`, and `transcription: "on-device"`.
- **Body:** a `## Transcript` section with one list item per grouped utterance: `- **[mm:ss] Microphone:** text` or `- **[mm:ss] System audio:** text`. Empty sessions state that no speech was detected.
- **Why standalone:** the user selected separate transcript files, and a transcript may span a meeting with no drawing. Keeping it independent avoids mutating a knowledge note or inventing an image.

### 6. Add a separate transcript status pill

The existing note status pill stays on the tool row. Add a second compact pill on the right end of the third row for recording/transcription status, so a note save and a recording can show progress at the same time.

- **Recording:** red dot, `Recording 00:42`.
- **Transcribing:** spinner, `Transcribing 2/6…`.
- **Saved:** green `Transcript saved` plus an **Open** link.
- **Failed:** orange/red `Transcription failed` with the failure card carrying details.
- **Why not reuse the note pill:** note saves and recordings are independent and may overlap; a single pill would hide one operation or let an older stage clear a newer one.

### 7. Widen the HUD and add the Transcribe control

Add a `🎙` / `⏹` / `⏳` button after Clear and widen the HUD from 512 to 560 points so the existing buttons keep their size and spacing. Move minimize/close right by the added width.

- **Menu:** add **Start Transcription** / **Stop Transcription** with `⌃⌥⌘T` and a separate **Open Last Transcript** item.
- **Shortcut:** use `⌃⌥⌘T` rather than `⌘⇧T`, which is commonly bound to "reopen closed tab" in browsers and would be intrusive for a global monitor.
- **Why:** the first row has no free space, and shrinking existing controls would hurt the drawing workflow.

### 8. Coordinate recording and transcription through one state machine

Add a `TranscriptCoordinator` on the main actor with states: `idle`, `preparing`, `recording`, `transcribing`, `saved`, `failed`. It owns permission checks, folder resolution, the audio session, the recognition queue, the HUD timer, and the saved-file URL.

- The Transcribe control toggles start/stop only when the state allows it.
- Note saving and transcript saving remain independent; both can run concurrently.
- A generation token prevents a stale transcription from overwriting the HUD of a newer session.
- Recording and recognition run off the main actor. Only the timer, state transitions, and HUD updates touch the main actor.

### 9. Preflight permissions and degrade by source

Before recording:

1. Resolve the notes folder (first-use prompt).
2. Request microphone access with `AVCaptureDevice.requestAccess(for: .audio)`.
3. Request speech-recognition authorization with `SFSpeechRecognizer.requestAuthorization`.
4. Check on-device support for the preferred locale.
5. Check Screen Recording for system audio.

If microphone or speech permission is denied, do not start. If system audio is unavailable, continue with microphone only and record the degraded source list. If neither source works, fail before writing anything.

`Info.plist` gains `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription`, both stating that audio is transcribed on-device and never uploaded. System audio reuses the existing Screen Recording grant.

### 10. Test the deterministic parts without hardware

Most of the feature is testable with fakes: chunk offset math, merge ordering, transcript rendering/YAML escaping, filename collision handling, temp cleanup, state transitions, and permission-gating decisions. Manual tests cover real microphone/system-audio capture, long recordings, locale refusal, and permission denial.

## Risks / Trade-offs

| Risk | Mitigation |
|---|---|
| Speech recognizer request limits cut off long recordings | Rotate into ~45-second chunks, keep absolute offsets, and transcribe sequentially. |
| On-device locale or model unavailable | Preflight `supportsOnDeviceRecognition`; refuse before recording rather than falling back to the network. |
| System audio permission denied | Continue with microphone only, label the missing source in the transcript, and report the degraded capture. |
| Microphone picks up speaker audio, duplicating system-audio lines | Keep source labels and timestamps; document headphones as the clean setup. Deduplication is deferred because it can remove genuinely repeated speech. |
| Temporary audio is left after a crash | Store everything under one session temp directory and delete stale session directories on launch. |
| Recognition competes with drawing for CPU | Transcribe one chunk at a time at utility priority, cache nothing larger than a chunk, and keep UI/throttling work on the main actor. |
| Pipelined transcription produces entries out of order | Sort by absolute timestamp after all chunks finish; never rely on completion order. |
| HUD widening breaks the saved-frame/minimize layout | Centralize the new width, update window-control positions, and manually verify minimize/restore plus multi-display placement. |
| `SFSpeechRecognizer` is superseded on newer macOS | Keep it behind a protocol; adopt `SpeechAnalyzer` later without changing capture, storage, or UI. |

## Migration Plan

This is additive. No existing notes, drawings, or settings are migrated.

- Add the new controls and services behind the existing app lifecycle.
- Keep Save Note and PNG export paths untouched.
- If the feature must be rolled back, remove the Transcribe control, menu items, shortcut, and new services. Any transcripts already written are ordinary Markdown files and remain readable.

## Open Questions

None blocking. Speaker diarization, a language picker, optional audio retention, and real-time captions are intentionally deferred.
