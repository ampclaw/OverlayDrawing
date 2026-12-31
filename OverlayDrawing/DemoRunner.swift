import AppKit
import AVFoundation

struct DemoTimeline: Decodable {
    struct Subtitle: Decodable {
        let at: Double
        let duration: Double
        let text: String
    }
    struct Narration: Decodable {
        let at: Double
        let text: String
    }
    struct Action: Decodable {
        let at: Double
        let type: String
        let mode: String?
        let tool: String?
        let color: String?
        let width: Double?
        let points: [[Double]]?
        let text: String?
        let duration: Double?
        let file: String?
        let x: Double?
        let y: Double?
        let w: Double?
        let h: Double?
        let title: String?
        let write: Bool?
    }
    let mode: String
    let title: String
    let canvas: CanvasSize?
    let narration: [Narration]?
    let subtitles: [Subtitle]?
    let actions: [Action]

    struct CanvasSize: Decodable { let width: Double; let height: Double }
}

/// Drives scripted demos through the real product pipeline. Only active when
/// launched with `--demo present|learn`; normal launch has zero side effects.
final class DemoRunner: NSObject {
    static let shared = DemoRunner()
    nonisolated(unsafe) static private(set) var isActive = false
    nonisolated(unsafe) static private(set) var mode: String = ""
    nonisolated(unsafe) static private var doneFile: URL?
    nonisolated(unsafe) static private var timelineURL: URL?
    nonisolated(unsafe) static private var windowIDFile: URL?
    nonisolated(unsafe) static private var readyFile: URL?
    nonisolated(unsafe) static private var boundsFile: URL?

    private weak var app: AppDelegate?
    private var timeline: DemoTimeline?
    private var subtitleWindow: DemoSubtitleWindow?
    private var workItems: [DispatchWorkItem] = []
    private weak var activeReadWindow: ReadCaptureWindow?
    private var fixtureWindow: DemoFixtureWindow?
    private var notePreviewWindow: NSWindow?
    private var fakeCursorWindow: NSPanel?

