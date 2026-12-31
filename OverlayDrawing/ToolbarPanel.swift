import AppKit

/// Floating HUD toolbar — three rows plus window controls:
///   Row 1: Present/Learn | Draw status | Color | Size | note/export/capture | window controls
///   Row 2: Pen | Line | Rect | Circle | Arrow | Highlighter | note status
///   Row 3: Auto-fade checkbox | delay stepper + label | ⌥/⌃/Esc hint | transcript status
///
/// Minimize (—) collapses the panel to just its title bar.
/// Close (✕) quits the application; use menu bar → Hide Toolbar to hide it.
enum WorkspaceMode: String {
    case present
    case learn
}

class ToolbarPanel: NSPanel {

    /// Centralized HUD width. The transcription controls need room without
    /// shrinking any existing button.
    static let panelWidth: CGFloat = 668

    weak var canvas: CanvasView?
    weak var overlay: OverlayWindow?

    private var drawToggleButton: NSButton!
    private var colorWell: NSColorWell!
    private var sizeSlider: NSSlider!
    private var toolButtons: [DrawingTool: NSButton] = [:]
    private var fadeToggleButton: NSButton!
    private var delayStepper: NSStepper!
    private var delayLabel: NSTextField!
    private var passThroughHintLabel: NSTextField!
    private var modeControl: NSSegmentedControl!
    private(set) var mode: WorkspaceMode = .present
    var currentMode: WorkspaceMode { mode }
    private var saveNoteButton: NSButton!
    private var exportButton: NSButton!
    private var captureReadButton: NSButton!
    private var learnCanvasButton: NSButton?
    private var noteStatusPill: NSView!
    private var noteStatusLabel: NSTextField!
    private var noteStatusSpinner: NSProgressIndicator!
    private var noteStatusOpenButton: NSButton!
    private var noteStageShownAt: TimeInterval = 0
    private var noteStageDelayWorkItem: DispatchWorkItem?
    private var currentNoteStage: NoteExportStage = .idle
    private var lastSavedNoteURL: URL?

    private var transcribeButton: NSButton!
    private var transcriptStatusPill: NSView!
    private var transcriptStatusLabel: NSTextField!
    private var transcriptStatusSpinner: NSProgressIndicator!
    private var transcriptStatusOpenButton: NSButton!
    private var currentTranscriptState: TranscriptState = .idle
    private var transcriptElapsed: TimeInterval = 0
    private var transcriptMissingSources: [TranscriptAudioSource] = []
    private var lastSavedTranscriptURL: URL?
    private var readHintLabel: NSTextField!

    private var colorPanelObservers: [NSObjectProtocol] = []

    /// Called when the Save Note button is pressed.
    var onSaveNote: (() -> Void)?

    /// Called when the user clicks the Open link beside a saved note.
    var onOpenNote: ((URL) -> Void)?

    /// Called when the Transcribe button is pressed.
    var onToggleTranscription: (() -> Void)?

    /// Called when the user clicks the Open link beside a saved transcript.
    var onOpenTranscript: ((URL) -> Void)?

    /// Called when the Read capture button is pressed.
    var onCaptureForReading: (() -> Void)?

    /// Current hold-to-draw state, so pass-through changes can restore the
    /// correct label afterwards.
    private var holdStatus: OverlayHoldStatus = .off
    private var passThroughActive = false
    private var controlDrawArmed = false

    /// The full content view — hidden when minimized.
    private var bodyView: NSView!

    /// Tracks whether the panel is in the collapsed (minimized) state.
    private var isMinimized = false

    /// Full height and collapsed height constants.
    private let fullHeight: CGFloat   = 124
    private let titleBarHeight: CGFloat = 22   // approximate HUD title bar

    /// Saved frame origin when minimized, so we can restore exactly.
    private var savedFullFrame: NSRect = .zero

    // MARK: Init

    init(canvas: CanvasView, overlay: OverlayWindow) {
        self.canvas = canvas
        self.overlay = overlay

        super.init(
            contentRect: NSRect(x: 60, y: 80, width: Self.panelWidth, height: fullHeight),
            styleMask: [.titled, .nonactivatingPanel, .hudWindow, .utilityWindow],
            backing: .buffered,
            defer: false
        )

        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        becomesKeyOnlyIfNeeded = true
        title = "Overlay Drawing"
        hidesOnDeactivate = false
        delegate = self

        buildToolbar()
    }

    // MARK: UI

