import AppKit

/// Floating HUD toolbar — three rows plus window controls:
///   Row 1: Draw toggle | Color | Size slider | 💾 | ↩ | 🗑 | — | ✕
///   Row 2: Pen | Line | Rect | Circle | Arrow | Highlighter
///   Row 3: Auto-fade checkbox | delay stepper + label | ⌥/⌃ hint
///
/// Minimize (—) collapses the panel to just its title bar.
/// Close (✕)   quits the application; use menu bar → Hide Toolbar to hide it.
class ToolbarPanel: NSPanel {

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
    private var colorPanelObservers: [NSObjectProtocol] = []

    /// Current hold-to-draw state, so pass-through changes can restore the
    /// correct label afterwards.
    private var holdStatus: OverlayHoldStatus = .off
    private var passThroughActive = false

    /// The full content view — hidden when minimized.
    private var bodyView: NSView!

    /// Tracks whether the panel is in the collapsed (minimized) state.
    private var isMinimized = false

    /// Full height and collapsed height constants.
    private let fullHeight: CGFloat   = 118
    private let titleBarHeight: CGFloat = 22   // approximate HUD title bar

    /// Saved frame origin when minimized, so we can restore exactly.
    private var savedFullFrame: NSRect = .zero

    // MARK: Init

    init(canvas: CanvasView, overlay: OverlayWindow) {
        self.canvas = canvas
        self.overlay = overlay

        super.init(
            contentRect: NSRect(x: 60, y: 80, width: 500, height: 118),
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
        container.frame = NSRect(x: 0, y: 0, width: 500, height: fullHeight)

        // ── Window control buttons (top-right of content area) ────────────────
        // Positioned at the right end of row 1, styled as small symbol buttons.
        let r1: CGFloat = 86

        let minimizeBtn = makeSymbolButton("minus", action: #selector(toggleMinimize),
                                           tooltip: "Minimize toolbar")
        minimizeBtn.frame = NSRect(x: 436, y: r1 + 1, width: 24, height: 24)
        container.addSubview(minimizeBtn)

        let closeBtn = makeSymbolButton("xmark", action: #selector(quitApp),
                                        tooltip: "Quit Overlay Drawing")
        closeBtn.frame = NSRect(x: 466, y: r1 + 1, width: 24, height: 24)
        container.addSubview(closeBtn)

        // ── Row 1: Draw toggle | Color | Size | Save | Undo | Clear ───────────
        drawToggleButton = makeButton("Draw: OFF", action: #selector(toggleDraw))
        drawToggleButton.frame = NSRect(x: 8, y: r1, width: 100, height: 26)
        drawToggleButton.font = .systemFont(ofSize: 12)
        drawToggleButton.toolTip = "Turn on drawing. Normal clicks and scrolling still reach the app underneath; hold the mouse button for 1 second to draw."
        container.addSubview(drawToggleButton)

        colorWell = NSColorWell(frame: NSRect(x: 110, y: r1, width: 32, height: 26))
        colorWell.color = .systemRed
        colorWell.target = self
        colorWell.action = #selector(colorChanged)
        container.addSubview(colorWell)
        setupColorPanelVisibility()

        let szLbl = NSTextField(labelWithString: "Size")
        szLbl.frame = NSRect(x: 148, y: r1 + 5, width: 30, height: 16)
        szLbl.textColor = .white
        szLbl.font = .systemFont(ofSize: 11)
        container.addSubview(szLbl)

        sizeSlider = NSSlider(value: 3, minValue: 1, maxValue: 20,
                              target: self, action: #selector(sizeChanged))
        sizeSlider.frame = NSRect(x: 182, y: r1 + 3, width: 100, height: 20)
        container.addSubview(sizeSlider)

        let saveBtn = makeButton("💾", action: #selector(exportDrawing))
        saveBtn.toolTip = "Save Drawing to Desktop"
        saveBtn.frame = NSRect(x: 288, y: r1, width: 36, height: 26)
        container.addSubview(saveBtn)

        let undoBtn = makeButton("↩", action: #selector(undoStroke))
        undoBtn.toolTip = "Undo last stroke (⌘Z)"
        undoBtn.frame = NSRect(x: 330, y: r1, width: 36, height: 26)
        container.addSubview(undoBtn)

        let clearBtn = makeButton("🗑", action: #selector(clearAll))
        clearBtn.toolTip = "Clear all strokes"
        clearBtn.frame = NSRect(x: 372, y: r1, width: 36, height: 26)
        container.addSubview(clearBtn)

        // ── Row 2: Tool buttons ───────────────────────────────────────────────
        let r2: CGFloat = 46
        let tools: [(DrawingTool, String, String)] = [
            (.pen,         "✏️", "Freehand Pen"),
            (.line,        "╱",  "Straight Line"),
            (.rectangle,   "▭",  "Rectangle"),
            (.circle,      "◯",  "Circle / Ellipse"),
            (.arrow,       "→",  "Arrow"),
            (.highlighter, "🖍", "Highlighter"),
        ]
        let btnW: CGFloat = 52
        var x: CGFloat = 8
        for (tool, label, tip) in tools {
            let btn = makeButton(label, action: #selector(toolSelected(_:)))
            btn.setButtonType(.toggle)
            btn.tag = toolTag(tool)
            btn.toolTip = tip
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 6
            btn.frame = NSRect(x: x, y: r2, width: btnW, height: 30)
            container.addSubview(btn)
            toolButtons[tool] = btn
            x += btnW + 6
        }

        // ── Row 3: Auto-fade | delay | ⌥/⌃ hint ──────────────────────────────
        let r3: CGFloat = 10

        fadeToggleButton = NSButton(checkboxWithTitle: "Auto-fade",
                                    target: self,
                                    action: #selector(toggleFade))
        fadeToggleButton.frame = NSRect(x: 8, y: r3 + 2, width: 96, height: 20)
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
        delayStepper.frame = NSRect(x: 108, y: r3, width: 19, height: 22)
        container.addSubview(delayStepper)

        delayLabel = NSTextField(labelWithString: delayText())
        delayLabel.frame = NSRect(x: 130, y: r3 + 3, width: 88, height: 16)
        delayLabel.textColor = .secondaryLabelColor
        delayLabel.font = .systemFont(ofSize: 11)
        container.addSubview(delayLabel)

        // Persistent reminder for the ⌥/⌃ escape hatch, beside the fade delay.
        // The draw button tooltip repeats it, but a visible label is easier to
        // discover.
        passThroughHintLabel = NSTextField(labelWithString: "Hold ⌥/⌃: restore mouse")
        passThroughHintLabel.frame = NSRect(x: 226, y: r3 + 3, width: 130, height: 16)
        passThroughHintLabel.textColor = .secondaryLabelColor
        passThroughHintLabel.font = .systemFont(ofSize: 10)
        passThroughHintLabel.toolTip = "Hold Option (⌥) or Control (⌃) to send clicks and scrolling to the app underneath."
        container.addSubview(passThroughHintLabel)

        bodyView = container
        contentView = container
        selectTool(.pen)
        updateFadeControls()
        refreshDrawButton()

        // Save the initial full frame so showToolbar always has a valid reference
        savedFullFrame = NSRect(x: 60, y: 80, width: 500, height: fullHeight)
    }

    // MARK: Button factories

    private func makeButton(_ title: String, action: Selector) -> NSButton {
        let b = NSButton()
        b.title = title
        b.bezelStyle = .rounded
        b.target = self
        b.action = action
        return b
    }

    /// Keeps the system color panel above the overlay so users can pick colors
    /// while drawing mode is active.
    private func setupColorPanelVisibility() {
        let panel = NSColorPanel.shared
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 3)
        panel.hidesOnDeactivate = false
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
        if let img = NSImage(systemSymbolName: symbolName,
                             accessibilityDescription: tooltip) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            b.image = img.withSymbolConfiguration(cfg)
        } else {
            // Fallback for older macOS
            b.title = symbolName == "minus" ? "−" : "✕"
            b.font = .systemFont(ofSize: 11)
        }
        b.contentTintColor = NSColor.white.withAlphaComponent(0.7)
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
    /// in the menu. The menu bar owns this action now that ✕ quits.
    @objc func hideToolbar() {
        orderOut(nil)
    }

    /// The close (✕) control quits the app, matching standard window behavior.
    @objc func quitApp() {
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
        selectTool(toolFromTag(sender.tag))
    }

    @objc private func toggleDraw() {
        let willDraw = !(overlay?.isDrawingEnabled ?? false)
        // OverlayWindow notifies AppDelegate, which updates both the status item
        // and this panel, so there is a single source of truth.
        overlay?.setDrawingMode(willDraw)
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
        passThroughHintLabel.stringValue = isPassThrough ? "Mouse restored" : "Hold ⌥/⌃: restore mouse"
        passThroughHintLabel.textColor = isPassThrough ? .systemOrange : .secondaryLabelColor
        refreshDrawButton()
    }

    private func refreshDrawButton() {
        guard let button = drawToggleButton else { return }

        if passThroughActive, holdStatus != .off {
            button.title = "⌥ Mouse on"
            button.contentTintColor = .systemOrange
            button.toolTip = "Clicks and scrolling reach the app underneath. Release ⌥/⌃ to resume drawing."
            return
        }

        switch holdStatus {
        case .off:
            button.title = "Draw: OFF"
            button.contentTintColor = nil
            button.toolTip = "Turn on drawing. Normal clicks and scrolling still reach the app underneath; hold the mouse button for 1 second to draw."

        case .idle:
            button.title = "Draw: ON ✓"
            button.contentTintColor = .systemGreen
            button.toolTip = "Normal clicks and scrolling pass through. Hold the mouse button stationary for 1 second to draw."

        case .arming:
            button.title = "Holding…"
            button.contentTintColor = .systemOrange
            button.toolTip = "Keep holding without moving to start drawing."

        case .drawing:
            button.title = "Drawing…"
            button.contentTintColor = .systemGreen
            button.toolTip = "Release the mouse button to finish the stroke."

        case .directFallback(let reason):
            button.title = "Draw: ON"
            button.contentTintColor = .systemOrange
            button.toolTip = "\(reason) The overlay is capturing normal mouse input; hold ⌥/⌃ to restore it. Grant Accessibility to enable hold-to-draw."

        case .unavailable(let reason):
            button.title = "Hold N/A"
            button.contentTintColor = .systemOrange
            button.toolTip = "\(reason) Normal mouse input still passes through while the app retries. Open Accessibility Settings from the menu if needed."
        }
    }

    @objc private func colorChanged() {
        canvas?.currentColor = colorWell.color
    }

    @objc private func sizeChanged() {
        canvas?.lineWidth = CGFloat(sizeSlider.doubleValue)
    }

    @objc private func toggleFade() {
        let enabled = fadeToggleButton.state == .on
        canvas?.setFadeOut(enabled: enabled)
        updateFadeControls()
    }

    @objc private func delayChanged() {
        canvas?.fadeOutDelay = delayStepper.doubleValue
        delayLabel.stringValue = delayText()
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