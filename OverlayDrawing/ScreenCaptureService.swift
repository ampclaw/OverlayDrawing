import AppKit
import ApplicationServices
import CoreGraphics

// MARK: - Screen capture

/// Captures the screen underneath the overlay and renders the visible strokes
/// over it. The capture sequence mirrors the existing PNG export: hide floating
/// panels, wait for them to leave the screen, capture, then restore.
@MainActor
enum ScreenCaptureService {

    /// Long edge cap for the note image, in pixels.
    static let maximumPixelDimension: CGFloat = 4096

    /// Windows at or above this level are overlay UI and must not appear in a
    /// capture. The overlay, HUD, progress panel, and color picker all use it.
    static var floatingWindowLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
    }

    /// Demo-only background image (fixture slide). Never used in normal mode.
    nonisolated(unsafe) static var demoBackgroundImage: NSImage? = nil

    static func capture(strokes: [Stroke],
                        overlay: NSWindow,
                        metadata: SourceMetadata,
                        additionalWindows: [NSWindow] = [],
                        hidesFloatingWindows: Bool = true) async throws -> CaptureBundle {
        let screenBounds = overlay.frame
        guard screenBounds.width > 0, screenBounds.height > 0 else {
            throw CaptureError.invalidScreenFrame
        }

        // Demo mode uses a deterministic background (the fixture slide) while
        // still running the real note pipeline: OCR, annotations, Markdown, PNG.
        // This avoids Screen Recording permission prompts and window-server
        // capture failures so the note is always produced on time.
        if DemoRunner.isActive {
            let background = Self.demoBackground(size: screenBounds.size)
            let rendered = render(strokes: strokes,
                                  over: background,
                                  screenSize: screenBounds.size,
                                  backingScale: max(overlay.backingScaleFactor, 2))
            return CaptureBundle(strokes: strokes,
                                 screenFrame: screenBounds,
                                 background: background,
                                 annotationLayer: rendered.annotationLayer,
                                 composite: rendered.composite,
                                 imagePixelSize: rendered.pixelSize,
                                 sourceApp: metadata.sourceApp,
                                 windowTitle: metadata.windowTitle,
                                 displayName: metadata.displayName,
                                 windowFrame: metadata.windowFrame,
                                 createdAt: Date())
        }

        // A missing Screen Recording grant makes `CGWindowListCreateImage`
        // return a flat privacy placeholder instead of the screen. Ask once
        // per installation so a denied app does not re-prompt on every save.
        let hadPermission = CGPreflightScreenCaptureAccess()
        if !hadPermission {
            try requestScreenRecordingAccess()
            // A newly granted permission does not apply to the running
            // process. Relaunching is the only reliable way to make the next
            // capture include the screen.
            throw CaptureError.screenRecordingPermissionNeedsRelaunch
        }

        // Snapshot visible overlay windows before doing anything else.
        let floatingWindows = hidesFloatingWindows ? NSApp.windows.filter { window in
            window.isVisible && window.level.rawValue >= floatingWindowLevel.rawValue
        } : []
        let extraWindows = hidesFloatingWindows ? additionalWindows.filter { window in
            window.isVisible && !floatingWindows.contains(where: { $0 === window })
        } : []
        let windowsToHide = floatingWindows + extraWindows
        let cursorWasHidden = (overlay.contentView as? CanvasView)?.cursorView?.isHidden ?? false

        if hidesFloatingWindows {
            if let canvas = overlay.contentView as? CanvasView {
                canvas.cursorView?.isHidden = true
            }
            windowsToHide.forEach { $0.orderOut(nil) }
        }

        defer {
            if hidesFloatingWindows {
                windowsToHide.forEach { $0.orderFrontRegardless() }
                if let canvas = overlay.contentView as? CanvasView {
                    canvas.cursorView?.isHidden = cursorWasHidden
                }
            }
        }

        // Give the window server a chance to actually remove the panels.
        // When the caller asks for a quiet capture, every panel stays visible
        // and is automatically excluded because it sits above the overlay.
        if hidesFloatingWindows {
            try? await Task.sleep(nanoseconds: 150_000_000)
        }

        let background = captureBackground(screenBounds: screenBounds, overlay: overlay)
        guard let background else {
            throw CaptureError.captureUnavailable
        }

        // A uniform frame is what macOS returns when it hides screen content
        // from an unauthorized process. Reject it rather than writing a note
        // whose image contains only the annotations.
        if ImageUtilities.isNearlyUniform(background) {
            throw CaptureError.captureUnavailable
        }

        let backingScale = overlay.backingScaleFactor
        let rendered = render(strokes: strokes,
                              over: background,
                              screenSize: screenBounds.size,
                              backingScale: backingScale)

        return CaptureBundle(strokes: strokes,
                             screenFrame: screenBounds,
                             background: background,
                             annotationLayer: rendered.annotationLayer,
                             composite: rendered.composite,
                             imagePixelSize: rendered.pixelSize,
                             sourceApp: metadata.sourceApp,
                             windowTitle: metadata.windowTitle,
                             displayName: metadata.displayName,
                             windowFrame: metadata.windowFrame,
                             createdAt: Date())
    }

    // MARK: - Capture

    private static func captureBackground(screenBounds: CGRect, overlay: NSWindow) -> CGImage? {
        // Quartz screen coordinates have their origin at the primary display's
        // top-left; AppKit screen coordinates use the bottom-left. The overlay
        // frame is in AppKit space, so flip its vertical origin.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screenBounds.height
        let cgScreenBounds = CGRect(x: screenBounds.minX,
                                    y: primaryHeight - screenBounds.maxY,
                                    width: screenBounds.width,
                                    height: screenBounds.height)

        return CGWindowListCreateImage(
            cgScreenBounds,
            .optionOnScreenBelowWindow,
            CGWindowID(overlay.windowNumber),
            [.bestResolution]
        )
    }

    private static func demoBackground(size: CGSize) -> CGImage? {
        let width = max(1, Int((size.width * 2).rounded()))
        let height = max(1, Int((size.height * 2).rounded()))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Soft neutral background so demo captures are not empty/flat-black.
        ctx.setFillColor(NSColor(calibratedWhite: 0.96, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let demo = Self.demoBackgroundImage {
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            let cg = demo.cgImage(forProposedRect: nil, context: nil, hints: nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            demo.draw(in: rect)
            NSGraphicsContext.restoreGraphicsState()
            _ = cg
            return ctx.makeImage()
        }
        // Subtle grid.
        ctx.setStrokeColor(NSColor(calibratedWhite: 0.86, alpha: 1).cgColor)
        ctx.setLineWidth(1)
        let step = 80
        var x = 0
        while x <= width { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: height)); x += step }
        var y = 0
        while y <= height { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: width, y: y)); y += step }
        ctx.strokePath()
        // Label
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 72, weight: .semibold),
            .foregroundColor: NSColor(calibratedWhite: 0.20, alpha: 0.18)
        ]
        let str = NSAttributedString(string: "OverlayDrawing Demo", attributes: attrs)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        str.draw(at: NSPoint(x: 120, y: CGFloat(height) - 180))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    // MARK: - Composite

    struct RenderedCapture {
        let composite: CGImage?
        let annotationLayer: CGImage?
        let pixelSize: CGSize
    }

    static func render(strokes: [Stroke],
                       over background: CGImage?,
                       screenSize: CGSize,
                       backingScale: CGFloat) -> RenderedCapture {
        guard screenSize.width > 0, screenSize.height > 0 else {
            return RenderedCapture(composite: nil, annotationLayer: nil, pixelSize: .zero)
        }

        let baseScale: CGFloat
        if let background, background.width > 0 {
            baseScale = CGFloat(background.width) / screenSize.width
        } else {
            baseScale = max(backingScale, 1)
        }

        let baseWidth = max(1, (screenSize.width * baseScale).rounded())
        let baseHeight = max(1, (screenSize.height * baseScale).rounded())
        let capScale = min(1, maximumPixelDimension / max(baseWidth, baseHeight))
        let pixelWidth = max(1, Int((baseWidth * capScale).rounded()))
        let pixelHeight = max(1, Int((baseHeight * capScale).rounded()))
        let renderScale = CGFloat(pixelWidth) / screenSize.width
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        func makeContext() -> CGContext? {
            CGContext(data: nil,
                      width: pixelWidth,
                      height: pixelHeight,
                      bitsPerComponent: 8,
                      bytesPerRow: 0,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }

        let layer: CGImage?
        if let layerContext = makeContext() {
            layerContext.clear(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
            layerContext.saveGState()
            layerContext.scaleBy(x: renderScale, y: renderScale)
            StrokeRenderer.draw(strokes, in: layerContext)
            layerContext.restoreGState()
            layer = layerContext.makeImage()
        } else {
            layer = nil
        }

        let composite: CGImage?
        if let context = makeContext() {
            context.clear(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
            if let background {
                context.draw(background,
                             in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
            }
            if let layer {
                context.draw(layer,
                             in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
            }
            composite = context.makeImage()
        } else {
            composite = nil
        }

        return RenderedCapture(composite: composite,
                               annotationLayer: layer,
                               pixelSize: CGSize(width: pixelWidth, height: pixelHeight))
    }

    // MARK: - Source metadata

    static func sourceMetadata(for overlay: NSWindow) -> SourceMetadata {
        // Use the topmost window actually below the overlay. `frontmostApplication`
        // can point at an app on another Space, while the capture only contains
        // the windows below the overlay on this screen.
        if let top = topWindowBelowOverlay(overlay) {
            let windowTitle = top.title ?? focusedWindowTitle(for: top.pid)
            return SourceMetadata(sourceApp: top.appName,
                                  windowTitle: windowTitle,
                                  displayName: screenName(containing: overlay.frame),
                                  windowFrame: normalize(top.bounds,
                                                         fromQuartz: true,
                                                         screenBounds: overlay.frame))
        }

        let frontmost = NSWorkspace.shared.frontmostApplication
        let sourceApp = frontmost?.localizedName ?? "Unknown application"
        let windowTitle = frontmost.flatMap { focusedWindowTitle(for: $0.processIdentifier) }
        let windowFrame = frontmost.flatMap {
            focusedWindowFrame(for: $0.processIdentifier, screenBounds: overlay.frame)
        }
        let displayName = screenName(containing: overlay.frame)
        return SourceMetadata(sourceApp: sourceApp,
                              windowTitle: windowTitle,
                              displayName: displayName,
                              windowFrame: windowFrame)
    }

    private struct TopWindow {
        let pid: pid_t
        let appName: String
        let title: String?
        let bounds: CGRect
    }

    private static func topWindowBelowOverlay(_ overlay: NSWindow) -> TopWindow? {
        guard overlay.windowNumber > 0,
              overlay.frame.width > 0,
              overlay.frame.height > 0,
              let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenBelowWindow, .excludeDesktopElements],
                CGWindowID(overlay.windowNumber)
              ) as? [[String: Any]]
        else { return nil }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        for window in windows {
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  pid != ownPID,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let cgRect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  cgRect.width > 1,
                  cgRect.height > 1
            else { continue }

            let appName = (window[kCGWindowOwnerName as String] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let appName, !appName.isEmpty else { continue }

            let rawTitle = (window[kCGWindowName as String] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (rawTitle?.isEmpty == false) ? rawTitle : nil
            return TopWindow(pid: pid, appName: appName, title: title, bounds: cgRect)
        }
        return nil
    }

    static func screenName(containing frame: CGRect) -> String {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
        return screen?.localizedName ?? "Unknown display"
    }

    /// Reads the focused window title through the Accessibility API. Returns
    /// nil when access is not granted or the app exposes no title, without
    /// prompting for a new permission just to fill in metadata.
    static func focusedWindowTitle(for processIdentifier: pid_t) -> String? {
        guard processIdentifier > 0, AXIsProcessTrusted() else { return nil }

        let application = AXUIElementCreateApplication(processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application,
                                            kAXFocusedWindowAttribute as CFString,
                                            &value) == .success,
              let window = value
        else { return nil }

        var titleValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement,
                                            kAXTitleAttribute as CFString,
                                            &titleValue) == .success,
              let title = titleValue as? String
        else { return nil }

        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Returns the frontmost on-screen window of the given process, normalized
    /// to the captured screen with a bottom-left origin. Uses the window
    /// server, so it works without Accessibility access.
    static func focusedWindowFrame(for processIdentifier: pid_t,
                                   screenBounds: CGRect) -> CGRect? {
        if let frame = windowServerWindowFrame(for: processIdentifier,
                                                screenBounds: screenBounds) {
            return frame
        }
        return accessibilityWindowFrame(for: processIdentifier, screenBounds: screenBounds)
    }

    private static func windowServerWindowFrame(for processIdentifier: pid_t,
                                                screenBounds: CGRect) -> CGRect? {
        guard processIdentifier > 0,
              screenBounds.width > 0,
              screenBounds.height > 0,
              let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID
              ) as? [[String: Any]]
        else { return nil }

        for window in windows {
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  pid == processIdentifier,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let cgRect = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { continue }
            return normalize(cgRect, fromQuartz: true, screenBounds: screenBounds)
        }
        return nil
    }

    /// Some full-screen or cross-Space windows are missing from the window
    /// server list even though Accessibility still knows their frame.
    private static func accessibilityWindowFrame(for processIdentifier: pid_t,
                                                 screenBounds: CGRect) -> CGRect? {
        guard processIdentifier > 0, AXIsProcessTrusted() else { return nil }

        let application = AXUIElementCreateApplication(processIdentifier)
        var windowValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application,
                                            kAXFocusedWindowAttribute as CFString,
                                            &windowValue) == .success,
              let windowValue
        else { return nil }

        let window = windowValue as! AXUIElement
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window,
                                            kAXPositionAttribute as CFString,
                                            &positionValue) == .success,
              AXUIElementCopyAttributeValue(window,
                                            kAXSizeAttribute as CFString,
                                            &sizeValue) == .success,
              let positionValue, let sizeValue
        else { return nil }

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        else { return nil }

        let rect = CGRect(origin: origin, size: size)
        return normalize(rect, fromQuartz: true, screenBounds: screenBounds)
    }

    private static func normalize(_ rect: CGRect,
                                  fromQuartz: Bool,
                                  screenBounds: CGRect) -> CGRect? {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screenBounds.height
        let appKitRect = fromQuartz
            ? CGRect(x: rect.minX,
                     y: primaryHeight - rect.maxY,
                     width: rect.width,
                     height: rect.height)
            : rect
        let normalized = CGRect(
            x: (appKitRect.minX - screenBounds.minX) / screenBounds.width,
            y: (appKitRect.minY - screenBounds.minY) / screenBounds.height,
            width: appKitRect.width / screenBounds.width,
            height: appKitRect.height / screenBounds.height
        )
        let clamped = normalized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        return clamped.isNull || clamped.isEmpty ? nil : clamped
    }

    // MARK: - Screen Recording permission

    private static let didRequestScreenRecordingKey = "didRequestScreenRecordingAccess"

    /// Prompts at most once per app installation. Throws when the user has
    /// already been asked (denied, or granted but not yet relaunched) so the
    /// save shows an actionable card instead of another system alert.
    private static func requestScreenRecordingAccess() throws {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: didRequestScreenRecordingKey) else {
            throw CaptureError.screenRecordingPermissionDenied
        }
        defaults.set(true, forKey: didRequestScreenRecordingKey)

        NSApp.activate(ignoringOtherApps: true)
        guard CGRequestScreenCaptureAccess() else {
            throw CaptureError.screenRecordingPermissionDenied
        }
    }

    /// Opens the Screen Recording pane in System Settings so the user can
    /// grant access. Changes require relaunching OverlayDrawing.
    static func openScreenRecordingSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// Relaunches the app so a newly granted Screen Recording permission takes
    /// effect without the user hunting for the bundle in Finder.
    static func relaunchApplication() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL,
                                           configuration: configuration) { _, _ in
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }

    // MARK: - Errors

    enum CaptureError: LocalizedError {
        case invalidScreenFrame
        case captureUnavailable
        case screenRecordingPermissionDenied
        case screenRecordingPermissionNeedsRelaunch

        var errorDescription: String? {
            switch self {
            case .invalidScreenFrame:
                return "The overlay window has no usable screen area."
            case .captureUnavailable:
                return "The screen could not be captured. Check Screen Recording access in System Settings → Privacy & Security, then try again. No note was saved."
            case .screenRecordingPermissionDenied:
                return "OverlayDrawing is not allowed to record the screen. In System Settings → Privacy & Security → Screen Recording, turn on OverlayDrawing, then relaunch the app. No note was saved."
            case .screenRecordingPermissionNeedsRelaunch:
                return "Screen Recording is enabled. Relaunch OverlayDrawing to apply it, then save again. No note was saved."
            }
        }
    }
}
