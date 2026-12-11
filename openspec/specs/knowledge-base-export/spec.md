# knowledge-base-export Specification

## Purpose

Let users turn an annotated screen capture into a portable Markdown note that preserves the exact on-screen text, the highlighted passages, and the meaning of each drawn annotation, with the annotated image stored alongside it.

## Requirements

### Requirement: Save Note is available without changing PNG export

The system SHALL provide a Save Note action in addition to the existing Save PNG action. The existing PNG save behavior SHALL remain available and unchanged.

#### Scenario: Save a note from the app

- **WHEN** the user invokes Save Note from the app menu or HUD
- **THEN** the system saves a Markdown note bundle and leaves the current drawing session intact

#### Scenario: Save a PNG

- **WHEN** the user invokes the existing PNG save action
- **THEN** the system saves a composited PNG exactly as before and does not create a Markdown note

### Requirement: Destination folder is chosen once and remembered

The system SHALL ask the user to choose a notes folder on first use, persist that choice, and use it for later notes without prompting.

#### Scenario: First Save Note

- **WHEN** no notes folder has been chosen
- **THEN** the system presents a folder picker and saves the note there after confirmation

#### Scenario: Later Save Note

- **WHEN** a notes folder is already remembered and still writable
- **THEN** the system saves directly into that folder without showing a picker

#### Scenario: Remembered folder is unavailable

- **WHEN** the remembered folder is missing, read-only, or cannot be created
- **THEN** the system explains the problem, asks for another folder, and does not write a partial note

### Requirement: Each save produces a portable note bundle

The system SHALL write one Markdown file and one image asset per note using relative paths, so the folder can be copied or opened in another Markdown tool without fixing links.

#### Scenario: Bundle layout

- **WHEN** a note is saved
- **THEN** the notes folder contains `<slug>.md` and `assets/<slug>.png`
- **AND** the Markdown embeds the image with a relative path

#### Scenario: Filename collision

- **WHEN** a note with the same slug already exists
- **THEN** the system appends a numeric suffix instead of overwriting the existing note or image

### Requirement: Note contains stable frontmatter and required sections

The system SHALL write YAML frontmatter and a Markdown body that remain valid when the title or OCR text contains quotes, colons, or line breaks.

#### Scenario: Frontmatter fields

- **WHEN** a note is saved
- **THEN** the frontmatter includes at least title, created timestamp, tags, note type, generator, and an AI state marker
- **AND** the frontmatter does not expose the capture device, display, or source application as note content

#### Scenario: Body sections

- **WHEN** a note is saved with OCR text available
- **THEN** the body includes the annotated image, a summary section when AI is available, a key-points section, a terms-and-entities section when useful terms are found, an open-questions section when the model raises genuine questions, a highlights section, an annotations section, a references section when relevant material is visible, and a collapsible full transcript
- **AND** the body does not include a generic Source section listing the app, window, display, or capture time

#### Scenario: Unsafe characters in metadata

- **WHEN** the title or a tag contains a quote, colon, or newline
- **THEN** the written frontmatter remains valid YAML and the body still renders

### Requirement: Note references the relevant material, not the capture device

The system SHALL include a References section when the screen or the source window title shows a book title, article or page title, document name, web address, or file path. References SHALL be grounded in recognized text or the window title and SHALL NOT be invented.

#### Scenario: Web address or file path is visible

- **WHEN** OCR recognizes a URL or a file path
- **THEN** the note lists it in the References section
- **AND** a URL is rendered as a clickable Markdown link

#### Scenario: Book, article, or document title is visible

- **WHEN** the model identifies a book, article, page, or document title that appears verbatim in the primary text or window title
- **THEN** the note lists it in the References section with its kind
- **AND** a model-proposed title or URL that does not appear in the recognized text or window title is discarded

#### Scenario: No relevant reference is visible

- **WHEN** the screen shows no useful book, article, document, URL, or file reference
- **THEN** the References section is omitted rather than showing app or display metadata

### Requirement: A fast draft is saved before enrichment finishes

The system SHALL write a complete deterministic note and image as soon as capture and OCR finish, without waiting for the on-device language model. If enrichment is available, the system SHALL update the same Markdown file in place when the model response arrives.

#### Scenario: Save Note with Apple Intelligence available

