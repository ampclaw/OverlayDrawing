## Context

See `proposal.md` for the motivation and `specs/` for the required behavior.

The current export path is `CanvasView.exportToDisk()`:

1. Hide every floating panel at or above `screenSaverWindow`.
2. Wait 0.15s for the windows to disappear.
3. Capture the region below the overlay with `CGWindowListCreateImage`.
4. Restore the panels.
5. Render `CanvasView` into a bitmap with the brush cursor hidden.
6. Composite the screenshot and strokes into an `NSImage` and write a PNG to the Desktop.

The stroke model is `Stroke { shape, color, lineWidth, isHighlighter, createdAt }`. Shape is one of `pen([CGPoint])`, `line`, `rectangle`, `circle`, or `arrow`. Auto-fade removes strokes whose `createdAt` is older than `fadeOutDelay`, so the exporter must snapshot the current array before anything else happens.

The app is an unsandboxed `LSUIElement` utility with a status-bar menu and a floating HUD. It currently targets macOS 13.0 and has no test target.

The target environment is macOS 27.2.1 with Xcode 27.0 beta. On this machine:

- `SystemLanguageModel.default.isAvailable` is `true`, `contextSize` is 8,192.
- Text-only generation takes roughly 3-4 seconds.
- Image attachments work and can read large text, identify highlights and shapes, and transcribe a handwriting crop. They require macOS 27.
- A full 3024x1964 dense-text screenshot was misread; Vision OCR on the same image was exact. This is why the design separates OCR from semantic generation.
- A test binary using image attachments linked and ran against the macOS 27.2 SDK, but crashed with a missing symbol when built against the Xcode 27.0 beta SDK. A matching SDK is a build prerequisite.

## Goals / Non-Goals

**Goals:**

- Add a Save Note path without changing the existing PNG save behavior.
- Produce portable Markdown with an annotated image, exact OCR transcript, exact highlighted passages, and geometry-derived annotation descriptions.
- Add optional on-device semantic enrichment: title, summary, tags, handwriting transcription, and freehand/diagram descriptions.
- Keep all screen data on the device.
- Degrade to a useful deterministic note when AI or OCR is unavailable.
- Make the pipeline testable as pure functions where possible.

**Non-Goals:**

- Importing existing images or screenshots that were not captured by the overlay.
- Cloud or Private Cloud Compute inference.
- Reconstructing full document structure (headings, lists, tables) from layout in the first version.
- A knowledge-base index, backlink graph, semantic search, or in-app note editor.
- Recovering strokes that auto-fade has already removed.
- Obsidian-specific wikilinks or Logseq property syntax.
- Replacing the current PNG export.

## Decisions

### 1. Use a hybrid pipeline, not a model-only or OCR-only pipeline

The note is assembled from two sources:

- **Deterministic facts:** Vision OCR lines and boxes, plus stroke geometry.
- **On-device semantics:** the system language model writes a title, summary, tags, and prose for freehand marks and diagrams.

Alternatives:

| Approach | Why not |
|---|---|
| Send the composite image to the model and ask for Markdown | Tested: dense text was misread, a red-boxed line was called a highlight, and a quotation was invented. The 8K context is also too small for a full transcript. |
| OCR and geometry only | Exact and fast, but produces no summary, no tags, and cannot read handwriting or describe a diagram. |
| Cloud vision model | Better on complex images, but violates the on-device requirement and adds privacy, cost, and network failure modes. |

The model must never be the source of a quotation. It can write prose, but every quoted passage must be copied from an OCR line.

### 2. Normalize all geometry to screen-normalized bottom-left coordinates

The canvas and Vision use different units but the same orientation:

- `CanvasView` is not flipped, so stroke points use AppKit bottom-left coordinates in global screen space.
- `VNRecognizedTextObservation.boundingBox` is already normalized with a bottom-left origin.

For an overlay frame `screenBounds`, map a canvas point to normalized coordinates:

```text
nx = (point.x - screenBounds.minX) / screenBounds.width
ny = (point.y - screenBounds.minY) / screenBounds.height
```

Use these normalized coordinates for all matching thresholds. Avoid pixel/point conversions entirely. The composite image must include exactly the same screen region with no crop or padding, so the normalized spaces align.

### 3. Snapshot the canvas before capturing the screen

Add a capture service that receives the current `[Stroke]` array, the overlay frame, the screen's backing scale, and the source metadata. It returns a `CaptureBundle`:

```swift
struct CaptureBundle {
    let strokes: [Stroke]
    let screenFrame: CGRect
    let background: CGImage?
    let annotationLayer: CGImage
    let composite: CGImage?
    let sourceApp: String
    let windowTitle: String?
    let displayName: String
    let createdAt: Date
}
```

