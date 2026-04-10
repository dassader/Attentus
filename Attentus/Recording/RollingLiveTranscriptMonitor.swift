
import Foundation
import OSLog

actor RollingLiveTranscriptMonitor {
    typealias UpdateHandler = @MainActor (String) -> Void

    private let sourceFileURL: URL
    private let locale: Locale
    private let transcriber: SavedRecordingTranscriber
    private let updateHandler: UpdateHandler
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Attentus", category: "LiveTranscriptFallback")
    private let fileManager = FileManager.default

    private var task: Task<Void, Never>?
    private var latestTranscriptText: String?
    private var lastObservedFileSize: UInt64 = 0

    init(
        sourceFileURL: URL,
        locale: Locale,
        transcriber: SavedRecordingTranscriber,
        updateHandler: @escaping UpdateHandler
    ) {
        self.sourceFileURL = sourceFileURL
        self.locale = locale
        self.transcriber = transcriber
        self.updateHandler = updateHandler
    }

    func start() {
        guard task == nil else { return }

        task = Task { [weak self] in
            guard let self else { return }
            await self.runLoop()
        }
    }

    func stop() async -> String? {
        task?.cancel()
        await task?.value
        task = nil
        return latestTranscriptText
    }

    private func runLoop() async {
        do {
            try await Task.sleep(for: .seconds(4))
        } catch {
            return
        }

        while !Task.isCancelled {
            let workingCopyURL: URL?

            do {
                workingCopyURL = try makeWorkingCopyIfNeeded()
            } catch {
                logger.error("Failed to prepare rolling live transcript copy: \(error.localizedDescription, privacy: .public)")
                workingCopyURL = nil
            }

            if let workingCopyURL {
                do {
                    let transcriptPayload = try await transcriber.transcribeSystemAudioFile(
                        at: workingCopyURL,
                        locale: locale
                    ) { _ in }

                    let trimmedTranscript = transcriptPayload.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedTranscript.isEmpty, trimmedTranscript != latestTranscriptText {
                        latestTranscriptText = trimmedTranscript
                        await updateHandler(trimmedTranscript)
                    }
                } catch is CancellationError {
                    try? fileManager.removeItem(at: workingCopyURL)
                    return
                } catch {
                    if !isNoSpeechDetected(error) {
                        logger.error("Rolling live transcription failed: \(error.localizedDescription, privacy: .public)")
                    }
                }

                try? fileManager.removeItem(at: workingCopyURL)
            }

            do {
                try await Task.sleep(for: .seconds(4))
            } catch {
                return
            }
        }
    }

    private func makeWorkingCopyIfNeeded() throws -> URL? {
        guard fileManager.fileExists(atPath: sourceFileURL.path) else {
            return nil
        }

        let attributes = try fileManager.attributesOfItem(atPath: sourceFileURL.path)
        let fileSize = (attributes[.size] as? NSNumber)?.uint64Value ?? 0

        guard fileSize > 32_768 else {
            return nil
        }

        guard fileSize != lastObservedFileSize else {
            return nil
        }

        lastObservedFileSize = fileSize

        let workingCopyURL = fileManager.temporaryDirectory
            .appendingPathComponent("attentus-live-\(UUID().uuidString)")
            .appendingPathExtension(sourceFileURL.pathExtension)

        try fileManager.copyItem(at: sourceFileURL, to: workingCopyURL)
        return workingCopyURL
    }

    private func isNoSpeechDetected(_ error: Error) -> Bool {
        error.localizedDescription == "No speech was detected in the selected recording."
    }
}
