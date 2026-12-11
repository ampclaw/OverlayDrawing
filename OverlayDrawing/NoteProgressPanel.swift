import AppKit

/// Small floating panel that reports Save Note progress. It never blocks the
/// drawing UI; only the capture step touches window ordering.
@MainActor
final class NoteProgressPanel: NSPanel {

    private let spinner = NSProgressIndicator()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let actionButton = NSButton()
    private let secondaryButton = NSButton()
    private let dismissButton = NSButton()

    private var retryHandler: (() -> Void)?
    private var failureAction: (() -> Void)?
    private var secondaryAction: (() -> Void)?
    private var revealURL: URL?
    private var autoDismiss: DispatchWorkItem?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 148),
                   styleMask: [.titled, .closable, .utilityWindow],
                   backing: .buffered,
                   defer: false)
        title = "Save Note"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 4)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        becomesKeyOnlyIfNeeded = true

        buildContent()
    }

    override var canBecomeKey: Bool { true }

    // MARK: - UI

    private func buildContent() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 148))

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.frame = NSRect(x: 18, y: 108, width: 16, height: 16)
        spinner.isDisplayedWhenStopped = false
        container.addSubview(spinner)

        titleLabel.frame = NSRect(x: 42, y: 104, width: 400, height: 20)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        container.addSubview(titleLabel)

        detailLabel.frame = NSRect(x: 18, y: 52, width: 424, height: 52)
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byWordWrapping
        detailLabel.maximumNumberOfLines = 4
        container.addSubview(detailLabel)

        actionButton.bezelStyle = .rounded
        actionButton.target = self
        actionButton.action = #selector(performAction)
        actionButton.frame = NSRect(x: 316, y: 14, width: 126, height: 26)
        actionButton.isHidden = true
        container.addSubview(actionButton)

        secondaryButton.bezelStyle = .rounded
        secondaryButton.target = self
        secondaryButton.action = #selector(performSecondaryAction)
        secondaryButton.frame = NSRect(x: 198, y: 14, width: 110, height: 26)
        secondaryButton.isHidden = true
        container.addSubview(secondaryButton)

        dismissButton.title = "Close"
        dismissButton.bezelStyle = .rounded
        dismissButton.target = self
        dismissButton.action = #selector(dismissPanel)
        dismissButton.frame = NSRect(x: 120, y: 14, width: 70, height: 26)
        dismissButton.isHidden = true
        container.addSubview(dismissButton)

        contentView = container
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
    }

    // MARK: - States

    func begin(status: String) {
        autoDismiss?.cancel()
        autoDismiss = nil
        retryHandler = nil
        failureAction = nil
        secondaryAction = nil
        revealURL = nil
        actionButton.isHidden = true
        secondaryButton.isHidden = true
        dismissButton.isHidden = true
        standardWindowButton(.closeButton)?.isEnabled = false

        spinner.isHidden = false
        spinner.startAnimation(nil)
        titleLabel.stringValue = status
        detailLabel.stringValue = ""
        positionNearActiveScreen()
        orderFrontRegardless()
    }

    func update(status: String, detail: String? = nil) {
        spinner.isHidden = false
        spinner.startAnimation(nil)
        titleLabel.stringValue = status
        detailLabel.stringValue = detail ?? ""
    }

    func succeed(url: URL) {
        autoDismiss?.cancel()
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        titleLabel.stringValue = "Note saved"
        detailLabel.stringValue = url.lastPathComponent
        revealURL = url
        retryHandler = nil
        failureAction = nil
        secondaryAction = nil
        actionButton.title = "Reveal in Finder"
        actionButton.isHidden = false
        secondaryButton.isHidden = true
        dismissButton.isHidden = false
        standardWindowButton(.closeButton)?.isEnabled = true

        let work = DispatchWorkItem { [weak self] in
            self?.orderOut(nil)
        }
        autoDismiss = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    func fail(message: String, retry: (() -> Void)?) {
        retryHandler = retry
        failureAction = nil
        secondaryAction = nil
        presentFailure(title: "Note not saved",
                       message: message,
                       actionTitle: retry == nil ? "Choose Folder…" : "Try Again")
    }

    /// Shows a failure whose primary action is not a simple retry, for example
    /// opening System Settings to grant Screen Recording access.
    func fail(title: String,
              message: String,
              actionTitle: String,
              action: @escaping () -> Void,
              secondaryTitle: String? = nil,
              secondaryAction: (() -> Void)? = nil) {
        retryHandler = nil
        failureAction = action
        self.secondaryAction = secondaryAction
        presentFailure(title: title,
                       message: message,
                       actionTitle: actionTitle,
                       secondaryTitle: secondaryTitle)
    }

    private func presentFailure(title: String,
                                message: String,
                                actionTitle: String,
                                secondaryTitle: String? = nil) {
        autoDismiss?.cancel()
        autoDismiss = nil
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        titleLabel.stringValue = title
        detailLabel.stringValue = message
        revealURL = nil
        actionButton.title = actionTitle
        actionButton.isHidden = false
        if let secondaryTitle {
            secondaryButton.title = secondaryTitle
            secondaryButton.isHidden = false
        } else {
            secondaryButton.isHidden = true
        }
        dismissButton.isHidden = false
        standardWindowButton(.closeButton)?.isEnabled = true
        positionNearActiveScreen()
        orderFrontRegardless()
    }

    @objc private func performAction() {
        if let revealURL {
            NSWorkspace.shared.activateFileViewerSelecting([revealURL])
            return
        }
        if let failureAction {
            failureAction()
            return
        }
        if let retryHandler {
            retryHandler()
        }
    }

    @objc private func performSecondaryAction() {
        secondaryAction?()
    }

    @objc func dismissPanel() {
        autoDismiss?.cancel()
        autoDismiss = nil
        orderOut(nil)
    }

    // MARK: - Placement

    private func positionNearActiveScreen() {
        let screen = NSScreen.screens.first(where: {
            NSMouseInRect(NSEvent.mouseLocation, $0.frame, false)
        }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            center()
            return
        }
        let originX = visible.midX - frame.width / 2
        let originY = visible.maxY - frame.height - 32
        setFrameOrigin(NSPoint(x: originX, y: originY))
    }
}
