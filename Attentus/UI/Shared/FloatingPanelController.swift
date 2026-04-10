import AppKit
import SwiftUI

struct FloatingPanelScreenInsets {
    let horizontal: CGFloat
    let top: CGFloat
    let bottom: CGFloat
}

enum FloatingPanelResizeBehavior {
    case fixed
    case verticalOnly
    case freeform
    case contentHeight
}

enum FloatingPanelChromeStyle {
    case nativeTitleBar
}

enum FloatingPanelPlacement {
    case topRight
    case centered
}

struct FloatingPanelTitlebarState {
    var title: String
    var trailingText: String?

    init(title: String, trailingText: String? = nil) {
        self.title = title
        self.trailingText = trailingText
    }
}

struct FloatingPanelConfiguration {
    let initialSize: NSSize
    let minimumSize: NSSize
    let screenInsets: FloatingPanelScreenInsets
    let resizeBehavior: FloatingPanelResizeBehavior
    let chromeStyle: FloatingPanelChromeStyle
    let placement: FloatingPanelPlacement
    let level: NSWindow.Level
    let becomesKeyOnlyIfNeeded: Bool
    let isMovableByWindowBackground: Bool
    let activatesAppOnShow: Bool

    init(
        initialSize: NSSize,
        minimumSize: NSSize,
        screenInsets: FloatingPanelScreenInsets,
        resizeBehavior: FloatingPanelResizeBehavior = .freeform,
        chromeStyle: FloatingPanelChromeStyle = .nativeTitleBar,
        placement: FloatingPanelPlacement = .topRight,
        level: NSWindow.Level = .floating,
        becomesKeyOnlyIfNeeded: Bool = true,
        isMovableByWindowBackground: Bool = true,
        activatesAppOnShow: Bool = true
    ) {
        self.initialSize = initialSize
        self.minimumSize = minimumSize
        self.screenInsets = screenInsets
        self.resizeBehavior = resizeBehavior
        self.chromeStyle = chromeStyle
        self.placement = placement
        self.level = level
        self.becomesKeyOnlyIfNeeded = becomesKeyOnlyIfNeeded
        self.isMovableByWindowBackground = isMovableByWindowBackground
        self.activatesAppOnShow = activatesAppOnShow
    }
}

private final class FloatingPanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingPanelController: NSObject, NSWindowDelegate {
    var onHide: (() -> Void)?
    var onCloseRequest: (() -> Void)?

    private let configuration: FloatingPanelConfiguration
    private var titlebarState: FloatingPanelTitlebarState
    private var panel: FloatingPanelWindow?
    private weak var centeredTitleLabel: NSTextField?
    private weak var trailingTitleLabel: NSTextField?

    init(
        configuration: FloatingPanelConfiguration,
        titlebarState: FloatingPanelTitlebarState
    ) {
        self.configuration = configuration
        self.titlebarState = titlebarState
    }

    func show(rootView: AnyView) {
        let panel = panel ?? makePanel()
        updateTitlebarChrome(in: panel)
        updateRootView(of: panel, rootView: rootView)
        position(panel, isInitialPresentation: !panel.isVisible)

        if configuration.activatesAppOnShow {
            NSApplication.shared.activate(ignoringOtherApps: true)
        }

        panel.orderFrontRegardless()
        panel.makeKey()
    }

