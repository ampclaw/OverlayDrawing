import AppKit
import AVFoundation
import NaturalLanguage
#if canImport(FoundationModels)
import FoundationModels
#endif

enum ExternalLinks {
    static let feedback = URL(string: "https://ampclaw.github.io/")!
    static let kofi = URL(string: "https://ko-fi.com/ampclaw")!
    static let github = URL(string: "https://github.com/ampclaw/OverlayDrawing")!
    static let productSlug = "overlaydrawing"
}

// @main cannot be used on NSObject subclasses without a static main().
// We use the explicit entry point pattern instead — see main.swift.
class AppDelegate: NSObject, NSApplicationDelegate {

    var overlayWindow: OverlayWindow!
    var toolbarPanel: ToolbarPanel!
    var statusItem: NSStatusItem!
    var welcomeWindow: WelcomeWindow?
    var noteCoordinator: NoteExportCoordinator!
    var transcriptCoordinator: TranscriptCoordinator!
    private var noteBadgeReset: DispatchWorkItem?
    private var lastSavedNoteURL: URL?
    var lastSavedNoteURLForDemo: URL? { lastSavedNoteURL }
    private var openLastNoteItem: NSMenuItem?
    private var copyLastNotePathItem: NSMenuItem?
    private var revealLastNoteItem: NSMenuItem?
    private(set) var readWindows: [ReadCaptureWindow] = []
    func appendReadWindowForDemo(_ win: ReadCaptureWindow) { readWindows.append(win); readWindows.removeAll { !$0.isVisible } }
    func recordSavedNoteForDemo(_ url: URL) { recordSavedNote(url) }
    private var lastSavedTranscriptURL: URL?
    private var transcriptMenuItem: NSMenuItem?
    private var openLastTranscriptItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No dock icon — lives in the menu bar only
        NSApp.setActivationPolicy(.accessory)

        if DemoRunner.handleIfRequested() {
            // Demo mode wires itself after UI is built below.
        }

        overlayWindow = OverlayWindow()
        let canvas = overlayWindow.contentView as! CanvasView
        toolbarPanel = ToolbarPanel(canvas: canvas, overlay: overlayWindow)
        noteCoordinator = NoteExportCoordinator(overlay: overlayWindow, canvas: canvas)
        noteCoordinator.onExportingChanged = { [weak self] exporting in
            self?.toolbarPanel.setNoteExporting(exporting)
        }
        noteCoordinator.onStageChanged = { [weak self] stage in
            self?.toolbarPanel.setNoteStage(stage)
        }
        noteCoordinator.onBackgroundSaveSucceeded = { [weak self] url in
            self?.recordSavedNote(url)
        }
        toolbarPanel.onOpenNote = { url in
            NSWorkspace.shared.open(url)
        }
        toolbarPanel.onSaveNote = { [weak self] in
            Task { @MainActor in
                self?.noteCoordinator.saveNote()
            }
        }

        // MARK: Transcription wiring
        transcriptCoordinator = TranscriptCoordinator()
        TranscriptCoordinator.cleanupStaleRecordings()
        transcriptCoordinator.onStateChanged = { [weak self] state in
            guard let self else { return }
            if case .recording = state {
                self.toolbarPanel.setTranscriptMissingSources(self.transcriptCoordinator.missingSources)
            }
            self.toolbarPanel.setTranscriptStage(state)
            self.transcriptMenuItem?.title = self.transcriptionMenuTitle(for: state)
            if case .saved(let url) = state {
                self.lastSavedTranscriptURL = url
                self.openLastTranscriptItem?.isEnabled = true
                self.flashTranscriptSaved()
            }
        }
        transcriptCoordinator.onElapsedChanged = { [weak self] elapsed in
            self?.toolbarPanel.setTranscriptElapsed(elapsed)
        }
        toolbarPanel.onToggleTranscription = { [weak self] in
            self?.transcriptCoordinator.toggle()
        }
        toolbarPanel.onOpenTranscript = { url in
            NSWorkspace.shared.open(url)
        }
        toolbarPanel.onCaptureForReading = { [weak self] in
            self?.captureForReading()
        }

        // Learn: rectangle selects screen text (read aloud/translate/ask). Pen/highlighter open canvas.
        canvas.onStrokeCommitted = { [weak self] stroke in
            guard let self, self.toolbarPanel.currentMode == .learn else { return }
            guard case .rectangle = stroke.shape else { return }
            // Only handle as read-selection when canvas workspace is NOT active.
            guard !self.overlayWindow.isWriteModeEnabled else { return }
            self.handleReadSelection(stroke: stroke)
        }

