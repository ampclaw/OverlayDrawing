import AppKit

/// A borderless, transparent NSPanel that floats above all other windows.
///
/// Drawing mode:      ignoresMouseEvents = false  → canvas captures all input
/// Pass-through mode: ignoresMouseEvents = true   → clicks/scrolls reach apps below
///
/// While drawing is ON, holding ⌥ (Option) temporarily suspends the overlay
/// so the user can scroll, click, or switch apps. Releasing ⌥ resumes drawing.
class OverlayWindow: NSPanel {

    /// True when the user has explicitly enabled drawing (via toggle).
    /// Distinct from `ignoresMouseEvents` which can be temporarily overridden
    /// by the ⌥ pass-through.
    private(set) var isDrawingEnabled = false

    /// Called whenever the effective pass-through state changes so the toolbar
    /// can update its cursor / label.
    var onPassThroughChanged: ((_ isPassThrough: Bool) -> Void)?

    private var flagsMonitor: Any?

    init() {
        let screen = Self.screenForCursor()

        super.init(
            contentRect: screen,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = NSWindow.Level(
            rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 1
        )

        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true   // start in pass-through
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let canvas = CanvasView(frame: NSRect(origin: .zero, size: screen.size))
        contentView = canvas

        setupOptionKeyMonitor()
    }

    override var canBecomeKey: Bool { isDrawingEnabled }

    /// Returns the usable screen rect for the display containing the mouse cursor,
    /// leaving the macOS menu bar uncovered when visible so the user can always
    /// reach the menu bar icon to toggle off or quit.
    private static func screenForCursor() -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
        guard let screen else {
            return NSRect(x: 0, y: 0, width: 1440, height: 875)
        }
        var rect = screen.frame
        let topLimit = screen.visibleFrame.maxY
        if topLimit < rect.maxY {
            rect.size.height = max(100, topLimit - rect.minY)
        }
        return rect
    }

    /// Resizes and repositions the overlay to cover whichever display the cursor is on.
    func fitToActiveScreen() {
        let target = Self.screenForCursor()
        if frame != target {
            setFrame(target, display: true)
            contentView?.frame = NSRect(origin: .zero, size: target.size)
        }
    }

    deinit {
        if let m = flagsMonitor { NSEvent.removeMonitor(m) }
    }

    // MARK: - Drawing mode toggle

    /// Called by the toolbar / hotkey to turn drawing on or off.
    func setDrawingMode(_ enabled: Bool) {
        if enabled {
            fitToActiveScreen()
        }
        isDrawingEnabled = enabled
        ignoresMouseEvents = !enabled
        if enabled {
            makeKeyAndOrderFront(nil)
        }
        onPassThroughChanged?(!enabled)
    }

    // MARK: - ⌥ Option key pass-through

    private func setupOptionKeyMonitor() {
        // We need both a global monitor (app not frontmost) and a local one.
        // `flagsChanged` fires whenever any modifier key is pressed or released.
        let handler: (NSEvent) -> Void = { [weak self] event in
            guard let self, self.isDrawingEnabled else { return }
            let optionHeld = event.modifierFlags.contains(.option)
            // Temporarily flip ignoresMouseEvents without changing isDrawingEnabled
            self.ignoresMouseEvents = optionHeld
            self.onPassThroughChanged?(optionHeld)
        }

        flagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handler)
        // Local monitor covers the rare case where our own window is key
        NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            handler(event)
            return event
        }
    }

    // MARK: - Layout

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }
}
