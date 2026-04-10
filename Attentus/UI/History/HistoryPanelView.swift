
import Combine
import SwiftData
import SwiftUI

private enum HistoryPanelLayout {
    static let horizontalInset = CGFloat(16)
    static let topInset = CGFloat(12)
    static let bottomInset = CGFloat(16)
}

@MainActor
final class HistoryPanelState: ObservableObject {
    @Published private(set) var selectionResetToken = UUID()

    func resetSelection() {
        selectionResetToken = UUID()
    }
}

struct HistoryPanelView: View {
    @EnvironmentObject private var recordingController: RecordingController
    @Query(sort: \AudioCapture.startedAt, order: .reverse) private var sessions: [AudioCapture]

    @ObservedObject var panelState: HistoryPanelState
    let onSummaryChange: (String) -> Void

    var body: some View {
        HistoryPanelBackground {
            HistorySection(
                sessions: sessions,
                activeSessionID: recordingController.activeSessionID,
                liveElapsedTime: recordingController.elapsedTime,
                presentation: .embeddedPanel,
                selectionResetToken: panelState.selectionResetToken
            )
        }
        .onAppear(perform: updateSummary)
        .onChange(of: sessions.count) { _, _ in
            updateSummary()
        }
    }

    private func updateSummary() {
        onSummaryChange(titlebarSummaryText(for: sessions.count))
    }

    private func titlebarSummaryText(for sessionCount: Int) -> String {
        if sessionCount == 1 {
            return "1 Recording"
        }

        return "\(sessionCount) Recordings"
    }
}

private struct HistoryPanelBackground<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, HistoryPanelLayout.horizontalInset)
            .padding(.top, HistoryPanelLayout.topInset)
            .padding(.bottom, HistoryPanelLayout.bottomInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.regularMaterial)
            .background(Color.clear)
    }
}
