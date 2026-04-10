
import SwiftUI

enum HistorySectionPresentation {
    case standaloneCard
    case embeddedPanel
}

struct HistorySection: View {
    @EnvironmentObject private var recordingController: RecordingController

    let sessions: [AudioCapture]
    let activeSessionID: UUID?
    let liveElapsedTime: TimeInterval
    let presentation: HistorySectionPresentation
    let selectionResetToken: UUID?

    @AppStorage(AppSettingsKeys.historyTranscriptContextCharacterCount)
    private var historyTranscriptContextCharacterCount = AppSettingsDefaults.historyTranscriptContextCharacterCount
    @StateObject private var modifierKeys = ModifierKeyObserver()
    @StateObject private var model = HistorySectionModel()
    @FocusState private var isHistorySearchFieldFocused: Bool

    init(
        sessions: [AudioCapture],
        activeSessionID: UUID?,
        liveElapsedTime: TimeInterval,
        presentation: HistorySectionPresentation = .standaloneCard,
        selectionResetToken: UUID? = nil
    ) {
        self.sessions = sessions
        self.activeSessionID = activeSessionID
        self.liveElapsedTime = liveElapsedTime
        self.presentation = presentation
        self.selectionResetToken = selectionResetToken
    }

    var body: some View {
        let content = model.makeContent(
            sessions: sessions,
            transcriptContextCharacterCount: resolvedTranscriptContextCharacterCount
        )

        VStack(alignment: .leading, spacing: 18) {
            if presentation == .standaloneCard {
                HStack(alignment: .firstTextBaseline) {
                    Text("History")
                        .font(.headline)

                    Spacer(minLength: 16)

                    summaryText(content.summaryText)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 16) {
                    Picker("Period", selection: $model.selectedFilter) {
                        ForEach(HistoryDateFilter.allCases) { filter in
                            Text(filter.title).tag(filter)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 332, alignment: .leading)

                    Spacer(minLength: 24)

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)

                        TextField("Search title, notes, transcript", text: $model.searchQuery)
                            .textFieldStyle(.plain)
                            .focused($isHistorySearchFieldFocused)
                            .onExitCommand {
                                guard isHistorySearchFieldFocused else { return }
                                model.searchQuery = ""
                                isHistorySearchFieldFocused = false
                            }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08))
                    )
                    .frame(width: 300)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if model.selectedFilter == .custom {
                    HStack(spacing: 12) {
                        DatePicker("Start", selection: $model.customStartDate, displayedComponents: .date)
                            .datePickerStyle(.compact)

                        DatePicker("End", selection: $model.customEndDate, displayedComponents: .date)
                            .datePickerStyle(.compact)

                        Button("Reset Range") {
                            model.resetCustomRange()
                        }
                        .buttonStyle(.bordered)

                        Spacer(minLength: 24)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if content.visibleResults.isEmpty {
                HistoryEmptyState(
                    content: content.emptyState,
                    showsClearSearch: !model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    showsResetRange: model.selectedFilter == .custom,
                    resetRange: {
                        model.resetCustomRange()
                    }
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(content.visibleResults) { searchResult in
                            SessionRow(
                                searchResult: searchResult,
                                isRecordingLive: searchResult.session.id == activeSessionID,
                                liveElapsedTime: searchResult.session.id == activeSessionID ? liveElapsedTime : nil,
                                isSelected: model.selectedSessionIDs.contains(searchResult.session.id),
                                isCommandPressed: modifierKeys.isCommandPressed,
                                contextSelection: model.contextSelection(
                                    for: searchResult.session,
                                    selectedVisibleSessions: content.selectedVisibleSessions
                                ),
                                selectAction: { additive in
                                    model.updateSelection(for: searchResult.session.id, additive: additive)
                                },
                                recognizeSelectionAction: { selectedSessions in
                                    recordingController.recognize(selectedSessions)
                                },
                                deleteSelectionAction: { selectedSessions in
                                    recordingController.delete(selectedSessions)
                                }
                            )
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .scrollIndicators(.visible)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(presentation == .standaloneCard ? 24 : 0)
        .background(sectionBackground)
        .overlay(sectionBorder)
        .onAppear {
            model.synchronizeSelection(using: content.visibleResults)
        }
        .onChange(of: sessions.map(\.id)) { _, _ in
            model.synchronizeSelection(using: content.visibleResults)
        }
        .onChange(of: model.selectedFilter) { _, _ in
            model.synchronizeSelection(using: content.visibleResults)
        }
        .onChange(of: model.searchQuery) { _, _ in
            model.synchronizeSelection(using: content.visibleResults)
        }
        .onChange(of: model.customStartDate) { _, _ in
            model.synchronizeSelection(using: content.visibleResults)
        }
        .onChange(of: model.customEndDate) { _, _ in
            model.synchronizeSelection(using: content.visibleResults)
        }
        .onChange(of: selectionResetToken) { _, _ in
            model.resetSelection()
        }
    }

    private var resolvedTranscriptContextCharacterCount: Int {
        min(
            max(historyTranscriptContextCharacterCount, AppSettingsRanges.historyTranscriptContextCharacterCount.lowerBound),
            AppSettingsRanges.historyTranscriptContextCharacterCount.upperBound
        )
    }

    private func summaryText(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var sectionBackground: some View {
        if presentation == .standaloneCard {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.regularMaterial)
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private var sectionBorder: some View {
        if presentation == .standaloneCard {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        }
    }
}