The service captures the screen below the overlay without hiding the HUD or interrupting drawing. The note exporter snapshots strokes synchronously on the main thread before starting the async work. The PNG exporter can later share the same service, but the first implementation must verify that its PNG output is unchanged; if extraction risks the existing behavior, keep the PNG path as-is and use the service only for notes.

For the note image, render at the screen's native pixel scale where possible, then cap the long edge at 4096px to keep files reasonable. The OCR runs on this same image. The existing PNG path keeps its current point-size output.

### 4. Vision OCR with a fast-first strategy

Use `VNRecognizeTextRequest` with:

- `recognitionLevel = .fast` first.
- `usesLanguageCorrection = false` to preserve exact UI/code text.
- `automaticallyDetectsLanguage = true` when available.
- `recognitionLanguages` left to automatic detection unless the user configures a preference later.

If `.fast` returns no text or low-confidence lines in regions that contain annotations, rerun `.accurate` on a crop around those regions rather than the whole screen. `.fast` took 0.15s on the test image; `.accurate` took about 30s on its first invocation because of model loading, then returned to normal speed. Warm up Vision in the background after launch, or lazily before the first note save, so the first user-visible save is not stuck behind model loading.

Sort observations for reading order by `boundingBox.maxY` descending, then `boundingBox.minX` ascending. Keep the top candidate's string and confidence. Do not correct spelling or punctuation.

### 5. Derive annotations from stroke geometry

Convert each stroke into an `Annotation` model:

```swift
enum AnnotationKind {
    case highlight
    case box
    case circle
    case arrow
    case underline
    case freehand
}

struct Annotation {
    let id: String
    let kind: AnnotationKind
    let color: NSColor
    let bounds: CGRect          // normalized
    let lineIDs: [Int]          // matched OCR lines, in reading order
    let freehandCrop: CGImage?  // only for freehand marks
}
```

Matching rules, with tunable constants in one file:

- **Highlighter:** sample points along the stroke. A line is covered when the stroke's y-range intersects the line's y-range and the horizontal coverage is at least 25% of the line width. Group adjacent covered lines into one passage.
- **Rectangle / circle:** a line belongs to the shape when its center is inside the shape bounds or at least 40% of the line box overlaps. Quote the enclosed lines.
- **Arrow:** find the nearest OCR line to the tail and to the head. If both are within roughly 1.5 line heights, describe the arrow as going from the tail text to the head text. Otherwise describe it geometrically.
- **Line / pen:** if the stroke is near-horizontal and sits within half a line height below a line's bottom edge, treat it as an underline. Otherwise classify it as freehand.
- **Freehand:** if a pen stroke is not an underline and its bounds do not enclose text, crop the region with padding and keep it for optional model transcription. If it encloses text and is roughly closed, treat it as a hand-drawn circle.
- **Color:** record a human-readable name for common colors and a hex value for everything else.

Do not use a language model for the association step. It is deterministic and testable.

### 6. Use the on-device model only for structured enrichment

Add a `NoteEnricher` gated by availability:

- `#available(macOS 26.0, *)` for text-only enrichment.
- `#available(macOS 27.0, *)` for image attachments (handwriting and diagram crops).

Use `SystemLanguageModel.default`, check `isAvailable`, and compare the dominant OCR language with `supportedLanguages`. Use `LanguageModelSession(instructions:)` and call `prewarm()` after launch or before the first save. Do not use `PrivateCloudComputeLanguageModel`.

Request structured output with a simple schema:

```swift
@Generable
struct NoteEnrichment {
    var title: String
    var summary: String
    var keyPoints: [String]
    var terms: [TermNote]
    var questions: [String]
    var references: [String]
    var tags: [String]
    var annotationNotes: [AnnotationNote]
}

@Generable
struct AnnotationNote {
    var annotationID: String
    var description: String
}
```

Prefer a flat schema; an early guided/nested variant hit a context error in testing. Use `@Guide` sparingly for field intent. If a generation fails or loops, fall back to deterministic output rather than retrying repeatedly.

Prompt contents:

- The window title, used only as grounding for references.
- The annotated OCR lines with stable IDs.
- A compact description of every annotation and its matched line IDs.
- A bounded excerpt of the OCR transcript (for example, the first 150 lines or a token-budgeted selection).
- Labels for the downscaled full image and each freehand crop.
- Instructions: do not invent quotations or references; write the summary in your own words; mark unclear handwriting as unclear; keep tags lowercase.

Do not include the app name or display name in the prompt. They are capture-device metadata, not note content, and can bias the model toward describing the tool instead of the material.

Use `SystemLanguageModel.tokenCount(for:)` to budget the prompt. If the full transcript would exceed the budget, send only annotated lines plus a short excerpt. The full transcript is still written directly from OCR.

Validate every model-proposed reference against the OCR text or the window title and discard anything that cannot be found.

