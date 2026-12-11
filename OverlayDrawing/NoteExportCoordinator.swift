import AppKit

/// Coarse phases of a Save Note operation, used for HUD status text.
enum NoteExportStage: Equatable {
    case idle
    case preparing
    case capturing
    case extracting
    case summarizing
    case writing
    case saved
    /// The note is already on disk; its on-device summary is still being added.
    case enhancing
    case enhanced
    case enhancementFailed
    case failed
}

/// Serializes Save Note operations, keeps the HUD in sync, and runs the
/// expensive OCR/model/file work off the main actor.
@MainActor
final class NoteExportCoordinator {

    private weak var overlay: OverlayWindow?
    private weak var canvas: CanvasView?

    let progressPanel = NoteProgressPanel()

    private(set) var isExporting = false {
        didSet { onExportingChanged?(isExporting) }
    }

    /// Current pipeline phase, mirrored into the toolbar status pill.
    private(set) var stage: NoteExportStage = .idle

    var onExportingChanged: ((Bool) -> Void)?
    var onStageChanged: ((NoteExportStage) -> Void)?

    private var stageResetWorkItem: DispatchWorkItem?

    /// Identifies the current save + enrichment pass so a slow pass from an
    /// earlier note cannot overwrite the HUD of a newer save.
    private var enhancementGeneration = 0

    /// Keeps the detached enrichment task alive until it rewrites the note.
    private var enhancementTask: Task<Void, Never>?

    /// Called after a quiet background save succeeds. The app uses this for a
    /// brief, non-blocking confirmation instead of a progress window.
    var onBackgroundSaveSucceeded: ((URL) -> Void)?

    init(overlay: OverlayWindow, canvas: CanvasView) {
        self.overlay = overlay
        self.canvas = canvas
    }

    // MARK: - Warm-up