        // Update toolbar label whenever ⌥ pass-through flips
        overlayWindow.onPassThroughChanged = { [weak self] isPassThrough in
            DispatchQueue.main.async {
                self?.toolbarPanel.updatePassThroughState(isPassThrough)
            }
        }
        overlayWindow.onControlDrawChanged = { [weak self] enabled in
            DispatchQueue.main.async {
                self?.toolbarPanel.updateControlDrawState(enabled)
            }
        }
        // Keep the HUD and menu-bar icon in sync no matter which control
        // changed the drawing mode.
        overlayWindow.onHoldStatusChanged = { [weak self] status in
            DispatchQueue.main.async {
                self?.toolbarPanel.updateHoldStatus(status)
            }
        }
        overlayWindow.onDrawingModeChanged = { [weak self] enabled in
            DispatchQueue.main.async {
                self?.noteBadgeReset?.cancel()
                self?.noteBadgeReset = nil
                self?.statusItem?.button?.title = enabled ? "🖊️" : "✏️"
            }
        }
        toolbarPanel.updateHoldStatus(.off)
        overlayWindow.orderFrontRegardless()
        toolbarPanel.orderFrontRegardless()

        setupStatusBarMenu()
        setupGlobalHotkey()
        checkAccessibilityPermission()
        NoteExportCoordinator.warmUp()

        // Show welcome screen on first launch (or if user hasn't dismissed it)
        if DemoRunner.isActive {
            // Demo mode: no welcome, no permission prompts, no warm-up noise, no persistence.
            welcomeWindow?.close()
        } else {
            if !UserDefaults.standard.bool(forKey: "welcomeShown") {
                showWelcome()
            }
        }

