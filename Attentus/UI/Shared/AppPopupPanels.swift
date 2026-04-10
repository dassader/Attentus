import AppKit
import SwiftData
import SwiftUI

private enum AppPanelScreenInsets {
    static let standard = FloatingPanelScreenInsets(horizontal: 18, top: 6, bottom: 18)
}

private enum HistoryPanelLayout {
    static let initialSize = NSSize(width: 760, height: 720)
    static let minimumSize = NSSize(width: 760, height: 520)
}

private enum SetupPanelLayout {
    static let initialSize = NSSize(width: 544, height: 440)
    static let minimumSize = NSSize(width: 544, height: 220)
}

private enum SettingsPanelWindowLayout {
    static let initialSize = NSSize(width: 620, height: 560)
    static let minimumSize = NSSize(width: 620, height: 260)
}

@MainActor
final class HistoryPanelController {
    private let panelController: FloatingPanelController

    init(onHide: (() -> Void)? = nil) {
        panelController = FloatingPanelController(
            configuration: FloatingPanelConfiguration(
                initialSize: HistoryPanelLayout.initialSize,
                minimumSize: HistoryPanelLayout.minimumSize,
                screenInsets: AppPanelScreenInsets.standard,
                resizeBehavior: .freeform,
                chromeStyle: .nativeTitleBar,
                placement: .centered
            ),
            titlebarState: FloatingPanelTitlebarState(title: "History")
        )
        panelController.onHide = onHide
    }

    func show(rootView: AnyView) {
        panelController.show(rootView: rootView)
    }

    func hide() {
        panelController.hide()
    }

    func updateTitlebarSummary(_ text: String?) {
        panelController.updateTrailingText(text)
    }
}

@MainActor
final class SettingsPanelController {
    private let panelController = FloatingPanelController(
        configuration: FloatingPanelConfiguration(
            initialSize: SettingsPanelWindowLayout.initialSize,
            minimumSize: SettingsPanelWindowLayout.minimumSize,
            screenInsets: AppPanelScreenInsets.standard,
            resizeBehavior: .verticalOnly,
            chromeStyle: .nativeTitleBar,
            placement: .centered
        ),
        titlebarState: FloatingPanelTitlebarState(title: "Settings")
    )

    func show(rootView: AnyView) {
        panelController.show(rootView: rootView)
    }

    func hide() {
        panelController.hide()
    }
}

@MainActor
final class SetupPanelController {
    private let panelController = FloatingPanelController(
        configuration: FloatingPanelConfiguration(
            initialSize: SetupPanelLayout.initialSize,
            minimumSize: SetupPanelLayout.minimumSize,
            screenInsets: AppPanelScreenInsets.standard,
            resizeBehavior: .contentHeight,
            chromeStyle: .nativeTitleBar,
            placement: .centered
        ),
        titlebarState: FloatingPanelTitlebarState(title: "Permissions")
    )

    func show(
        preflight: AppPreflightViewModel,
        recordingController: RecordingController,
        modelContainer: ModelContainer,
        onAllRequirementsSatisfied: @escaping () -> Void
    ) {
        let rootView = AnyView(
            PermissionsPanelView(
                preflight: preflight,
                onAllRequirementsSatisfied: onAllRequirementsSatisfied
            )
            .environmentObject(recordingController)
            .modelContainer(modelContainer)
        )
        panelController.show(rootView: rootView)
    }

    func hide() {
        panelController.hide()
    }

    var isVisible: Bool {
        panelController.isVisible
    }
}
