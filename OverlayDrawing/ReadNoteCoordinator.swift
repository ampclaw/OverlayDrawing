import AppKit

@MainActor
final class ReadNoteCoordinator {
    private weak var window: NSWindow?
    private weak var canvas: CanvasView?
    var onStageChanged: ((String) -> Void)?
    var onNoteSaved: ((URL) -> Void)?
    private var exporting = false

    init(window: NSWindow, canvas: CanvasView) {
        self.window = window
        self.canvas = canvas
    }

    func saveNote(image: CGImage, metadata: SourceMetadata) {
        guard !exporting, let canvas, let window else { return }
        let strokes = canvas.visibleStrokes
        let canvasSize = canvas.bounds.size
        let screenFrame = window.frame
        do {
            let folder = try NoteStorage.resolveFolder()
            exporting = true
            onStageChanged?("Saving note…")
            Task.detached(priority: .userInitiated) {
                do {
                    let ocr = TextRecognitionService.recognize(image: image)
                    let bundle = CaptureBundle(strokes: strokes,
                                               screenFrame: screenFrame,
                                               background: image,
                                               annotationLayer: nil,
                                               composite: Self.render(strokes: strokes, over: image, canvasSize: canvasSize),
                                               imagePixelSize: CGSize(width: image.width, height: image.height),
                                               sourceApp: metadata.sourceApp,
                                               windowTitle: metadata.windowTitle,
                                               displayName: metadata.displayName,
                                               windowFrame: metadata.windowFrame,
                                               createdAt: Date())
                    let annotations = AnnotationBuilder.build(strokes: strokes, lines: ocr.lines, canvasSize: canvasSize, image: image)
                    let enrichment: EnrichmentOutcome = .unavailable("Saved from Learn capture.")
                    let title = MarkdownNoteRenderer.resolvedTitle(ocr: ocr, enrichment: enrichment, windowTitle: metadata.windowTitle)
                    let base = NoteSlug.base(title: title, createdAt: bundle.createdAt)
                    let stem = NoteStorage.uniqueStem(base: base, in: folder)
                    let imageRelativePath = "assets/\(stem).png"
                    let markdown = MarkdownNoteRenderer.render(.init(bundle: bundle,
                                                                     ocr: ocr,
                                                                     annotations: annotations,
                                                                     enrichment: enrichment,
                                                                     imageRelativePath: imageRelativePath,
                                                                     title: title))
                    guard let composite = bundle.composite, let imageData = ImageUtilities.pngData(from: composite) else {
                        throw NoteStorageError.imageEncodingFailed
                    }
                    let url = try NoteStorage.write(markdown: markdown, imagePNG: imageData, stem: stem, to: folder)
                    await MainActor.run {
                        self.exporting = false
                        self.onStageChanged?("Saved: \(url.lastPathComponent)")
                        self.onNoteSaved?(url)
                        if !DemoRunner.isActive {
                            NSWorkspace.shared.open(url)
                        }
                    }
                } catch {
                    await MainActor.run {
                        self.exporting = false
                        self.onStageChanged?("Save failed: \(error.localizedDescription)")
                    }
                }
            }
        } catch {
            exporting = false
            onStageChanged?("Save cancelled.")
        }
    }

    nonisolated private static func render(strokes: [Stroke], over image: CGImage, canvasSize: CGSize) -> CGImage? {
        let width = image.width
        let height = image.height
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard canvasSize.width > 0, canvasSize.height > 0 else { return ctx.makeImage() }
        ctx.saveGState()
        ctx.scaleBy(x: CGFloat(width) / canvasSize.width, y: CGFloat(height) / canvasSize.height)
        StrokeRenderer.draw(strokes, in: ctx)
        ctx.restoreGState()
        return ctx.makeImage()
    }
}
