import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
final class RecordingImportExportCoordinator {
    private let fileStore: RecordingFileStore
    private let sessionFactory: RecordingSessionFactory

    init(
        fileStore: RecordingFileStore,
        sessionFactory: RecordingSessionFactory
    ) {
        self.fileStore = fileStore
        self.sessionFactory = sessionFactory
    }

    func exportAudio(for session: AudioCapture, kind: AudioExportKind) throws -> String? {
        let export = try resolvedAudioExport(for: session, kind: kind)
        return fileStore.exportFile(
            from: export.sourceURL,
            suggestedName: export.suggestedName,
            title: export.title
        )
    }

    func exportTranscript(for session: AudioCapture) -> String? {
        guard let transcriptText = session.resolvedTranscriptText, !transcriptText.isEmpty else { return nil }

        let savePanel = NSSavePanel()
        savePanel.title = "Export transcript"
        savePanel.nameFieldStringValue = fileStore.makeSuggestedExportName(
            for: session,
            suffix: "transcript",
            fileExtension: "txt"
        )
        savePanel.allowedContentTypes = [.plainText]

        guard savePanel.runModal() == .OK, let destinationURL = savePanel.url else { return nil }

        do {
            try transcriptText.write(to: destinationURL, atomically: true, encoding: .utf8)
            return nil
        } catch {
            return "The transcript could not be exported: \(error.localizedDescription)"
        }
    }

    func importSystemAudioRecording() throws -> AudioCapture? {
        let openPanel = NSOpenPanel()
        openPanel.title = "Import audio"
        openPanel.message = "Choose a saved audio file to add it to History as a system-audio recording."
        openPanel.allowedContentTypes = [.audio]
        openPanel.allowsMultipleSelection = false
        openPanel.canChooseDirectories = false
        openPanel.canCreateDirectories = false

        guard openPanel.runModal() == .OK, let selectedURL = openPanel.url else { return nil }

        let importedAt = Date()
        let resolvedTitle = selectedURL.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let importedTrack = try fileStore.importSystemAudioFile(from: selectedURL, startedAt: importedAt)

        return sessionFactory.makeImportedSystemAudioSession(
            title: resolvedTitle.isEmpty ? "Imported audio" : resolvedTitle,
            startedAt: importedAt,
            importedTrack: importedTrack
        )
    }

    private func resolvedAudioExport(
        for session: AudioCapture,
        kind: AudioExportKind
    ) throws -> (sourceURL: URL, title: String, suggestedName: String) {
        guard let sourceURL = session.track(for: kind == .microphone ? .microphone : .systemAudio)?.fileURL else {
            throw RecordingControllerError.noAudioTrackAvailableForExport
        }

        return (
            sourceURL,
            kind.title,
            fileStore.makeSuggestedExportName(
                for: session,
                suffix: kind.exportSuffix,
                fileExtension: sourceURL.pathExtension
            )
        )
    }
}
