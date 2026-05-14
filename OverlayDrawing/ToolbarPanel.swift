import AppKit

/// Floating HUD toolbar — three rows:
///   Row 1: Draw toggle | Color | Size slider | 💾
///   Row 2: Pen | Line | Rect | Circle | Arrow | Eraser
///   Row 3: Auto-fade checkbox | delay stepper + label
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

    // MARK: Init

    init(canvas: CanvasView, overlay: OverlayWindow) {
        self.canvas = canvas
        self.overlay = overlay

        super.init(
            contentRect: NSRect(x: 60, y: 80, width: 420, height: 118),
            styleMask: [.titled, .nonactivatingPanel, .hudWindow, .utilityWindow],
            backing: .buffered,
            defer: false
        )

        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        title = "Overlay Drawing"
        hidesOnDeactivate = false

        buildToolbar()
    }

    // MARK: UI

    private func buildToolbar() {
        let container = DragPassthroughView()

        // ── Row 1: Draw toggle | Color | Size | Save ─────────────────────────
        let r1: CGFloat = 86

        drawToggleButton = makeButton("Draw: OFF", action: #selector(toggleDraw))
        drawToggleButton.frame = NSRect(x: 8, y: r1, width: 90, height: 26)
        container.addSubview(drawToggleButton)

        colorWell = NSColorWell(frame: NSRect(x: 106, y: r1, width: 32, height: 26))
        colorWell.color = .systemRed
        colorWell.target = self
        colorWell.action = #selector(colorChanged)
        container.addSubview(colorWell)

        let szLbl = NSTextField(labelWithString: "Size")
        szLbl.frame = NSRect(x: 146, y: r1 + 5, width: 30, height: 16)
        szLbl.textColor = .white
        szLbl.font = .systemFont(ofSize: 11)
        container.addSubview(szLbl)

        sizeSlider = NSSlider(value: 3, minValue: 1, maxValue: 20,
                              target: self, action: #selector(sizeChanged))
        sizeSlider.frame = NSRect(x: 178, y: r1 + 3, width: 120, height: 20)
        container.addSubview(sizeSlider)

        let saveBtn = makeButton("💾", action: #selector(exportDrawing))
        saveBtn.toolTip = "Save Drawing to Desktop"
        saveBtn.frame = NSRect(x: 306, y: r1, width: 36, height: 26)
        container.addSubview(saveBtn)

        // ── Row 2: Tool buttons ───────────────────────────────────────────────
        let r2: CGFloat = 46
        let tools: [(DrawingTool, String, String)] = [
            (.pen,       "✏️", "Freehand Pen"),
            (.line,      "╱",  "Straight Line"),
            (.rectangle, "▭",  "Rectangle"),
            (.circle,    "◯",  "Circle / Ellipse"),
            (.arrow,     "→",  "Arrow"),
            (.eraser,    "⌫",  "Eraser"),
        ]
        let btnW: CGFloat = 52
        var x: CGFloat = 8
        for (tool, label, tip) in tools {
            let btn = makeButton(label, action: #selector(toolSelected(_:)))
            btn.tag = toolTag(tool)
            btn.toolTip = tip
            btn.frame = NSRect(x: x, y: r2, width: btnW, height: 30)
            container.addSubview(btn)
            toolButtons[tool] = btn
            x += btnW + 6
        }

        // ── Row 3: Auto-fade ──────────────────────────────────────────────────
        let r3: CGFloat = 10

        fadeToggleButton = NSButton(checkboxWithTitle: "Auto-fade strokes",
                                    target: self,
                                    action: #selector(toggleFade))
        fadeToggleButton.frame = NSRect(x: 8, y: r3 + 2, width: 152, height: 20)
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
        delayStepper.frame = NSRect(x: 168, y: r3, width: 19, height: 22)
        container.addSubview(delayStepper)

        delayLabel = NSTextField(labelWithString: delayText())
        delayLabel.frame = NSRect(x: 190, y: r3 + 3, width: 100, height: 16)
        delayLabel.textColor = .secondaryLabelColor
        delayLabel.font = .systemFont(ofSize: 11)
        container.addSubview(delayLabel)

        contentView = container
        selectTool(.pen)
        updateFadeControls()
    }

    private func makeButton(_ title: String, action: Selector) -> NSButton {
        let b = NSButton()
        b.title = title
        b.bezelStyle = .rounded
        b.target = self
        b.action = action
        return b
    }

    // MARK: Tool selection

    private func toolTag(_ tool: DrawingTool) -> Int {
        switch tool {
        case .pen: return 0; case .line: return 1; case .rectangle: return 2
        case .circle: return 3; case .arrow: return 4; case .eraser: return 5
        }
    }

    private func toolFromTag(_ tag: Int) -> DrawingTool {
        switch tag {
        case 1: return .line; case 2: return .rectangle; case 3: return .circle
        case 4: return .arrow; case 5: return .eraser; default: return .pen
        }
    }

    private func selectTool(_ tool: DrawingTool) {
        canvas?.currentTool = tool
        for (t, btn) in toolButtons {
            let selected = (t == tool)
            btn.contentTintColor = selected ? .black : .white
            btn.bezelColor = selected ? .systemBlue : nil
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
        overlay?.setDrawingMode(willDraw)
        updateDrawingState(willDraw)
    }

    func updateDrawingState(_ isDrawing: Bool) {
        drawToggleButton.title = isDrawing ? "Draw: ON ✓" : "Draw: OFF"
        drawToggleButton.contentTintColor = isDrawing ? .systemGreen : nil
    }

    func updatePassThroughState(_ isPassThrough: Bool) {
        guard overlay?.isDrawingEnabled == true else { return }
        if isPassThrough {
            drawToggleButton.title = "⌥ Pass-through"
            drawToggleButton.contentTintColor = .systemOrange
        } else {
            drawToggleButton.title = "Draw: ON ✓"
            drawToggleButton.contentTintColor = .systemGreen
        }
    }

    @objc private func colorChanged() {
        canvas?.currentColor = colorWell.color
        if canvas?.currentTool == .eraser { selectTool(.pen) }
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
}

// MARK: - DragPassthroughView

private class DragPassthroughView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
}
