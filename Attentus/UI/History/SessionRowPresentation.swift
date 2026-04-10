import Foundation
import SwiftUI

struct SessionRowMetadataItem: Identifiable {
    let systemImage: String
    let text: String

    var id: String {
        "\(systemImage):\(text)"
    }
}

struct SessionRowIndicator {
    let systemImage: String
    let tint: Color
    let helpText: String
}

struct SessionRowControllerSnapshot {
    let isRecording: Bool
    let isBusy: Bool
    let activeSessionID: UUID?
    let recognizingSessionID: UUID?
    let recognitionProgress: SavedTranscriptionProgress?
}

struct SessionRowPresentation {
    let searchResult: HistorySessionSearchResult
    let liveElapsedTime: TimeInterval?
    let isSelected: Bool
    let isRecordingLive: Bool

    private var session: AudioCapture { searchResult.session }

    var title: AttributedString {
        searchResult.highlightedTitle
    }

    var notesPreview: AttributedString? {
        searchResult.highlightedNotesPreview
    }

    var transcriptContext: AttributedString? {
        searchResult.transcriptContext
    }

    var systemNote: String? {
        session.note
    }

    var startedAtText: String {
        session.startedAt.formatted(date: .abbreviated, time: .shortened)
    }

    var metadataItems: [SessionRowMetadataItem] {
        var items = [SessionRowMetadataItem(systemImage: "clock", text: durationText)]

        if let recordingSizeText {
            items.append(SessionRowMetadataItem(systemImage: "internaldrive", text: recordingSizeText))
        }

        return items
    }

    var sessionStatus: SessionRowIndicator {
        if session.status == .recording {
            return SessionRowIndicator(
                systemImage: "record.circle.fill",
                tint: .red,
                helpText: "Recording is in progress right now."
            )
        }

        if session.status == .failed {
            return SessionRowIndicator(
                systemImage: "exclamationmark.triangle.fill",
                tint: .orange,
                helpText: "This recording failed to save correctly and may be incomplete."
            )
        }

        if session.isTranscriptOnlyArchive {
            return SessionRowIndicator(
                systemImage: "speaker.slash.fill",
                tint: .secondary,
                helpText: "Saved audio was deleted from disk to save space. Transcript and notes are still available."
            )
        }

        if session.hasPartiallyDeletedAudio {
            return SessionRowIndicator(
                systemImage: "speaker.slash",
                tint: .orange,
                helpText: "One of the saved audio tracks was deleted from disk. Remaining audio, transcript, and notes are still available."
            )
        }

        if session.isPartiallyRecorded {
            return SessionRowIndicator(
                systemImage: "exclamationmark.circle.fill",
                tint: .orange,
                helpText: "The recording was saved, but one of the audio sources is missing or incomplete."
            )
        }

        if session.isImportedSystemAudioRecording {
            return SessionRowIndicator(
                systemImage: "waveform",
                tint: .green,
                helpText: "This entry was imported from an existing audio file and only has a saved system-audio track."
            )
        }

        return SessionRowIndicator(
            systemImage: "waveform",
            tint: .green,
            helpText: "The recording finished normally and both saved tracks are available."
        )
    }

    var transcriptStatus: SessionRowIndicator? {
        guard let transcriptBadgeState = session.transcriptBadgeState else { return nil }

        switch transcriptBadgeState {
        case .live:
            return SessionRowIndicator(
                systemImage: "captions.bubble.fill",
                tint: .yellow,
                helpText: "This is a live draft transcript captured during recording, so it is shown in yellow until you run Recognize on the saved audio capture."
            )
        case .recognized:
            return SessionRowIndicator(
                systemImage: "text.document.fill",
                tint: .blue,
                helpText: "This transcript was generated from the saved system-audio track after recording, so it is shown in blue."
            )
        }
    }

    var borderColor: Color {
        if isSelected {
            return Color.accentColor.opacity(0.34)
        }

        if isRecordingLive {
            return .red.opacity(0.22)
        }

        return .primary.opacity(0.08)
    }

    var allowsRename: Bool {
        session.status != .recording
    }