- **WHEN** the user invokes Save Note
- **THEN** the deterministic note and image are written immediately and the HUD briefly shows Saved
- **AND** the HUD shows that an on-device summary is being added only if enrichment is still running
- **AND** the same Markdown file is rewritten with the summary, terms, questions, and references when enrichment succeeds
- **AND** the filename and image are unchanged by the rewrite

#### Scenario: Enrichment fails after the draft is saved

- **WHEN** the model times out, refuses, or returns unusable output
- **THEN** the deterministic note remains on disk and the HUD indicates that the summary is unavailable
- **AND** the failure does not discard or roll back the saved note

#### Scenario: Save Note without Apple Intelligence

- **WHEN** the on-device model is unavailable
- **THEN** the deterministic note is written once and no background enrichment is attempted

### Requirement: OCR supplies the exact screen text

The system SHALL use on-device text recognition to produce the transcript and the text fragments used for quotes. Language correction and duplicate collapsing are part of recognition, not paraphrase; the stored line text SHALL be the recognizer's output.

#### Scenario: Transcript is complete

- **WHEN** OCR recognizes text on the captured screen
- **THEN** the full transcript section contains the recognized lines in reading order
- **AND** exact duplicate lines are collapsed once
- **AND** each retained line keeps its recognized text exactly

#### Scenario: OCR finds no text

- **WHEN** the captured screen contains no recognizable text
- **THEN** the system still saves the image and note with an empty transcript and a short explanatory notice

#### Scenario: OCR fails

- **WHEN** text recognition returns an error
- **THEN** the system still saves the image and a deterministic note
- **AND** the note states that text extraction was unavailable

### Requirement: Note text is focused on the annotated window

The system SHALL separate recognized text inside the user's drawn marks or the frontmost source window from unrelated text in other windows. The prose sections and model prompt SHALL prioritize the focused text, while the collapsible transcript SHALL retain the remaining text under a background heading. The saved image SHALL still show the full screen.

#### Scenario: Marks identify the focus

- **WHEN** the user drew any shape, highlight, underline, arrow, or freehand mark
- **THEN** text inside the marks' bounding region is treated as primary
- **AND** text elsewhere on screen is listed separately in the transcript

#### Scenario: No marks were drawn

- **WHEN** the note is saved without any drawn marks
- **THEN** the frontmost source window is used as the primary region when its frame is available
- **AND** all text is treated as primary when no window frame can be determined

#### Scenario: Knowledge sections stay grounded

- **WHEN** AI is available
- **THEN** key points, terms, and questions are drawn from the primary text first
- **AND** any quotation used by those sections is validated against the OCR transcript

### Requirement: Highlights become exact quoted passages

The system SHALL associate each highlighter stroke with the OCR lines it covers and SHALL quote those lines verbatim. The system SHALL group adjacent covered lines into one passage.

#### Scenario: Highlight covers one line

- **WHEN** a highlighter stroke overlaps one OCR line
- **THEN** the highlights section contains that line as a block quote

#### Scenario: Highlight covers several lines

- **WHEN** a highlighter stroke overlaps several adjacent OCR lines
- **THEN** the system groups those lines into one quoted passage in reading order

#### Scenario: Highlight misses text

- **WHEN** a highlighter stroke does not meaningfully overlap any OCR line
- **THEN** the system describes it as a highlighted region without inventing quoted text

#### Scenario: Highlighter color

- **WHEN** a highlight is written to the note
- **THEN** its color is recorded as a human-readable name or hex value

### Requirement: Shapes and arrows describe nearby text

The system SHALL derive annotation descriptions from stroke geometry and OCR boxes. It SHALL NOT ask a language model to invent the text an annotation refers to.

#### Scenario: Rectangle or circle around text

- **WHEN** a rectangle or circle encloses one or more OCR lines
- **THEN** the annotations section identifies the shape and quotes the enclosed text

#### Scenario: Arrow between text

- **WHEN** an arrow tail and head are near OCR lines
- **THEN** the annotations section describes the arrow as going from the tail text to the head text

#### Scenario: Underline-like stroke

- **WHEN** a near-horizontal pen or line stroke sits directly below an OCR line
- **THEN** the annotations section describes the line as underlined

#### Scenario: Freehand stroke not matched to text

