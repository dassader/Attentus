import Combine
import Foundation
import OSLog
import SwiftData

@MainActor
final class RecordingController: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isBusy = false
    @Published private(set) var elapsedTime: TimeInterval = 0
    @Published private(set) var activeSessionID: UUID?
    @Published private(set) var activeSessionTitle: String?
    @Published private(set) var activeSessionStartedAt: Date?
    @Published private(set) var lastErrorMessage: String?
    @Published private(set) var liveTranscriptSnapshot = LiveTranscriptSnapshot.hidden
    @Published private(set) var isLiveTranscriptPanelVisible = false
    @Published private(set) var recognizingSessionID: UUID?
    @Published private(set) var recognitionProgress: SavedTranscriptionProgress?

    private let logger: Logger
    private let calendarTitleResolver: CalendarEventTitleResolver
    private let defaults: UserDefaults
    private let fileStore: RecordingFileStore
    private let library: RecordingLibrary
    private let sessionFactory: RecordingSessionFactory
    private let importExportCoordinator: RecordingImportExportCoordinator
    private let recognitionCoordinator: RecordingRecognitionCoordinator
    private let liveTranscriptPanelController: LiveTranscriptPanelController
    private let transcriptPreviewPanelController: TranscriptPreviewPanelController
    private let silencePromptMonitor: RecordingSilencePromptMonitor
    private let speechLocaleKey = "preflight.speechLocale.identifier"

    private var activeSession: AudioCapture?
    private var captureSession: DualTrackCaptureSession?
    private var liveSystemAudioTranscriber: LiveSystemAudioTranscriber?
    private var elapsedTask: Task<Void, Never>?
    private var stopRecordingTask: Task<Void, Never>?

    init(modelContext: ModelContext) {
        let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Attentus", category: "RecordingLibrary")
        let defaults = UserDefaults.standard
        let fileStore = RecordingFileStore()
        let library = RecordingLibrary(modelContext: modelContext)
        let sessionFactory = RecordingSessionFactory()
        let importExportCoordinator = RecordingImportExportCoordinator(
            fileStore: fileStore,
            sessionFactory: sessionFactory
        )
        let recognitionCoordinator = RecordingRecognitionCoordinator(
            library: library,
            logger: logger
        )
        let liveTranscriptPanelController = LiveTranscriptPanelController()
        let transcriptPreviewPanelController = TranscriptPreviewPanelController()
        let silencePromptMonitor = RecordingSilencePromptMonitor(defaults: defaults)

        self.logger = logger
        self.calendarTitleResolver = CalendarEventTitleResolver()
        self.defaults = defaults
        self.fileStore = fileStore
        self.library = library
        self.sessionFactory = sessionFactory
        self.importExportCoordinator = importExportCoordinator
        self.recognitionCoordinator = recognitionCoordinator
        self.liveTranscriptPanelController = liveTranscriptPanelController
        self.transcriptPreviewPanelController = transcriptPreviewPanelController
        self.silencePromptMonitor = silencePromptMonitor

        liveTranscriptPanelController.visibilityDidChange = { [weak self] isVisible in
            self?.isLiveTranscriptPanelVisible = isVisible
        }
        recognitionCoordinator.onStateChange = { [weak self] sessionID, progress in
            self?.recognizingSessionID = sessionID
            self?.recognitionProgress = progress
        }
        recognitionCoordinator.onErrorMessageChange = { [weak self] message in
            self?.lastErrorMessage = message
        }
        silencePromptMonitor.onStopRequested = { [weak self] in
            Task { @MainActor in
                await self?.stopRecording()
            }
        }
    }

    func startRecording() async {
        guard !isRecording, !isBusy else { return }

        logger.notice("Start recording requested")
        isBusy = true
        lastErrorMessage = nil

        let sessionStart = Date()
        let fallbackTitle = Self.makeDefaultSessionTitle()
        let liveSystemAudioTranscriber = await prepareLiveSystemAudioTranscriber()

        do {
            try RecordingPermissionValidator.validateCapturePermissions()
            let title = await calendarTitleResolver.bestEffortTitle(for: sessionStart, fallback: fallbackTitle)
            let urls = try fileStore.makeTrackURLs(for: sessionStart)
            let session = sessionFactory.makeRecordingSession(
                title: title,
                startedAt: sessionStart,
                microphoneURL: urls.microphone,
                systemAudioURL: urls.systemAudio
            )

            try library.insertSession(session)

            activeSession = session
            activeSessionID = session.id
            activeSessionTitle = title
            activeSessionStartedAt = sessionStart

            let captureSession = try await DualTrackCaptureSession(
                microphoneURL: urls.microphone,
                systemAudioURL: urls.systemAudio,
                systemAudioBufferHandler: { [weak liveSystemAudioTranscriber] pcmBuffer in
                    liveSystemAudioTranscriber?.appendSystemAudioBuffer(pcmBuffer)
                }
            )
            try await captureSession.start()
            logger.notice("Capture session started for recording \(session.id.uuidString, privacy: .public)")

            self.captureSession = captureSession
            self.liveSystemAudioTranscriber = liveSystemAudioTranscriber
            isRecording = true
            isBusy = false
            elapsedTime = 0
            startElapsedClock(from: sessionStart)
            liveTranscriptPanelController.show(with: self)
            logger.notice("Recording entered active state for session \(session.id.uuidString, privacy: .public)")
        } catch {
            logger.error("Start recording failed: \(error.localizedDescription, privacy: .public)")
            if let liveSystemAudioTranscriber {
                _ = await liveSystemAudioTranscriber.stop()
            }
            cleanupFailedStart()
            lastErrorMessage = error.localizedDescription
            isBusy = false
        }
    }

    func stopRecording() async {
        await stopRecordingIfNeeded(force: false)
    }

    func prepareForQuit() async {
        await recognitionCoordinator.cancelAndWait()

        if isRecording || captureSession != nil {
            await stopRecordingIfNeeded(force: true)
            return
        }

        if activeSession != nil {
            await discardIncompleteRecordingBeforeQuit()
        }
    }

    func showLiveTranscriptPanel() {
        guard isRecording else { return }
        liveTranscriptPanelController.show(with: self)
    }

    func hideLiveTranscriptPanel() {
        liveTranscriptPanelController.hide()
    }

    func showTranscriptPreview(title: String, segments: [LiveTranscriptSegment]) {
        transcriptPreviewPanelController.show(title: title, segments: segments)
    }

    func hideTranscriptPreview() {
        transcriptPreviewPanelController.hide()
    }

    func rename(_ session: AudioCapture, to proposedTitle: String) {
        let trimmedTitle = proposedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }

        do {
            try library.rename(session, to: trimmedTitle)
        } catch {
            lastErrorMessage = "The recording title could not be updated: \(error.localizedDescription)"
        }
    }

    func saveUserNotes(_ proposedNotes: String, for session: AudioCapture) -> Bool {
        let resolvedNotes = proposedNotes.nilIfBlank == nil ? nil : proposedNotes

        do {
            try library.saveUserNotes(resolvedNotes, for: session)
            return true
        } catch {
            lastErrorMessage = "The notes could not be saved: \(error.localizedDescription)"
            logger.error(
                "Failed to save user notes for recording \(session.id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
            return false
        }
    }

    func delete(_ session: AudioCapture) {
        do {
            try library.removeSessions([session])
            fileStore.removeFiles(for: session)
        } catch {
            let message = "The recording could not be removed from the library: \(error.localizedDescription)"
            lastErrorMessage = message
            logger.error("\(message, privacy: .public)")
        }
    }

    func delete(_ sessions: [AudioCapture]) {
        let deletableSessions = uniqueSessionsPreservingOrder(sessions).filter { $0.status != .recording }
        guard !deletableSessions.isEmpty else { return }

        if deletableSessions.count == 1, let session = deletableSessions.first {
            delete(session)
            return
        }

        guard !isRecording, !isBusy, !recognitionCoordinator.isRecognizing else { return }

        do {
            try library.removeSessions(deletableSessions)
            deletableSessions.forEach { fileStore.removeFiles(for: $0) }
        } catch {
            let message = "The selected recordings could not be removed from the library: \(error.localizedDescription)"
            lastErrorMessage = message
            logger.error("\(message, privacy: .public)")
        }
    }

    func exportAudio(for session: AudioCapture, kind: AudioExportKind) {
        do {
            lastErrorMessage = try importExportCoordinator.exportAudio(for: session, kind: kind)
        } catch {
            lastErrorMessage = error.localizedDescription
            logger.error("Audio export failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func exportTranscript(for session: AudioCapture) {
        lastErrorMessage = importExportCoordinator.exportTranscript(for: session)
    }

    func deleteAudio(for session: AudioCapture) {
        guard session.status != .recording else { return }
        guard !isBusy, !recognitionCoordinator.isRecognizing else { return }
        guard session.hasTranscript else { return }

        let deletionResult = fileStore.removeAudioFiles(for: session)
        guard deletionResult.removedAnyAudio || !deletionResult.failedKinds.isEmpty else { return }

        do {
            try library.removeSavedAudio(for: session, removedKinds: deletionResult.removedKinds)

            if deletionResult.failedKinds.isEmpty {
                lastErrorMessage = nil
            } else {
                let failedTitles = deletionResult.failedKinds.keys.map(\.title).sorted().joined(separator: ", ")
                lastErrorMessage = "Some audio files could not be deleted: \(failedTitles)."
            }
        } catch {
            lastErrorMessage = "Audio files were removed, but the library could not be updated: \(error.localizedDescription)"
        }
    }

    func importSystemAudioRecording() {
        guard !isRecording, !isBusy, !recognitionCoordinator.isRecognizing else { return }

        do {
            guard let session = try importExportCoordinator.importSystemAudioRecording() else { return }
            try library.insertSession(session)
            lastErrorMessage = nil
        } catch {
            let message = "The audio file could not be imported: \(error.localizedDescription)"
            lastErrorMessage = message
            logger.error("\(message, privacy: .public)")
        }
    }

    func recognize(_ session: AudioCapture) {
        recognitionCoordinator.recognize(session, locale: configuredSpeechLocale())
    }

    func recognize(_ sessions: [AudioCapture]) {
        guard !isRecording, !isBusy else { return }
        recognitionCoordinator.recognize(sessions, locale: configuredSpeechLocale())
    }

    func clearLastErrorMessage() {
        lastErrorMessage = nil
    }

    func finishRecording(for session: AudioCapture) {
        if activeSessionID == session.id, isRecording {
            Task {
                await stopRecording()
            }
            return
        }

        _ = finalizePendingRecording(session)
    }

    func resetAllRecognitionData() -> Bool {
        guard !isRecording, !isBusy, !recognitionCoordinator.isRecognizing else { return false }

        do {
            let updatedSessionCount = try library.clearRecognitionData()
            lastErrorMessage = nil
            logger.notice("Cleared recognition data for \(updatedSessionCount, privacy: .public) recordings")
            return true
        } catch {
            let message = "Recognition data could not be cleared: \(error.localizedDescription)"
            lastErrorMessage = message
            logger.error("\(message, privacy: .public)")
            return false
        }
    }

    func finalizePendingRecording(_ session: AudioCapture) -> Bool {
        guard !isRecording, !isBusy, !recognitionCoordinator.isRecognizing else { return false }

        do {
            let updatedSessionCount = try library.finalizePendingSessions([session])
            lastErrorMessage = nil
            logger.notice("Finalized \(updatedSessionCount, privacy: .public) unfinished recording")
            return updatedSessionCount > 0
        } catch {
            let message = "The recording could not be finalized: \(error.localizedDescription)"
            lastErrorMessage = message
            logger.error("\(message, privacy: .public)")
            return false
        }
    }

    func finalizePendingRecordings() -> Bool {
        guard !isRecording, !isBusy, !recognitionCoordinator.isRecognizing else { return false }

        do {
            let updatedSessionCount = try library.finalizePendingSessions(try library.fetchAllSessions())
            lastErrorMessage = nil
            logger.notice("Finalized \(updatedSessionCount, privacy: .public) unfinished recordings")
            return updatedSessionCount > 0
        } catch {
            let message = "Unfinished recordings could not be finalized: \(error.localizedDescription)"
            lastErrorMessage = message
            logger.error("\(message, privacy: .public)")
            return false
        }
    }

    func deletePendingRecordings() -> Bool {
        guard !isRecording, !isBusy, !recognitionCoordinator.isRecognizing else { return false }

        do {
            let pendingSessions = try library.fetchAllSessions().filter(\.hasPendingFinalization)
            try library.removeSessions(pendingSessions)

            for session in pendingSessions {
                fileStore.removeFiles(for: session)
            }

            lastErrorMessage = nil
            logger.notice("Deleted \(pendingSessions.count, privacy: .public) pending recordings")
            return true
        } catch {
            let message = "Pending recordings could not be deleted: \(error.localizedDescription)"
            lastErrorMessage = message
            logger.error("\(message, privacy: .public)")
            return false
        }
    }

    private func prepareLiveSystemAudioTranscriber() async -> LiveSystemAudioTranscriber? {
        liveTranscriptSnapshot = LiveTranscriptSnapshot(
            phase: .preparing,
            segments: [],
            volatileText: ""
        )

        let transcriber = LiveSystemAudioTranscriber(locale: configuredSpeechLocale()) { [weak self] snapshot in
            self?.handleLiveTranscriptUpdate(snapshot)
        }
        await transcriber.start()

        switch liveTranscriptSnapshot.phase {
        case .listening:
            return transcriber
        case .preparing, .hidden, .unavailable, .failed:
            return nil
        }
    }

    private func configuredSpeechLocale() -> Locale {
        if let storedIdentifier = defaults.string(forKey: speechLocaleKey), !storedIdentifier.isEmpty {
            return Locale(identifier: storedIdentifier)
        }

        return .autoupdatingCurrent
    }

    private func handleLiveTranscriptUpdate(_ snapshot: LiveTranscriptSnapshot) {
        let previousSnapshot = liveTranscriptSnapshot
        liveTranscriptSnapshot = snapshot
        silencePromptMonitor.handleSnapshotUpdate(
            snapshot,
            previousSnapshot: previousSnapshot,
            isRecording: isRecording,
            isBusy: isBusy
        )

        guard let activeSession, let transcriptPayload = snapshot.persistedTranscriptPayload else {
            return
        }

        do {
            try library.saveLiveTranscript(transcriptPayload, for: activeSession)
        } catch {
            logger.error("Live transcript segments could not be saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func resetLiveTranscriptState() {
        liveTranscriptSnapshot = .hidden
        liveTranscriptPanelController.hide()
        silencePromptMonitor.reset()
    }

    private func cleanupFailedStart() {
        elapsedTask?.cancel()
        elapsedTask = nil
        captureSession = nil
        liveSystemAudioTranscriber = nil
        isRecording = false
        elapsedTime = 0
        activeSessionTitle = nil
        activeSessionStartedAt = nil
        activeSessionID = nil

        guard let activeSession else {
            resetLiveTranscriptState()
            return
        }

        fileStore.cleanupFailedStartArtifacts(for: activeSession)
        try? library.discardSession(activeSession)
        self.activeSession = nil
        resetLiveTranscriptState()
    }

    private func stopRecordingIfNeeded(force: Bool) async {
        if let stopRecordingTask {
            await stopRecordingTask.value
            return
        }

        guard let captureSession, let activeSession else { return }
        guard force || (isRecording && !isBusy) else { return }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }

            logger.notice("Stop recording requested for session \(activeSession.id.uuidString, privacy: .public)")
            self.isBusy = true
            let endedAt = Date()
            logger.notice("Stopping capture session for session \(activeSession.id.uuidString, privacy: .public)")
            let summaries = await captureSession.stop()
            logger.notice("Capture session stopped for session \(activeSession.id.uuidString, privacy: .public)")
            let transcriptPayload = await self.liveSystemAudioTranscriber?.stop()
            logger.notice("Finalizing session \(activeSession.id.uuidString, privacy: .public)")

            do {
                try self.library.finalize(
                    session: activeSession,
                    endedAt: endedAt,
                    summaries: summaries,
                    transcriptPayload: transcriptPayload
                )
            } catch {
                self.lastErrorMessage = "Recording stopped, but the library could not be updated: \(error.localizedDescription)"
            }
            logger.notice("Session finalized \(activeSession.id.uuidString, privacy: .public)")

            self.captureSession = nil
            self.liveSystemAudioTranscriber = nil
            self.activeSession = nil
            self.activeSessionID = nil
            self.activeSessionTitle = nil
            self.activeSessionStartedAt = nil
            self.isRecording = false
            self.isBusy = false
            self.elapsedTime = 0
            self.elapsedTask?.cancel()
            self.elapsedTask = nil
            self.resetLiveTranscriptState()
            self.stopRecordingTask = nil
        }

        stopRecordingTask = task
        await task.value
    }

    private func discardIncompleteRecordingBeforeQuit() async {
        logger.notice("Discarding incomplete recording state before quit")
        _ = await liveSystemAudioTranscriber?.stop()
        cleanupFailedStart()
        isBusy = false
    }

    private func startElapsedClock(from startedAt: Date) {
        elapsedTask?.cancel()
        elapsedTask = Task { [weak self] in
            guard let self else { return }

            while !Task.isCancelled {
                self.elapsedTime = Date().timeIntervalSince(startedAt)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func uniqueSessionsPreservingOrder(_ sessions: [AudioCapture]) -> [AudioCapture] {
        var seenSessionIDs = Set<UUID>()
        var uniqueSessions: [AudioCapture] = []

        for session in sessions where seenSessionIDs.insert(session.id).inserted {
            uniqueSessions.append(session)
        }

        return uniqueSessions
    }

    private static func makeDefaultSessionTitle() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let token = String((0..<6).compactMap { _ in alphabet.randomElement() })
        return "Session \(token)"
    }
}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
