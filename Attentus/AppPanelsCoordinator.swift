import SwiftData
import SwiftUI

@MainActor
final class AppPanelsCoordinator {
    private let modelContainer: ModelContainer
    private let historyPanelController: HistoryPanelController
    private let settingsPanelController = SettingsPanelController()
    private let setupPanelController = SetupPanelController()

    init(modelContainer: ModelContainer, historyPanelState: HistoryPanelState) {
        self.modelContainer = modelContainer
        historyPanelController = HistoryPanelController(
            onHide: { historyPanelState.resetSelection() }
        )
    }

    func showHistory(
        recordingController: RecordingController,
        historyPanelState: HistoryPanelState
    ) {
        settingsPanelController.hide()
        setupPanelController.hide()
        historyPanelController.show(
            rootView: historyRootView(
                recordingController: recordingController,
                historyPanelState: historyPanelState
            )
        )
    }

    func showSettings(
        preflight: AppPreflightViewModel,
        recordingController: RecordingController
    ) {
        historyPanelController.hide()
        setupPanelController.hide()
        settingsPanelController.show(
            rootView: settingsRootView(
                preflight: preflight,
                recordingController: recordingController
            )
        )
    }

    func showSetup(
        preflight: AppPreflightViewModel,
        recordingController: RecordingController,
        onAllRequirementsSatisfied: @escaping () -> Void
    ) {
        historyPanelController.hide()
        settingsPanelController.hide()
        setupPanelController.show(
            preflight: preflight,
            recordingController: recordingController,
            modelContainer: modelContainer,
            onAllRequirementsSatisfied: onAllRequirementsSatisfied
        )
    }

    func transitionFromSetupToHistoryIfNeeded(
        preflight: AppPreflightViewModel,
        recordingController: RecordingController,
        historyPanelState: HistoryPanelState
    ) {
        guard setupPanelController.isVisible, preflight.guidedSetupItems.isEmpty else { return }
        showHistory(
            recordingController: recordingController,
            historyPanelState: historyPanelState
        )
    }

    private func historyRootView(
        recordingController: RecordingController,
        historyPanelState: HistoryPanelState
    ) -> AnyView {
        AnyView(
            HistoryPanelView(
                panelState: historyPanelState,
                onSummaryChange: { [weak self] in
                    self?.historyPanelController.updateTitlebarSummary($0)
                }
            )
            .environmentObject(recordingController)
            .modelContainer(modelContainer)
        )
    }

    private func settingsRootView(
        preflight: AppPreflightViewModel,
        recordingController: RecordingController
    ) -> AnyView {
        AnyView(
            SettingsPanelView(preflight: preflight)
                .environmentObject(recordingController)
                .modelContainer(modelContainer)
        )
    }
}
