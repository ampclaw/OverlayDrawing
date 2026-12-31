import AppKit
import AVFoundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// A pinned screenshot window for "Read" mode. The user can draw over the
/// captured image, then save a Markdown note (OCR + annotations) or copy text.
/// Draw a rectangle over text to select it for text-to-speech or on-device Q&A.
@MainActor
final class ReadCaptureWindow: NSPanel {
    private var image: CGImage
    /// Logical size of the captured page in points (stays fixed even if an
    /// annotation pass produces a higher-resolution backing CGImage).
    private let imagePointSize: NSSize
    private let metadata: SourceMetadata
    private let imageView: NSImageView
    private let canvas: CanvasView
    private let statusLabel: NSTextField
    private let toolControl: NSSegmentedControl
    private var exportCoordinator: ReadNoteCoordinator?
    private let speechSynthesizer = AVSpeechSynthesizer()
    private var cachedOCR: OCRResult?
    private var ocrInFlight = false
    private var imageArea: NSView?
    private var searchField: NSSearchField?

    /// Forwarded to AppDelegate so Read-mode saves light up the same
    /// Open / Copy Path / Reveal menu actions as Present-mode saves.
    var onNoteSaved: ((URL) -> Void)?

    init(image: CGImage, metadata: SourceMetadata) {
        self.image = image
        self.imagePointSize = NSSize(width: image.width, height: image.height)
        self.metadata = metadata

        let maxW: CGFloat = 1100
        let maxH: CGFloat = 760
        let ratio = CGFloat(image.width) / max(CGFloat(image.height), 1)
        var w = min(maxW, CGFloat(image.width) / 2)
        var h = w / ratio
        if h > maxH { h = maxH; w = h * ratio }
        let frame = NSRect(x: 120, y: 120, width: max(w, 620), height: max(h, 360) + 44)

        imageView = NSImageView(frame: NSRect(x: 0, y: 0, width: frame.width, height: frame.height - 44))
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        imageView.autoresizingMask = [.width, .height]

        canvas = CanvasView(frame: imageView.bounds)
        canvas.autoresizingMask = [.width, .height]
        canvas.currentTool = .rectangle
        canvas.currentColor = .systemOrange
        canvas.lineWidth = 2.5
        statusLabel = NSTextField(labelWithString: "Draw a rectangle over text, then Speak or Ask.")

        toolControl = NSSegmentedControl(labels: ["Rect", "Pen"], trackingMode: .selectOne, target: nil, action: nil)
        toolControl.selectedSegment = 0

        super.init(contentRect: frame,
                   styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                   backing: .buffered,
                   defer: false)

        title = "Learn — Capture"
        isReleasedWhenClosed = false
        minSize = NSSize(width: 620, height: 320)
        collectionBehavior = [.fullScreenAuxiliary]
        isMovableByWindowBackground = false

        let root = NSView(frame: NSRect(origin: .zero, size: frame.size))
        root.autoresizingMask = [.width, .height]

        let toolbar = NSView(frame: NSRect(x: 0, y: frame.height - 44, width: frame.width, height: 44))
        toolbar.autoresizingMask = [.width, .minYMargin]
        toolbar.wantsLayer = true
        toolbar.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor

        func btn(_ title: String, _ action: Selector, x: CGFloat, w: CGFloat, tip: String) -> NSButton {
            let b = NSButton(title: title, target: self, action: action)
            b.frame = NSRect(x: x, y: 9, width: w, height: 26)
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.toolTip = tip
            return b
        }

        toolControl.frame = NSRect(x: 10, y: 9, width: 96, height: 24)
        toolControl.controlSize = .small
        toolControl.target = self
        toolControl.action = #selector(toolChanged)
        toolControl.toolTip = "Rectangle selects text; Pen draws freely"
        toolbar.addSubview(toolControl)

        let speak = btn("Speak", #selector(speakSelection), x: 112, w: 58, tip: "Read the selected rectangle text aloud")
        let ask = btn("Ask…", #selector(askAboutSelection), x: 176, w: 52, tip: "Ask a question about the selected text (on-device AI)")
        let saveSel = btn("Save Text", #selector(saveSelectionToKnowledgeBase), x: 234, w: 72, tip: "Save selected text to knowledge base")
        let save = btn("Save Note", #selector(saveNote), x: 312, w: 78, tip: "Save a Markdown note with OCR and annotations")
        let copy = btn("Copy OCR", #selector(copyOCR), x: 396, w: 72, tip: "Copy recognized text from this capture")
        let undo = btn("Undo", #selector(undoStroke), x: 474, w: 52, tip: "Undo last stroke")
        let clear = btn("Clear", #selector(clearStrokes), x: 532, w: 52, tip: "Clear strokes")

        let search = NSSearchField(frame: NSRect(x: 592, y: 10, width: 170, height: 24))
        search.placeholderString = "Search text"
        search.controlSize = .small
        search.target = self
        search.action = #selector(searchChanged)
        searchField = search

        [speak, ask, saveSel, save, copy, undo, clear, search].forEach { toolbar.addSubview($0) }

        statusLabel.frame = NSRect(x: 770, y: 13, width: frame.width - 780, height: 16)
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.autoresizingMask = [.width, .minYMargin]
        toolbar.addSubview(statusLabel)

        let imageArea = NSView(frame: NSRect(x: 0, y: 0, width: frame.width, height: frame.height - 44))
        imageArea.autoresizingMask = [.width, .height]
        self.imageArea = imageArea

        imageView.frame = imageArea.bounds
        imageView.autoresizingMask = [.width, .height]
        imageArea.addSubview(imageView)

        canvas.frame = imageArea.bounds
        imageArea.addSubview(canvas)

        root.addSubview(imageArea)
        root.addSubview(toolbar)
        contentView = root

        let coordinator = ReadNoteCoordinator(window: self, canvas: canvas)
        coordinator.onStageChanged = { [weak self] stage in
            self?.statusLabel.stringValue = stage
        }
        coordinator.onNoteSaved = { [weak self] url in
            self?.onNoteSaved?(url)
        }
        exportCoordinator = coordinator

        center()
        makeKeyAndOrderFront(nil)
        preloadOCR()
    }

    @objc private func toolChanged() {
        canvas.currentTool = toolControl.selectedSegment == 0 ? .rectangle : .pen
        statusLabel.stringValue = canvas.currentTool == .rectangle
            ? "Draw a rectangle over text, then Speak or Ask."
            : "Pen mode."
    }

    @objc private func saveNote() {
        exportCoordinator?.saveNote(image: image, metadata: metadata)
    }

    @objc private func copyOCR() {
        resolveOCR { [weak self] ocr in
            guard let self else { return }
            let text = ocr.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                self.statusLabel.stringValue = "No text recognized."
            } else {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(text, forType: .string)
                self.statusLabel.stringValue = "OCR text copied."
            }
        }
    }

    @objc private func undoStroke() { canvas.undo() }
    @objc private func clearStrokes() { canvas.clearAll() }

    @objc private func searchChanged() {
        let q = (searchField?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            statusLabel.stringValue = "Search cleared."
            return
        }
        resolveOCR { [weak self] ocr in
            guard let self else { return }
            let matches = ocr.lines.filter { $0.text.localizedCaseInsensitiveContains(q) }
            if matches.isEmpty {
                self.statusLabel.stringValue = "No match for “\(q)”."
                return
            }
            // Highlight all matching lines with a subtle rectangle annotation.
            self.canvas.strokes.removeAll { $0.isSearchHighlight }
            for line in matches.prefix(8) {
                let rect = self.canvasRect(fromNormalized: line.boundingBox)
                let stroke = Stroke(shape: .rectangle(rect.insetBy(dx: -3, dy: -2)),
                                    color: NSColor.systemYellow.withAlphaComponent(0.9),
                                    lineWidth: 2,
                                    isHighlighter: false,
                                    isSearchHighlight: true)
                self.canvas.strokes.append(stroke)
            }
            self.canvas.needsDisplay = true
            self.statusLabel.stringValue = "Found \(matches.count) match(es) for “\(q)”."
        }
    }

    func demoSetSearch(_ text: String) {
        searchField?.stringValue = text
        searchChanged()
    }

    /// Adds a text annotation directly onto the captured image so it is included
    /// in OCR and the real saved note (not just an ephemeral overlay view).
    func demoAddMarginNote(_ text: String, x: CGFloat, y: CGFloat) {
        let nsImage = NSImage(cgImage: image, size: imagePointSize)
        nsImage.lockFocus()
        let font = NSFont.systemFont(ofSize: 46, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(red: 0.72, green: 0.13, blue: 0.09, alpha: 1.0),
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        // Image coords are top-left origin; locked-focus NSImage uses bottom-left.
        let drawY = imagePointSize.height - y - 52
        str.draw(at: NSPoint(x: x, y: drawY))
        nsImage.unlockFocus()
        var rect = CGRect(origin: .zero, size: imagePointSize)
        if let cg = nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
            image = cg
            imageView.image = NSImage(cgImage: cg, size: imagePointSize)
            cachedOCR = nil
            preloadOCR()
        }
    }

    /// Maps image coordinates (top-left origin, logical page size) into canvas coordinates.
    func demoImagePoints(_ raw: [[Double]]) -> [CGPoint] {
        let draw = imageDrawRectInCanvas()
        let sx = draw.width / max(imagePointSize.width, 1)
        let sy = draw.height / max(imagePointSize.height, 1)
        return raw.map { pair in
            let x = CGFloat(pair.count > 0 ? pair[0] : 0)
            let yTop = CGFloat(pair.count > 1 ? pair[1] : 0)
            return CGPoint(x: draw.minX + x * sx,
                           y: draw.minY + draw.height - yTop * sy)
        }
    }

    func currentStrokes() -> [Stroke] { canvas.visibleStrokes }
    func canvasSize() -> CGSize { canvas.bounds.size }
    func demoCanvas() -> CanvasView { canvas }
    func demoSaveNote() { saveNote() }

    private func canvasRect(fromNormalized norm: CGRect) -> CGRect {
        // norm is bottom-left normalized in image space.
        let draw = imageDrawRectInCanvas()
        return CGRect(x: draw.minX + norm.minX * draw.width,
                      y: draw.minY + norm.minY * draw.height,
                      width: norm.width * draw.width,
                      height: norm.height * draw.height)
    }

    // MARK: - OCR

    private func preloadOCR() {
        guard cachedOCR == nil, !ocrInFlight else { return }
        ocrInFlight = true
        let img = image
        Task.detached(priority: .userInitiated) {
            let result = TextRecognitionService.recognize(image: img)
            await MainActor.run {
                self.cachedOCR = result
                self.ocrInFlight = false
            }
        }
    }

    private func resolveOCR(_ completion: @escaping @MainActor (OCRResult) -> Void) {
        if let cachedOCR {
            completion(cachedOCR)
            return
        }
        statusLabel.stringValue = "Reading text…"
        let img = image
        Task.detached(priority: .userInitiated) {
            let result = TextRecognitionService.recognize(image: img)
            await MainActor.run {
                self.cachedOCR = result
                self.ocrInFlight = false
                completion(result)
            }
        }
    }

    // MARK: - Selection

    /// The rectangle where the image is actually drawn inside the imageView (aspect-fit).
    private func imageDrawRectInCanvas() -> CGRect {
        let container = imageArea?.bounds ?? imageView.bounds
        let imageSize = imagePointSize
        guard imageSize.width > 0, imageSize.height > 0, container.width > 0, container.height > 0 else {
            return container
        }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: (container.width - w) / 2, y: (container.height - h) / 2, width: w, height: h)
    }

    /// Converts a canvas-space rect to normalized image coords (bottom-left origin, like Vision/OCR).
    private func normalizedImageRect(fromCanvasRect rect: CGRect) -> CGRect {
        let draw = imageDrawRectInCanvas()
        guard draw.width > 0, draw.height > 0 else { return .zero }
        let x = (rect.minX - draw.minX) / draw.width
        let y = (rect.minY - draw.minY) / draw.height
        let w = rect.width / draw.width
        let h = rect.height / draw.height
        let clamped = CGRect(x: x, y: y, width: w, height: h).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        return clamped.standardized
    }

    /// Text inside the most recent rectangle stroke, or the full OCR if no rectangle is present.
    private func selectedText(from ocr: OCRResult) -> (text: String, isSelection: Bool) {
        guard let rectStroke = canvas.visibleStrokes.last(where: { stroke in
            if case .rectangle = stroke.shape { return true }
            return false
        }) else {
            return (ocr.transcript.trimmingCharacters(in: .whitespacesAndNewlines), false)
        }

        let strokeBounds = AnnotationBuilder.strokeBounds(rectStroke)
        let bounds = normalizedImageRect(fromCanvasRect: strokeBounds)
        guard bounds.width > 0.001, bounds.height > 0.001 else {
            return (ocr.transcript.trimmingCharacters(in: .whitespacesAndNewlines), false)
        }

        let matched = ocr.lines.filter { line in
            let center = CGPoint(x: line.boundingBox.midX, y: line.boundingBox.midY)
            if bounds.contains(center) { return true }
            let inter = line.boundingBox.intersection(bounds)
            guard !inter.isNull else { return false }
            let lineArea = line.boundingBox.width * line.boundingBox.height
            return lineArea > 0 && (inter.width * inter.height) / lineArea >= 0.35
        }
        let text = matched.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return (text, true) }
        // Fallback: if rect didn't match OCR lines (e.g. drawing over image area), use full OCR.
        return (ocr.transcript.trimmingCharacters(in: .whitespacesAndNewlines), false)
    }

    // MARK: - Text to speech

    @objc private func speakSelection() {
        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
            statusLabel.stringValue = "Speech stopped."
            return
        }
        resolveOCR { [weak self] ocr in
            guard let self else { return }
            let (text, isSelection) = self.selectedText(from: ocr)
            guard !text.isEmpty else {
                self.statusLabel.stringValue = "No text to speak."
                return
            }
            let utterance = AVSpeechUtterance(string: text)
            // Pick a voice matching detected language when possible.
            if let lang = ocr.dominantLanguage, let voice = AVSpeechSynthesisVoice(language: lang) {
                utterance.voice = voice
            } else if let lang = ocr.dominantLanguage {
                // Try prefix match (e.g. "en" -> en-US)
                let prefix = lang.split(separator: "-").first.map(String.init) ?? lang
                if let voice = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.language.hasPrefix(prefix) }) {
                    utterance.voice = voice
                }
            }
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate
            self.speechSynthesizer.speak(utterance)
            self.statusLabel.stringValue = isSelection ? "Speaking selected text…" : "Speaking recognized text (no rectangle selection)."
        }
    }

    // MARK: - Ask (on-device AI)

    @objc private func askAboutSelection() {
        resolveOCR { [weak self] ocr in
            guard let self else { return }
            let (text, isSelection) = self.selectedText(from: ocr)
            let context = text.isEmpty ? ocr.transcript.trimmingCharacters(in: .whitespacesAndNewlines) : text
            guard !context.isEmpty else {
                self.statusLabel.stringValue = "No text available to ask about."
                return
            }
            self.presentAskPanel(context: context, isSelection: isSelection)
        }
    }

    private func presentAskPanel(context: String, isSelection: Bool) {
        let alert = NSAlert()
        alert.messageText = isSelection ? "Ask about selected text" : "Ask about this capture"
        alert.informativeText = "Question is answered on-device using Apple Intelligence when available. The selected text is used as context."
        alert.addButton(withTitle: "Ask")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        input.placeholderString = "e.g. Summarize this, or what does this mean?"
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return }
        let question = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }

