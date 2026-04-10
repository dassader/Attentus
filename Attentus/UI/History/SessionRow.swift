import AppKit
import SwiftUI

struct SessionRow: View {
    @EnvironmentObject private var recordingController: RecordingController

    let searchResult: HistorySessionSearchResult
    let isRecordingLive: Bool
    let liveElapsedTime: TimeInterval?
    let isSelected: Bool
    let isCommandPressed: Bool
    let contextSelection: [AudioCapture]
    let selectAction: (Bool) -> Void
    let recognizeSelectionAction: ([AudioCapture]) -> Void
    let deleteSelectionAction: ([AudioCapture]) -> Void

    @State private var draftTitle = ""
    @State private var isRenaming = false
    @State private var showDeleteConfirmation = false
    @State private var showDeleteAudioConfirmation = false
    @State private var showRecognizeOverwriteConfirmation = false
    @State private var showRecordingDetail = false
    @State private var lastRowClickDate: Date?
    @FocusState private var isRenameFieldFocused: Bool

    private var session: AudioCapture { searchResult.session }

    private var presentation: SessionRowPresentation {
        SessionRowPresentation(
            searchResult: searchResult,
            liveElapsedTime: liveElapsedTime,
            isSelected: isSelected,
            isRecordingLive: isRecordingLive
        )
    }

    private var controllerSnapshot: SessionRowControllerSnapshot {
        SessionRowControllerSnapshot(
            isRecording: recordingController.isRecording,
            isBusy: recordingController.isBusy,
            activeSessionID: recordingController.activeSessionID,
            recognizingSessionID: recordingController.recognizingSessionID,
            recognitionProgress: recordingController.recognitionProgress
        )
    }

    private var actionAvailability: SessionRowActionAvailability {
        SessionRowActionAvailability(
            session: session,
            contextSelection: contextSelection,
            controller: controllerSnapshot
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    titleView

                    VStack(alignment: .leading, spacing: 6) {
                        Text(presentation.startedAtText)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        SessionRowMetadataStrip(
                            metadataItems: presentation.metadataItems,
                            statusIndicator: presentation.sessionStatus,
                            transcriptIndicator: presentation.transcriptStatus
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    if let recognitionProgress = actionAvailability.recognitionProgress {
                        SessionRowRecognitionProgressView(progress: recognitionProgress)
                    }
                }
                .frame(width: 196, alignment: .leading)

                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 1)
                    .padding(.vertical, 4)

                SessionRowNotesPreview(
                    text: presentation.notesPreview,
                    onTap: handleNotesPreviewTap
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let transcriptContext = presentation.transcriptContext {
                SessionRowTranscriptContextView(transcriptContext: transcriptContext)
            }

            if let note = presentation.systemNote {
                systemNoteView(note)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.regularMaterial)
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.accentColor.opacity(0.08))
                    }
                }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(presentation.borderColor, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contextMenu {
            SessionRowContextMenu(
                availability: actionAvailability,
                rename: beginRenaming,
                finishRecording: finishRecording,
                exportMicrophoneAudio: exportMicrophoneAudio,
                exportSystemAudio: exportSystemAudio,
                exportTranscript: exportTranscript,
                confirmDeleteAudio: confirmDeleteAudio,
                recognize: recognize,
                openTranscription: openTranscription,
                confirmDelete: confirmDelete
            )
        }
        .onTapGesture(perform: handleRowTap)
        .onAppear {
            draftTitle = session.title
        }
        .onChange(of: session.title) { _, newValue in
            if !isRenaming || draftTitle == session.title {
                draftTitle = newValue
            }
        }
        .onChange(of: isRenaming) { _, isActive in
            if isActive {
                isRenameFieldFocused = true
            }
        }
        .alert(actionAvailability.deleteConfirmationTitle, isPresented: $showDeleteConfirmation) {
            Button("Delete", role: .destructive) {
                deleteSelectionAction(contextSelection)
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(actionAvailability.deleteConfirmationMessage)
        }
        .alert(actionAvailability.deleteAudioConfirmationTitle, isPresented: $showDeleteAudioConfirmation) {
            Button("Delete Audio", role: .destructive) {
                deleteAudio()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(actionAvailability.deleteAudioConfirmationMessage)
        }
        .alert(actionAvailability.recognizeOverwriteTitle, isPresented: $showRecognizeOverwriteConfirmation) {
            Button("Replace", role: .destructive) {
                recognizeSelectionAction(contextSelection)
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(actionAvailability.recognizeOverwriteMessage)
        }
        .popover(isPresented: $showRecordingDetail) {
            RecordingDetailView(session: session)
                .environmentObject(recordingController)
        }
    }

    @ViewBuilder
    private var titleView: some View {
        if isRenaming {
            TextField("Recording title", text: $draftTitle)
                .textFieldStyle(.plain)
                .font(.headline)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.35))
                )
                .focused($isRenameFieldFocused)
                .onSubmit(commitRename)
                .onExitCommand(perform: cancelRename)
        } else if presentation.allowsRename {
            Text(presentation.title)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .contentShape(Rectangle())
                .onTapGesture(perform: beginRenaming)
        } else {
            Text(presentation.title)
                .font(.headline)
                .lineLimit(1)
        }
    }

