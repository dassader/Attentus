import AppKit
import SwiftUI

private enum RecordingSilencePromptLayout {
    static let title = "Continue audio capture?"
    static let messageWidth = CGFloat(276)
    static let fallbackWidth = CGFloat(320)
    static let fallbackHeight = CGFloat(214)
    static let screenInsets = FloatingPanelScreenInsets(horizontal: 16, top: 16, bottom: 16)
}

@MainActor
final class RecordingSilencePromptController {
    var onContinue: (() -> Void)?
    var onStop: (() -> Void)?

    private let panelController = FloatingPanelController(
        configuration: FloatingPanelConfiguration(
            initialSize: NSSize(
                width: RecordingSilencePromptLayout.fallbackWidth,
                height: RecordingSilencePromptLayout.fallbackHeight
            ),
            minimumSize: NSSize(
                width: RecordingSilencePromptLayout.fallbackWidth,
                height: RecordingSilencePromptLayout.fallbackHeight
            ),
            screenInsets: RecordingSilencePromptLayout.screenInsets,
            resizeBehavior: .contentHeight,
            chromeStyle: .nativeTitleBar,
            placement: .centered,
            level: .modalPanel,
            becomesKeyOnlyIfNeeded: false,
            isMovableByWindowBackground: false
        ),
        titlebarState: FloatingPanelTitlebarState(title: RecordingSilencePromptLayout.title)
    )

    init() {
        panelController.onCloseRequest = { [weak self] in
            self?.continueRecording()
        }
    }

    func show(silenceSince: Date) {
        panelController.show(
            rootView: AnyView(
                RecordingSilencePromptView(
                    silenceSince: silenceSince,
                    onContinue: { [weak self] in
                        self?.continueRecording()
                    },
                    onStop: { [weak self] in
                        self?.stopRecording()
                    }
                )
            )
        )
    }

    func hide() {
        panelController.hide()
    }

    private func continueRecording() {
        panelController.hide()
        onContinue?()
    }

    private func stopRecording() {
        panelController.hide()
        onStop?()
    }
}

private struct RecordingSilencePromptView: View {
    let silenceSince: Date
    let onContinue: () -> Void
    let onStop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(messageText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: RecordingSilencePromptLayout.messageWidth, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                HistoryKeyboardKeyLabel(title: "Esc", systemImage: "escape")

                Text("to keep recording")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)

            HStack(spacing: 12) {
                Button(action: onContinue) {
                    Label("Keep recording", systemImage: "play.circle.fill")
                }
                .buttonStyle(.bordered)
                .tint(.blue)
                .keyboardShortcut(.defaultAction)

                Button(action: onStop) {
                    Label("Stop recording", systemImage: "stop.circle.fill")
                }
                .buttonStyle(.bordered)
                .tint(.red)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .background(.regularMaterial)
        .background(Color.clear)
        .fixedSize(horizontal: true, vertical: true)
        .onExitCommand(perform: onContinue)
    }

    private var messageText: String {
        "No speech has been detected since \(silenceSince.formatted(date: .omitted, time: .shortened)). Would you like to stop the capture, or keep it running in case more audio is still coming?"
    }
}
