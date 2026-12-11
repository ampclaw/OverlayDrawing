import AppKit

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
    private var openLastNoteItem: NSMenuItem?
    private var lastSavedTranscriptURL: URL?
    private var transcriptMenuItem: NSMenuItem?
    private var openLastTranscriptItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No dock icon — lives in the menu bar only
        NSApp.setActivationPolicy(.accessory)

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
            guard let self else { return }
            self.lastSavedNoteURL = url
            self.openLastNoteItem?.isEnabled = true
            self.toolbarPanel.setSavedNote(url)
            self.flashNoteSaved()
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

        // Update toolbar label whenever ⌥/⌃ pass-through flips
        overlayWindow.onPassThroughChanged = { [weak self] isPassThrough in
            DispatchQueue.main.async {
                self?.toolbarPanel.updatePassThroughState(isPassThrough)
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
        if !UserDefaults.standard.bool(forKey: "welcomeShown") {
            showWelcome()
        }
    }

    // MARK: - Accessibility

    /// Global key monitors require Accessibility access. Prompt once per
    /// installation; repeating the system prompt on every launch (especially
    /// after an ad-hoc rebuild changes the app's code identity) is noise. The
    /// menu and welcome screen keep the Settings shortcut one click away.
    func checkAccessibilityPermission() {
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

        menu.addItem(withTitle: "Clear All Strokes",
                     action: #selector(clearAll), keyEquivalent: "")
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

        // ⌘Q quits the app cleanly while drawing (keyCode 12 = 'q')
        if mods == .command, event.keyCode == 12 {
            DispatchQueue.main.async { NSApp.terminate(nil) }
            return true
        }

        // Esc exits drawing mode (keyCode 53)
        if mods.isEmpty, event.keyCode == 53 {
            DispatchQueue.main.async {
                if self.overlayWindow.isDrawingEnabled {
                    self.toggleDrawing()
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

    @MainActor @objc func saveNote() {
        noteCoordinator?.saveNote()
    }

    /// Opens the most recent note from the menu bar, even after the HUD link
    /// has cleared itself.
    @objc func openLastNote() {
        guard let url = lastSavedNoteURL else { return }
        NSWorkspace.shared.open(url)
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
