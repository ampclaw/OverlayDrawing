import AppKit

/// A one-time welcome screen shown on first launch.
/// Dismissed by clicking "Get Started" or closing the window.
class WelcomeWindow: NSWindow {

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 680),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        title = "Welcome to Overlay Drawing"
        isReleasedWhenClosed = false
        center()

        contentView = WelcomeView(frame: NSRect(x: 0, y: 0, width: 480, height: 680))
    }
}

// MARK: - WelcomeView

private class WelcomeView: NSView {

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        var y: CGFloat = frame.height
        // ── App icon header ──────────────────────────────────────────────────
        y -= 64
        if let appIcon = NSApp.applicationIconImage {
            let iconView = NSImageView(frame: NSRect(x: (frame.width - 56) / 2, y: y, width: 56, height: 56))
            iconView.image = appIcon
            iconView.imageScaling = .scaleProportionallyUpOrDown
            addSubview(iconView)
        } else {
            let iconLabel = label("✏️", size: 48, y: y, height: 56, bold: false)
            iconLabel.alignment = .center
            addSubview(iconLabel)
        }

        // ── Title ────────────────────────────────────────────────────────────
        y -= 44
        let title = label("Overlay Drawing", size: 22, y: y, height: 30, bold: true)
        title.alignment = .center
        addSubview(title)

        // ── Subtitle ─────────────────────────────────────────────────────────
        y -= 28
        let sub = label("Draw on top of any app while screen sharing.",
                         size: 13, y: y, height: 20, bold: false)
        sub.alignment = .center
        sub.textColor = .secondaryLabelColor
        addSubview(sub)

        // ── Divider ──────────────────────────────────────────────────────────
        y -= 20
        let divider = NSBox(frame: NSRect(x: 40, y: y, width: frame.width - 80, height: 1))
        divider.boxType = .separator
        addSubview(divider)

        // ── Instructions ─────────────────────────────────────────────────────
        y -= 16
        let steps: [(String, String)] = [
            ("✏️  Menu Bar Icon",
             "The app lives in your menu bar — no Dock icon. Click ✏️ to open the menu."),
            ("⌘⇧D  Toggle Drawing",
             "Press ⌘⇧D anywhere to turn drawing on or off. While it is on, clicks, drags, and scrolling pass through to the app underneath until you hold to draw."),
            ("🖐  Hold to Draw",
             "Press and hold the mouse button stationary for 1 second to start drawing. Release to finish. Moving beyond a few points before the hold completes leaves it as a normal drag."),
            ("🎨  Toolbar HUD",
             "Use the floating toolbar to switch colors and adjust stroke size. Drag it anywhere; — minimizes it and ✕ quits. Hold ⌥ or ⌃ to restore normal mouse control."),
            ("🖊  Drawing Tools",
             "Press 1–6 or click: Pen, Line, Rectangle, Circle, Arrow, or Highlighter. The highlighter draws translucent strokes in the selected color."),
            ("↩  Undo / Clear",
             "⌘Z undoes the last stroke. \"Clear All\" in the menu wipes the canvas."),
            ("💾  Save",
             "Click 💾 in the toolbar or \"Save Drawing to Desktop\" in the menu to export a PNG with the screen content behind your annotations."),
            ("🔒  Accessibility",
             "Grant Accessibility access in System Settings so ⌘⇧D and hold-to-draw work from other apps. Without it, the app falls back to direct drawing and the HUD shows Draw: ON in orange."),
        ]

        for (heading, body) in steps {
            y -= 8
            // heading
            let h = label(heading, size: 12, y: y - 16, height: 18, bold: true)
            h.frame = NSRect(x: 40, y: y - 16, width: frame.width - 80, height: 18)
            addSubview(h)
            y -= 20

            // body
            let b = wrappingLabel(body, y: y - 28, width: frame.width - 80)
            b.frame.origin = NSPoint(x: 40, y: y - b.frame.height)
            addSubview(b)
            y -= b.frame.height + 4
        }

        // ── "Don't show again" checkbox ──────────────────────────────────────
        y -= 16
        let checkbox = NSButton(checkboxWithTitle: "Don't show this again",
                                target: self,
                                action: #selector(toggleDontShow(_:)))
        checkbox.frame = NSRect(x: 40, y: y - 20, width: 200, height: 20)
        checkbox.state = UserDefaults.standard.bool(forKey: "welcomeShown") ? .on : .off
        addSubview(checkbox)

        // ── Get Started button ───────────────────────────────────────────────
        let btn = NSButton(title: "Get Started", target: self, action: #selector(dismiss))
        btn.bezelStyle = .rounded
        btn.keyEquivalent = "\r"
        btn.frame = NSRect(x: frame.width - 140, y: y - 22, width: 100, height: 28)
        addSubview(btn)
    }

    // MARK: - Helpers

    private func label(_ text: String, size: CGFloat, y: CGFloat,
                        height: CGFloat, bold: Bool) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.frame = NSRect(x: 40, y: y, width: frame.width - 80, height: height)
        f.font = bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
        f.textColor = .labelColor
        return f
    }

    private func wrappingLabel(_ text: String, y: CGFloat, width: CGFloat) -> NSTextField {
        let f = NSTextField(wrappingLabelWithString: text)
        f.font = .systemFont(ofSize: 12)
        f.textColor = .secondaryLabelColor
        f.preferredMaxLayoutWidth = width
        f.sizeToFit()
        f.frame = NSRect(x: 40, y: y - f.frame.height, width: width, height: f.frame.height)
        return f
    }

    // MARK: - Actions

    @objc private func toggleDontShow(_ sender: NSButton) {
        UserDefaults.standard.set(sender.state == .on, forKey: "welcomeShown")
    }

    @objc private func dismiss() {
        UserDefaults.standard.set(true, forKey: "welcomeShown")
        window?.close()
    }
}
