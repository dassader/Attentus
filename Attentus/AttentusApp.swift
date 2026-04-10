
import AppKit
import SwiftUI
import SwiftData

private enum AppActionCommand {
    static let startRecordingTitle = "Start Recording"
    static let stopRecordingTitle = "Stop Recording"
    static let historyTitle = "History"
    static let settingsTitle = "Settings"
    static let permissionsTitle = "Permissions"
}

private enum MenuBarIcon {
    static let recordingTint = NSColor(
        srgbRed: 0.67,
        green: 0.16,
        blue: 0.17,
        alpha: 1
    )

    static let image: NSImage = {
        let image = NSImage(named: NSImage.Name("SVG Icon")) ?? NSImage()
        image.isTemplate = true
        image.size = NSSize(width: 21, height: 21)
        return image
    }()
}

@main
struct AttentusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let appPanels: AppPanelsCoordinator

    @StateObject private var recordingController: RecordingController
    @StateObject private var historyPanelState: HistoryPanelState
    @StateObject private var modifierKeys = ModifierKeyObserver()
    @StateObject private var preflight = AppPreflightViewModel()

    @MainActor
    init() {
        let historyPanelState = HistoryPanelState()

        do {
            let container = try AttentusModelContainerFactory.make()
            _recordingController = StateObject(wrappedValue: RecordingController(modelContext: container.mainContext))
            _historyPanelState = StateObject(wrappedValue: historyPanelState)
            appPanels = AppPanelsCoordinator(
                modelContainer: container,
                historyPanelState: historyPanelState
            )
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }

    var body: some Scene {
        let _ = configureAppDelegate()

        menuBarScene
    }

    private var menuBarScene: some Scene {
        MenuBarExtra {
            menuBarMenuContent
        } label: {
            menuBarLabel
        }
        .menuBarExtraStyle(.menu)
        .commands {
            actionCommands
        }
    }

    private func configureAppDelegate() {
        appDelegate.prepareToQuit = {
            await recordingController.prepareForQuit()
        }
        appDelegate.isRecordingActive = {
            recordingController.isRecording
        }
        appDelegate.performInitialLaunch = {
            await preflight.runPreflightIfNeeded()

            if preflight.guidedSetupItems.isEmpty {
                showHistoryPanel()
            } else {
                showSetupPanel()
            }
        }
        appDelegate.handleDidBecomeActive = {
            await preflight.handleAppDidBecomeActive()
            transitionFromSetupToHistoryIfNeeded()
        }
    }

    private func showHistoryPanel() {
        appPanels.showHistory(
            recordingController: recordingController,
            historyPanelState: historyPanelState
        )
    }

    private func showSettingsPanel() {
        appPanels.showSettings(
            preflight: preflight,
            recordingController: recordingController
        )
    }

    private func showSetupPanel() {
        appPanels.showSetup(
            preflight: preflight,
            recordingController: recordingController,
            onAllRequirementsSatisfied: { transitionFromSetupToHistoryIfNeeded() }
        )
    }

    private func showPermissionsPanel() {
        showSetupPanel()
    }

    private func transitionFromSetupToHistoryIfNeeded() {
        appPanels.transitionFromSetupToHistoryIfNeeded(
            preflight: preflight,
            recordingController: recordingController,
            historyPanelState: historyPanelState
        )
    }

    @ViewBuilder
    private var menuBarMenuContent: some View {
        if recordingController.isRecording {
            Button {
                Task {
                    await recordingController.stopRecording()
                }
            } label: {
                Label("Stop", systemImage: "stop.circle")
            }
            .disabled(recordingController.isBusy)

            Button {
                if recordingController.isLiveTranscriptPanelVisible {
                    recordingController.hideLiveTranscriptPanel()
                } else {
                    recordingController.showLiveTranscriptPanel()
                }
            } label: {
                Label(
                    recordingController.isLiveTranscriptPanelVisible ? "Hide live transcript" : "Show live transcript",
                    systemImage: recordingController.isLiveTranscriptPanelVisible ? "captions.bubble.fill" : "captions.bubble"
                )
            }
        } else {
            Button {
                Task {
                    await recordingController.startRecording()
                }
            } label: {
                Label("Record", systemImage: "record.circle")
            }
            .disabled(!canStartRecording)
        }

        Divider()

        Button {
            showHistoryPanel()
        } label: {
            Label("History", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90")
        }

        Button {
            showSettingsPanel()
        } label: {
            Label(settingsMenuTitle, systemImage: settingsMenuSystemImage)
        }

        if showsPermissionsMenuItem {
            Button {
                showPermissionsPanel()
            } label: {
                Label("Permissions", systemImage: "lock.shield")
            }
        }

        if modifierKeys.isOptionPressed {
            Divider()

            Button {
                recordingController.importSystemAudioRecording()
            } label: {
                Label("Import", systemImage: "square.and.arrow.down")
            }
            .disabled(!canImportRecording)
        }

        Divider()

        Button {
            appDelegate.requestQuit()
        } label: {
            Label("Quit", systemImage: "power")
        }
        .keyboardShortcut("q")
    }

    private var menuBarLabel: some View {
        HStack(spacing: 6) {
            if recordingController.isRecording {
                Text(recordingDurationText)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }

            ZStack(alignment: .bottomTrailing) {
                Image(nsImage: MenuBarIcon.image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 21, height: 21)

                if recordingController.isRecording {
                    Circle()
                        .fill(Color(nsColor: MenuBarIcon.recordingTint))
                        .frame(width: 8, height: 8)
                        .overlay(
                            Circle()
                                .stroke(.black.opacity(0.16), lineWidth: 1)
                        )
                }
            }
        }
        .accessibilityLabel(recordingController.isRecording ? "Attentus recording \(recordingDurationText)" : "Attentus")
    }

    @CommandsBuilder
    private var actionCommands: some Commands {
        CommandGroup(replacing: .newItem) { }
        CommandGroup(replacing: .appTermination) { }

        CommandMenu("Action") {
            Button(AppActionCommand.historyTitle) {
                showHistoryPanel()
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])

            Button(AppActionCommand.settingsTitle) {
                showSettingsPanel()
            }
            .keyboardShortcut(",", modifiers: [.command])

            if showsPermissionsMenuItem {
                Button(AppActionCommand.permissionsTitle) {
                    showPermissionsPanel()
                }
            }

            Divider()

            Button(AppActionCommand.startRecordingTitle) {
                Task {
                    await recordingController.startRecording()
                }
            }
            .disabled(!canStartRecording)
            .keyboardShortcut("r", modifiers: [.command, .shift])

            Button(AppActionCommand.stopRecordingTitle) {
                Task {
                    await recordingController.stopRecording()
                }
            }
            .disabled(!recordingController.isRecording || recordingController.isBusy)
            .keyboardShortcut("s", modifiers: [.command, .shift])
        }
    }

    private var recordingDurationText: String {
        formatDuration(recordingController.elapsedTime)
    }

    private var settingsMenuTitle: String {
        switch preflight.screen {
        case .dashboard:
            return "Settings"
        case .checking, .setup:
            return "Setup"
        }
    }

    private var settingsMenuSystemImage: String {
        switch preflight.screen {
        case .dashboard:
            return "gearshape"
        case .checking, .setup:
            return "slider.horizontal.3"
        }
    }

    private var showsPermissionsMenuItem: Bool {
        preflight.screen != .dashboard || preflight.hasPendingBlockingSetupItems
    }

    private var canStartRecording: Bool {
        preflight.isFullyReady && !recordingController.isRecording && !recordingController.isBusy
    }

    private var canImportRecording: Bool {
        !recordingController.isRecording &&
        !recordingController.isBusy &&
        recordingController.recognizingSessionID == nil
    }
}
