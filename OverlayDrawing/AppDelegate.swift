import AppKit

// @main cannot be used on NSObject subclasses without a static main().
// We use the explicit entry point pattern instead — see main.swift.
class AppDelegate: NSObject, NSApplicationDelegate {

    var overlayWindow: OverlayWindow!
    var toolbarPanel: ToolbarPanel!
    var statusItem: NSStatusItem!
    var welcomeWindow: WelcomeWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No dock icon — lives in the menu bar only
        NSApp.setActivationPolicy(.accessory)

        overlayWindow = OverlayWindow()
        let canvas = overlayWindow.contentView as! CanvasView
        toolbarPanel = ToolbarPanel(canvas: canvas, overlay: overlayWindow)

        // Update toolbar label whenever ⌥ pass-through flips
        overlayWindow.onPassThroughChanged = { [weak self] isPassThrough in
            DispatchQueue.main.async {
                self?.toolbarPanel.updatePassThroughState(isPassThrough)
            }
        }

        overlayWindow.orderFrontRegardless()
        toolbarPanel.orderFrontRegardless()

        setupStatusBarMenu()
        setupGlobalHotkey()
        checkAccessibilityPermission()

        // Show welcome screen on first launch (or if user hasn't dismissed it)
        if !UserDefaults.standard.bool(forKey: "welcomeShown") {
            showWelcome()
        }
    }

    // MARK: - Accessibility

    /// Global key monitors require Accessibility access. Prompt the user if it
    /// hasn't been granted yet so the ⌘⇧D hotkey actually works.
    func checkAccessibilityPermission() {
        let trusted = AXIsProcessTrusted()
        if !trusted {
            // Passing the prompt option shows the system dialog automatically.
            let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true]
            AXIsProcessTrustedWithOptions(options)
        }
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

        let exportItem = NSMenuItem(title: "Save Drawing to Desktop",
                                    action: #selector(exportDrawing),
                                    keyEquivalent: "")
        menu.addItem(exportItem)
        menu.addItem(.separator())

        menu.addItem(.separator())
        menu.addItem(withTitle: "Show Welcome Screen",
                     action: #selector(showWelcome), keyEquivalent: "")
        menu.addItem(withTitle: "Show Toolbar",
                     action: #selector(showToolbar), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Overlay Drawing",
                     action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    // MARK: - Welcome

    @objc func showWelcome() {
        if welcomeWindow == nil {
            welcomeWindow = WelcomeWindow()
        }
        welcomeWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showToolbar() {
        toolbarPanel.showToolbar()
    }

    // MARK: - Global Hotkey (⌘⇧D)

    func setupGlobalHotkey() {
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // keyCode 2 = 'd'
            guard event.modifierFlags.contains([.command, .shift]),
                  event.keyCode == 2 else { return }
            DispatchQueue.main.async { self?.toggleDrawing() }
        }
        // Also catch it when the app itself is frontmost
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.modifierFlags.contains([.command, .shift]),
                  event.keyCode == 2 else { return event }
            DispatchQueue.main.async { self?.toggleDrawing() }
            return nil
        }
    }

    // MARK: - Actions

    @objc func toggleDrawing() {
        let willDraw = !overlayWindow.isDrawingEnabled
        overlayWindow.setDrawingMode(willDraw)
        toolbarPanel.updateDrawingState(willDraw)
        statusItem.button?.title = willDraw ? "🖊️" : "✏️"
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
}
