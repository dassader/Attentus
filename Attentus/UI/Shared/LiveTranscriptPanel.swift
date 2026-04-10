import AppKit
import SwiftUI
import Translation

private enum LiveTranscriptPanelLayout {
    static let initialSize = NSSize(width: 560, height: 360)
    static let minimumSize = NSSize(width: 460, height: 300)
    static let screenInsets = FloatingPanelScreenInsets(horizontal: 18, top: 6, bottom: 18)
    static let contentHorizontalInset = CGFloat(16)
    static let contentTopInset = CGFloat(12)
    static let contentBottomInset = CGFloat(16)
    static let title = "Live transcription"
}

private enum TranscriptPreviewPanelLayout {
    static let initialSize = NSSize(width: 720, height: 520)
    static let minimumSize = NSSize(width: 560, height: 380)
    static let horizontalInset = CGFloat(16)
    static let topInset = CGFloat(12)
    static let bottomInset = CGFloat(16)
    static let screenInsets = FloatingPanelScreenInsets(horizontal: 16, top: 12, bottom: 16)
}

@MainActor
final class LiveTranscriptPanelController {
    private let panelController = FloatingPanelController(
        configuration: FloatingPanelConfiguration(
            initialSize: LiveTranscriptPanelLayout.initialSize,
            minimumSize: LiveTranscriptPanelLayout.minimumSize,
            screenInsets: LiveTranscriptPanelLayout.screenInsets,
            resizeBehavior: .freeform,
            chromeStyle: .nativeTitleBar,
            placement: .topRight
        ),
        titlebarState: FloatingPanelTitlebarState(title: LiveTranscriptPanelLayout.title)
    )
    var visibilityDidChange: ((Bool) -> Void)?

    init() {
        panelController.onHide = { [weak self] in
            self?.visibilityDidChange?(false)
        }
    }

    func show(with recordingController: RecordingController) {
        panelController.show(
            rootView: AnyView(LiveTranscriptPanelView(recordingController: recordingController))
        )
        visibilityDidChange?(true)
    }

    func hide() {
        panelController.hide()
    }
}

@MainActor
final class TranscriptPreviewPanelController {
    private let panelController = FloatingPanelController(
        configuration: FloatingPanelConfiguration(
            initialSize: TranscriptPreviewPanelLayout.initialSize,
            minimumSize: TranscriptPreviewPanelLayout.minimumSize,
            screenInsets: TranscriptPreviewPanelLayout.screenInsets,
            resizeBehavior: .freeform,
            chromeStyle: .nativeTitleBar,
            placement: .centered
        ),
        titlebarState: FloatingPanelTitlebarState(title: "")
    )

    func show(title: String, segments: [LiveTranscriptSegment]) {
        panelController.updateTitlebar(
            FloatingPanelTitlebarState(
                title: title,
                trailingText: summaryText(for: segments.count)
            )
        )
        panelController.show(
            rootView: AnyView(
                TranscriptPreviewPanelView(
                    title: title,
                    segments: segments
                )
            )
        )
    }

    func hide() {
        panelController.hide()
    }

    private func summaryText(for segmentCount: Int) -> String {
        if segmentCount == 1 {
            return "1 Replica"
        }

        return "\(segmentCount) Replicas"
    }
}

private struct LiveTranscriptPanelView: View {
    @ObservedObject var recordingController: RecordingController

    @AppStorage(AppSettingsKeys.liveTranscriptAutoScrollEnabled)
    private var isLiveTranscriptAutoScrollEnabled = AppSettingsDefaults.liveTranscriptAutoScrollEnabled

    var body: some View {
        let snapshot = recordingController.liveTranscriptSnapshot

        LiveTranscriptPanelBackground {
            TranscriptBrowserView(
                presentation: .embeddedPanel,
                title: LiveTranscriptPanelLayout.title,
                status: browserStatus(for: snapshot),
                segments: snapshot.segments,
                draftText: snapshot.volatileText,
                showsAutoScrollToggle: true,
                autoScrollEnabled: $isLiveTranscriptAutoScrollEnabled
            )
        }
    }

    private func browserStatus(for snapshot: LiveTranscriptSnapshot) -> TranscriptBrowserStatus? {
        switch snapshot.phase {
        case .hidden:
            return nil
        case .preparing:
            return TranscriptBrowserStatus(
                systemImage: "waveform.and.mic",
                title: snapshot.statusTitle,
                message: snapshot.statusMessage,
                tint: .blue
            )
        case .unavailable, .failed:
            return TranscriptBrowserStatus(
                systemImage: "exclamationmark.triangle.fill",
                title: snapshot.statusTitle,
                message: snapshot.statusMessage,
                tint: .orange
            )
        case .listening:
            return TranscriptBrowserStatus(
                systemImage: "text.bubble.fill",
                title: snapshot.statusTitle,
                message: snapshot.statusMessage,
                tint: .secondary
            )
        }
    }
}

private struct LiveTranscriptPanelBackground<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, LiveTranscriptPanelLayout.contentHorizontalInset)
            .padding(.top, LiveTranscriptPanelLayout.contentTopInset)
            .padding(.bottom, LiveTranscriptPanelLayout.contentBottomInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.regularMaterial)
            .background(Color.clear)
    }
}

private struct TranscriptPreviewPanelView: View {
    let title: String
    let segments: [LiveTranscriptSegment]

    var body: some View {
        TranscriptPreviewPanelBackground {
            TranscriptBrowserView(
                presentation: .embeddedPanel,
                title: title,
                status: emptyTranscriptStatus,
                segments: segments
            )
        }
    }

    private var emptyTranscriptStatus: TranscriptBrowserStatus? {
        guard segments.isEmpty else { return nil }

        return TranscriptBrowserStatus(
            systemImage: "text.document",
            title: "Transcript Unavailable",
            message: "Attentus could not prepare transcript cards for this recording.",
            tint: .secondary
        )
    }
}

private struct TranscriptPreviewPanelBackground<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, TranscriptPreviewPanelLayout.horizontalInset)
            .padding(.top, TranscriptPreviewPanelLayout.topInset)
            .padding(.bottom, TranscriptPreviewPanelLayout.bottomInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.regularMaterial)
            .background(Color.clear)
    }
}