    func hide() {
        guard panel?.isVisible == true else { return }
        onHide?()
        panel?.orderOut(nil)
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func updateTitlebar(_ state: FloatingPanelTitlebarState) {
        titlebarState = state
        guard let panel else { return }
        updateTitlebarChrome(in: panel)
    }

    func updateTrailingText(_ text: String?) {
        titlebarState.trailingText = text
        guard let panel else { return }
        installTrailingTitle(in: panel)
    }

    func windowDidMove(_ notification: Notification) {
        guard let panel = notification.object as? NSPanel else { return }
        guard configuration.resizeBehavior != .contentHeight else { return }
        constrain(panel)
    }

    func windowDidResize(_ notification: Notification) {
        guard let panel = notification.object as? NSPanel else { return }
        if configuration.resizeBehavior == .contentHeight {
            if configuration.placement == .centered {
                center(panel)
            }
            return
        }
        constrain(panel)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let onCloseRequest {
            onCloseRequest()
        } else {
            hide()
        }
        return false
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard let panel = sender as? NSPanel, let screen = targetScreen(for: panel) else { return frameSize }

        let visibleFrame = screen.visibleFrame
        let minimumFrameSize = windowFrameSize(forContentSize: configuration.minimumSize, in: panel)
        let initialFrameSize = windowFrameSize(forContentSize: configuration.initialSize, in: panel)
        let availableWidth = max(
            visibleFrame.width - (configuration.screenInsets.horizontal * 2),
            minimumFrameSize.width
        )
        let availableHeight = max(
            visibleFrame.height - configuration.screenInsets.top - configuration.screenInsets.bottom,
            minimumFrameSize.height
        )

        let clampedHeight = min(max(frameSize.height, minimumFrameSize.height), availableHeight)
        let clampedWidth = min(max(frameSize.width, minimumFrameSize.width), availableWidth)

        switch configuration.resizeBehavior {
        case .fixed:
            return initialFrameSize
        case .verticalOnly:
            return NSSize(width: initialFrameSize.width, height: clampedHeight)
        case .contentHeight:
            return panel.frame.size
        case .freeform:
            return NSSize(width: clampedWidth, height: clampedHeight)
        }
    }

    private func makePanel() -> FloatingPanelWindow {
        let panel = FloatingPanelWindow(
            contentRect: NSRect(origin: .zero, size: configuration.initialSize),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        panel.delegate = self
        panel.level = configuration.level
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = configuration.becomesKeyOnlyIfNeeded
        panel.animationBehavior = .utilityWindow
        panel.isReleasedWhenClosed = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.isMovableByWindowBackground = configuration.isMovableByWindowBackground
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.title = titlebarState.title
        panel.minSize = windowFrameSize(forContentSize: configuration.minimumSize, in: panel)
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        installCenteredTitle(in: panel)
        installTrailingTitle(in: panel)

        if configuration.resizeBehavior == .fixed {
            panel.maxSize = windowFrameSize(forContentSize: configuration.initialSize, in: panel)
        }

        self.panel = panel
        return panel
    }

    private func updateRootView(of panel: NSPanel, rootView: AnyView) {
        if let hostingController = panel.contentViewController as? NSHostingController<AnyView> {
            hostingController.rootView = rootView
            configureSizing(for: hostingController)
        } else {
            let hostingController = NSHostingController(rootView: rootView)
            panel.contentViewController = hostingController
            configureSizing(for: hostingController)
        }
    }

    private func configureSizing(for hostingController: NSHostingController<AnyView>) {
        if #available(macOS 13.0, *) {
            hostingController.sizingOptions = configuration.resizeBehavior == .contentHeight ? [.preferredContentSize] : []
        }
    }

    private func updateTitlebarChrome(in panel: NSPanel) {
        panel.title = titlebarState.title
        guard configuration.chromeStyle == .nativeTitleBar else { return }
        installCenteredTitle(in: panel)
        installTrailingTitle(in: panel)
    }

    private func position(_ panel: NSPanel, isInitialPresentation: Bool) {
        guard let screen = targetScreen(for: panel) else { return }

        let visibleFrame = screen.visibleFrame
        let minimumFrameSize = windowFrameSize(forContentSize: configuration.minimumSize, in: panel)
        let initialFrameSize = windowFrameSize(forContentSize: configuration.initialSize, in: panel)
        let availableWidth = max(
            visibleFrame.width - (configuration.screenInsets.horizontal * 2),
            320
        )
        let availableHeight = max(
            visibleFrame.height - configuration.screenInsets.top - configuration.screenInsets.bottom,
            220
        )

        var frame = panel.frame
        switch configuration.resizeBehavior {
        case .fixed:
            frame.size = initialFrameSize
        case .verticalOnly:
            frame.size = NSSize(
                width: min(initialFrameSize.width, availableWidth),
                height: min(max(frame.size.height, minimumFrameSize.height), availableHeight)
            )
        case .contentHeight:
            frame.size = NSSize(
                width: min(initialFrameSize.width, availableWidth),
                height: min(max(frame.size.height, minimumFrameSize.height), availableHeight)
            )
        case .freeform:
            frame.size = NSSize(
                width: min(max(frame.size.width, minimumFrameSize.width), availableWidth),
                height: min(max(frame.size.height, minimumFrameSize.height), availableHeight)
            )
        }

        if configuration.placement == .centered {
            frame.origin = NSPoint(
                x: visibleFrame.midX - (frame.size.width / 2),
                y: visibleFrame.midY - (frame.size.height / 2)
            )
        } else if isInitialPresentation {
            frame.origin = NSPoint(
                x: visibleFrame.maxX - frame.size.width - configuration.screenInsets.horizontal,
                y: visibleFrame.maxY - frame.size.height - configuration.screenInsets.top
            )
        }

        panel.setFrame(frame, display: false)
        if configuration.resizeBehavior != .contentHeight {
            constrain(panel)
        }
    }

    private func center(_ panel: NSPanel) {
        guard let screen = targetScreen(for: panel) else { return }

        let visibleFrame = screen.visibleFrame
        var frame = panel.frame
        frame.origin = NSPoint(
            x: visibleFrame.midX - (frame.size.width / 2),
            y: visibleFrame.midY - (frame.size.height / 2)
        )
        panel.setFrame(frame, display: false, animate: false)
    }

    private func constrain(_ panel: NSPanel) {
        guard let screen = targetScreen(for: panel) else { return }

        let visibleFrame = screen.visibleFrame
        let minimumFrameSize = windowFrameSize(forContentSize: configuration.minimumSize, in: panel)
        let initialFrameSize = windowFrameSize(forContentSize: configuration.initialSize, in: panel)
        let availableWidth = max(
            visibleFrame.width - (configuration.screenInsets.horizontal * 2),
            320
        )
        let availableHeight = max(
            visibleFrame.height - configuration.screenInsets.top - configuration.screenInsets.bottom,
            220
        )

        var frame = panel.frame
        switch configuration.resizeBehavior {
        case .fixed:
            frame.size = initialFrameSize
        case .verticalOnly:
            frame.size.width = min(initialFrameSize.width, availableWidth)
            frame.size.height = min(max(frame.size.height, minimumFrameSize.height), availableHeight)
        case .contentHeight:
            frame.size.width = min(initialFrameSize.width, availableWidth)
            frame.size.height = min(max(frame.size.height, minimumFrameSize.height), availableHeight)
        case .freeform:
            frame.size.width = min(max(frame.size.width, minimumFrameSize.width), availableWidth)
            frame.size.height = min(max(frame.size.height, minimumFrameSize.height), availableHeight)
        }

        let minX = visibleFrame.minX + configuration.screenInsets.horizontal
        let maxX = visibleFrame.maxX - frame.size.width - configuration.screenInsets.horizontal
        let minY = visibleFrame.minY + configuration.screenInsets.bottom
        let maxY = visibleFrame.maxY - frame.size.height - configuration.screenInsets.top

        frame.origin.x = min(max(frame.origin.x, minX), maxX)
        frame.origin.y = min(max(frame.origin.y, minY), maxY)

        panel.setFrame(frame, display: false, animate: false)
    }

    private func targetScreen(for panel: NSPanel) -> NSScreen? {
        panel.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func installCenteredTitle(in panel: NSPanel) {
        if let centeredTitleLabel {
            centeredTitleLabel.stringValue = titlebarState.title
            return
        }

        guard
            let closeButton = panel.standardWindowButton(.closeButton),
            let titlebarView = closeButton.superview
        else {
            return
        }

        let titleLabel = NSTextField(labelWithString: titlebarState.title)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.backgroundColor = .clear
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        titlebarView.addSubview(titleLabel)
        NSLayoutConstraint.activate([
            titleLabel.centerXAnchor.constraint(equalTo: titlebarView.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: closeButton.trailingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: titlebarView.trailingAnchor, constant: -16)
        ])

        centeredTitleLabel = titleLabel
    }

    private func installTrailingTitle(in panel: NSPanel) {
        guard
            let closeButton = panel.standardWindowButton(.closeButton),
            let titlebarView = closeButton.superview
        else {
            return
        }

        if let trailingTitleLabel {
            trailingTitleLabel.stringValue = titlebarState.trailingText ?? ""
            trailingTitleLabel.isHidden = titlebarState.trailingText == nil
            return
        }

        let trailingLabel = NSTextField(labelWithString: titlebarState.trailingText ?? "")
        trailingLabel.translatesAutoresizingMaskIntoConstraints = false
        trailingLabel.alignment = .right
        trailingLabel.lineBreakMode = .byTruncatingTail
        trailingLabel.font = .systemFont(ofSize: 12, weight: .medium)
        trailingLabel.textColor = .secondaryLabelColor
        trailingLabel.backgroundColor = .clear
        trailingLabel.isHidden = titlebarState.trailingText == nil
        trailingLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        titlebarView.addSubview(trailingLabel)
        NSLayoutConstraint.activate([
            trailingLabel.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            trailingLabel.trailingAnchor.constraint(equalTo: titlebarView.trailingAnchor, constant: -16),
            trailingLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titlebarView.centerXAnchor, constant: 80)
        ])

        trailingTitleLabel = trailingLabel
    }

    private func windowFrameSize(forContentSize contentSize: NSSize, in panel: NSWindow) -> NSSize {
        panel.frameRect(forContentRect: NSRect(origin: .zero, size: contentSize)).size
    }

    private var styleMask: NSWindow.StyleMask {
        var styleMask: NSWindow.StyleMask = [.titled, .closable]
        styleMask.insert(.fullSizeContentView)
        if configuration.resizeBehavior == .verticalOnly ||
            configuration.resizeBehavior == .freeform {
            styleMask.insert(.resizable)
        }
        return styleMask
    }
}
