## 1. Project and capture foundation

- [x] 1.1 Add the new source files to `OverlayDrawing.xcodeproj`: capture service, OCR service, annotation builder, note enricher, Markdown renderer, export coordinator, and progress panel.
- [x] 1.2 Import/link Vision and Foundation Models with availability guards, and verify the project still builds at deployment target macOS 13 with the macOS 27.2+ SDK. Add the compile-time flag for the image-attachment path if needed.
- [x] 1.3 Add a `CaptureBundle` model containing strokes, screen frame, background image, annotation layer, composite image, source app, window title, display name, and timestamp.
- [x] 1.4 Implement a capture service that snapshots strokes before capture, captures the screen below the overlay without hiding the HUD, and returns the bundle.
- [x] 1.5 Render the note composite at native pixel scale where available, cap the long edge at 4096px, and encode it as PNG.
- [x] 1.6 Capture source metadata before capture: frontmost app name, focused window title when Accessibility allows it, display name, and timestamp.
- [x] 1.7 Confirm the existing PNG export still produces equivalent output; if sharing the capture service risks a behavior change, keep the PNG path untouched and use the new service only for notes.
- [x] 1.8 Add a warm-up hook that prepares Vision and the on-device model without blocking drawing or input handling.

## 2. OCR and deterministic extraction

- [x] 2.1 Implement an OCR service using `VNRecognizeTextRequest` with `.accurate` recognition and language correction, downscaling large Retina captures so recognition stays fast.
- [x] 2.2 Add a fallback to `.fast` when `.accurate` returns no text, and retry `.accurate` on crops around annotated regions when confidence is low.
- [x] 2.3 Sort OCR observations into reading order and expose line text, confidence, and normalized bounding boxes.
- [x] 2.4 Implement coordinate normalization helpers for canvas points and Vision boxes using the overlay screen frame.
- [x] 2.5 Implement highlighter coverage: sample stroke points, match intersecting OCR lines, require a minimum horizontal coverage, and group adjacent lines into passages.
- [x] 2.6 Implement rectangle and circle matching: select OCR lines whose centers are inside the shape or whose boxes overlap enough.
- [x] 2.7 Implement arrow matching: find the nearest OCR line to the tail and head and describe the arrow only when both endpoints are close enough.
- [x] 2.8 Implement underline detection for near-horizontal pen/line strokes positioned below an OCR line.
- [x] 2.9 Implement freehand classification: fall back to a freehand annotation and produce a padded crop for optional model transcription.
- [x] 2.10 Add human-readable color names for common colors and hex values for everything else.
- [x] 2.11 Add unit tests for coordinate mapping, reading order, highlight grouping, shape matching, arrow matching, and underline detection.

## 3. On-device enrichment

- [x] 3.1 Implement availability checks for `SystemLanguageModel`, including `isAvailable`, supported languages, and the dominant OCR language.
- [x] 3.2 Create `NoteEnrichment` and `AnnotationNote` `@Generable` schemas for a sentence-case title, one-sentence summary, key points, terms with details, open questions, grounded references, tags, and annotation descriptions.
- [x] 3.3 Build a bounded prompt from source metadata, primary-window OCR lines, annotation facts, a short background transcript excerpt, and image labels.
- [x] 3.4 Use `SystemLanguageModel.tokenCount(for:)` to trim the prompt when it approaches the context budget.
- [x] 3.5 Attach a downscaled full composite and native-resolution freehand crops on macOS 27+, with a text-only path on macOS 26.
- [x] 3.6 Call `prewarm()` and wrap generation in a timeout so a slow first call cannot hang the save flow.
- [x] 3.7 Implement quotation validation: extract quoted spans, normalize whitespace, compare against OCR text, and remove invalid quotations.
- [x] 3.8 Ensure model output can never add or remove items in the highlights section.
- [x] 3.9 Implement graceful fallback for unavailable model, unsupported language, refusal, context overflow, and timeout.
- [x] 3.10 Add unit tests for prompt budgeting, quotation validation, tag sanitization, and fallback selection.
- [x] 3.11 Keep key points, terms, and questions grounded in the primary text, drop symbol-only fragments, and exclude source-app/display metadata from terms.
- [x] 3.12 Validate model-proposed book/article/document/web references against the OCR text or window title; discard invented titles and URLs.

## 4. Markdown rendering and storage

