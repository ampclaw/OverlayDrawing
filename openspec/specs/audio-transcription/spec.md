# audio-transcription Specification

## Purpose

Capture the microphone and Mac system audio locally, turn the speech into text on-device, and save a standalone Markdown transcript in the user's notes folder without sending audio or text off the Mac.

## Requirements

### Requirement: Transcribe control is available from the HUD, menu, and shortcut

The system SHALL provide a Transcribe control in the HUD, a matching menu-bar item, and the `⌃⌥⌘T` shortcut. Starting or stopping transcription SHALL NOT change the drawing mode, existing strokes, or the Save Note behavior.

#### Scenario: Start from the HUD

- **WHEN** the user activates Transcribe while idle
- **THEN** recording starts and the control changes to a stop action
- **AND** the elapsed recording time is visible

#### Scenario: Start from the menu or shortcut

- **WHEN** the user chooses Start Transcription or presses `⌃⌥⌘T`
- **THEN** recording starts the same way as the HUD control

#### Scenario: Existing actions are unchanged

- **WHEN** the user draws, exports a PNG, or saves a note while not recording
- **THEN** those actions behave exactly as before
- **AND** no transcript file is created

### Requirement: Recording captures microphone and system audio

The system SHALL record the default microphone and Mac system audio concurrently while a transcription session is active. Each captured source SHALL be identified as Microphone or System audio in the saved transcript.

#### Scenario: Both sources are available

- **WHEN** both microphone and system audio can be captured
- **THEN** both are recorded for the same session
- **AND** the transcript identifies the source of each entry

#### Scenario: One source is unavailable

- **WHEN** one source cannot be captured because permission, hardware, or configuration prevents it
- **THEN** the other source continues recording
- **AND** the saved transcript lists the captured sources and notes the missing one
- **AND** the HUD reports the degraded capture without ending the session

#### Scenario: No source is available

- **WHEN** neither microphone nor system audio can be captured
- **THEN** recording does not start
- **AND** the system explains what to enable
- **AND** no transcript file is written

### Requirement: Transcription is fully on-device

The system SHALL perform speech recognition with the system on-device recognizer and SHALL NOT send audio, recognized text, or transcript content to a network service.

#### Scenario: Normal transcription

- **WHEN** a recording is transcribed
- **THEN** all recognition runs on-device
- **AND** no network request carries audio or transcript content

#### Scenario: On-device recognition is unavailable

- **WHEN** the preferred language has no on-device recognizer or the on-device model is unavailable
- **THEN** the system does not fall back to a network recognizer
- **AND** it tells the user that on-device transcription is unavailable
- **AND** it does not save a transcript with unreliable text

#### Scenario: Unsupported language

- **WHEN** the preferred language is not supported by the on-device recognizer
- **THEN** the system refuses the session before recording starts
- **AND** it identifies the language limitation

### Requirement: HUD shows recording and transcription progress without blocking

While recording or transcribing, the system SHALL show a compact, non-blocking status in the toolbar that includes the recording elapsed time and the transcription stage. The status MUST NOT open a progress window or block drawing, scrolling, or pointer interaction. On completion the status SHALL briefly confirm the saved transcript and offer to open it; on failure it SHALL indicate the failure without discarding any already-written file.

#### Scenario: Recording is visible

- **WHEN** recording is active
- **THEN** the status shows a recording indicator and elapsed time
- **AND** the Transcribe control shows a stop action

#### Scenario: Transcription is visible

- **WHEN** recording stops and on-device recognition runs
- **THEN** the status shows that transcription is in progress
- **AND** the drawing UI remains responsive

#### Scenario: Completion and failure are visible

- **WHEN** transcription succeeds or fails
- **THEN** the status briefly shows success with an Open link or indicates the failure
- **AND** the status clears itself without requiring a click

### Requirement: Transcript is saved as a standalone Markdown file

The system SHALL write one Markdown transcript file per completed recording into the same remembered notes folder used by Save Note. The first transcription SHALL use the same first-use folder prompt and remembered choice. The transcript SHALL be independent of any knowledge note and SHALL NOT create or modify a knowledge note.

#### Scenario: File location and name

- **WHEN** a recording is transcribed successfully
- **THEN** the notes folder contains a Markdown file named with the Mac-local timestamp and a transcript slug
- **AND** the transcription does not create a knowledge-note Markdown file or image asset

#### Scenario: Filename collision

- **WHEN** a transcript with the same name already exists
- **THEN** the system appends a numeric suffix instead of overwriting the existing file

#### Scenario: First use asks for a folder

- **WHEN** no notes folder has been chosen
- **THEN** the folder picker appears before recording starts
- **AND** cancelling the picker does not start a recording

#### Scenario: Remembered folder is unavailable

- **WHEN** the remembered folder is missing or not writable
- **THEN** the system explains the problem, asks for a usable folder, and does not write a partial transcript

### Requirement: Transcript contains stable frontmatter and timestamped text

The system SHALL write YAML frontmatter with at least the title, a created timestamp with the local UTC offset, transcript note type, duration, captured audio sources, generator, and an on-device transcription marker. The body SHALL contain a transcript section with timestamped utterances, labelled by source. Recognizer word segments SHALL be grouped into readable phrases at pauses, sentence punctuation, or length limits, and microphone entries that merely repeat nearby system-audio speech SHALL be omitted so a sentence is not listed twice. Frontmatter SHALL remain valid YAML when values contain quotes, colons, or line breaks.

