import Foundation
import OSLog

@MainActor
final class RecordingRecognitionCoordinator {
    var onStateChange: ((UUID?, SavedTranscriptionProgress?) -> Void)?
    var onErrorMessageChange: ((String?) -> Void)?

    private let library: RecordingLibrary
    private let transcriber: SavedRecordingTranscriber
    private let logger: Logger

    private var recognitionTask: Task<Void, Never>?
    private var recognizingSessionID: UUID?
    private var recognitionProgress: SavedTranscriptionProgress?

    init(
        library: RecordingLibrary,
        transcriber: SavedRecordingTranscriber = SavedRecordingTranscriber(),
        logger: Logger
    ) {
        self.library = library
        self.transcriber = transcriber
        self.logger = logger
    }

    var isRecognizing: Bool {
        recognitionTask != nil
    }

    func cancelAndWait() async {
        let task = recognitionTask
        task?.cancel()
        await task?.value
    }

    func recognize(_ session: AudioCapture, locale: Locale) {
        guard recognitionTask == nil else { return }
        guard session.status != .recording else { return }
        guard let systemAudioURL = session.track(for: .systemAudio)?.fileURL else {
            onErrorMessageChange?("This recording does not have a saved system audio track to recognize.")
            return
        }

        onErrorMessageChange?(nil)
        updateState(
            sessionID: session.id,
            progress: SavedTranscriptionProgress(
                fractionCompleted: 0,
                message: "Preparing transcription"
            )
        )

        recognitionTask = Task { [weak self] in
            await self?.runSingleRecognition(
                sessionID: session.id,
                systemAudioURL: systemAudioURL,
                locale: locale
            )
        }
    }

    func recognize(_ sessions: [AudioCapture], locale: Locale) {
        let uniqueSessions = uniqueSessionsPreservingOrder(sessions)
        guard !uniqueSessions.isEmpty else { return }

        if uniqueSessions.count == 1, let session = uniqueSessions.first {
            recognize(session, locale: locale)
            return
        }

        guard recognitionTask == nil else { return }

        let candidates = uniqueSessions.filter {
            $0.status != .recording && $0.track(for: .systemAudio)?.fileURL != nil
        }

        guard !candidates.isEmpty else {
            onErrorMessageChange?("The selected recordings do not have saved system audio tracks to recognize.")
            return
        }

        onErrorMessageChange?(nil)
        recognitionTask = Task { [weak self] in
            await self?.runBatchRecognition(for: candidates, locale: locale)
        }
    }

    private func runSingleRecognition(
        sessionID: UUID,
        systemAudioURL: URL,
        locale: Locale
    ) async {
        do {
            let transcriptPayload = try await transcriber.transcribeSystemAudioFile(
                at: systemAudioURL,
                locale: locale
            ) { [weak self] progress in
                self?.updateState(sessionID: sessionID, progress: progress)
            }

            try Task.checkCancellation()

            let trimmedTranscript = transcriptPayload.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedTranscript.isEmpty else {
                throw RecordingRecognitionError.noSpeechDetected
            }

            do {
                let didPersist = try library.applyRecognitionPayload(transcriptPayload, toSessionWithID: sessionID)
                guard didPersist else {
                    throw RecordingRecognitionError.sessionMissing
                }
            } catch {
                reportFailure(error, prefix: "The transcript could not be saved")
                return
            }

            onErrorMessageChange?(nil)
            finishRecognitionState()
        } catch is CancellationError {
            finishRecognitionState()
        } catch {
            reportFailure(error)
        }
    }

    private func runBatchRecognition(
        for sessions: [AudioCapture],
        locale: Locale
    ) async {
        let totalCount = sessions.count
        var failedSessionTitles: [String] = []

        for (index, session) in sessions.enumerated() {
            if Task.isCancelled {
                finishRecognitionState()
                return
            }

            guard let systemAudioURL = session.track(for: .systemAudio)?.fileURL else {
                failedSessionTitles.append(session.title)
                continue
            }

            let progressMessage = batchRecognitionMessage(currentIndex: index, totalCount: totalCount)
            updateState(
                sessionID: session.id,
                progress: SavedTranscriptionProgress(
                    fractionCompleted: 0,
                    message: progressMessage
                )
            )

            do {
                let transcriptPayload = try await transcriber.transcribeSystemAudioFile(
                    at: systemAudioURL,
                    locale: locale
                ) { [weak self] progress in
                    guard let self, self.recognizingSessionID == session.id else { return }
                    self.updateState(
                        sessionID: session.id,
                        progress: SavedTranscriptionProgress(
                            fractionCompleted: progress.fractionCompleted,
                            message: progressMessage
                        )
                    )
                }

                try Task.checkCancellation()

                let trimmedTranscript = transcriptPayload.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedTranscript.isEmpty else {
                    failedSessionTitles.append(session.title)
                    continue
                }

                let didPersist = try library.applyRecognitionPayload(transcriptPayload, toSessionWithID: session.id)
                if !didPersist {
                    failedSessionTitles.append(session.title)
                }
            } catch is CancellationError {
                finishRecognitionState()
                return
            } catch {
                failedSessionTitles.append(session.title)
                logger.error(
                    "Saved transcription failed for batch session \(session.id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
            }
        }

        if failedSessionTitles.isEmpty {
            onErrorMessageChange?(nil)
        } else {
            let sampleTitles = failedSessionTitles.prefix(3).joined(separator: ", ")
            let suffix = failedSessionTitles.count > 3 ? " and more" : ""
            onErrorMessageChange?("Some selected recordings could not be recognized: \(sampleTitles)\(suffix).")
        }

        finishRecognitionState()
    }

    private func updateState(sessionID: UUID?, progress: SavedTranscriptionProgress?) {
        recognizingSessionID = sessionID
        recognitionProgress = progress
        onStateChange?(recognizingSessionID, recognitionProgress)
    }

    private func finishRecognitionState() {
        recognitionTask = nil
        updateState(sessionID: nil, progress: nil)
    }

    private func reportFailure(_ error: Error, prefix: String? = nil) {
        let baseMessage = error.localizedDescription
        let resolvedMessage = prefix.map { "\($0): \(baseMessage)" } ?? baseMessage

        logger.error("Saved transcription failed: \(resolvedMessage, privacy: .public)")
        onErrorMessageChange?(resolvedMessage)
        finishRecognitionState()
    }

    private func batchRecognitionMessage(currentIndex: Int, totalCount: Int) -> String {
        if totalCount <= 1 {
            return "Preparing transcription"
        }

        return "Recognizing \(currentIndex + 1) of \(totalCount)"
    }

    private func uniqueSessionsPreservingOrder(_ sessions: [AudioCapture]) -> [AudioCapture] {
        var seenSessionIDs = Set<UUID>()
        var uniqueSessions: [AudioCapture] = []

        for session in sessions where seenSessionIDs.insert(session.id).inserted {
            uniqueSessions.append(session)
        }

        return uniqueSessions
    }
}

private enum RecordingRecognitionError: LocalizedError {
    case noSpeechDetected
    case sessionMissing

    var errorDescription: String? {
        switch self {
        case .noSpeechDetected:
            return "No recognizable speech was found in the saved system audio track."
        case .sessionMissing:
            return "The selected recording no longer exists in the library."
        }
    }
}