        DemoRunner.startIfRequested(app: self)
    }

    // MARK: - Accessibility

    /// Global key monitors require Accessibility access. Prompt once per
    /// installation; repeating the system prompt on every launch (especially
    /// after an ad-hoc rebuild changes the app's code identity) is noise. The
    /// menu and welcome screen keep the Settings shortcut one click away.
    func checkAccessibilityPermission() {
        if DemoRunner.isActive { return }
        guard !AXIsProcessTrusted() else { return }
        let defaults = UserDefaults.standard
        let key = "didPromptAccessibilityAccess"
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)

        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true]
        AXIsProcessTrustedWithOptions(options)
    }

    // MARK: - Status Bar

    func setupStatusBarMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.title = "✏️"
            button.toolTip = "Overlay Drawing"
        }

        let menu = NSMenu()
        menu.addItem(withTitle: "Toggle Drawing Mode  ⌘⇧D",
                     action: #selector(toggleDrawing), keyEquivalent: "")
        menu.addItem(.separator())

        // ⌘Z — must set modifierMask explicitly; bare "z" would intercept typing
        let undoItem = NSMenuItem(title: "Undo Last Stroke",
                                  action: #selector(undoStroke),
                                  keyEquivalent: "z")
        undoItem.keyEquivalentModifierMask = .command
        menu.addItem(undoItem)

        let clearItem = NSMenuItem(title: "Clear All Strokes",
                                   action: #selector(clearAll),
                                   keyEquivalent: "x")
        clearItem.keyEquivalentModifierMask = [.command, .shift]
        clearItem.target = self
        menu.addItem(clearItem)
        menu.addItem(.separator())

        let noteItem = NSMenuItem(title: "Save Note…",
                                  action: #selector(saveNote),
                                  keyEquivalent: "s")
        noteItem.keyEquivalentModifierMask = [.command, .shift]
        noteItem.target = self
        menu.addItem(noteItem)

        let openNoteItem = NSMenuItem(title: "Open Last Note",
                                      action: #selector(openLastNote),
                                      keyEquivalent: "")
        openNoteItem.target = self
        openNoteItem.isEnabled = false
        menu.addItem(openNoteItem)
        openLastNoteItem = openNoteItem

        let copyPathItem = NSMenuItem(title: "Copy Last Note Path",
                                      action: #selector(copyLastNotePath),
                                      keyEquivalent: "")
        copyPathItem.target = self
        copyPathItem.isEnabled = false
        menu.addItem(copyPathItem)
        copyLastNotePathItem = copyPathItem

        let revealNoteItem = NSMenuItem(title: "Reveal Last Note in Finder",
                                        action: #selector(revealLastNote),
                                        keyEquivalent: "")
        revealNoteItem.target = self
        revealNoteItem.isEnabled = false
        menu.addItem(revealNoteItem)
        revealLastNoteItem = revealNoteItem

        menu.addItem(.separator())

        let transcribeItem = NSMenuItem(title: "Start Transcription  ⌃⌥⌘T",
                                        action: #selector(toggleTranscription),
                                        keyEquivalent: "")
        transcribeItem.target = self
        menu.addItem(transcribeItem)
        transcriptMenuItem = transcribeItem

        let openTranscriptItem = NSMenuItem(title: "Open Last Transcript",
                                            action: #selector(openLastTranscript),
                                            keyEquivalent: "")
        openTranscriptItem.target = self
        openTranscriptItem.isEnabled = false
        menu.addItem(openTranscriptItem)
        openLastTranscriptItem = openTranscriptItem

        menu.addItem(.separator())
        let exportItem = NSMenuItem(title: "Save Drawing to Desktop",
                                    action: #selector(exportDrawing),
                                    keyEquivalent: "")
        menu.addItem(exportItem)
        let readItem = NSMenuItem(title: "Capture to Learn…",
                                  action: #selector(captureForReading),
                                  keyEquivalent: "")
        readItem.target = self
        menu.addItem(readItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show Welcome Screen",
                     action: #selector(showWelcome), keyEquivalent: "")
        menu.addItem(withTitle: "Hide Toolbar",
                     action: #selector(hideToolbar), keyEquivalent: "")
        menu.addItem(withTitle: "Show Toolbar",
                     action: #selector(showToolbar), keyEquivalent: "")
        menu.addItem(withTitle: "Open Accessibility Settings",
                     action: #selector(openAccessibilitySettings), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Send Feedback…",
                     action: #selector(sendFeedback), keyEquivalent: "")
        menu.addItem(withTitle: "Support Development…",
                     action: #selector(supportDevelopment), keyEquivalent: "")
        menu.addItem(withTitle: "About Overlay Drawing",
                     action: #selector(showAbout), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Overlay Drawing",
                     action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    /// Gives a quiet background save a small, non-blocking confirmation in the
    /// menu bar, then restores the current drawing-mode icon.
    private func flashNoteSaved() {
        noteBadgeReset?.cancel()
        statusItem?.button?.title = "✅"

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.statusItem?.button?.title = self.overlayWindow?.isDrawingEnabled == true
                ? "🖊️"
                : "✏️"
        }
        noteBadgeReset = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    // MARK: - Welcome

    @objc func showWelcome() {
        if welcomeWindow == nil {
            welcomeWindow = WelcomeWindow()
        }
        welcomeWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func hideToolbar() {
        toolbarPanel.hideToolbar()
    }

    @objc func showToolbar() {
        toolbarPanel.showToolbar()
    }

    @objc func openAccessibilitySettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
        ]
        for candidate in candidates {
            guard let url = URL(string: candidate) else { continue }
            if NSWorkspace.shared.open(url) { return }
        }
    }

    @objc func sendFeedback() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let mode = toolbarPanel?.currentMode.rawValue ?? "unknown"

        guard var comps = URLComponents(url: ExternalLinks.feedback, resolvingAgainstBaseURL: false) else { return }
        var items = comps.queryItems ?? []
        items.append(URLQueryItem(name: "product", value: ExternalLinks.productSlug))
        items.append(URLQueryItem(name: "version", value: "\(version) (\(build))"))
        items.append(URLQueryItem(name: "os", value: os))
        items.append(URLQueryItem(name: "mode", value: mode))
        comps.queryItems = items
        comps.fragment = "feedback"
        guard let url = comps.url else { return }
        NSWorkspace.shared.open(url)
    }

    @objc func supportDevelopment() {
        NSWorkspace.shared.open(ExternalLinks.kofi)
    }

    @objc func showAbout() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        let credits = NSMutableAttributedString(string: "Draw on top of any app.\n\n")
        let links: [(String, URL)] = [
            ("Send Feedback", ExternalLinks.feedback),
            ("Support Development (Ko-fi)", ExternalLinks.kofi),
            ("GitHub", ExternalLinks.github),
        ]
        for (index, item) in links.enumerated() {
            let attrs: [NSAttributedString.Key: Any] = [
                .link: item.1,
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            ]
            credits.append(NSAttributedString(string: item.0, attributes: attrs))
            if index < links.count - 1 {
                credits.append(NSAttributedString(string: "  ·  ", attributes: [
                    .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ]))
            }
        }
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Overlay Drawing",
            .applicationVersion: version,
            .version: "Build \(build)",
            .credits: credits,
        ])
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - App lifecycle

    func applicationDidBecomeActive(_ notification: Notification) {
        // Granting Accessibility while the app is running should recover
        // hold-to-draw without requiring a relaunch.
        overlayWindow?.retryHoldActivationIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        overlayWindow?.shutdown()
    }

    // MARK: - Global Hotkeys (⌘⇧D, Esc, 1-6 while drawing)

    func setupGlobalHotkey() {
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKeyEvent(event)
        }
        // Also catch it when the app itself is frontmost
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if self?.handleKeyEvent(event) == true {
                return nil
            }
            return event
        }
    }

    /// Processes global & local hotkeys. Returns true if the event was handled.
    @discardableResult
    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])

        // ⌘⇧D toggles drawing mode from anywhere (keyCode 2 = 'd')
        if mods == [.command, .shift], event.keyCode == 2 {
            DispatchQueue.main.async { self.toggleDrawing() }
            return true
        }

        // ⌘⇧S saves a Markdown note from anywhere (keyCode 1 = 's')
        if mods == [.command, .shift], event.keyCode == 1 {
            Task { @MainActor in self.saveNote() }
            return true
        }

        // ⌘⇧R captures a screenshot into Learn (keyCode 15 = 'r')
        if mods == [.command, .shift], event.keyCode == 15 {
            Task { @MainActor in self.captureForReading() }
            return true
        }

        // ⌃⌥⌘T starts or stops transcription from anywhere (keyCode 17 = 't')
        if mods == [.command, .option, .control], event.keyCode == 17 {
            Task { @MainActor in self.toggleTranscription() }
            return true
        }

        // Remaining shortcuts only apply while drawing mode is active
        guard overlayWindow.isDrawingEnabled else { return false }

        // ⌘Z undoes the last stroke (keyCode 6 = 'z')
        if mods == .command, event.keyCode == 6 {
            DispatchQueue.main.async { self.undoStroke() }
            return true
        }

        // ⌘⇧X clears all strokes (keyCode 7 = 'x')
        if mods == [.command, .shift], event.keyCode == 7 {
            DispatchQueue.main.async { self.clearAll() }
            return true
        }



        // ⌘Q quits the app cleanly while drawing (keyCode 12 = 'q')
        if mods == .command, event.keyCode == 12 {
            DispatchQueue.main.async { NSApp.terminate(nil) }
            return true
        }

        // Esc is a state indicator action:
        // - Learn canvas: first Esc frees pointer, second turns drawing/canvas off.
        // - Present/Learn (no canvas): Esc turns drawing off.
        if event.keyCode == 53, mods.isEmpty {
            if event.isARepeat { return true }
            DispatchQueue.main.async {
                if self.toolbarPanel.currentMode == .learn {
                    if self.overlayWindow.isWriteModeEnabled,
                       self.overlayWindow.isDrawingEnabled,
                       !self.overlayWindow.isPassThroughActive {
                        self.overlayWindow.releaseWritePointerConfinement()
                        return
                    }
                    if self.overlayWindow.isDrawingEnabled {
                        self.overlayWindow.setDrawingMode(false)
                        return
                    }
                    return
                }
                if self.overlayWindow.isDrawingEnabled {
                    self.overlayWindow.setDrawingMode(false)
                }
            }
            return true
        }

        // 1–6 switch drawing tools when no modifiers are pressed
        if mods.isEmpty, let tool = Self.toolForCharacter(event.charactersIgnoringModifiers) {
            DispatchQueue.main.async { self.toolbarPanel.selectTool(tool) }
            return true
        }

        return false
    }

    private static func toolForCharacter(_ ch: String?) -> DrawingTool? {
        switch ch {
        case "1": return .pen
        case "2": return .line
        case "3": return .rectangle
        case "4": return .circle
        case "5": return .arrow
        case "6": return .highlighter
        default: return nil
        }
    }

    // MARK: - Actions

    @objc func toggleDrawing() {
        if toolbarPanel.currentMode == .learn {
            if overlayWindow.isWriteModeEnabled {
                if overlayWindow.isDrawingEnabled {
                    overlayWindow.setDrawingMode(false)
                } else {
                    overlayWindow.setDrawingMode(true)
                }
            } else {
                // No canvas open; button acts as indicator/toggle for Learn drawing state.
                overlayWindow.setDrawingMode(!overlayWindow.isDrawingEnabled)
            }
            return
        }
        overlayWindow.setDrawingMode(!overlayWindow.isDrawingEnabled)
    }

    @objc func undoStroke() {
        (overlayWindow.contentView as? CanvasView)?.undo()
    }

    @objc func clearAll() {
        (overlayWindow.contentView as? CanvasView)?.clearAll()
    }

    @objc func exportDrawing() {
        guard let canvas = overlayWindow.contentView as? CanvasView else { return }
        canvas.exportToDisk()
    }

    @objc func captureForReading() {
        // Capture into Learn workspace (opens capture window for read actions).
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.toolbarPanel.selectMode(.learn)
            let overlay = overlayWindow!
            let metadata = ScreenCaptureService.sourceMetadata(for: overlay)
            let wasDrawing = overlay.isDrawingEnabled
            let wasWriteMode = overlay.isWriteModeEnabled
            if wasWriteMode { overlay.setWriteModeEnabled(false) }
            overlay.setDrawingMode(false)
            defer {
                // Restore drawing state only for non-canvas Present mode. Learn capture
                // must not re-enable canvas drawing (it blocks normal clicks).
                if !wasWriteMode, wasDrawing {
                    overlay.setDrawingMode(true)
                }
            }
            do {
                let bundle = try await ScreenCaptureService.capture(strokes: [],
                                                                    overlay: overlay,
                                                                    metadata: metadata,
                                                                    hidesFloatingWindows: true)
                guard let image = bundle.composite ?? bundle.background else { return }
                let win = ReadCaptureWindow(image: image, metadata: metadata)
                win.onNoteSaved = { [weak self] url in
                    self?.recordSavedNote(url)
                }
                readWindows.append(win)
                readWindows.removeAll { !$0.isVisible }
                self.toolbarPanel.flashReadMessage("Captured to Learn. Use the capture window to Speak / Translate / Ask.")
            } catch {
                let alert = NSAlert()
                alert.messageText = "Capture Failed"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    // MARK: - Inline Read selection (no capture window)

    private var selectionSpeech: AVSpeechSynthesizer?
    private var resultPanel: NSPanel?
    private var resultTextView: NSTextView?
    private var resultSpeakLanguageHint: String?
    private var readActionInFlight = false

    @MainActor private func handleReadSelection(stroke: Stroke) {
        guard case .rectangle(let rect) = stroke.shape else { return }
        let canvasSize = (overlayWindow.contentView as? CanvasView)?.bounds.size ?? .zero
        // Ignore tiny accidental rectangles.
        guard rect.width * rect.height > 400, canvasSize.width > 0, canvasSize.height > 0 else { return }

        let overlayFrame = overlayWindow.frame
        let norm = AnnotationBuilder.normalizedRect(rect, in: canvasSize)
        // Convert to screen/AppKit rect (origin bottom-left of screen).
        let screenRect = CGRect(x: overlayFrame.minX + norm.minX * overlayFrame.width,
                                y: overlayFrame.minY + norm.minY * overlayFrame.height,
                                width: norm.width * overlayFrame.width,
                                height: norm.height * overlayFrame.height)

        let wasDrawing = overlayWindow.isDrawingEnabled
        overlayWindow.setDrawingMode(false)
        toolbarPanel.setNoteStage(.capturing)

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let text = try await self.recognizeText(in: screenRect)
                self.toolbarPanel.setNoteStage(.idle)
                guard !text.isEmpty else {
                    self.toolbarPanel.flashReadMessage("No text found in selection.")
                    if wasDrawing { self.overlayWindow.setDrawingMode(true) }
                    return
                }
                self.presentReadActionMenu(text: text, screenRect: screenRect, restoreDrawing: wasDrawing)
            } catch {
                self.toolbarPanel.setNoteStage(.idle)
                let msg = (error as NSError).localizedDescription
                self.toolbarPanel.flashReadMessage(msg.isEmpty ? "Capture/OCR failed." : String(msg.prefix(120)))
                if wasDrawing { self.overlayWindow.setDrawingMode(true) }
            }
        }
    }

    @MainActor private func recognizeText(in screenRect: CGRect) async throws -> String {
        let overlay = overlayWindow!
        let overlayFrame = overlay.frame
        let metadata = ScreenCaptureService.sourceMetadata(for: overlay)
        let bundle = try await ScreenCaptureService.capture(strokes: [],
                                                            overlay: overlay,
                                                            metadata: metadata,
                                                            hidesFloatingWindows: true)
        guard let bg = bundle.background else { return "" }
        // Map screenRect (overlay coords) to background pixel coords.
        let scaleX = CGFloat(bg.width) / max(overlayFrame.width, 1)
        let scaleY = CGFloat(bg.height) / max(overlayFrame.height, 1)
        // bg is full overlay-sized capture (top-left origin in pixels for CGImage).
        let px = (screenRect.minX - overlayFrame.minX) * scaleX
        let pyFromBottom = (screenRect.minY - overlayFrame.minY) * scaleY
        let pw = screenRect.width * scaleX
        let ph = screenRect.height * scaleY
        let cropRect = CGRect(x: px, y: CGFloat(bg.height) - pyFromBottom - ph, width: pw, height: ph)
            .integral
            .intersection(CGRect(x: 0, y: 0, width: bg.width, height: bg.height))
        let target = (bg.cropping(to: cropRect) ?? bg)
        let ocr = TextRecognitionService.recognize(image: target)
        let text = ocr.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty, let msg = ocr.failureMessage {
            throw NSError(domain: "OverlayDrawing.OCR", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return text
    }

    @MainActor private func presentReadActionMenu(text: String, screenRect: CGRect, restoreDrawing: Bool) {
        let menu = NSMenu()
        let header = NSMenuItem(title: String(text.prefix(60)) + (text.count > 60 ? "…" : ""), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let speak = NSMenuItem(title: "Read Aloud", action: #selector(readSpeak(_:)), keyEquivalent: "")
        speak.target = self
        speak.representedObject = text
        menu.addItem(speak)

        let translate = NSMenuItem(title: "Translate…", action: #selector(readTranslate(_:)), keyEquivalent: "")
        translate.target = self
        translate.representedObject = text
        menu.addItem(translate)

        let ask = NSMenuItem(title: "Ask…", action: #selector(readAsk(_:)), keyEquivalent: "")
        ask.target = self
        ask.representedObject = text
        menu.addItem(ask)

        menu.addItem(.separator())
        let copy = NSMenuItem(title: "Copy Text", action: #selector(readCopy(_:)), keyEquivalent: "")
        copy.target = self
        copy.representedObject = text
        menu.addItem(copy)

        let save = NSMenuItem(title: "Save to Knowledge Base", action: #selector(readSaveToKnowledgeBase(_:)), keyEquivalent: "")
        save.target = self
        save.representedObject = text
        menu.addItem(save)

        menu.addItem(.separator())
        let dismiss = NSMenuItem(title: "Dismiss Selection", action: #selector(readDismissSelection(_:)), keyEquivalent: "")
        dismiss.target = self
        menu.addItem(dismiss)

        // Show menu at selection location on the overlay window (no temp key window).
        let screenPoint = NSPoint(x: screenRect.midX, y: min(screenRect.maxY, overlayWindow.frame.maxY - 20))
        let windowPoint = overlayWindow.convertPoint(fromScreen: screenPoint)
        let view = overlayWindow.contentView ?? NSView()
        let viewPoint = view.convert(windowPoint, from: nil)

        NSApp.activate(ignoringOtherApps: true)
        if restoreDrawing {
            // Ensure overlay can host the menu interaction.
            overlayWindow.setDrawingMode(true)
        }
        menu.popUp(positioning: nil, at: viewPoint, in: view)
    }

    @objc private func readDismissSelection(_ sender: NSMenuItem) {
        if let canvas = overlayWindow.contentView as? CanvasView,
           let idx = canvas.strokes.lastIndex(where: { if case .rectangle = $0.shape { return true }; return false }) {
            canvas.strokes.remove(at: idx)
            canvas.needsDisplay = true
        }
        toolbarPanel.flashReadMessage("Selection cleared.")
    }

    @objc private func readSpeak(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        speakText(text, languageHint: nil)
        toolbarPanel.flashReadMessage("Speaking selection…")
    }

    private func speakText(_ text: String, languageHint: String?) {
        if selectionSpeech == nil { selectionSpeech = AVSpeechSynthesizer() }
        if selectionSpeech?.isSpeaking == true { selectionSpeech?.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: text)
        if let lang = languageHint, let voice = AVSpeechSynthesisVoice(language: lang) {
            utterance.voice = voice
        } else if let lang = languageHint {
            let prefix = lang.split(separator: "-").first.map(String.init) ?? lang
            if let voice = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.language.hasPrefix(prefix) }) {
                utterance.voice = voice
            }
        } else {
            // Best-effort language detection for translated/read text.
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(text)
            if let lang = recognizer.dominantLanguage?.rawValue {
                let prefix = lang.split(separator: "-").first.map(String.init) ?? lang
                if let voice = AVSpeechSynthesisVoice(language: lang) {
                    utterance.voice = voice
                } else if let voice = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.language.hasPrefix(prefix) }) {
                    utterance.voice = voice
                }
            }
        }
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        selectionSpeech?.speak(utterance)
    }

    @objc private func readCopy(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        toolbarPanel.flashReadMessage("Copied selection.")
    }

    @MainActor @objc private func readSaveToKnowledgeBase(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        guard !readActionInFlight else { return }
        readActionInFlight = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.performSaveToKnowledgeBase(text: text)
            self.readActionInFlight = false
        }
    }

    @MainActor
    private func performSaveToKnowledgeBase(text: String) {
        let alert = NSAlert()
        alert.messageText = "Save selected text"
        alert.informativeText = "Saves the selected text as a Markdown note in your knowledge base folder."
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
            let title = titleInput.isEmpty ? Self.defaultSelectionTitle(from: text) : titleInput
            let base = NoteSlug.base(title: title, createdAt: createdAt)
            let stem = NoteStorage.uniqueStem(base: base, in: folder)
            let markdown = Self.markdownForSavedSelection(title: title, text: text, createdAt: createdAt)
            let url = folder.appendingPathComponent("\(stem).md")
            try markdown.data(using: .utf8)?.write(to: url, options: .atomic)
            toolbarPanel.flashReadMessage("Saved to knowledge base.")
            recordSavedNote(url)
            if !DemoRunner.isActive { NSWorkspace.shared.open(url) }
        } catch {
            toolbarPanel.flashReadMessage("Save failed: \(error.localizedDescription)")
        }
    }

    private static func defaultSelectionTitle(from text: String) -> String {
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Selected text"
        let compact = firstLine.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return compact.isEmpty ? "Selected text" : String(compact.prefix(60))
    }

    private static func markdownForSavedSelection(title: String, text: String, createdAt: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines: [String] = []
        lines.append("---")
        lines.append("title: \"\(title.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\"")
        lines.append("created_at: \(formatter.string(from: createdAt))")
        lines.append("kind: selected_text")
        lines.append("source: overlay_read_selection")
        lines.append("---")
        lines.append("")
        lines.append("# \(title)")
        lines.append("")
        lines.append(text)
        lines.append("")
        return lines.joined(separator: "\n")
    }

    @objc private func readTranslate(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        guard !readActionInFlight else { return }
        readActionInFlight = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.performTranslate(text: text)
            self.readActionInFlight = false
        }
    }

    @MainActor
    private func performTranslate(text: String) {
        let alert = NSAlert()
        alert.messageText = "Translate"
        alert.informativeText = "Translate the selected text on-device (Apple Intelligence) when available."
        alert.addButton(withTitle: "Translate")
        alert.addButton(withTitle: "Cancel")
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 28), pullsDown: false)
        popup.addItems(withTitles: ["System language", "English", "Chinese (Simplified)", "Chinese (Traditional)", "Japanese", "Korean", "French", "Spanish", "German"])
        alert.accessoryView = popup
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let target = popup.titleOfSelectedItem ?? "System language"
        toolbarPanel.flashReadMessage("Translating…")
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.aiTransform(text: text, instruction: "Translate the following text to \(target). Return only the translated text, preserving meaning and tone.")
            self.showResult(title: "Translation (\(target))", text: result, speakLanguageHint: self.languageHint(for: target))
        }
    }

    private func languageHint(for target: String) -> String? {
        switch target {
        case "English": return "en-US"
        case "Chinese (Simplified)": return "zh-CN"
        case "Chinese (Traditional)": return "zh-TW"
        case "Japanese": return "ja-JP"
        case "Korean": return "ko-KR"
        case "French": return "fr-FR"
        case "Spanish": return "es-ES"
        case "German": return "de-DE"
        case "System language":
            return Locale.current.language.languageCode?.identifier
        default:
            return nil
        }
    }

    @objc private func readAsk(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        guard !readActionInFlight else { return }
        readActionInFlight = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.performAsk(text: text)
            self.readActionInFlight = false
        }
    }

    @MainActor
    private func performAsk(text: String) {
        let alert = NSAlert()
        alert.messageText = "Ask about selection"
        alert.informativeText = "On-device (Apple Intelligence) when available. Context is the selected text."
        alert.addButton(withTitle: "Ask")
        alert.addButton(withTitle: "Cancel")
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        input.placeholderString = "e.g. Summarize, explain, or rewrite…"
        alert.accessoryView = input
        alert.window.initialFirstResponder = input
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let question = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        toolbarPanel.flashReadMessage("Thinking…")
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.aiTransform(text: text, instruction: "Answer the user's question using only the selected text as context. Be concise.\nQuestion: \(question)")
            self.showResult(title: "Answer", text: "Q: \(question)\n\n\(result)", speakLanguageHint: nil)
        }
    }

    private func aiTransform(text: String, instruction: String) async -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let model = SystemLanguageModel.default
            guard model.isAvailable else {
                return "Apple Intelligence is not available on this Mac."
            }
            let prompt = "Selected text:\n\(String(text.prefix(4000)))\n\nInstruction: \(instruction)"
            do {
                let session = LanguageModelSession(instructions: "You help with text selected from the user's screen. Follow the instruction precisely. Use only the provided text.")
                let response = try await session.respond(to: prompt)
                let out = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                return out.isEmpty ? "No result." : out
            } catch {
                return "On-device model error: \(error.localizedDescription)"
            }
        }
        #endif
        return "This feature requires macOS 26 or later with Apple Intelligence enabled."
    }

    private func showResult(title: String, text: String, speakLanguageHint: String?) {
        let content = String(text.prefix(6000))
        resultSpeakLanguageHint = speakLanguageHint

        if let panel = resultPanel, let textView = resultTextView {
            panel.title = title
            textView.string = content
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 320),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered,
                            defer: false)
        panel.title = title
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 360, height: 220)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 320))
        root.autoresizingMask = [.width, .height]

        let scroll = NSScrollView(frame: NSRect(x: 12, y: 44, width: 496, height: 264))
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 496, height: 264))
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = true
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.string = content
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        scroll.documentView = textView
        root.addSubview(scroll)

        let speakButton = NSButton(title: "Read Aloud", target: self, action: #selector(resultReadAloud))
        speakButton.bezelStyle = .rounded
        speakButton.frame = NSRect(x: 12, y: 10, width: 96, height: 28)
        speakButton.autoresizingMask = [.maxXMargin, .maxYMargin]
        root.addSubview(speakButton)

        let copyButton = NSButton(title: "Copy", target: self, action: #selector(resultCopy))
        copyButton.bezelStyle = .rounded
        copyButton.frame = NSRect(x: 114, y: 10, width: 72, height: 28)
        copyButton.autoresizingMask = [.maxXMargin, .maxYMargin]
        root.addSubview(copyButton)

        let closeButton = NSButton(title: "Close", target: self, action: #selector(resultClose))
        closeButton.bezelStyle = .rounded
        closeButton.frame = NSRect(x: 436, y: 10, width: 72, height: 28)
        closeButton.autoresizingMask = [.minXMargin, .maxYMargin]
        root.addSubview(closeButton)

        panel.contentView = root
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        resultPanel = panel
        resultTextView = textView
    }

    @objc private func resultReadAloud() {
        guard let text = resultTextView?.string.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
        speakText(text, languageHint: resultSpeakLanguageHint)
        toolbarPanel.flashReadMessage("Speaking…")
    }

    @objc private func resultCopy() {
        guard let text = resultTextView?.string else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        toolbarPanel.flashReadMessage("Copied.")
    }

    @objc private func resultClose() {
        if selectionSpeech?.isSpeaking == true { selectionSpeech?.stopSpeaking(at: .immediate) }
        resultPanel?.orderOut(nil)
    }

    @MainActor @objc func saveNote() {
        noteCoordinator?.saveNote()
    }

    /// Opens the most recent note from the menu bar, even after the HUD link
    /// has cleared itself.
    @objc func openLastNote() {
        guard let url = lastSavedNoteURL else { return }
        NSWorkspace.shared.open(url)
    }

    @objc func copyLastNotePath() {
        guard let url = lastSavedNoteURL else { return }
        copyNotePathToPasteboard(url)
    }

    @objc func revealLastNote() {
        guard let url = lastSavedNoteURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Single place that publishes a saved note to the HUD, menu, clipboard,
    /// and transient flash. Both Present-mode and Read-mode saves call it.
    private func recordSavedNote(_ url: URL) {
        lastSavedNoteURL = url
        openLastNoteItem?.isEnabled = true
        copyLastNotePathItem?.isEnabled = true
        revealLastNoteItem?.isEnabled = true
        toolbarPanel.setSavedNote(url)
        copyNotePathToPasteboard(url)
        flashNoteSaved()
    }

    private func copyNotePathToPasteboard(_ url: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(url.path, forType: .string)
        pb.writeObjects([url as NSURL])
    }

    // MARK: - Transcription actions

    @MainActor @objc func toggleTranscription() {
        transcriptCoordinator?.toggle()
    }

    /// Opens the most recent transcript from the menu bar, even after the HUD
    /// chip has reset.
    @objc func openLastTranscript() {
        guard let url = lastSavedTranscriptURL else { return }
        NSWorkspace.shared.open(url)
    }

    /// Menu-bar confirmation, separate from the note badge so a note save and a
    /// transcription finishing together cannot overwrite each other.
    private func flashTranscriptSaved() {
        statusItem?.button?.title = "🎙️"
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.statusItem?.button?.title = self.overlayWindow?.isDrawingEnabled == true
                ? "🖊️"
                : "✏️"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    private func transcriptionMenuTitle(for state: TranscriptState) -> String {
        switch state {
        case .preparing: return "Preparing Transcription…"
        case .recording: return "Stop Transcription  ⌃⌥⌘T"
        case .transcribing: return "Transcribing…"
        default: return "Start Transcription  ⌃⌥⌘T"
        }
    }
}

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(openLastNote) {
            return lastSavedNoteURL != nil
        }
        if menuItem.action == #selector(openLastTranscript) {
            return lastSavedTranscriptURL != nil
        }
        if menuItem.action == #selector(toggleTranscription) {
            menuItem.title = transcriptionMenuTitle(for: transcriptCoordinator?.state ?? .idle)
            return transcriptCoordinator?.canStart == true || transcriptCoordinator?.canStop == true
        }
        return true
    }
}
