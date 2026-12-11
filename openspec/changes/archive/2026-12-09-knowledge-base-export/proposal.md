## Why

Today the only way to keep an annotated screen is a flattened PNG. That is useful for sharing, but it is not searchable, not linkable, and loses the relationship between a highlight and the text it covers. A knowledge-base note should preserve the exact screen text, the highlighted passages, and what each box or arrow points at, while keeping the annotated image as evidence. Apple's on-device Foundation Models now make it possible to add a private summary and to read handwritten notes without sending screen contents to a server.

## What Changes

- Add a **Save Note** action alongside the existing PNG save. The current one-click PNG export remains unchanged.
- Remember a user-chosen notes folder (default `~/Documents/OverlayDrawing Notes`) and write standard Markdown plus a relative `assets/` image folder. No vault-specific format is required, but the layout works in Obsidian.
- Capture a note bundle in one pass: the composited screenshot, a snapshot of the current strokes, and source metadata (app, window title when available, display, timestamp).
- Run Vision OCR over the captured screen and associate strokes with OCR lines using canvas geometry:
  - Highlighter strokes become exact quoted passages.
  - Rectangles and circles report the text they surround.
  - Arrows report the text near the tail and head.
  - Near-horizontal freehand strokes can be treated as underlines.
- Use the on-device `SystemLanguageModel` only for semantic enrichment: title, summary, tags, handwriting transcription, and freehand/diagram descriptions. Exact quotes and highlighted spans always come from OCR and geometry, never from the model.
- Validate any model-provided quotation against the OCR transcript and discard it when it does not match.
- Assemble Markdown deterministically with YAML frontmatter, the annotated image, a labelled AI summary, exact highlights, annotation descriptions, and a collapsible full OCR transcript.
- Degrade gracefully: if Apple Intelligence is unavailable, still write a deterministic note with OCR, highlights, annotations, and the image. On systems without Foundation Models, omit only the AI sections.
- Run OCR and model work in the background, prompt only once for the notes folder, and keep the export from capturing the cursor or toolbar.

## Capabilities

### New Capabilities

- `knowledge-base-export`: saving an annotated capture as a Markdown note bundle, including destination handling, OCR transcript, exact highlight extraction, annotation association, asset layout, and deterministic fallback.
- `on-device-note-enrichment`: optional on-device Foundation Models enrichment, including availability handling, structured model output, quote validation, privacy constraints, and fallback when the model is unavailable.

### Modified Capabilities

<!-- No existing spec-level requirements change. Drawing, highlighting, cursor feedback, toolbar window controls, and hold-to-draw behavior remain as specified. -->

## Impact

- **New code:** a knowledge-base exporter, OCR service, stroke-to-text association, note composer, Markdown renderer, and model client.
- **Modified code:** `AppDelegate.swift` for the menu item and shortcut, `ToolbarPanel.swift` for the Save Note affordance, and `CanvasView.swift` to expose a snapshot-friendly export path.
- **Project:** add the new Swift files to `OverlayDrawing.xcodeproj`; link/import `Vision` and `FoundationModels` with availability guards.
- **Minimum OS:** the app keeps its macOS 13 deployment target. Deterministic Markdown works on macOS 13+; text enrichment requires macOS 26+; image-based handwriting/diagram understanding requires macOS 27+.
- **Build prerequisite:** image attachments require a matching macOS 27.2-or-newer SDK. In this environment a test binary built with the Xcode 27.0 beta SDK hit a missing-symbol crash, while the macOS 27.2 CommandLineTools SDK worked.
- **Privacy:** OCR and generation stay on-device. No network model, API key, or upload path is introduced.
- **Risks:** OCR warm-up latency, Apple Intelligence availability and language support, model hallucination, the 8,192-token context limit, and missing strokes when auto-fade has already removed them.