Attach images at two levels:

- The full composite, downscaled to a reasonable inspection size, for layout and diagram context.
- Native-resolution crops of freehand regions, because the model reads a crop far more reliably than a dense full screen.

Use a timeout (roughly 30 seconds) around generation. On timeout, refusal, context error, or unsupported language, return `nil` and let the deterministic renderer finish.

### 7. Validate model text; trust only OCR for quotations

The model is allowed to write a summary and annotation prose, but it is not trusted for exact text.

- Extract quoted spans from model output (`"..."`, `“...”`, and similar).
- Normalize whitespace and compare case-insensitively against the OCR transcript.
- If a quotation is not found, remove it from the model text and fall back to the geometry-derived description.
- The `Highlights` section is generated exclusively from highlighter strokes and OCR lines; model output never adds or removes highlights.
- Label the summary as generated on-device and record the AI marker in frontmatter.

This is deliberately strict. A short note with no summary is better than a note with a fabricated quote.

### 8. Render Markdown deterministically

Use a single renderer with a fixed template. The renderer receives the `CaptureBundle`, the OCR result, the `[Annotation]`, and an optional `NoteEnrichment`.

Frontmatter:

```yaml
---
title: "Swift Concurrency: Tasks and Task Groups"
created: "2026-12-05T14:32:00+09:00"
note_type: "knowledge"
tags:
  - swift
  - concurrency
generator: OverlayDrawing
ai: on-device
---
```

Rules:

- Quote and escape YAML scalars that contain `:`, `#`, quotes, or newlines.
- Do not write the app, window title, or display into frontmatter or a Source section; capture metadata is used for focus and prompt grounding only.
- Slugify the title: lowercase, ASCII letters/digits/hyphens, max 60 characters, fallback `note`.
- Prefix the slug with a timestamp for chronological sorting, for example `2026-12-05-1432-swift-concurrency`.
- Use standard Markdown image links, not wikilinks, so the note is portable.
- Put the full transcript in a `<details>` block inside an HTML-escaped `<pre>` element. This prevents OCR text from injecting Markdown or closing the details block.
- Prefix each line of a highlighted passage with `> `.
- Keep annotation descriptions short; use inline code for identifiers and blockquotes for multi-line quotations.
- Add a References section only when the screen or window title shows a book, article or page title, document name, URL, or file path. URLs are links; titles must be grounded in OCR or the window title.
- If OCR found no text, write a short notice instead of an empty transcript.
- If enrichment was unavailable, omit the summary and add a one-line note that AI enrichment was unavailable.

Atomic write:

1. Create `assets/` if needed.
2. Choose a non-colliding slug.
3. Write the image and Markdown to temporary files in the destination.
4. Move both into place.
5. On failure, remove temporary and partial files.
6. When background enrichment finishes, rewrite only the Markdown with an atomic write; never rename or re-encode the saved image.

### 9. Remember a folder, not a vault

Use `NSOpenPanel` on first Save Note, prefilled with `~/Documents/OverlayDrawing Notes`. Persist the chosen directory path in `UserDefaults`. Because the app is unsandboxed, a path is sufficient; if sandboxing is added later, switch to a security-scoped bookmark.

Validate the folder before writing. If it is missing, read-only, or cannot be created, explain the problem and show the picker again. Do not silently fall back to the Desktop.

The output layout is:

```text
OverlayDrawing Notes/
  2026-12-05-1432-swift-concurrency.md
  assets/
    2026-12-05-1432-swift-concurrency.png
```

This is valid in Obsidian, VS Code, GitHub, and any plain Markdown viewer.

### 10. Add a separate Save Note action

- Add a status-bar menu item `Save Note…` and a global `⌘⇧S` handler in `AppDelegate.handleKeyEvent`. The key code for `s` is 1. Handle it before the drawing-mode guard so it works from any app, like `⌘⇧D`.
- Add a small note button to the HUD next to the existing Save button. The current row has a narrow gap before the minimize/close controls; use it for a compact note icon. If the layout becomes too tight, widen the HUD slightly rather than shrinking the window controls.
- Keep the existing `💾` Save PNG button and "Save Drawing to Desktop" menu item unchanged.
- Disable the note action while an export is running. Use an actor or a main-actor flag to serialize exports.

Background behavior:

- Only the first Save Note opens the folder picker. Later saves resolve the remembered path silently and start immediately.
- Do not open a progress window for normal saves. The HUD note button shows a brief busy state, and the menu-bar icon flashes a small confirmation when the note is written.
- Once the draft is on disk, show an **Open** link inside the status pill that opens the Markdown document. Keep the link while the summary is added and after it completes or fails, and keep **Open Last Note** in the menu bar as a persistent fallback after the pill clears.
- Leave the HUD, toolbar, hold indicator, and brush cursor visible while capturing. `CGWindowListCreateImage` with `.optionOnScreenBelowWindow` and the overlay's window number excludes the overlay and every panel above it, so the user can keep drawing.
- On failure, show a small non-modal panel with the error and a retry action.
- Keep drawing responsive; the capture step is brief and OCR/model/file work runs off the main actor.