    private func systemNoteView(_ note: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("System Note")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Text(note)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var isCommandSelectionEvent: Bool {
        isCommandPressed || ModifierKeyObserver.currentCommandPressed
    }

    private func beginRenaming() {
        if isCommandSelectionEvent {
            lastRowClickDate = nil
            selectAction(true)
            return
        }

        guard presentation.allowsRename else { return }
        selectAction(false)
        draftTitle = session.title
        isRenaming = true
    }

    private func commitRename() {
        guard presentation.allowsRename else { return }

        let trimmedTitle = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            draftTitle = session.title
            isRenaming = false
            return
        }

        recordingController.rename(session, to: trimmedTitle)
        draftTitle = session.title
        isRenaming = false
    }

    private func cancelRename() {
        draftTitle = session.title
        isRenaming = false
    }

    private func exportMicrophoneAudio() {
        selectAction(false)
        recordingController.exportAudio(for: session, kind: .microphone)
    }

    private func exportSystemAudio() {
        selectAction(false)
        recordingController.exportAudio(for: session, kind: .systemAudio)
    }

    private func exportTranscript() {
        selectAction(false)
        recordingController.exportTranscript(for: session)
    }

    private func handleRowDoubleClick() {
        guard actionAvailability.canOpenTranscription else { return }
        openTranscription()
    }

    private func handleRowTap() {
        if isCommandSelectionEvent {
            lastRowClickDate = nil
            selectAction(true)
            return
        }

        let now = Date()
        let isDoubleClick =
            lastRowClickDate.map { now.timeIntervalSince($0) <= NSEvent.doubleClickInterval } ?? false

        selectAction(false)

        if isDoubleClick {
            lastRowClickDate = nil
            handleRowDoubleClick()
        } else {
            lastRowClickDate = now
        }
    }

    private func handleNotesPreviewTap() {
        lastRowClickDate = nil

        if isCommandSelectionEvent {
            selectAction(true)
            return
        }

        if !isSelected || actionAvailability.isMultiSelectionContext {
            selectAction(false)
            return
        }

        showRecordingDetail = true
    }

    private func recognize() {
        if !actionAvailability.isMultiSelectionContext {
            selectAction(false)
        }

        if actionAvailability.hasTranscriptInContextSelection {
            showRecognizeOverwriteConfirmation = true
        } else {
            recognizeSelectionAction(contextSelection)
        }
    }

    private func openTranscription() {
        guard actionAvailability.canOpenTranscription else { return }
        selectAction(false)
        recordingController.showTranscriptPreview(
            title: session.title,
            segments: session.transcriptCardSegments
        )
    }

    private func confirmDelete() {
        if !actionAvailability.isMultiSelectionContext {
            selectAction(false)
        }
        showDeleteConfirmation = true
    }

    private func confirmDeleteAudio() {
        guard actionAvailability.canDeleteAudio else { return }
        selectAction(false)
        showDeleteAudioConfirmation = true
    }

    private func deleteAudio() {
        guard actionAvailability.canDeleteAudio else { return }
        recordingController.deleteAudio(for: session)
    }

    private func finishRecording() {
        guard actionAvailability.canFinishRecording else { return }
        selectAction(false)
        recordingController.finishRecording(for: session)
    }
}