        statusLabel.stringValue = "Thinking…"
        Task { @MainActor [weak self] in
            guard let self else { return }
            let answer = await self.answer(question: question, context: context)
            self.showAnswer(question: question, answer: answer)
        }
    }

    private func answer(question: String, context: String) async -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let model = SystemLanguageModel.default
            guard model.isAvailable else {
                return "Apple Intelligence is not available on this Mac. You can still copy the text and ask elsewhere."
            }
            let instructions = "You answer questions about text the user selected from their screen. Use only the provided text as context. Be concise and direct. If the text does not contain the answer, say so plainly."
            let prompt = "Selected text:\n\(String(context.prefix(4000)))\n\nQuestion: \(question)"
            do {
                let session = LanguageModelSession(instructions: instructions)
                let response = try await session.respond(to: prompt)
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? "No answer was generated." : text
            } catch {
                return "On-device model error: \(error.localizedDescription)"
            }
        }
        #endif
        return "On-device Q&A requires macOS 26 or later with Apple Intelligence enabled."
    }

    private func showAnswer(question: String, answer: String) {
        statusLabel.stringValue = "Answer ready."
        let alert = NSAlert()
        alert.messageText = "Answer"
        alert.informativeText = "Q: \(question)\n\n\(answer)"
        alert.addButton(withTitle: "Copy Answer")
        alert.addButton(withTitle: "Close")
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(answer, forType: .string)
            statusLabel.stringValue = "Answer copied."
        }
    }

    // MARK: - Save selected text to knowledge base

    @objc private func saveSelectionToKnowledgeBase() {
        resolveOCR { [weak self] ocr in
            guard let self else { return }
            let (text, isSelection) = self.selectedText(from: ocr)
            guard !text.isEmpty else {
                self.statusLabel.stringValue = "No text to save. Draw a rectangle over text first."
                return
            }

            let alert = NSAlert()
            alert.messageText = isSelection ? "Save selected text" : "Save recognized text"
            alert.informativeText = "This saves the text as a Markdown note in your knowledge base folder."
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Cancel")
            let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
            input.placeholderString = "Optional title"
            alert.accessoryView = input
            guard alert.runModal() == .alertFirstButtonReturn else { return }

            let titleInput = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                let folder = try NoteStorage.resolveFolder()
                let createdAt = Date()
                let title = titleInput.isEmpty ? Self.defaultTitle(from: text) : titleInput
                let base = NoteSlug.base(title: title, createdAt: createdAt)
                let stem = NoteStorage.uniqueStem(base: base, in: folder)
                let markdown = Self.markdownForSavedText(title: title, text: text, createdAt: createdAt, metadata: self.metadata, isSelection: isSelection)
                let url = folder.appendingPathComponent("\(stem).md")
                try markdown.data(using: .utf8)?.write(to: url, options: .atomic)
                self.statusLabel.stringValue = "Saved: \(url.lastPathComponent)"
                self.onNoteSaved?(url)
                NSWorkspace.shared.open(url)
            } catch {
                self.statusLabel.stringValue = "Save failed: \(error.localizedDescription)"
            }
        }
    }

    private static func defaultTitle(from text: String) -> String {
        let firstLine = text
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Selected text"
        let compact = firstLine.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        if compact.isEmpty { return "Selected text" }
        return String(compact.prefix(60))
    }

    private static func markdownForSavedText(title: String, text: String, createdAt: Date, metadata: SourceMetadata, isSelection: Bool) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines: [String] = []
        lines.append("---")
        lines.append("title: \(yamlEscaped(title))")
        lines.append("created_at: \(formatter.string(from: createdAt))")
        lines.append("source_app: \(yamlEscaped(metadata.sourceApp))")
        if let windowTitle = metadata.windowTitle, !windowTitle.isEmpty {
            lines.append("window_title: \(yamlEscaped(windowTitle))")
        }
        lines.append("kind: selected_text")
        lines.append("selection: \(isSelection ? "rectangle" : "full_ocr")")
        lines.append("---")
        lines.append("")
        lines.append("# \(title)")
        lines.append("")
        lines.append(text)
        lines.append("")
        return lines.joined(separator: "\n")
    }

        private static func yamlEscaped(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
        return "\"\(escaped)\""
    }
}
