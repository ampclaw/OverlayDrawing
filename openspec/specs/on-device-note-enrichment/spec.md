# on-device-note-enrichment Specification

## Purpose

Add a private, optional layer of semantic understanding to exported notes using Apple's on-device Foundation Models, without sending screen contents or transcripts off the device.

## Requirements

### Requirement: Enrichment is on-device only

The system SHALL use only the system on-device language model and SHALL NOT transmit screenshots, OCR text, strokes, or generated notes to a network service.

#### Scenario: Normal enrichment

- **WHEN** enrichment runs
- **THEN** all inference happens through the on-device system model

#### Scenario: No cloud fallback

- **WHEN** the on-device model is unavailable
- **THEN** the system does not fall back to a cloud model or network request

### Requirement: Availability is checked before enrichment

The system SHALL check whether the on-device model is available and whether its language supports the captured content before generating enrichment.

#### Scenario: Model available

- **WHEN** the on-device model reports available
- **THEN** the system may generate title, summary, tags, and freehand descriptions

#### Scenario: Apple Intelligence disabled

- **WHEN** the model reports unavailable
- **THEN** the system skips enrichment and still saves the deterministic note

#### Scenario: Unsupported language

- **WHEN** the captured text is in a language the model does not support
- **THEN** the system skips model-generated prose rather than producing unreliable output

### Requirement: Model output is structured and bounded

The system SHALL request structured enrichment fields for a knowledge note — title, summary, key points, terms, questions, references, tags, and annotation notes — and SHALL keep the prompt within the model's context budget. The prompt SHALL present primary-window text before background text.

#### Scenario: Structured result

- **WHEN** enrichment succeeds
- **THEN** the result supplies a title, a one-sentence summary, three to six key points, up to six terms with short details, up to three genuine questions, up to four grounded references, tags, and optional annotation descriptions as separate fields

#### Scenario: Section is empty

- **WHEN** the model has nothing useful for a section such as terms or questions
- **THEN** it returns an empty list and the note omits that section rather than padding it

#### Scenario: Long transcript

- **WHEN** the OCR transcript would exceed the model's context budget
- **THEN** the system sends a bounded selection of text and still writes the full transcript directly from OCR

### Requirement: References are grounded in visible material

The system SHALL treat model-proposed book, article, document, and web references as suggestions that must be validated against the OCR text or the source window title. The system SHALL discard any reference it cannot find.

#### Scenario: Valid reference

- **WHEN** the model returns a book, article, document title, or URL that appears in the OCR text or window title
- **THEN** the note may include it in the References section

#### Scenario: Invented reference

- **WHEN** the model returns a title or URL that does not appear in the OCR text or window title
- **THEN** the system discards it and does not place it in the note

#### Scenario: Deterministic references

- **WHEN** OCR contains a URL or file path
- **THEN** the system lists it in the References section even if enrichment is unavailable

### Requirement: Enrichment updates a saved draft in place

The system SHALL not make the initial save wait for language-model generation. After the deterministic note is written, enrichment SHALL update that same Markdown file and SHALL leave the image and filename untouched.

#### Scenario: Saved draft is enriched

- **WHEN** the model finishes after the deterministic note is already on disk
- **THEN** the system rewrites the Markdown body with the generated sections
- **AND** the note keeps the same filename and image asset
- **AND** the atomic rewrite never leaves a partially written Markdown file

#### Scenario: Enrichment is slower than expected

- **WHEN** the model does not finish within the configured timeout
- **THEN** the system cancels enrichment, keeps the deterministic note, and reports that the summary is unavailable

### Requirement: Exact quotations are never model-authored

The system SHALL treat OCR and stroke geometry as the only source of quoted text. Any model-provided quotation that does not match the OCR transcript SHALL be discarded.

#### Scenario: Valid model quotation

- **WHEN** the model returns a quotation that exactly matches an OCR line
- **THEN** the system may use it in an explanatory sentence

#### Scenario: Invalid model quotation

- **WHEN** the model returns a quotation that is not present in the OCR transcript
- **THEN** the system discards the quotation and does not place it in the note

#### Scenario: Highlights section

- **WHEN** the note is assembled
- **THEN** every item in the highlights section comes from OCR lines covered by highlighter strokes

### Requirement: Handwriting and freehand marks can be transcribed

The system SHALL crop freehand regions and optionally ask the on-device model to transcribe or describe them. The result SHALL be labelled as AI-generated.

#### Scenario: Legible handwriting

- **WHEN** a freehand crop contains legible handwriting
- **THEN** the note includes the transcription in the annotations section with an AI label

#### Scenario: Unclear handwriting

- **WHEN** the model cannot read a freehand mark confidently
- **THEN** the note omits or marks the unsure text instead of inventing words

### Requirement: AI-generated content is clearly labelled

The system SHALL distinguish model-generated prose from deterministic OCR and geometry output.

#### Scenario: Summary label

- **WHEN** the note contains a model-generated summary
- **THEN** the summary is visibly labelled as generated on-device

#### Scenario: Frontmatter marker

- **WHEN** enrichment was used
- **THEN** the frontmatter records that on-device AI generated part of the note

### Requirement: Enrichment failure does not block saving

The system SHALL handle refusals, timeouts, context errors, and model errors without discarding the deterministic note.

#### Scenario: Model refusal

- **WHEN** the model refuses to generate content
- **THEN** the system saves the note without AI prose and reports the refusal non-blockingly

#### Scenario: Context exceeded

- **WHEN** generation exceeds the context limit
- **THEN** the system retries with a smaller selection or saves the deterministic note

#### Scenario: Timeout

- **WHEN** generation does not finish within the configured time
- **THEN** the system cancels enrichment and saves the deterministic note

### Requirement: Model warm-up does not degrade the drawing experience

The system SHALL warm up OCR and language-model resources without blocking drawing or input handling.

#### Scenario: Warm-up in progress

- **WHEN** the user draws while OCR or model resources are warming up
- **THEN** pointer input and stroke rendering remain responsive

#### Scenario: First Save Note after launch

- **WHEN** the first note is saved before warm-up completes
- **THEN** the save runs in the background and the drawing UI stays responsive

### Requirement: Temporary screen data is handled locally

The system SHALL keep screenshots and OCR text local and SHALL remove temporary files it creates for enrichment.

#### Scenario: Temporary crop

- **WHEN** the system creates a crop for model input
- **THEN** the crop is kept in a temporary location and removed after the note is written or the operation is cancelled

#### Scenario: No transcript logging

- **WHEN** enrichment runs
- **THEN** the OCR transcript and screenshot are not written to logs or sent off-device