#### Scenario: Complete transcript

- **WHEN** speech is recognized
- **THEN** the body lists grouped utterances in chronological order with a timestamp and a Microphone or System audio label
- **AND** the frontmatter records the duration and captured sources

#### Scenario: Echo from speakers is suppressed

- **WHEN** the microphone captures the same speech already recognized from system audio
- **THEN** the duplicated microphone utterance is omitted
- **AND** microphone-only speech is still preserved

#### Scenario: No speech is recognized

- **WHEN** the recording contains no recognizable speech
- **THEN** the system still saves a transcript file that states no speech was detected
- **AND** the file records the duration and captured sources

#### Scenario: Special characters in metadata

- **WHEN** a title, tag, or source label contains a quote, colon, or line break
- **THEN** the written frontmatter remains valid YAML and the body still renders

### Requirement: Transcript text is exactly what was recognized

The system SHALL use recognized speech as the only source of transcript text. It SHALL NOT ask a language model to rewrite, summarize, translate, or invent transcript words. Source labels, timestamps, and duration are deterministic additions; grouping adjacent recognized words and omitting duplicated microphone echoes are deterministic transformations that preserve the recognized wording.

#### Scenario: Recognized words are preserved

- **WHEN** recognition returns text
- **THEN** the saved transcript contains that text without paraphrase or summary

#### Scenario: Low-confidence recognition

- **WHEN** the recognizer reports low confidence
- **THEN** the system keeps the recognized text and does not fill gaps with invented words

### Requirement: Long recordings are transcribed in bounded chunks

The system SHALL split recordings that exceed the recognizer's safe request length into bounded chunks, transcribe them sequentially, and preserve chronological order and correct timestamps across chunk boundaries.

#### Scenario: Recording longer than one chunk

- **WHEN** a recording exceeds the safe single-request length
- **THEN** the system transcribes it in multiple chunks
- **AND** the final transcript keeps the original timeline without dropping or reordering words at boundaries

#### Scenario: Chunk progress is visible

- **WHEN** multiple chunks are processed
- **THEN** the HUD shows that transcription is still running and indicates progress

### Requirement: Temporary audio is removed

The system SHALL keep recordings only in a temporary location and SHALL delete them after the transcript is written or when the transcription fails. The system SHALL clean stale recordings left by an interrupted previous run.

#### Scenario: Successful transcription

- **WHEN** the transcript file is written
- **THEN** the temporary microphone and system-audio recordings are removed

#### Scenario: Failure

- **WHEN** transcription fails
- **THEN** the temporary recordings are removed
- **AND** no partial transcript file remains

#### Scenario: Interrupted previous run

- **WHEN** the app starts and finds recordings left by a previous crash or quit
- **THEN** it removes those temporary recordings

### Requirement: Saved transcript can be opened

The system SHALL show a clickable Open link in the status pill after a transcript is saved, and SHALL keep the most recent transcript openable from the menu bar after the pill clears.

#### Scenario: Open from the status pill

- **WHEN** a transcript has been written
- **THEN** the status pill shows an Open link
- **AND** activating it opens the saved Markdown file in its default application

#### Scenario: Open later

- **WHEN** at least one transcript has been saved during this session
- **THEN** the menu bar offers Open Last Transcript
- **AND** the item is disabled until the first successful transcript save

### Requirement: Recording does not disrupt drawing or note saving

The system SHALL keep pointer input, stroke rendering, hold-to-draw, auto-fade, PNG export, and Save Note usable while recording.

#### Scenario: Draw during recording

- **WHEN** the user draws while a transcription is recording
- **THEN** strokes appear immediately and the recording continues

#### Scenario: Save a note during recording

- **WHEN** the user saves a knowledge note while a transcription is recording
- **THEN** the note is saved normally and the recording continues
- **AND** the note is not modified by the transcript

### Requirement: Required permissions are requested with on-device context

The system SHALL request microphone and speech-recognition permission before the first recording and SHALL explain that audio is transcribed on-device. It SHALL use existing Screen Recording access for system audio and SHALL NOT prompt for permissions unrelated to transcription.

#### Scenario: First recording

- **WHEN** the user starts transcription for the first time
- **THEN** the system requests any missing microphone and speech-recognition permission
- **AND** it explains that audio stays on the Mac

#### Scenario: Permission denied

- **WHEN** microphone or speech-recognition permission is denied
- **THEN** the system explains what to enable
- **AND** it does not start a session that cannot be transcribed
- **AND** it does not write a partial transcript

### Requirement: Failure is reported without a partial file

The system SHALL report capture, recognition, and storage failures through the non-blocking HUD or failure card and SHALL NOT leave a partially written transcript.

#### Scenario: Recognition fails

- **WHEN** on-device recognition returns an error
- **THEN** the system reports the failure
- **AND** it does not write a transcript file

#### Scenario: Storage fails

- **WHEN** the transcript cannot be written
- **THEN** the system reports the failure
- **AND** it does not claim that the transcript was saved