    nonisolated static func handleIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--demo"), idx + 1 < args.count else { return false }
        mode = args[idx + 1].lowercased()
        if let d = args.firstIndex(of: "--demo-done-file"), d + 1 < args.count {
            doneFile = URL(fileURLWithPath: args[d + 1])
        }
        if let t = args.firstIndex(of: "--demo-timeline"), t + 1 < args.count {
            timelineURL = URL(fileURLWithPath: args[t + 1])
        }
        if let w = args.firstIndex(of: "--demo-window-id-file"), w + 1 < args.count {
            windowIDFile = URL(fileURLWithPath: args[w + 1])
        }
        if let r = args.firstIndex(of: "--demo-ready-file"), r + 1 < args.count {
            readyFile = URL(fileURLWithPath: args[r + 1])
        }
        if let b = args.firstIndex(of: "--demo-bounds-file"), b + 1 < args.count {
            boundsFile = URL(fileURLWithPath: args[b + 1])
        }
        isActive = true
        // Temp notes folder avoids folder picker and does not pollute real notes.
        let tempNotes = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("OverlayDrawingDemoNotes", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempNotes, withIntermediateDirectories: true)
        NoteStorage.demoFolderOverride = tempNotes
        // Do NOT touch UserDefaults; demo must leave no trace.
        return true
    }

    @MainActor static func startIfRequested(app: AppDelegate) {
        guard isActive else { return }
        shared.app = app
        shared.begin()
    }

    @MainActor private func begin() {
        guard let app else { return }
        guard let timeline = loadTimeline() else {
            NSLog("DemoRunner: no timeline for mode \(Self.mode)")
            finish()
            return
        }
        self.timeline = timeline

        app.toolbarPanel.orderOut(nil)
        app.statusItem.isVisible = false
        app.overlayWindow.setDrawingMode(false)
        app.overlayWindow.canvasView.clearAll()
        app.overlayWindow.canvasView.setFadeOut(enabled: false)

        let subtitle = DemoSubtitleWindow()
        subtitle.show(title: timeline.title)
        subtitleWindow = subtitle

        // Full-screen cover hides desktop/menu bar/personal info for all demos.
        if timeline.mode.lowercased() == "present" {
            let first = timeline.actions.first(where: { $0.type == "show_fixture" })
            showFixture(named: first?.file ?? "present-slide.png",
                        title: first?.title ?? "Demo Slide")
        } else if let first = timeline.actions.first(where: { $0.type == "show_fixture" }) {
            showFixture(named: first.file ?? "read-fixture.png", title: first.title ?? "Demo")
        } else {
            showNeutralCover()
        }
        app.toolbarPanel.orderOut(nil)
        app.statusItem.isVisible = false

        // Apply frame-0 actions synchronously so the first recorded frame shows
        // the slide and the first stroke (no blank/desktop flash).
        let preRollThreshold = 0.25
        for action in timeline.actions where action.at <= preRollThreshold {
            perform(action)
        }
        app.toolbarPanel.orderOut(nil)
        app.statusItem.isVisible = false

        // Publish bounds and ready signal for the recorder.
        if let boundsFile = Self.boundsFile, let win = fixtureWindow {
            let f = win.convertToScreen(win.contentAspectRect)
            let screenH = NSScreen.main?.frame.height ?? f.height
            let topLeftY = screenH - f.origin.y - f.size.height
            let rect = "\(Int(f.origin.x)),\(Int(topLeftY)),\(Int(f.size.width)),\(Int(f.size.height))"
            try? Data(rect.utf8).write(to: boundsFile)
        }
        if let windowIDFile = Self.windowIDFile {
            let id = CGWindowID(fixtureWindow?.windowNumber ?? app.overlayWindow.windowNumber)
            try? Data(String(id).utf8).write(to: windowIDFile)
        }
        if let readyFile = Self.readyFile {
            try? Data("ready\n".utf8).write(to: readyFile)
        }

        for sub in timeline.subtitles ?? [] {
            schedule(after: sub.at) { [weak self] in
                self?.subtitleWindow?.update(text: sub.text)
            }
            schedule(after: sub.at + sub.duration) { [weak self] in
                if self?.subtitleWindow?.currentText == sub.text {
                    self?.subtitleWindow?.update(text: "")
                }
            }
        }
        for action in timeline.actions where action.at > preRollThreshold {
            schedule(after: action.at) { [weak self] in
                self?.perform(action)
            }
        }
    }

    private func loadTimeline() -> DemoTimeline? {
        let name = Self.mode
        let candidates: [URL?] = [
            Self.timelineURL,
            Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "demo"),
            Bundle.main.url(forResource: name, withExtension: "json"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("demo/\(name).json"),
            URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
                .appendingPathComponent("../../../demo/\(name).json").standardized,
        ]
        for candidate in candidates.compactMap({ $0 }) {
            if FileManager.default.fileExists(atPath: candidate.path),
               let data = try? Data(contentsOf: candidate),
               let t = try? JSONDecoder().decode(DemoTimeline.self, from: data) {
                NSLog("DemoRunner: loaded timeline \(candidate.path)")
                return t
            }
        }
        return nil
    }

    @MainActor private func schedule(after seconds: Double, _ block: @escaping @MainActor () -> Void) {
        let item = DispatchWorkItem {
            Task { @MainActor in block() }
        }
        workItems.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, seconds), execute: item)
    }

    @MainActor private func ensureFakeCursor() {
        if fakeCursorWindow == nil {
            fakeCursorWindow = DemoFakeCursorWindow()
            fakeCursorWindow?.orderFrontRegardless()
        }
    }

    @MainActor private func moveFakeCursor(to pointInCanvas: CGPoint, canvas: CanvasView) {
        ensureFakeCursor()
        guard let win = canvas.window else { return }
        let inWindow = canvas.convert(pointInCanvas, to: nil)
        let screen = win.convertToScreen(NSRect(origin: inWindow, size: .zero)).origin
        fakeCursorWindow?.setFrameOrigin(NSPoint(x: screen.x - 6, y: screen.y - 18))
        fakeCursorWindow?.orderFrontRegardless()
    }

    @MainActor private func perform(_ action: DemoTimeline.Action) {
        guard let app else { return }
        let canvas = app.overlayWindow.canvasView!
        let overlay = app.overlayWindow!
        let toolbar = app.toolbarPanel!

        switch action.type {
        case "set_mode":
            let m = (action.mode ?? "present").lowercased()
            let enableWrite = (m == "write") || (m == "learn" && (action.write == true || Self.mode == "write"))
            if m == "learn" || m == "write" {
                toolbar.selectMode(.learn)
                overlay.setDrawingMode(true)
                overlay.setWriteModeEnabled(enableWrite)
                if enableWrite {
                    overlay.resetWritePointerConfinement()
                    toolbar.selectTool(.pen)
                }
            } else {
                toolbar.selectMode(.present)
                overlay.setDrawingMode(true)
                overlay.setWriteModeEnabled(false)
            }

        case "select_tool":
            if let tool = action.tool { toolbar.selectTool(Self.tool(from: tool)) }

        case "set_color":
            if let hex = action.color, let color = NSColor(hex: hex) {
                canvas.currentColor = color
                toolbar.syncColorWellForDemo(color)
            }

        case "set_width":
            if let w = action.width {
                canvas.lineWidth = CGFloat(w)
                toolbar.syncSizeForDemo(CGFloat(w))
            }

        case "draw":
            let tool = Self.tool(from: action.tool ?? "pen")
            let color = NSColor(hex: action.color ?? "#FF3B30") ?? .systemRed
            let width = CGFloat(action.width ?? 4)
            let points = scaledPoints(action.points ?? [], canvasSize: canvas.bounds.size)
            guard points.count >= 1 else { return }
            if !overlay.isDrawingEnabled { overlay.setDrawingMode(true) }
            if let first = points.first { moveFakeCursor(to: first, canvas: canvas) }
            canvas.injectStroke(tool: tool, color: color, lineWidth: width, points: points)
            if let last = points.last { moveFakeCursor(to: last, canvas: canvas) }

        case "clear":
            canvas.clearAll()

        case "enable_fade":
            let enabled = action.mode != "off"
            canvas.setFadeOut(enabled: enabled)
            if let d = action.duration { canvas.fadeOutDelay = d }

        case "wait_fade":
            break

        case "save_note":
            app.noteCoordinator.saveNote()

        case "capture_read":
            if let file = action.file {
                let url = resolveDemoAsset(file)
                if let img = NSImage(contentsOf: url) {
                    var rect = CGRect(origin: .zero, size: img.size)
                    if let cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
                        let metadata = SourceMetadata(sourceApp: "Safari",
                                                      windowTitle: "How to Read More Effectively",
                                                      displayName: "Demo",
                                                      windowFrame: nil)
                        let win = ReadCaptureWindow(image: cg, metadata: metadata)
                        win.onNoteSaved = { [weak app] url in app?.recordSavedNoteForDemo(url) }
                        app.appendReadWindowForDemo(win)
                        toolbar.selectMode(.learn)
                        // Place capture window inside the visible fixture/content area (no menu bar).
                        let screen = fixtureWindow?.convertToScreen(fixtureWindow?.contentAspectRect ?? fixtureWindow?.frame ?? .zero)
                            ?? NSScreen.main?.visibleFrame
                            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
                        let w = min(screen.width * 0.82, 1240)
                        let h = min(screen.height * 0.82, 860)
                        win.setFrame(NSRect(x: screen.midX - w/2, y: screen.midY - h/2 + 10,
                                            width: w, height: h), display: true)
                        // Above the full-screen cover and overlay, below note preview/subtitles.
                        win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
                        win.orderFrontRegardless()
                        self.activeReadWindow = win
                    }
                } else {
                    NSLog("DemoRunner: missing capture asset \(url.path)")
                }
            }

        case "read_highlight":
            if let win = activeReadWindow {
                let canvas = win.demoCanvas()
                let points = win.demoImagePoints(action.points ?? [])
                let color = NSColor(hex: action.color ?? "#FFD60A") ?? .systemYellow
                let width = CGFloat(action.width ?? 18)
                if let first = points.first { moveFakeCursor(to: first, canvas: canvas) }
                canvas.injectStroke(tool: .highlighter, color: color, lineWidth: width, points: points)
                if let last = points.last { moveFakeCursor(to: last, canvas: canvas) }
            }

        case "read_pen":
            if let win = activeReadWindow {
                let canvas = win.demoCanvas()
                let points = win.demoImagePoints(action.points ?? [])
                let color = NSColor(hex: action.color ?? "#FF3B30") ?? .systemRed
                let width = CGFloat(action.width ?? 3.5)
                if let first = points.first { moveFakeCursor(to: first, canvas: canvas) }
                canvas.injectStroke(tool: .pen, color: color, lineWidth: width, points: points)
                if let last = points.last { moveFakeCursor(to: last, canvas: canvas) }
            }

        case "read_margin_note":
            activeReadWindow?.demoAddMarginNote(action.text ?? "note",
                                                x: CGFloat(action.x ?? 1260),
                                                y: CGFloat(action.y ?? 520))

        case "read_search":
            activeReadWindow?.demoSetSearch(action.text ?? "")

        case "read_save_note":
            activeReadWindow?.demoSaveNote()

        case "open_note":
            if let url = app.lastSavedNoteURLForDemo {
                NSWorkspace.shared.open(url)
            }

        case "open_last_note":
            NSLog("DemoRunner: open_last_note url=%@", app.lastSavedNoteURLForDemo?.path ?? "nil")
            if let url = app.lastSavedNoteURLForDemo {
                showNotePreview(url: url)
            } else {
                var attempts = 0
                func retry() {
                    attempts += 1
                    if let url = self.app?.lastSavedNoteURLForDemo {
                        self.showNotePreview(url: url)
                    } else if let fallback = self.newestDemoNoteURL() {
                        NSLog("DemoRunner: using fallback note %@", fallback.path)
                        self.showNotePreview(url: fallback)
                    } else if attempts < 60 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { retry() }
                    } else {
                        NSLog("DemoRunner: no saved note to open")
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { retry() }
            }

        case "show_toolbar":
            toolbar.orderFrontRegardless()

        case "hide_toolbar":
            toolbar.orderOut(nil)

        case "show_fixture":
            if let file = action.file {
                showFixture(named: file, title: action.title ?? "Demo")
            }

        case "finish":
            finish()

        default:
            NSLog("DemoRunner: unknown action \(action.type)")
        }
    }

    private func scaledPoints(_ raw: [[Double]], canvasSize: CGSize) -> [CGPoint] {
        let rw: CGFloat = timeline?.canvas?.width ?? 1440
        let rh: CGFloat = timeline?.canvas?.height ?? 900
        let sx = canvasSize.width / rw
        let sy = canvasSize.height / rh
        return raw.map { pair in
            let x = CGFloat(pair.count > 0 ? pair[0] : 0) * sx
            let yTop = CGFloat(pair.count > 1 ? pair[1] : 0) * sy
            return CGPoint(x: x, y: canvasSize.height - yTop)
        }
    }

    private func resolveDemoAsset(_ name: String) -> URL {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let candidates = [
            cwd.appendingPathComponent("demo/assets/\(name)"),
            cwd.appendingPathComponent("demo/\(name)"),
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("demo/assets/\(name)"),
        ]
        for c in candidates where FileManager.default.fileExists(atPath: c.path) { return c }
        return cwd.appendingPathComponent("demo/assets/\(name)")
    }

    @MainActor
    private func showFixture(named file: String, title: String) {
        guard let app else { return }
        let url = resolveDemoAsset(file)
        let image = NSImage(contentsOf: url)
        if image == nil {
            NSLog("DemoRunner: missing fixture \(url.path), using neutral cover")
        }
        ScreenCaptureService.demoBackgroundImage = image
        let screen = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1920, height: 1080)
        let win = DemoFixtureWindow(image: image, title: title)
        win.setFrame(screen, display: true)
        win.orderFrontRegardless()
        fixtureWindow = win

        // Overlay covers the actual content rect so JSON coordinates align.
        let content = win.convertToScreen(win.contentAspectRect)
        app.overlayWindow.setFrame(content, display: true)
        app.overlayWindow.contentView?.frame = NSRect(origin: .zero, size: content.size)
        app.overlayWindow.orderFrontRegardless()
        app.overlayWindow.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        subtitleWindow?.position(in: content)
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.hide()
        NSCursor.setHiddenUntilMouseMoves(false)
    }

    @MainActor
    private func showNeutralCover() {
        guard let app else { return }
        ScreenCaptureService.demoBackgroundImage = nil
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1920, height: 1080)
        let win = DemoFixtureWindow(image: nil, title: "Demo")
        win.setFrame(screen, display: true)
        win.orderFrontRegardless()
        fixtureWindow = win

        let content = win.convertToScreen(win.contentAspectRect)
        app.overlayWindow.setFrame(content, display: true)
        app.overlayWindow.contentView?.frame = NSRect(origin: .zero, size: content.size)
        app.overlayWindow.orderFrontRegardless()
        app.overlayWindow.level = .floating
        subtitleWindow?.position(in: content)
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.hide()
        NSCursor.setHiddenUntilMouseMoves(false)
    }

    @MainActor
    private func showNotePreview(url: URL) {
        guard let app else { return }
        NSLog("DemoRunner: showing note preview %@", url.path)
        let fullText = (try? String(contentsOf: url)) ?? "(could not read note)"
        // Frame the note preview to the clean sections (front matter, Key points,
        // Highlights) so the repeated raw "Freehand mark" annotation list is out
        // of frame. The file on disk is the unmodified real output of the run.
        let cleanEnd = fullText.range(of: "\n## Annotations")?.lowerBound ?? fullText.endIndex
        let text = String(fullText[..<cleanEnd])
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 760),
                            styleMask: [.titled, .fullSizeContentView],
                            backing: .buffered,
                            defer: false)
        panel.title = "Saved Note"
        panel.titleVisibility = .visible
        panel.isMovable = false
        panel.backgroundColor = NSColor.windowBackgroundColor
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)

        let container = NSView(frame: panel.contentView?.bounds ?? .zero)
        container.autoresizingMask = [.width, .height]

        let split = NSSplitView(frame: container.bounds)
        split.isVertical = true
        split.dividerStyle = .thin
        split.autoresizingMask = [.width, .height]

        let scroll = NSScrollView(frame: .zero)
        scroll.hasVerticalScroller = true
        let tv = NSTextView(frame: scroll.bounds)
        tv.isEditable = false
        tv.isSelectable = false
        tv.font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        tv.textColor = NSColor.labelColor
        tv.backgroundColor = NSColor.textBackgroundColor
        tv.string = text
        tv.textContainerInset = NSSize(width: 20, height: 20)
        tv.autoresizingMask = [.width]
        scroll.documentView = tv

        let right = NSView(frame: .zero)
        right.wantsLayer = true
        right.layer?.backgroundColor = NSColor(calibratedWhite: 0.98, alpha: 1).cgColor
        let imageView = NSImageView(frame: right.bounds)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.autoresizingMask = [.width, .height]
        right.addSubview(imageView)

        if let imageURL = Self.firstImageURL(inMarkdown: text, base: url.deletingLastPathComponent()),
           let img = NSImage(contentsOf: imageURL) {
            imageView.image = img
        } else {
            let label = NSTextField(labelWithString: "Note saved")
            label.font = NSFont.systemFont(ofSize: 18, weight: .medium)
            label.textColor = .secondaryLabelColor
            label.alignment = .center
            label.frame = NSRect(x: 20, y: 200, width: 360, height: 30)
            label.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
            right.addSubview(label)
        }

        split.addArrangedSubview(scroll)
        split.addArrangedSubview(right)
        split.setPosition(620, ofDividerAt: 0)
        container.addSubview(split)
        panel.contentView = container

        let frame = fixtureWindow?.convertToScreen(fixtureWindow?.contentAspectRect ?? fixtureWindow?.frame ?? app.overlayWindow.frame) ?? app.overlayWindow.frame
        let w = min(frame.width * 0.76, 1100)
        let h = min(frame.height * 0.78, 800)
        panel.setFrame(NSRect(x: frame.midX - w/2, y: frame.midY - h/2, width: w, height: h), display: true)
        panel.orderFrontRegardless()
        notePreviewWindow = panel
    }

    @MainActor
    var targetWindowID: CGWindowID? {
        if let win = fixtureWindow { return CGWindowID(win.windowNumber) }
        return nil
    }

    @MainActor private func finish() {
        workItems.forEach { $0.cancel() }
        workItems.removeAll()
        NSCursor.unhide()
        // Write done timestamp; record.sh trims to this point and then terminates us.
        if let doneFile = Self.doneFile {
            let ts = String(Date().timeIntervalSince1970)
            try? ts.data(using: .utf8)?.write(to: doneFile, options: .atomic)
        }
        // Failsafe exit if run outside record.sh.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30.0) {
            NSApp.terminate(nil)
        }
    }

    private func newestDemoNoteURL() -> URL? {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("OverlayDrawingDemoNotes", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { return nil }
        let md = files.filter { $0.pathExtension.lowercased() == "md" }
        return md.sorted { (a,b) in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da > db
        }.first
    }

    private static func firstImageURL(inMarkdown text: String, base: URL) -> URL? {
        guard let range = text.range(of: #"!\[[^\]]*\]\(([^)]+)\)"#, options: .regularExpression) else { return nil }
        let match = String(text[range])
        guard let open = match.firstIndex(of: "("), let close = match.lastIndex(of: ")") else { return nil }
        let path = String(match[match.index(after: open)..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return nil }
        return base.appendingPathComponent(path)
    }

    private static func tool(from name: String) -> DrawingTool {
        switch name.lowercased() {
        case "pen": return .pen
        case "line": return .line
        case "rectangle", "rect": return .rectangle
        case "circle", "ellipse": return .circle
        case "arrow": return .arrow
        case "highlighter", "highlight": return .highlighter
        default: return .pen
        }
    }
}

@MainActor
final class DemoFixtureWindow: NSWindow {
    let contentAspectRect: NSRect

    init(image: NSImage?, title: String) {
        let full = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = NSScreen.main?.visibleFrame ?? full

        let frame: NSRect
        let contentRect: NSRect
        let windowLevel: NSWindow.Level
        if let image {
            frame = full
            let imgSize = image.size
            let aspect = (imgSize.height > 0) ? (imgSize.width / imgSize.height) : (16.0 / 9.0)
            var w = frame.width
            var h = w / aspect
            if h > frame.height {
                h = frame.height
                w = h * aspect
            }
            contentRect = NSRect(x: (frame.width - w) / 2, y: (frame.height - h) / 2, width: w, height: h)
            windowLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)))
        } else {
            frame = visible
            contentRect = NSRect(origin: .zero, size: frame.size)
            windowLevel = .normal
        }
        self.contentAspectRect = contentRect

        super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = true
        backgroundColor = NSColor(calibratedWhite: 0.96, alpha: 1)
        hasShadow = false
        level = windowLevel
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        titleVisibility = .hidden
        titlebarAppearsTransparent = true

        let container = NSView(frame: NSRect(origin: .zero, size: frame.size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(calibratedWhite: 0.97, alpha: 1).cgColor
        container.autoresizingMask = [.width, .height]

        if let image {
            let imageView = NSImageView(frame: contentRect)
            imageView.image = image
            imageView.imageScaling = .scaleAxesIndependently
            imageView.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
            container.addSubview(imageView)
        }
        contentView = container
    }
}

@MainActor
final class DemoFakeCursorWindow: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 24, height: 24),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 5)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let v = NSImageView(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        v.image = Self.cursorImage()
        v.imageScaling = .scaleProportionallyUpOrDown
        contentView = v
    }

    private static func cursorImage() -> NSImage {
        let img = NSImage(size: NSSize(width: 24, height: 24))
        img.lockFocus()
        let path = NSBezierPath()
        // simple pointer
        path.move(to: NSPoint(x: 3, y: 22))
        path.line(to: NSPoint(x: 3, y: 4))
        path.line(to: NSPoint(x: 8, y: 10))
        path.line(to: NSPoint(x: 13, y: 2))
        path.line(to: NSPoint(x: 16, y: 3.5))
        path.line(to: NSPoint(x: 11, y: 11.5))
        path.line(to: NSPoint(x: 18, y: 12))
        path.close()
        NSColor.white.setFill()
        path.fill()
        NSColor.black.setStroke()
        path.lineWidth = 1.2
        path.stroke()
        img.unlockFocus()
        return img
    }
}