    private var durationText: String {
        if let liveElapsedTime {
            return formatDuration(liveElapsedTime)
        }

        guard let duration = session.preferredDuration else {
            return "Pending"
        }

        return formatDuration(duration)
    }

    private var recordingSizeText: String? {
        guard let byteCount = session.preferredByteCount else { return nil }
        return ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
    }
}

struct SessionRowActionAvailability {
    let session: AudioCapture
    let contextSelection: [AudioCapture]
    let controller: SessionRowControllerSnapshot

    var isSavedRecording: Bool {
        session.status != .recording
    }

    var isMultiSelectionContext: Bool {
        contextSelection.count > 1
    }

    var isRecognizingThisSession: Bool {
        controller.recognizingSessionID == session.id
    }

    var isActiveRecordingSession: Bool {
        controller.activeSessionID == session.id && controller.isRecording
    }

    var recognitionProgress: SavedTranscriptionProgress? {
        guard isRecognizingThisSession else { return nil }
        return controller.recognitionProgress
    }

    var canRename: Bool {
        !isMultiSelectionContext && isSavedRecording && !isRecognizingThisSession
    }

    var canExportMicrophoneAudio: Bool {
        session.track(for: .microphone)?.fileURL != nil
    }

    var canExportSystemAudio: Bool {
        session.track(for: .systemAudio)?.fileURL != nil
    }

    var canExportAnyAudio: Bool {
        canExportMicrophoneAudio || canExportSystemAudio
    }

    var canDeleteAudio: Bool {
        !isMultiSelectionContext &&
        isSavedRecording &&
        !controller.isBusy &&
        !isRecognizingThisSession &&
        session.hasTranscript &&
        canExportAnyAudio
    }

    var canRecognize: Bool {
        isSavedRecording &&
        !isRecognizingThisSession &&
        controller.recognizingSessionID == nil &&
        canExportSystemAudio
    }

    var canRecognizeSelection: Bool {
        if isMultiSelectionContext {
            return !controller.isRecording &&
                !controller.isBusy &&
                controller.recognizingSessionID == nil &&
                contextSelection.allSatisfy {
                    $0.status != .recording && $0.track(for: .systemAudio)?.fileURL != nil
                }
        }

        return canRecognize
    }

    var canOpenTranscription: Bool {
        session.hasTranscript && isSavedRecording && !isRecognizingThisSession
    }

    var showsFinishRecordingAction: Bool {
        !isMultiSelectionContext && session.hasPendingFinalization
    }

    var canFinishRecording: Bool {
        guard session.hasPendingFinalization else { return false }

        if isActiveRecordingSession {
            return !controller.isBusy
        }

        return !controller.isRecording &&
            !controller.isBusy &&
            controller.recognizingSessionID == nil
    }

    var canDeleteSelection: Bool {
        if isMultiSelectionContext {
            return !controller.isRecording &&
                !controller.isBusy &&
                controller.recognizingSessionID == nil &&
                contextSelection.allSatisfy { $0.status != .recording }
        }

        return isSavedRecording && !isRecognizingThisSession
    }

    var hasTranscriptInContextSelection: Bool {
        contextSelection.contains { $0.hasTranscript }
    }

    var deleteConfirmationTitle: String {
        isMultiSelectionContext ? "Delete Recordings?" : "Delete Recording?"
    }

    var deleteAudioConfirmationTitle: String {
        "Delete Audio?"
    }

    var deleteConfirmationMessage: String {
        if isMultiSelectionContext {
            return "This removes \(contextSelection.count) recordings from the library and attempts to delete any saved audio files from disk."
        }

        return "This removes the recording from the library and attempts to delete any saved audio files from disk."
    }

    var deleteAudioConfirmationMessage: String {
        "This deletes the saved audio files from disk but keeps the transcript, title, notes, and history entry. Audio export and re-recognition will no longer be available."
    }

    var recognizeOverwriteTitle: String {
        isMultiSelectionContext ? "Replace Transcripts?" : "Replace Transcript?"
    }

    var recognizeOverwriteMessage: String {
        if isMultiSelectionContext {
            return "Some selected recordings already have transcripts. Running Recognize again will replace their current text."
        }

        return "A transcript already exists for this recording. Running Recognize again will replace the current text."
    }
}
