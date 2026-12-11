import AppKit

/// A one-time welcome screen shown on first launch.
/// Dismissed by clicking "Get Started" or closing the window.
class WelcomeWindow: NSWindow {

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 860),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        title = "Welcome to Overlay Drawing"
        isReleasedWhenClosed = false
        center()

        contentView = WelcomeView(frame: NSRect(x: 0, y: 0, width: 480, height: 860))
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
             "Press ⌘⇧D anywhere to turn drawing on or off. While it is on, quick clicks and scrolling pass through to the app underneath."),
            ("🖊  Drag to Draw",
             "Press and drag to draw a stroke right away. To place a dot, hold still for 0.5 seconds and release. Quick clicks still reach the app underneath."),
            ("🎨  Toolbar HUD",
             "Use the floating toolbar to switch colors and adjust stroke size. Drag it anywhere; — minimizes it and ✕ quits. Hold ⌥ or ⌃ to restore normal mouse control."),
            ("🖊  Drawing Tools",
             "Press 1–6 or click: Pen, Line, Rectangle, Circle, Arrow, or Highlighter. The highlighter draws translucent strokes in the selected color."),
            ("↩  Undo / Clear",
             "⌘Z undoes the last stroke. \"Clear All\" in the menu wipes the canvas."),
            ("💾  Save PNG",
             "Click 💾 in the toolbar or \"Save Drawing to Desktop\" in the menu to export a PNG with the screen content behind your annotations."),
            ("📝  Save Note",
             "Press ⌘⇧S to save a Markdown knowledge note with the image, exact OCR text, key points, terms, annotations, and a References section for visible book, article, document, URL, or file references. Notes focus on text inside your marks or in the frontmost window; other windows appear under a background transcript heading. The first save asks for a folder and Screen Recording access so the image includes the screen behind your marks; later saves run in the background. The deterministic note and image are written immediately (Saved), then Apple Intelligence adds the summary, terms, questions, and references to the same file in the background. Click Open in the status pill, or use Open Last Note in the menu bar, to open the saved document. No app/display Source block is stored."),
            ("🎙  Transcribe",
             "Press ⌃⌥⌘T, click 🎙 in the toolbar, or choose Start Transcription. The microphone and Mac system audio are recorded together only while you record. Press again to stop; on-device speech recognition then writes a separate <local timestamp>-audio-transcript.md in your notes folder. Recognized words are grouped into readable phrases, entries are labelled Microphone or System audio, a microphone echo of nearby system audio is omitted, and a missing source is marked as not captured. Audio is never uploaded and temporary audio is deleted after success, failure, or the next launch. The recording never changes your drawing or Save Note."),
            ("🔒  Accessibility",
             "Grant Accessibility access in System Settings so ⌘⇧D and drawing work from other apps. Without it, the app falls back to direct drawing and the HUD shows Draw: ON in orange."),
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
