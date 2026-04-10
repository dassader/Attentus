import Combine
import Foundation

struct HistorySectionContent {
    let visibleResults: [HistorySessionSearchResult]
    let selectedVisibleSessions: [AudioCapture]
    let emptyState: HistoryEmptyStateContent
    let summaryText: String
}

@MainActor
final class HistorySectionModel: ObservableObject {
    @Published var selectedFilter: HistoryDateFilter = .week
    @Published var searchQuery = ""
    @Published var customStartDate = HistorySessionFilter.defaultCustomStartDate()
    @Published var customEndDate = Date()
    @Published private(set) var selectedSessionIDs = Set<UUID>()

    func makeContent(
        sessions: [AudioCapture],
        transcriptContextCharacterCount: Int
    ) -> HistorySectionContent {
        let timeFilteredSessions = HistorySessionFilter.applyDateFilter(
            to: sessions,
            selectedFilter: selectedFilter,
            customStartDate: customStartDate,
            customEndDate: customEndDate
        )
        let visibleResults = HistorySessionFilter.applySearch(
            to: timeFilteredSessions,
            searchQuery: searchQuery,
            transcriptContextCharacterCount: transcriptContextCharacterCount
        )
        let selectedVisibleSessions = visibleResults
            .filter { selectedSessionIDs.contains($0.session.id) }
            .map(\.session)
        let emptyState = HistorySessionFilter.emptyState(
            totalSessions: sessions.count,
            timeFilteredCount: timeFilteredSessions.count,
            selectedFilter: selectedFilter
        )
        let summaryText = HistorySessionFilter.summaryText(
            totalCount: sessions.count,
            filteredCount: visibleResults.count
        )

        return HistorySectionContent(
            visibleResults: visibleResults,
            selectedVisibleSessions: selectedVisibleSessions,
            emptyState: emptyState,
            summaryText: summaryText
        )
    }

    func synchronizeSelection(using visibleResults: [HistorySessionSearchResult]) {
        let visibleSessionIDs = Set(visibleResults.map(\.session.id))
        selectedSessionIDs = selectedSessionIDs.intersection(visibleSessionIDs)
    }

    func updateSelection(for sessionID: UUID, additive: Bool) {
        if additive {
            if selectedSessionIDs.contains(sessionID) {
                selectedSessionIDs.remove(sessionID)
            } else {
                selectedSessionIDs.insert(sessionID)
            }
            return
        }

        selectedSessionIDs = [sessionID]
    }

    func contextSelection(
        for session: AudioCapture,
        selectedVisibleSessions: [AudioCapture]
    ) -> [AudioCapture] {
        if selectedVisibleSessions.count > 1, selectedSessionIDs.contains(session.id) {
            return selectedVisibleSessions
        }

        return [session]
    }

    func resetCustomRange(now: Date = Date()) {
        customStartDate = HistorySessionFilter.defaultCustomStartDate()
        customEndDate = now
    }

    func resetSelection() {
        selectedSessionIDs.removeAll()
    }
}