    /// Prepares Vision and the on-device model without touching the main
    /// thread's input handling. Safe to call after launch. The work is marked
    /// user-initiated and holds an activity assertion so App Nap cannot defer
    /// it while the menu-bar app sits in the background; otherwise the first
    /// Save Note pays the full cold model load.
    static func warmUp() {
        Task.detached(priority: .userInitiated) {
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled],
                reason: "Warm up on-device note capture"
            )
            await withTaskGroup(of: Void.self) { group in
                group.addTask(priority: .userInitiated) {
                    TextRecognitionService.warmUp()
                }
                group.addTask(priority: .userInitiated) {
                    NoteEnricher.prewarm()
                }
            }
            ProcessInfo.processInfo.endActivity(activity)
        }
    }

    // MARK: - Save

    func saveNote() {
        guard !isExporting else { return }
        guard let overlay, let canvas else { return }

        // Dismiss any previous failure card before starting another attempt.
        progressPanel.dismissPanel()

        // Snapshot everything that must reflect what the user saw, before the
        // folder picker or any window ordering can change it.
        let strokes = canvas.visibleStrokes
        let metadata = ScreenCaptureService.sourceMetadata(for: overlay)
        let canvasSize = overlay.contentView?.bounds.size ?? overlay.frame.size
        let aiAvailable = NoteEnricher.isAvailable

        // The folder prompt is the only foreground step, and it only appears
        // until a writable location has been remembered. Every later save runs
        // entirely in the background.
        isExporting = true
        setStage(.preparing)
        let folder: URL
        do {
            folder = try NoteStorage.resolveFolder()
        } catch NoteStorageError.cancelled {
            isExporting = false
            setStage(.idle)
            return
        } catch {
            isExporting = false
            setStage(.failed, resetAfter: 3)
            progressPanel.fail(message: error.localizedDescription) { [weak self] in
                self?.saveNote()
            }
            return
        }

        // Only a save that will actually run advances the enrichment
        // generation, so cancelling the folder picker cannot orphan the HUD of
        // a summary that is still being added for an earlier note.
        let generation = enhancementGeneration + 1
        enhancementGeneration = generation

        Task { [weak self] in
            guard let self else { return }
            defer {
                self.isExporting = false
            }

            do {
                // Phase 1 is deliberately fast: capture, OCR, and write a
                // complete deterministic note. The user gets a saved file in
                // about a second instead of waiting for the language model.
                let draft = try await self.runInitialExport(strokes: strokes,
                                                            metadata: metadata,
                                                            canvasSize: canvasSize,
                                                            overlay: overlay,
                                                            folder: folder,
                                                            aiAvailable: aiAvailable,
                                                            generation: generation)
                self.setStage(.saved, resetAfter: 6)
                self.onBackgroundSaveSucceeded?(draft.url)

                // Phase 2 rewrites the same Markdown file when the on-device
                // summary is ready. The image and filename never change.
                if aiAvailable {
                    self.startEnhancement(draft)
                }
            } catch is CancellationError {
                // Quiet saves have no window to dismiss.
                self.setStage(.idle)
            } catch NoteStorageError.cancelled {
                // Quiet saves have no window to dismiss.
                self.setStage(.idle)
            } catch {
                self.setStage(.failed, resetAfter: 3)
                self.present(error: error)
            }
        }
    }

    /// Publishes a pipeline phase to the toolbar. Terminal phases can schedule
    /// their own return to idle so the HUD clears itself.
    private func setStage(_ newStage: NoteExportStage,
                          resetAfter delay: TimeInterval? = nil) {
        stageResetWorkItem?.cancel()
        stageResetWorkItem = nil

        stage = newStage
        onStageChanged?(newStage)

        guard let delay else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.stage == newStage else { return }
            self.setStage(.idle)
        }
        stageResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Presents a failure without hiding what the user can do about it. A
    /// missing Screen Recording grant needs System Settings (and sometimes a
    /// relaunch), not another identical attempt.
    private func present(error: Error) {
        if let captureError = error as? ScreenCaptureService.CaptureError {
            switch captureError {
            case .screenRecordingPermissionDenied, .captureUnavailable:
                progressPanel.fail(title: "Screen Recording Needed",
                                   message: captureError.localizedDescription,
                                   actionTitle: "Open Settings…",
                                   action: {
                                       ScreenCaptureService.openScreenRecordingSettings()
                                   },
                                   secondaryTitle: "Relaunch",
                                   secondaryAction: {
                                       ScreenCaptureService.relaunchApplication()
                                   })
                return
            case .screenRecordingPermissionNeedsRelaunch:
                progressPanel.fail(title: "Relaunch Needed",
                                   message: captureError.localizedDescription,
                                   actionTitle: "Relaunch",
                                   action: {
                                       ScreenCaptureService.relaunchApplication()
                                   },
                                   secondaryTitle: "Open Settings…",
                                   secondaryAction: {
                                       ScreenCaptureService.openScreenRecordingSettings()
                                   })
                return
            case .invalidScreenFrame:
                break
            }
        }

        progressPanel.fail(message: error.localizedDescription) { [weak self] in
            self?.saveNote()
        }
    }

    // MARK: - Pipeline

    /// Everything a background enrichment pass needs to rewrite the Markdown
    /// file without touching or renaming the saved image.
    private struct DraftExport {
        let url: URL
        let stem: String
        let imageRelativePath: String
        let folder: URL
        let bundle: CaptureBundle
        let ocr: OCRResult
        let annotations: [Annotation]
        let metadata: SourceMetadata
        let generation: Int
    }

    /// Phase 1: capture, recognize, and write a complete deterministic note.
    /// The expensive language model is deliberately not awaited here.
    private func runInitialExport(strokes: [Stroke],
                                  metadata: SourceMetadata,
                                  canvasSize: CGSize,
                                  overlay: NSWindow,
                                  folder: URL,
                                  aiAvailable: Bool,
                                  generation: Int) async throws -> DraftExport {
        // Quiet capture: leave the HUD, toolbar, and drawing UI untouched. The
        // overlay window bounds the capture, so our own panels are excluded and
        // the user can keep drawing while OCR and the model work.
        setStage(.capturing)
        let bundle = try await ScreenCaptureService.capture(strokes: strokes,
                                                             overlay: overlay,
                                                             metadata: metadata,
                                                             hidesFloatingWindows: false)
        guard let composite = bundle.composite else {
            throw ScreenCaptureService.CaptureError.captureUnavailable
        }

        // OCR, annotation building, PNG encoding, Markdown rendering, and file
        // writes all run off the main actor. PNG encoding starts immediately
        // and overlaps OCR instead of adding to the critical path.
        setStage(.extracting)
        return try await Task.detached(priority: .userInitiated) { [weak self] in
            let imageTask = Task.detached(priority: .userInitiated) {
                ImageUtilities.pngData(from: composite)
            }

            let focusRegions = AnnotationBuilder.focusRegions(for: strokes,
                                                              canvasSize: canvasSize)
            let ocr = TextRecognitionService.recognize(image: composite,
                                                       focusRegions: focusRegions)
            let annotations = AnnotationBuilder.build(strokes: strokes,
                                                      lines: ocr.lines,
                                                      canvasSize: canvasSize,
                                                      image: composite)

            let draftEnrichment: EnrichmentOutcome = aiAvailable
                ? .pending()
                : .unavailable("Apple Intelligence is unavailable or turned off.")
            let title = MarkdownNoteRenderer.resolvedTitle(ocr: ocr,
                                                           enrichment: draftEnrichment,
                                                           windowTitle: metadata.windowTitle)
            let base = NoteSlug.base(title: title, createdAt: bundle.createdAt)
            let stem = NoteStorage.uniqueStem(base: base, in: folder)
            let imageRelativePath = "assets/\(stem).png"
            let markdown = MarkdownNoteRenderer.render(.init(bundle: bundle,
                                                             ocr: ocr,
                                                             annotations: annotations,
                                                             enrichment: draftEnrichment,
                                                             imageRelativePath: imageRelativePath,
                                                             title: title))

            guard let imageData = await imageTask.value else {
                throw NoteStorageError.imageEncodingFailed
            }

            await MainActor.run { [weak self] in
                self?.setStage(.writing)
            }
            let url = try NoteStorage.write(markdown: markdown,
                                            imagePNG: imageData,
                                            stem: stem,
                                            to: folder)
            return DraftExport(url: url,
                               stem: stem,
                               imageRelativePath: imageRelativePath,
                               folder: folder,
                               bundle: bundle,
                               ocr: ocr,
                               annotations: annotations,
                               metadata: metadata,
                               generation: generation)
        }.value
    }

    /// Phase 2: enrich in the background and update the already-saved note.
    /// The Saved confirmation appears first; the summary stage only appears if
    /// enrichment is slow enough to be noticeable.
    private func startEnhancement(_ draft: DraftExport) {
        let input = EnrichmentInput(sourceApp: draft.metadata.sourceApp,
                                    windowTitle: draft.metadata.windowTitle,
                                    displayName: draft.metadata.displayName,
                                    ocr: draft.ocr,
                                    annotations: draft.annotations,
                                    composite: draft.bundle.composite,
                                    windowFrame: draft.bundle.windowFrame)
        let generation = draft.generation

        enhancementTask = Task.detached(priority: .utility) {
            let enrichment = await NoteEnricher.enrich(input)
            await MainActor.run { [weak self] in
                self?.finishEnhancement(draft,
                                        enrichment: enrichment,
                                        generation: generation)
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self,
                  self.enhancementGeneration == generation,
                  self.enhancementTask != nil
            else { return }
            self.setStage(.enhancing)
        }
    }

    private func finishEnhancement(_ draft: DraftExport,
                                   enrichment: EnrichmentOutcome,
                                   generation: Int) {
        if enhancementGeneration == generation {
            enhancementTask = nil
        }

        Task.detached(priority: .utility) { [weak self] in
            let title = MarkdownNoteRenderer.resolvedTitle(ocr: draft.ocr,
                                                           enrichment: enrichment,
                                                           windowTitle: draft.metadata.windowTitle)
            let markdown = MarkdownNoteRenderer.render(.init(bundle: draft.bundle,
                                                             ocr: draft.ocr,
                                                             annotations: draft.annotations,
                                                             enrichment: enrichment,
                                                             imageRelativePath: draft.imageRelativePath,
                                                             title: title))
            do {
                try NoteStorage.writeMarkdown(markdown,
                                              stem: draft.stem,
                                              to: draft.folder)
                await MainActor.run { [weak self] in
                    guard let self,
                          self.enhancementGeneration == generation
                    else { return }
                    if enrichment.usedAI {
                        self.setStage(.enhanced, resetAfter: 6)
                    } else {
                        self.setStage(.enhancementFailed, resetAfter: 6)
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self,
                          self.enhancementGeneration == generation
                    else { return }
                    self.setStage(.enhancementFailed, resetAfter: 6)
                }
            }
        }
    }
}