### 11. Detect source metadata for focus, not note content

Read `NSWorkspace.shared.frontmostApplication?.localizedName` before capture. For the window title, try the Accessibility API for the frontmost process's focused window; if Accessibility is not granted or the title is unavailable, use the topmost on-screen window below the overlay. Use `NSScreen.localizedName` for the display. Do not prompt for a new permission just to fill in the window title.

The app and window title are used to focus OCR on the right region and to ground reference detection. They are not written to frontmatter or a Source section.

### 12. Build and availability

- Add `Vision` and `FoundationModels` imports. With a macOS 13 deployment target, `#available` guards are sufficient; a test compile with `-target arm64-apple-macos13.0` against the 27.2 SDK linked and ran.
- Use a macOS 27.2-or-newer SDK for image attachments. A test binary built against the Xcode 27.0 beta SDK referenced a symbol that was missing at launch on macOS 27.2. Document the requirement in the README/build notes. If a matching SDK is unavailable, use a compile-time build flag to omit the image-attachment path; the text-only enrichment path still works, but handwriting/diagram image input is unavailable.
- Do not raise the app's minimum OS just for this feature. Deterministic notes work on macOS 13+; text enrichment on macOS 26+; image-based enrichment on macOS 27+.

### 13. Save a fast draft, enrich in place

Waiting for the language model makes Save Note feel slow even though OCR is fast. Split the pipeline into two phases:

1. **Fast draft:** capture, OCR, annotation geometry, PNG encoding (concurrently with OCR), render, and write the complete deterministic note. Flash the HUD **Saved** here.
2. **Background enrichment:** if Apple Intelligence is available, generate the semantic fields and atomically rewrite only the Markdown. The filename and image never change. Show **Adding summary…** only if the work outlasts the brief Saved confirmation, then **Summary added** or **Summary unavailable**.

A save is considered complete once the draft is on disk. A later save may start while a previous note is still being enriched; each pass carries a generation token so a slow pass cannot overwrite the HUD of a newer save. Enrichment is bounded by a 30-second timeout.

## Risks / Trade-offs

| Risk | Mitigation |
|---|---|
| The model misreads dense text or invents a quote | OCR is the only source of quoted text; validate model quotations; label AI prose; deterministic fallback. |
| The model confuses a boxed line with a highlighted line | Highlights are computed from highlighter strokes only; model output cannot add highlights. |
| 8,192-token context is exhausted | Send a bounded fact sheet and a short transcript excerpt; write the full transcript directly from OCR; handle context errors. |
| First OCR is slow | Warm the accurate Vision engine and language model at launch with a user-initiated activity assertion; disable App Nap; run the save in the background so the drawing UI stays responsive. |
| Apple Intelligence is disabled or the language is unsupported | Skip enrichment, still write the deterministic note; explain why in the note or a small failure panel. |
| Image-attachment SDK mismatch | Require a matching macOS 27.2+ SDK for builds that include image attachments; document it; omit that path with a compile-time flag when the SDK cannot support it. |
| Coordinate drift on Retina or secondary displays | Use normalized coordinates and the overlay frame; test primary, secondary, and scaled displays. |
| Auto-fade removes strokes before save | Snapshot the current strokes at invocation; document that already-faded strokes are not recovered. |
| Screen capture permission is denied | Detect a nil/blank capture, report the failure, and do not claim an image was saved. |
| Markdown/YAML injection from OCR text | Escape frontmatter scalars; put the transcript in an HTML-escaped `<pre>`; never interpolate raw OCR into YAML. |
| File collisions or partial writes | Choose a unique slug, write atomically, clean up temporary files on failure. |
| Model refusal or timeout | Treat as enrichment failure; save the deterministic note; report non-blockingly. |
| Large PNG assets | Cap the long edge at 4096px and use PNG compression; keep the composite only. |

## Migration Plan

No data migration is required. The PNG export and existing strokes are untouched. The first Save Note asks for a folder; later saves use the stored path. If the feature must be rolled back, remove the menu item, HUD button, and shortcut; the generated notes are ordinary Markdown files and remain usable.

## Open Questions

- Should the summary match the dominant OCR language, or always use the app's UI language? The implementation can default to the dominant supported OCR language and expose a setting later.
- Should freehand crops be embedded as extra assets, or is the transcription enough for the first version? The current design stores the composite only and labels the transcription.
- Should a future version also save a clean background image and a transparent annotation layer for re-editing? The current design keeps one composite image to avoid asset clutter.
