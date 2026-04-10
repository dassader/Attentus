import SwiftUI

struct SessionRowContextMenu: View {
    let availability: SessionRowActionAvailability
    let rename: () -> Void
    let finishRecording: () -> Void
    let exportMicrophoneAudio: () -> Void
    let exportSystemAudio: () -> Void
    let exportTranscript: () -> Void
    let confirmDeleteAudio: () -> Void
    let recognize: () -> Void
    let openTranscription: () -> Void
    let confirmDelete: () -> Void

    var body: some View {
        Button(action: rename) {
            Label("Rename", systemImage: "pencil")
        }
        .disabled(!availability.canRename)

        if availability.showsFinishRecordingAction {
            Divider()

            Button(action: finishRecording) {
                Label("Finish recording", systemImage: "stop.circle.fill")
            }
            .disabled(!availability.canFinishRecording)
        }

        Divider()

        Button(action: exportMicrophoneAudio) {
            Label("Export microphone audio", systemImage: "mic")
        }
        .disabled(
            availability.isMultiSelectionContext ||
            !availability.canExportAnyAudio ||
            !availability.canExportMicrophoneAudio
        )

        Button(action: exportSystemAudio) {
            Label("Export system audio", systemImage: "speaker.wave.2")
        }
        .disabled(
            availability.isMultiSelectionContext ||
            !availability.canExportAnyAudio ||
            !availability.canExportSystemAudio
        )

        Divider()

        Button(action: exportTranscript) {
            Label("Export transcript", systemImage: "square.and.arrow.up")
        }
        .disabled(availability.isMultiSelectionContext || !availability.session.hasTranscript || !availability.isSavedRecording || availability.isRecognizingThisSession)

        Button(action: recognize) {
            Label("Recognize", systemImage: "waveform.badge.magnifyingglass")
        }
        .disabled(!availability.canRecognizeSelection)

        Button(action: openTranscription) {
            Label("Transcription", systemImage: "text.document")
        }
        .disabled(availability.isMultiSelectionContext || !availability.canOpenTranscription)

        Divider()

        Button(role: .destructive, action: confirmDeleteAudio) {
            Label("Delete audio", systemImage: "speaker.slash.fill")
        }
        .disabled(!availability.canDeleteAudio)

        Button(role: .destructive, action: confirmDelete) {
            Label("Delete", systemImage: "trash")
        }
        .disabled(!availability.canDeleteSelection)
    }
}