- [x] 4.1 Implement slug generation with a timestamp prefix, ASCII-safe characters, a maximum length, and a `note` fallback.
- [x] 4.2 Implement collision handling with numeric suffixes for both the Markdown file and its image asset.
- [x] 4.3 Implement YAML frontmatter with correct escaping for titles, tags, window titles, and other scalars.
- [x] 4.4 Implement the Markdown body: sentence-case title, relative image link, labelled AI summary, key points, terms, open questions, highlights, annotations, relevant book/article/document/web references, and a collapsible transcript. Omit a generic app/display Source section.
- [x] 4.5 Escape the transcript in an HTML `<pre>` block so OCR text cannot inject Markdown or close the details element.
- [x] 4.6 Implement atomic writes: create `assets/`, write temporary files, move them into place, and clean up on failure.
- [x] 4.7 Implement the remembered notes folder in `UserDefaults`, the first-use folder picker, and validation for missing or read-only folders.
- [x] 4.8 Implement the deterministic fallback renderer used when OCR or enrichment is unavailable, including focused key points and detected links/paths.
- [x] 4.9 Add unit tests for slugging, collisions, YAML escaping, transcript escaping, and the fallback note.
- [x] 4.10 Partition OCR text by annotation bounds or the frontmost window frame, collapse duplicate lines, and label background text separately in the transcript.
- [x] 4.11 Generate filenames and frontmatter timestamps from the Mac's local time zone and add a local-time unit test.
- [x] 4.12 Render detected URLs/file paths and grounded book/article/document references in a References section; omit it when empty.
- [x] 4.13 Add an atomic Markdown-only rewrite so background enrichment updates the saved note without changing its filename or image.

## 5. UI and integration

- [x] 5.1 Add a `Save Note…` status-bar menu item and a global `⌘⇧S` handler that works before the drawing-mode guard.
- [x] 5.2 Add a compact note button next to the existing Save button in the HUD, with a tooltip and disabled state during export.
- [x] 5.3 Build a small non-modal failure card with an error message and retry action, plus a brief non-blocking success confirmation.
- [x] 5.4 Implement a serialized export coordinator so two Save Note actions cannot run at once.
- [x] 5.5 Wire `CanvasView` to provide the current strokes, overlay frame, and backing scale without changing drawing behavior.
- [x] 5.6 Ensure capture excludes the toolbar, hold-progress indicator, brush cursor, and all overlay panels without hiding them during a quiet background save.
- [x] 5.7 Add the first-use explanation of the notes folder and the on-device AI behavior.
- [x] 5.8 Update `README.md` and `WelcomeWindow` copy for Save Note, `⌘⇧S`, the remembered folder, and the AI fallback.
- [x] 5.9 Update `LAUNCH.md` with the Save Note validation steps and the macOS 27.2 SDK requirement.
- [x] 5.10 Resolve the remembered folder silently, prompt only when no usable folder exists, and run all later saves without a progress window.
- [x] 5.11 Check Screen Recording access before capture, prompt at most once per install, reject a flat privacy-placeholder capture, and offer System Settings or relaunch instead of saving annotations without the screen.
- [x] 5.12 Show a compact, non-blocking stage label beside the tool row during capture, OCR, writing, and background summary updates, with brief success/failure states.
- [x] 5.13 Save the deterministic note as soon as capture and OCR finish, flash Saved immediately, and rewrite the Markdown in place when on-device enrichment completes; start PNG encoding concurrently with OCR and bound enrichment with a 30-second timeout.
- [x] 5.14 Warm the accurate Vision engine and language model at launch with a user-initiated activity assertion, and disable App Nap, so the first save does not pay a 20-second cold model load.
- [x] 5.15 Show an Open link in the saved-note status pill that opens the Markdown file, keep it through enrichment completion or failure, and add an Open Last Note menu-bar fallback.

## 6. Verification

- [x] 6.1 Run unit tests for geometry, OCR association, Markdown rendering, YAML escaping, quote validation, and file naming.
- [ ] 6.2 Manually verify a Safari article with highlighted paragraphs and a boxed term.
- [ ] 6.3 Manually verify an Xcode or terminal screen with code-like text and a highlighter.
- [ ] 6.4 Manually verify a Keynote or PDF slide with an arrow and a circle.
- [ ] 6.5 Manually verify a handwriting note and a simple diagram on macOS 27.
- [ ] 6.6 Manually verify a screen with no recognizable text.
- [ ] 6.7 Manually verify dark mode, a secondary display, and a scaled Retina display.
- [ ] 6.8 Verify fallbacks: Apple Intelligence disabled, unsupported language, OCR error, capture permission denied, unwritable folder, and model timeout/refusal.
- [x] 6.9 Measure first-save and subsequent-save latency, confirm no progress window appears after the first save, and confirm the drawing UI stays responsive.
- [ ] 6.10 Confirm the existing PNG export still matches its previous output and behavior.
- [x] 6.11 Run a clean build with the macOS 27.2+ SDK and `openspec validate --strict`.
- [x] 6.12 Install the signed DMG copy in `/Applications` and confirm Accessibility and Screen Recording prompts appear once, survive relaunch, and do not reappear on later saves.
- [x] 6.13 Manually verify that a note with a visible URL, file path, book title, or page title shows a References section, and that app/display metadata no longer appears as a Source section.
- [x] 6.14 Manually verify the fast path: the note and image appear immediately, the HUD shows Saved, and the same Markdown file is updated in place with the summary when enrichment finishes.
- [ ] 6.15 Manually verify the Open link in the status pill opens the saved Markdown document, and that Open Last Note becomes enabled in the menu bar after a save.