@MainActor
final class DemoSubtitleWindow: NSPanel {
    private let visual = NSVisualEffectView(frame: .zero)
    private let label = NSTextField(wrappingLabelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private(set) var currentText: String = ""

    init() {
        let screen = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let width = min(980, screen.width - 120)
        let frame = NSRect(x: screen.midX - width/2, y: screen.minY + 36, width: width, height: 110)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 4)
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        visual.frame = NSRect(origin: .zero, size: frame.size)
        visual.material = .hudWindow
        visual.blendingMode = .withinWindow
        visual.state = .active
        visual.wantsLayer = true
        visual.layer?.cornerRadius = 16
        visual.layer?.masksToBounds = true
        visual.autoresizingMask = [.width, .height]

        titleLabel.frame = NSRect(x: 24, y: frame.height - 34, width: frame.width - 48, height: 20)
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = NSColor.secondaryLabelColor
        titleLabel.alignment = .center
        visual.addSubview(titleLabel)

        label.frame = NSRect(x: 28, y: 16, width: frame.width - 56, height: 58)
        label.font = NSFont.systemFont(ofSize: 28, weight: .medium)
        label.textColor = NSColor.labelColor
        label.alignment = .center
        label.maximumNumberOfLines = 2
        label.lineBreakMode = .byWordWrapping
        visual.addSubview(label)

        contentView = visual
    }

    /// Keep subtitles inside the recorded content region (not over the dock).
    func position(in content: NSRect) {
        let width = min(980, max(320, content.width - 120))
        let height: CGFloat = 104
        let f = NSRect(x: content.midX - width/2, y: content.minY + 28,
                       width: width, height: height)
        setFrame(f, display: true)
        visual.frame = NSRect(origin: .zero, size: f.size)
        titleLabel.frame = NSRect(x: 24, y: f.height - 32, width: f.width - 48, height: 20)
        label.frame = NSRect(x: 28, y: 12, width: f.width - 56, height: 56)
    }

    func show(title: String) {
        titleLabel.stringValue = title
        orderFrontRegardless()
    }

    func update(text: String) {
        currentText = text
        label.stringValue = text
        label.isHidden = text.isEmpty
    }
}

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt64(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
                  green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255,
                  alpha: 1)
    }
}