    private func buildToolbar() {
        let container = DragPassthroughView()
        container.frame = NSRect(x: 0, y: 0, width: Self.panelWidth, height: fullHeight)

        let r1: CGFloat = 90
        let r2: CGFloat = 52
        let r3: CGFloat = 12

        // ── Row 1: mode | draw | color/size | capture actions | window controls
        modeControl = NSSegmentedControl(labels: ["Present", "Learn"], trackingMode: .selectOne, target: self, action: #selector(modeChanged))
        modeControl.selectedSegment = 0
        modeControl.controlSize = .small
        modeControl.frame = NSRect(x: 8, y: r1, width: 128, height: 24)
        modeControl.toolTip = "Present: draw over live apps. Learn: capture/read/write on a workspace canvas."
        modeControl.setAccessibilityLabel("Workspace mode")
        container.addSubview(modeControl)

        drawToggleButton = makeButton("Draw: OFF", action: #selector(toggleDraw))
        drawToggleButton.frame = NSRect(x: 142, y: r1 - 1, width: 104, height: 26)
        drawToggleButton.font = .systemFont(ofSize: 12, weight: .medium)
        drawToggleButton.toolTip = "Draw status. Click to toggle. Esc turns off. Hold ⌥ for temporary mouse access."
        container.addSubview(drawToggleButton)

        colorWell = NSColorWell(frame: NSRect(x: 282, y: r1 - 1, width: 32, height: 26))
        colorWell.color = .systemRed
        colorWell.target = self
        colorWell.action = #selector(colorChanged)
        container.addSubview(colorWell)
        setupColorPanelVisibility()

        let szLbl = NSTextField(labelWithString: "Size")
        szLbl.frame = NSRect(x: 320, y: r1 + 4, width: 30, height: 16)
        szLbl.textColor = .white
        szLbl.font = .systemFont(ofSize: 11)
        container.addSubview(szLbl)

        sizeSlider = NSSlider(value: 3, minValue: 1, maxValue: 20,
                              target: self, action: #selector(sizeChanged))
        sizeSlider.frame = NSRect(x: 352, y: r1 + 2, width: 92, height: 20)
        container.addSubview(sizeSlider)

        saveNoteButton = makeSymbolButton("doc.text", action: #selector(saveNote), tooltip: "Save Markdown note (⌘⇧S). Copies note path for terminal/Claude.")
        saveNoteButton.frame = NSRect(x: 454, y: r1 - 1, width: 30, height: 26)
        container.addSubview(saveNoteButton)

        exportButton = makeSymbolButton("square.and.arrow.down", action: #selector(exportDrawing), tooltip: "Export drawing as PNG to Desktop")
        exportButton.frame = NSRect(x: 488, y: r1 - 1, width: 30, height: 26)
        container.addSubview(exportButton)

        captureReadButton = makeSymbolButton("text.viewfinder", action: #selector(captureForReading), tooltip: "Capture screen into Learn workspace (OCR, annotate, ask)")
        captureReadButton.frame = NSRect(x: 526, y: r1 - 1, width: 30, height: 26)
        container.addSubview(captureReadButton)

        let undoBtn = makeSymbolButton("arrow.uturn.backward", action: #selector(undoStroke), tooltip: "Undo last stroke (⌘Z)")
        undoBtn.frame = NSRect(x: 560, y: r1 - 1, width: 24, height: 26)
        container.addSubview(undoBtn)

        let clearBtn = makeSymbolButton("trash", action: #selector(clearAll), tooltip: "Clear all strokes (⌘⇧X)")
        clearBtn.frame = NSRect(x: 588, y: r1 - 1, width: 24, height: 26)
        container.addSubview(clearBtn)

        let minimizeBtn = makeSymbolButton("minus", action: #selector(toggleMinimize), tooltip: "Minimize toolbar")
        minimizeBtn.frame = NSRect(x: 618, y: r1, width: 20, height: 24)
        container.addSubview(minimizeBtn)

        let closeBtn = makeSymbolButton("xmark.circle.fill", action: #selector(closeToolbar), tooltip: "Quit Overlay Drawing")
        closeBtn.frame = NSRect(x: 642, y: r1, width: 22, height: 24)
        closeBtn.contentTintColor = NSColor.systemRed
        container.addSubview(closeBtn)

        // ── Row 2: Tool buttons + note status ───────────────────────────────
        let tools: [(DrawingTool, String, String, String)] = [
            (.rectangle,   "rectangle",     "▭", "Rectangle (select text in Learn)"),
            (.highlighter, "highlighter",   "H", "Highlighter"),
            (.pen,         "pencil",        "✏", "Pen (opens canvas in Learn)"),
            (.line,        "line.diagonal", "╱", "Straight Line"),
            (.circle,      "circle",        "◯", "Circle / Ellipse"),
            (.arrow,       "arrow.up.right","↗", "Arrow"),
        ]
        let btnW: CGFloat = 52
        var x: CGFloat = 8
        for (tool, symbol, fallback, tip) in tools {
            let btn = makeToolButton(symbol: symbol, fallback: fallback, tooltip: tip)
            btn.tag = toolTag(tool)
            btn.frame = NSRect(x: x, y: r2, width: btnW, height: 30)
            container.addSubview(btn)
            toolButtons[tool] = btn
            x += btnW + 6
        }

        buildNoteStatusPill(in: container, rowY: r2)

        // ── Row 3: mode-specific controls + hint ────────────────────────────
        fadeToggleButton = NSButton(checkboxWithTitle: "Auto-fade",
                                    target: self,
                                    action: #selector(toggleFade))
        fadeToggleButton.frame = NSRect(x: 8, y: r3 + 2, width: 84, height: 20)
        fadeToggleButton.contentTintColor = .white
        fadeToggleButton.state = .off
        container.addSubview(fadeToggleButton)

        delayStepper = NSStepper()
        delayStepper.minValue = 1
        delayStepper.maxValue = 60
        delayStepper.increment = 1
        delayStepper.doubleValue = canvas?.fadeOutDelay ?? 5
        delayStepper.valueWraps = false
        delayStepper.target = self
        delayStepper.action = #selector(delayChanged)
        delayStepper.frame = NSRect(x: 96, y: r3, width: 19, height: 22)
        container.addSubview(delayStepper)

        delayLabel = NSTextField(labelWithString: delayText())
        delayLabel.frame = NSRect(x: 118, y: r3 + 3, width: 72, height: 16)
        delayLabel.textColor = .secondaryLabelColor
        delayLabel.font = .systemFont(ofSize: 11)
        container.addSubview(delayLabel)

        transcribeButton = makeButton("Record", action: #selector(toggleTranscription))
        transcribeButton.frame = NSRect(x: 198, y: r3 - 1, width: 66, height: 24)
        transcribeButton.font = .systemFont(ofSize: 11, weight: .medium)
        transcribeButton.toolTip = "Start/stop transcription (⌃⌥⌘T)"
        container.addSubview(transcribeButton)

        passThroughHintLabel = NSTextField(labelWithString: "⌥ mouse  ·  hold ⌃ to draw  ·  Esc off")
        passThroughHintLabel.frame = NSRect(x: 272, y: r3 + 3, width: 190, height: 16)
        passThroughHintLabel.textColor = .secondaryLabelColor
        passThroughHintLabel.font = .systemFont(ofSize: 10)
        passThroughHintLabel.toolTip = "Hold Option (⌥) for mouse access. Hold Control (⌃) to draw without mouse button. Esc turns drawing off / releases pointer lock."
        container.addSubview(passThroughHintLabel)

        readHintLabel = NSTextField(labelWithString: "Learn: capture, then draw a rectangle to Speak / Translate / Ask")
        readHintLabel.frame = NSRect(x: 8, y: r3 + 3, width: 430, height: 16)
        readHintLabel.textColor = .secondaryLabelColor
        readHintLabel.font = .systemFont(ofSize: 10)
        readHintLabel.isHidden = true
        container.addSubview(readHintLabel)

        buildTranscriptStatusPill(in: container, rowY: r3)

        bodyView = container
        contentView = container
        selectTool(.pen)
        updateFadeControls()
        refreshDrawButton()
        applyModeUI()

        // Save the initial full frame so showToolbar always has a valid reference
        savedFullFrame = NSRect(x: 60, y: 80, width: Self.panelWidth, height: fullHeight)
    }

    /// A small status pill on the right side of the tool row. It appears only
    /// while a note is being captured, recognised, enriched, or written, so the
    /// HUD can explain what the ⏳ button is doing.
    private func buildNoteStatusPill(in container: NSView, rowY: CGFloat) {
        let pill = StatusPassthroughView(frame: NSRect(x: 356,
                                                       y: rowY + 3,
                                                       width: 148,
                                                       height: 24))
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 6
        pill.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
        pill.layer?.borderWidth = 1
        pill.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        pill.isHidden = true

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.frame = NSRect(x: 7, y: 6, width: 12, height: 12)
        pill.addSubview(spinner)

        let label = NSTextField(labelWithString: "")
        label.frame = NSRect(x: 22, y: 2, width: 120, height: 20)
        label.font = .systemFont(ofSize: 10.5, weight: .medium)
        label.textColor = NSColor.white.withAlphaComponent(0.92)
        label.lineBreakMode = .byTruncatingTail
        pill.addSubview(label)

        // A real link, not just confirmation text: once the note is on disk the
        // user can open the Markdown document straight from the HUD.
        let open = NSButton(title: "Open", target: self,
                            action: #selector(openSavedNote))
        open.isBordered = false
        open.setButtonType(.momentaryChange)
        open.frame = NSRect(x: 112, y: 3, width: 32, height: 18)
        open.toolTip = "Open the saved note"
        open.attributedTitle = NSAttributedString(
            string: "Open",
            attributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: NSColor.linkColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
            ]
        )
        open.isHidden = true
        pill.addSubview(open)

        container.addSubview(pill)
        noteStatusPill = pill
        noteStatusLabel = label
        noteStatusSpinner = spinner
        noteStatusOpenButton = open
    }

    /// A second, independent chip for recording and transcription. It lives on
    /// the third row so a note save and a recording can report progress at the
    /// same time without either clearing the other.
    private func buildTranscriptStatusPill(in container: NSView, rowY: CGFloat) {
        let pill = StatusPassthroughView(frame: NSRect(x: 430,
                                                       y: rowY,
                                                       width: 176,
                                                       height: 24))
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 6
        pill.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
        pill.layer?.borderWidth = 1
        pill.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        pill.isHidden = true

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.frame = NSRect(x: 7, y: 6, width: 12, height: 12)
        pill.addSubview(spinner)

        let label = NSTextField(labelWithString: "")
        label.frame = NSRect(x: 22, y: 2, width: 116, height: 20)
        label.font = .systemFont(ofSize: 10.5, weight: .medium)
        label.textColor = NSColor.white.withAlphaComponent(0.92)
        label.lineBreakMode = .byTruncatingTail
        pill.addSubview(label)

        let open = NSButton(title: "Open", target: self,
                            action: #selector(openSavedTranscript))
        open.isBordered = false
        open.setButtonType(.momentaryChange)
        open.frame = NSRect(x: 140, y: 3, width: 32, height: 18)
        open.toolTip = "Open the saved transcript"
        open.attributedTitle = NSAttributedString(
            string: "Open",
            attributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: NSColor.linkColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
            ]
        )
        open.isHidden = true
        pill.addSubview(open)

        container.addSubview(pill)
        transcriptStatusPill = pill
        transcriptStatusLabel = label
        transcriptStatusSpinner = spinner
        transcriptStatusOpenButton = open
    }

    // MARK: Button factories

    private func makeButton(_ title: String, action: Selector) -> NSButton {
        let b = NSButton()
        b.title = title
        b.bezelStyle = .rounded
        b.target = self
        b.action = action
        b.setAccessibilityLabel(title)
        return b
    }

    /// Keeps the system color panel above the overlay so users can pick colors
    /// while drawing mode is active.
    private func setupColorPanelVisibility() {
        let panel = NSColorPanel.shared
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 3)
        panel.hidesOnDeactivate = false
    }

    /// Toggleable drawing-tool button using SF Symbols, with a text fallback
    /// for macOS versions that lack a particular symbol.
    private func makeToolButton(symbol: String, fallback: String,
                                tooltip: String) -> NSButton {
        let b = NSButton()
        b.bezelStyle = .rounded
        b.setButtonType(.toggle)
        b.target = self
        b.action = #selector(toolSelected(_:))
        b.toolTip = tooltip
        b.setAccessibilityLabel(tooltip)
        if let img = NSImage(systemSymbolName: symbol,
                             accessibilityDescription: tooltip) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            b.image = img.withSymbolConfiguration(cfg)
            b.imagePosition = .imageOnly
        } else {
            b.title = fallback
            b.font = .systemFont(ofSize: 14, weight: .medium)
        }
        b.wantsLayer = true
        b.layer?.cornerRadius = 6
        b.contentTintColor = .white
        return b
    }

    /// Small SF Symbol button for window controls.
    private func makeSymbolButton(_ symbolName: String, action: Selector,
                                   tooltip: String) -> NSButton {
        let b = NSButton()
        b.bezelStyle = .rounded
        b.isBordered = false
        b.target = self
        b.action = action
        b.toolTip = tooltip
        b.setAccessibilityLabel(tooltip)
        if let img = NSImage(systemSymbolName: symbolName,
                             accessibilityDescription: tooltip) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            b.image = img.withSymbolConfiguration(cfg)
            b.imagePosition = .imageOnly
        } else {
            b.title = symbolName == "minus" ? "−" : "✕"
            b.font = .systemFont(ofSize: 11)
        }
        b.contentTintColor = NSColor.white.withAlphaComponent(0.8)
        return b
    }

    // MARK: Minimize / Close

    /// Collapses the panel to just its title bar, or expands it back.
    /// Clicking anywhere on the minimized title bar also restores it.
    @objc func toggleMinimize() {
        if isMinimized {
            expand()
        } else {
            collapse()
        }
    }

    private func collapse() {
        guard !isMinimized else { return }
        isMinimized = true
        savedFullFrame = frame          // remember exact position + full size

        // Shrink to title bar only — NSPanel title bar is ~22pt, content = 0
        var f = frame
        f.origin.y = f.maxY - titleBarHeight   // keep top edge fixed
        f.size.height = titleBarHeight

        bodyView.isHidden = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            self.animator().setFrame(f, display: true)
        }
    }

    private func expand() {
        guard isMinimized else { return }
        isMinimized = false

        bodyView.isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            self.animator().setFrame(savedFullFrame, display: true)
        }
    }

    /// Hides the panel entirely without quitting. Restored via "Show Toolbar"
    /// in the menu bar or by reopening.
    @objc func hideToolbar() {
        orderOut(nil)
    }

    /// The close (✕) control quits the application.
    @objc func closeToolbar() {
        NSApp.terminate(nil)
    }

    /// Shows the panel (called from AppDelegate menu action).
    /// Always restores the full expanded view at the correct size.
    func showToolbar() {
        // If currently minimized, restore the saved full frame directly
        // before showing — avoids the shrunken-frame bug.
        if isMinimized {
            isMinimized = false
            bodyView.isHidden = false
            setFrame(savedFullFrame, display: false)
        }
        orderFrontRegardless()
    }

    // MARK: Tool selection

    private func toolTag(_ tool: DrawingTool) -> Int {
        switch tool {
        case .pen: return 0; case .line: return 1; case .rectangle: return 2
        case .circle: return 3; case .arrow: return 4; case .highlighter: return 5
        }
    }

    private func toolFromTag(_ tag: Int) -> DrawingTool {
        switch tag {
        case 1: return .line; case 2: return .rectangle; case 3: return .circle
        case 4: return .arrow; case 5: return .highlighter; default: return .pen
        }
    }

    func selectTool(_ tool: DrawingTool) {
        if tool == .highlighter {
            let defaultYellow = NSColor(srgbRed: 1.0, green: 0.92, blue: 0.23, alpha: 1.0)
            colorWell.color = defaultYellow
            canvas?.currentColor = defaultYellow
        }
        canvas?.currentTool = tool
        for (t, btn) in toolButtons {
            let selected = (t == tool)
            // Persistent toggle state plus an explicit fill keeps the selection
            // readable even when this non-activating panel is not key or the
            // app is inactive.
            btn.state = selected ? .on : .off
            btn.contentTintColor = selected ? .black : .white
            btn.bezelColor = selected ? .systemBlue : nil
            btn.layer?.backgroundColor = selected
                ? NSColor.systemBlue.cgColor
                : NSColor.clear.cgColor
        }
    }

    // MARK: Fade helpers

    private func delayText() -> String {
        let v = Int(delayStepper?.doubleValue ?? canvas?.fadeOutDelay ?? 5)
        return "\(v)s fade delay"
    }

    private func updateFadeControls() {
        let on = canvas?.fadeOutEnabled ?? false
        fadeToggleButton.state = on ? .on : .off
        delayStepper.isEnabled = on
        delayLabel.textColor = on ? .white : .secondaryLabelColor
    }

    // MARK: Actions

    @objc private func toolSelected(_ sender: NSButton) {
        let tool = toolFromTag(sender.tag)
        if mode == .learn {
            if tool == .pen || tool == .highlighter {
                ensureLearnCanvasOpen()
            } else if tool == .rectangle {
                // Rectangle in Learn is for read-selection (Speak/Translate/Ask).
                // Keep canvas closed to avoid conflicts with read actions.
                if overlay?.isWriteModeEnabled == true {
                    overlay?.setWriteModeEnabled(false)
                }
                overlay?.setDrawingMode(true)
            }
        }
        selectTool(tool)
        applyModeUI()
    }

    private func ensureLearnCanvasOpen() {
        guard let overlay else { return }
        if mode != .learn { selectMode(.learn) }
        guard !overlay.isWriteModeEnabled else { return }
        overlay.setWriteModeEnabled(true)
        overlay.resetWritePointerConfinement()
    }

    @objc private func toggleDraw() {
        let willDraw = !(overlay?.isDrawingEnabled ?? false)
        overlay?.setDrawingMode(willDraw)
    }

    @objc private func modeChanged() {
        let selected: WorkspaceMode = modeControl.selectedSegment == 1 ? .learn : .present
        selectMode(selected)
    }

    func selectMode(_ selected: WorkspaceMode) {
        mode = selected
        modeControl.selectedSegment = selected == .present ? 0 : 1
        updatePointerPolicy()
        if selected == .learn {
            // Learn defaults to read-selection mode (rectangle). Pen/Highlighter opens canvas.
            if overlay?.isWriteModeEnabled == true {
                overlay?.setWriteModeEnabled(false)
            }
            selectTool(.rectangle)
            overlay?.setDrawingMode(true)
        } else {
            if overlay?.isWriteModeEnabled == true {
                overlay?.setWriteModeEnabled(false)
            }
        }
        applyModeUI()
    }

    @objc private func toggleLearnCanvas() {
        guard let overlay else { return }
        if mode != .learn {
            selectMode(.learn)
        }
        let enable = !overlay.isWriteModeEnabled
        if enable {
            overlay.setWriteModeEnabled(true)
            selectTool(.pen)
            overlay.resetWritePointerConfinement()
        } else {
            // Close canvas and leave Learn in non-drawing read/capture mode.
            overlay.setDrawingMode(false)
        }
        applyModeUI()
    }

    @objc private func captureForReading() {
        onCaptureForReading?()
    }

    private func applyModeUI() {
        let present = (mode == .present)
        let learn = (mode == .learn)
        updatePointerPolicy()
        var hintFrame = passThroughHintLabel.frame
        hintFrame.origin.x = learn ? 8 : 272
        hintFrame.size.width = learn ? 430 : 220
        passThroughHintLabel.frame = hintFrame
        passThroughHintLabel.toolTip = learn
            ? "Learn workspace. Draw/select on canvas. Hold ⌥ for mouse access, Esc releases pointer lock or turns draw off."
            : "Hold Option to click or scroll underneath. Hold Control and move the mouse to draw. Esc turns draw off."

        fadeToggleButton.isHidden = !present
        delayStepper.isHidden = !present
        delayLabel.isHidden = !present
        transcribeButton.isHidden = !present
        transcriptStatusPill.isHidden = !present || currentTranscriptState == .idle

        readHintLabel.isHidden = !learn
        passThroughHintLabel.isHidden = learn
        captureReadButton.isHidden = false
        learnCanvasButton?.isHidden = true
        let canvasOn = overlay?.isWriteModeEnabled == true
        captureReadButton.contentTintColor = learn ? .systemBlue : nil

        for (tool, btn) in toolButtons {
            let learnAllowed = (tool == .rectangle || tool == .highlighter || tool == .pen)
            btn.isHidden = learn && !learnAllowed
        }

        if learn && currentNoteStage == .idle {
            noteStatusPill.isHidden = false
            noteStatusLabel.stringValue = canvasOn
                ? "Learn canvas: Pen/Highlighter to write. Rectangle selects text."
                : "Learn: Rectangle to select text. Pen/Highlighter opens canvas."
            noteStatusSpinner.isHidden = true
            noteStatusSpinner.stopAnimation(nil)
            noteStatusOpenButton.isHidden = lastSavedNoteURL == nil
        } else if currentNoteStage == .idle {
            noteStatusPill.isHidden = true
        }
        refreshHintLabel()
        refreshDrawButton()
    }

    private func updatePointerPolicy() {
        // Toolbar must remain clickable. Pointer policy is handled by OverlayWindow.
        ignoresMouseEvents = false
    }

    func flashReadMessage(_ message: String) {
        noteStatusPill.isHidden = false
        noteStatusSpinner.isHidden = true
        noteStatusSpinner.stopAnimation(nil)
        noteStatusOpenButton.isHidden = true
        noteStatusLabel.stringValue = message
    }

    func updateDrawingState(_ isDrawing: Bool) {
        updateHoldStatus(isDrawing ? .idle : .off)
    }

    /// Updates the HUD for idle, arming, active drawing, and direct fallback.
    func updateHoldStatus(_ status: OverlayHoldStatus) {
        holdStatus = status
        refreshDrawButton()
    }

    func updatePassThroughState(_ isPassThrough: Bool) {
        passThroughActive = isPassThrough
        updatePointerPolicy()
        refreshHintLabel()
        refreshDrawButton()
    }

    func updateControlDrawState(_ enabled: Bool) {
        controlDrawArmed = enabled
        refreshHintLabel()
        refreshDrawButton()
    }

    private func refreshHintLabel() {
        if mode == .learn, passThroughActive {
            passThroughHintLabel.stringValue = "Pointer free (⌥/Esc) · click Relock by toggling Draw or re-enter Learn"
            passThroughHintLabel.textColor = .systemOrange
        } else if mode == .learn {
            passThroughHintLabel.stringValue = "Draw/select on canvas · ⌥ mouse · Esc draw off"
            passThroughHintLabel.textColor = .secondaryLabelColor
        } else if passThroughActive {
            passThroughHintLabel.stringValue = "Mouse passthrough (⌥) — drawing paused"
            passThroughHintLabel.textColor = .systemOrange
        } else if controlDrawArmed {
            passThroughHintLabel.stringValue = "Ctrl-draw ON (hold ⌃)"
            passThroughHintLabel.textColor = .systemGreen
        } else {
            passThroughHintLabel.stringValue = "⌥ mouse  ·  hold ⌃ to draw  ·  Esc off"
            passThroughHintLabel.textColor = .secondaryLabelColor
        }
    }

    private func refreshDrawButton() {
        guard let button = drawToggleButton else { return }

        if passThroughActive {
            button.title = mode == .learn ? "Draw: FREE" : "Draw: MOUSE"
            button.contentTintColor = .systemOrange
            button.toolTip = mode == .learn
                ? "Pointer is free in Learn workspace. Release ⌥ or toggle Draw to resume drawing."
                : "Mouse passthrough is active. Release ⌥ to resume drawing."
            return
        }

        if controlDrawArmed, holdStatus != .off {
            button.title = "Draw: CTRL"
            button.contentTintColor = .systemGreen
            button.toolTip = "Hold ⌃ and move the mouse to draw (no mouse button needed). Release ⌃ to stop."
            return
        }

        switch holdStatus {
        case .off:
            button.title = "Draw: OFF"
            button.contentTintColor = .secondaryLabelColor
            button.toolTip = mode == .learn
                ? "Drawing is off. Click to enable drawing in Learn workspace. Esc also turns drawing off."
                : "Drawing is off. Click or press ⌘⇧D to enable. Esc turns drawing off."

        case .idle:
            button.title = "Draw: ON"
            button.contentTintColor = .systemGreen
            button.toolTip = mode == .learn
                ? "Drawing is on in Learn workspace. Click to turn off. Hold ⌥ for mouse access; Esc turns off."
                : "Drawing is on. Clicks pass through; drag to draw. Hold ⌥ for mouse, Esc to turn off."

        case .arming:
            button.title = "Draw: HOLD"
            button.contentTintColor = .systemOrange
            button.toolTip = "Keep holding to start drawing, or drag to draw now."

        case .drawing:
            button.title = "Draw: ON"
            button.contentTintColor = .systemGreen
            button.toolTip = "Drawing in progress. Release to finish the stroke."

        case .directFallback(let reason):
            button.title = "Draw: ON"
            button.contentTintColor = .systemOrange
            button.toolTip = "\(reason) Direct drawing fallback is active. Hold ⌥/⌃ for mouse control. Grant Accessibility for click-through drawing."

        case .unavailable(let reason):
            button.title = "Draw: WAIT"
            button.contentTintColor = .systemOrange
            button.toolTip = "\(reason) Drawing monitor unavailable; app will retry. Open Accessibility Settings if needed."
        }
    }

    @objc private func colorChanged() {
        canvas?.currentColor = colorWell.color
    }

    @objc private func sizeChanged() {
        canvas?.lineWidth = CGFloat(sizeSlider.doubleValue)
    }

    // Demo hooks (keep UI in sync when demo drives model).
    func syncColorWellForDemo(_ color: NSColor) { colorWell?.color = color }
    func syncSizeForDemo(_ width: CGFloat) { sizeSlider?.doubleValue = Double(width) }

    @objc private func toggleFade() {
        let enabled = fadeToggleButton.state == .on
        canvas?.setFadeOut(enabled: enabled)
        updateFadeControls()
    }

    @objc private func delayChanged() {
        canvas?.fadeOutDelay = delayStepper.doubleValue
        delayLabel.stringValue = delayText()
    }

    /// Disables the note control while an export runs so two saves cannot overlap.
    func setNoteExporting(_ exporting: Bool) {
        saveNoteButton?.isEnabled = !exporting
        saveNoteButton?.contentTintColor = exporting ? .systemOrange : nil
        saveNoteButton?.toolTip = exporting ? "Saving note…" : "Save Markdown note (⌘⇧S). Copies note path for terminal/Claude."
    }

    /// Mirrors the note pipeline into the status pill beside the tool row, so
    /// the user can see whether the app is capturing, reading text, or writing.
    func setNoteStage(_ stage: NoteExportStage) {
        currentNoteStage = stage
        switch stage {
        case .idle, .saved, .failed, .enhanced, .enhancementFailed:
            // Terminal states are never delayed; otherwise the confirmation
            // could be swallowed by a stage that is already over.
            noteStageDelayWorkItem?.cancel()
            noteStageDelayWorkItem = nil
            applyNoteStage(stage)

        case .preparing, .capturing, .extracting, .summarizing, .writing, .enhancing:
            // Capture and OCR can finish in well under a frame budget. Keep
            // each label on screen briefly so it can actually be read.
            let elapsed = ProcessInfo.processInfo.systemUptime - noteStageShownAt
            let minimum: TimeInterval = 0.35
            if elapsed >= minimum {
                applyNoteStage(stage)
            } else {
                noteStageDelayWorkItem?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    self?.applyNoteStage(stage)
                }
                noteStageDelayWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + (minimum - elapsed),
                                              execute: work)
            }
        }
    }

    /// Remembers the file produced by the most recent save so the status pill
    /// can offer to open it, even if the stage was published a moment earlier.
    func setSavedNote(_ url: URL?) {
        lastSavedNoteURL = url
        guard noteStatusPill?.isHidden == false else { return }
        applyNoteStage(currentNoteStage)
    }

    private func applyNoteStage(_ stage: NoteExportStage) {
        let allowOpen = lastSavedNoteURL != nil && stage.allowsOpeningSavedNote
        switch stage {
        case .idle:
            noteStatusSpinner?.stopAnimation(nil)
            noteStatusPill?.isHidden = true

        case .preparing:
            showNoteStatus("Preparing…", spinning: true)
        case .capturing:
            showNoteStatus("Reading screen…", spinning: true)
        case .extracting:
            showNoteStatus("Extracting text…", spinning: true)
        case .summarizing:
            showNoteStatus("Summarizing…", spinning: true)
        case .writing:
            showNoteStatus("Saving note…", spinning: true)
        case .saved:
            showNoteStatus("Saved", color: .systemGreen, spinning: false,
                           allowOpen: allowOpen)
        case .enhancing:
            showNoteStatus("Adding summary…", spinning: true,
                           allowOpen: allowOpen)
        case .enhanced:
            showNoteStatus("Summary added", color: .systemGreen, spinning: false,
                           allowOpen: allowOpen)
        case .enhancementFailed:
            showNoteStatus("Summary unavailable", color: .systemOrange, spinning: false,
                           allowOpen: allowOpen)
        case .failed:
            showNoteStatus("Save failed", color: .systemRed, spinning: false)
        }
    }

    private func showNoteStatus(_ text: String,
                                color: NSColor = NSColor.white.withAlphaComponent(0.92),
                                spinning: Bool,
                                allowOpen: Bool = false) {
        guard let pill = noteStatusPill else { return }

        noteStatusLabel.stringValue = text
        noteStatusLabel.textColor = color
        noteStatusOpenButton.isHidden = !allowOpen

        if allowOpen {
            // Leave a little room for the Open link on the right edge.
            noteStatusLabel.alignment = .left
            noteStatusLabel.frame = spinning
                ? NSRect(x: 22, y: 2, width: 88, height: 20)
                : NSRect(x: 4, y: 2, width: 106, height: 20)
        } else {
            noteStatusLabel.alignment = spinning ? .left : .center
            noteStatusLabel.frame = spinning
                ? NSRect(x: 22, y: 2, width: 120, height: 20)
                : NSRect(x: 4, y: 2, width: 140, height: 20)
        }

        noteStatusSpinner.isHidden = !spinning
        if spinning {
            noteStatusSpinner.startAnimation(nil)
        } else {
            noteStatusSpinner.stopAnimation(nil)
        }
        pill.isHidden = false
        noteStageShownAt = ProcessInfo.processInfo.systemUptime
    }

    @objc private func openSavedNote() {
        guard let url = lastSavedNoteURL else { return }
        if let handler = onOpenNote {
            handler(url)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Transcription status

    /// Mirrors the transcription lifecycle into the third-row chip. Recording
    /// time and recognition progress both land here, so the note status pill on
    /// row two stays free for Save Note.
    func setTranscriptStage(_ state: TranscriptState) {
        currentTranscriptState = state
        switch state {
        case .recording, .transcribing:
            break
        case .idle, .preparing, .saved, .failed:
            transcriptElapsed = 0
        }
        applyTranscriptStage(state)
    }

    /// Records which sources could not be captured so the recording chip can
    /// say so without ending the session.
    func setTranscriptMissingSources(_ sources: [TranscriptAudioSource]) {
        transcriptMissingSources = sources
        if case .recording = currentTranscriptState {
            applyTranscriptStage(currentTranscriptState)
        }
    }

    /// Records the live elapsed time while a session is recording.
    func setTranscriptElapsed(_ elapsed: TimeInterval) {
        transcriptElapsed = elapsed
        if case .recording = currentTranscriptState {
            applyTranscriptStage(currentTranscriptState)
        }
    }

    /// Remembers the file produced by the most recent successful transcription
    /// so the chip can offer to open it.
    func setSavedTranscript(_ url: URL?) {
        lastSavedTranscriptURL = url
        applyTranscriptStage(currentTranscriptState)
    }

    private func applyTranscriptStage(_ state: TranscriptState) {
        switch state {
        case .idle:
            transcriptStatusSpinner?.stopAnimation(nil)
            transcriptStatusPill?.isHidden = true
            transcribeButton?.title = "🎙"
            transcribeButton?.toolTip = "Start transcription (⌃⌥⌘T)"
            transcribeButton?.isEnabled = true

        case .preparing:
            showTranscriptStatus("Preparing…", spinning: true)
            transcribeButton?.title = "🎙"
            transcribeButton?.toolTip = "Starting transcription…"
            transcribeButton?.isEnabled = false

        case .recording:
            let degraded: String
            switch transcriptMissingSources {
            case []: degraded = ""
            case [.systemAudio]: degraded = " · system audio off"
            case [.microphone]: degraded = " · mic off"
            default: degraded = " · degraded"
            }
            showTranscriptStatus("● \(TranscriptDuration.clock(transcriptElapsed))\(degraded)",
                                 color: .systemRed,
                                 spinning: false)
            transcribeButton?.title = "⏹"
            transcribeButton?.toolTip = "Stop transcription (⌃⌥⌘T)"
            transcribeButton?.isEnabled = true

        case .transcribing(let completed, let total):
            let progress = total > 0 ? " \(min(completed + 1, total))/\(total)" : ""
            showTranscriptStatus("Transcribing…\(progress)", spinning: true)
            transcribeButton?.title = "🎙"
            transcribeButton?.toolTip = "Transcribing…"
            transcribeButton?.isEnabled = false

        case .saved(let url):
            lastSavedTranscriptURL = url
            var name = url.lastPathComponent
            if name.hasSuffix(".md") { name = String(name.dropLast(3)) }
            showTranscriptStatus("Saved transcript", color: .systemGreen,
                                 spinning: false, allowOpen: true)
            transcribeButton?.title = "🎙"
            transcribeButton?.toolTip = "Start transcription (⌃⌥⌘T)"
            transcribeButton?.isEnabled = true
            transcriptStatusOpenButton?.toolTip = "Open \(name)"

        case .failed:
            showTranscriptStatus("Transcription failed", color: .systemRed,
                                 spinning: false)
            transcribeButton?.title = "🎙"
            transcribeButton?.toolTip = "Start transcription (⌃⌥⌘T)"
            transcribeButton?.isEnabled = true
        }
    }

    private func showTranscriptStatus(_ text: String,
                                      color: NSColor = NSColor.white.withAlphaComponent(0.92),
                                      spinning: Bool,
                                      allowOpen: Bool = false) {
        guard let pill = transcriptStatusPill else { return }

        transcriptStatusLabel.stringValue = text
        transcriptStatusLabel.textColor = color
        transcriptStatusOpenButton.isHidden = !allowOpen

        if allowOpen {
            transcriptStatusLabel.alignment = .left
            transcriptStatusLabel.frame = NSRect(x: 4, y: 2, width: 150, height: 20)
        } else if spinning {
            transcriptStatusLabel.alignment = .left
            transcriptStatusLabel.frame = NSRect(x: 22, y: 2, width: 166, height: 20)
        } else {
            transcriptStatusLabel.alignment = .center
            transcriptStatusLabel.frame = NSRect(x: 4, y: 2, width: 186, height: 20)
        }

        transcriptStatusSpinner.isHidden = !spinning
        if spinning {
            transcriptStatusSpinner.startAnimation(nil)
        } else {
            transcriptStatusSpinner.stopAnimation(nil)
        }
        pill.isHidden = false
    }

    @objc private func openSavedTranscript() {
        guard let url = lastSavedTranscriptURL else { return }
        if let handler = onOpenTranscript {
            handler(url)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleTranscription() {
        onToggleTranscription?()
    }

    @objc private func saveNote() {
        onSaveNote?()
    }

    @objc private func exportDrawing() {
        canvas?.exportToDisk()
    }

    @objc private func undoStroke() {
        canvas?.undo()
    }

    @objc private func clearAll() {
        canvas?.clearAll()
    }
}

// MARK: - DragPassthroughView

private class DragPassthroughView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
}

/// Display-only status chip. Returning nil from `hitTest` lets mouse-down reach
/// the toolbar background so the panel still drags from anywhere. Interactive
/// subviews (the Open link) opt back in by returning themselves.
private class StatusPassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : nil
    }
}

private extension NoteExportStage {
    /// A saved file exists and can be opened even while enrichment is still
    /// running or after it has failed.
    var allowsOpeningSavedNote: Bool {
        switch self {
        case .saved, .enhancing, .enhanced, .enhancementFailed: return true
        case .idle, .preparing, .capturing, .extracting, .summarizing, .writing,
             .failed: return false
        }
    }
}

// MARK: - ToolbarPanel + NSWindowDelegate

extension ToolbarPanel: NSWindowDelegate {
    /// Keep savedFullFrame in sync whenever the user drags the panel.
    func windowDidMove(_ notification: Notification) {
        if !isMinimized {
            savedFullFrame = frame
        }
    }

    /// Clicking the title bar while minimized expands the panel.
    override func mouseDown(with event: NSEvent) {
        if isMinimized {
            expand()
        } else {
            super.mouseDown(with: event)
        }
    }
}