- **WHEN** a freehand stroke cannot be classified as a highlight, shape, arrow, or underline
- **THEN** the system describes it as a freehand mark and keeps it available for optional on-device transcription

### Requirement: The exported image excludes overlay UI

The system SHALL capture the screen and strokes without the toolbar, hold-progress indicator, brush cursor, or other overlay controls.

#### Scenario: Clean composite

- **WHEN** the note image is captured
- **THEN** the toolbar and cursor feedback are absent from the image
- **AND** the current strokes are composited over the screen content

#### Scenario: Capture is unavailable

- **WHEN** the screen cannot be captured
- **THEN** the system reports the failure and does not claim that an image was saved

### Requirement: Note export uses the strokes visible at save time

The system SHALL snapshot the current stroke set before capturing the screen, so the note reflects exactly what the user saw when they invoked Save Note.

#### Scenario: Auto-fade is enabled

- **WHEN** Save Note is invoked while some strokes remain visible
- **THEN** those visible strokes are included in the note
- **AND** strokes already removed by auto-fade are not invented or restored

### Requirement: Deterministic fallback remains useful

The system SHALL produce a valid note even when no AI enrichment is available or when enrichment fails.

#### Scenario: Apple Intelligence is unavailable

- **WHEN** the on-device model cannot be used
- **THEN** the note still contains the image, frontmatter, transcript, highlights, geometry-derived annotations, and any detected references
- **AND** the AI summary section is omitted or clearly marked unavailable

#### Scenario: Enrichment fails

- **WHEN** the model times out, refuses, or exceeds its context
- **THEN** the system finishes the deterministic note and reports the enrichment failure without discarding the note

### Requirement: HUD shows non-blocking save progress

While a save is capturing, extracting text, writing, or adding a background summary, the system SHALL show a compact status label in the toolbar beside the tool row, and the note control SHALL show a running state. The label MUST NOT open a progress window or block drawing, scrolling, or pointer interaction. On success the label SHALL briefly confirm the save; on failure it SHALL indicate the failure while the non-modal failure card provides the details.

#### Scenario: Save stages appear beside the tools

- **WHEN** a background save moves through capture, OCR, writing, and optional enrichment
- **THEN** the toolbar status label reflects the current stage
- **AND** the note control shows a running state

#### Scenario: Draft is saved before the summary

- **WHEN** the deterministic note is written while the model is still working
- **THEN** the label briefly shows Saved
- **AND** if enrichment is still running the label changes to Adding summary…
- **AND** completion shows either Summary added or Summary unavailable without hiding the saved note

#### Scenario: Completion and failure are visible

- **WHEN** the save succeeds or fails
- **THEN** the label briefly shows success or indicates the failure
- **AND** the label clears itself without requiring a click

### Requirement: Saved note can be opened from the HUD

Once the Markdown note is on disk, the system SHALL show a clickable Open link in the status pill that opens the saved document. The link SHALL remain available while the summary is being added and after enrichment completes or fails. The most recent note SHALL also remain openable from the menu bar after the status pill clears.

#### Scenario: Open the saved note from the status pill

- **WHEN** a draft note has been written
- **THEN** the status pill shows an Open link
- **AND** clicking the link opens the saved Markdown file in its default application

#### Scenario: Open the last note later

- **WHEN** at least one note has been saved during this session
- **THEN** the menu bar offers Open Last Note
- **AND** the item is disabled until the first successful save

### Requirement: Save runs quietly in the background

The system SHALL resolve the notes folder without prompting once a writable folder is remembered, and SHALL run capture, OCR, enrichment, rendering, and writing without showing a progress window. The drawing UI SHALL stay responsive throughout.

#### Scenario: Later Save Note

- **WHEN** a notes folder is already remembered and still writable
- **THEN** the system starts the save without a folder picker or progress window
- **AND** the drawing UI stays responsive while OCR and enrichment run

#### Scenario: First Save Note

- **WHEN** no notes folder has been chosen
- **THEN** the folder picker is the only foreground prompt
- **AND** after the choice, the note is produced in the background

#### Scenario: Background save fails

- **WHEN** capture, OCR, enrichment, or writing fails
- **THEN** the system reports the failure without discarding a partial note
- **AND** offers a retry

#### Scenario: Save completes

- **WHEN** the background save finishes
- **THEN** the app shows a brief, non-blocking confirmation
