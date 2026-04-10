
import AVFAudio
import Foundation
import OSLog
import Speech

private struct AudioFormatSignature: Equatable {
    let sampleRate: Double
    let channelCount: AVAudioChannelCount
    let commonFormat: AVAudioCommonFormat
    let isInterleaved: Bool

    init(_ format: AVAudioFormat) {
        sampleRate = format.sampleRate
        channelCount = format.channelCount
        commonFormat = format.commonFormat
        isInterleaved = format.isInterleaved
    }
}

private struct QueuedLiveTranscriptSegment {
    let index: Int
    let url: URL
    let duration: TimeInterval
}

final class LiveSystemAudioTranscriber {
    typealias UpdateHandler = @MainActor (LiveTranscriptSnapshot) -> Void

    private let locale: Locale
    private let updateHandler: UpdateHandler
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Attentus", category: "LiveTranscript")
    private let savedTranscriber = SavedRecordingTranscriber()
    private let fileManager = FileManager.default
    private let stateLock = NSLock()
    private let segmentDuration: TimeInterval = 3.5
    private let minimumSegmentDuration: TimeInterval = 1

    private var resolvedLocale: Locale?
    private var currentSegmentFile: AVAudioFile?
    private var currentSegmentURL: URL?
    private var currentSegmentFormatSignature: AudioFormatSignature?
    private var currentSegmentSampleRate: Double = 0
    private var currentSegmentFrameCount: AVAudioFramePosition = 0
    private var nextSegmentIndex = 0
    private var queuedTranscriptionTask: Task<Void, Never>?
    private var finalSegments: [LiveTranscriptSegment] = []
    private var hasLoggedFirstBuffer = false
    private var snapshot = LiveTranscriptSnapshot(
        phase: .preparing,
        segments: [],
        volatileText: ""
    )

    init(locale: Locale, updateHandler: @escaping UpdateHandler) {
        self.locale = locale
        self.updateHandler = updateHandler
    }

    func start() async {
        await publish(snapshot)

        guard SpeechTranscriber.isAvailable else {
            await markUnavailable(with: "Live transcription is unavailable on this Mac.")
            return
        }

        let resolvedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: locale) ?? locale
        let transcriber = SpeechTranscriber(
            locale: resolvedLocale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults],
            attributeOptions: [.audioTimeRange]
        )

        do {
            try await ensureAssetsInstalledIfNeeded(for: transcriber, locale: resolvedLocale)
        } catch {
            await markUnavailable(with: error.localizedDescription)
            return
        }

        let listeningSnapshot = withStateLock { () -> LiveTranscriptSnapshot in
            self.resolvedLocale = resolvedLocale
            snapshot.phase = .listening
            return makeSnapshot(phaseOverride: .listening)
        }

        logger.notice(
            "Prepared chunked live transcription: locale=\(resolvedLocale.identifier, privacy: .public) segmentDuration=\(self.segmentDuration, privacy: .public)"
        )
        await publish(listeningSnapshot)
    }

    func appendSystemAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        do {
            let sealedSegment = try withStateLock {
                try appendBufferLocked(buffer)
            }

            if let sealedSegment {
                enqueueTranscription(for: sealedSegment)
            }
        } catch {
            let failureSnapshot = withStateLock { () -> LiveTranscriptSnapshot in
                snapshot.phase = .failed("Live transcription stopped because the system audio stream could not be prepared.")
                discardCurrentSegmentLocked()
                return makeSnapshot(phaseOverride: snapshot.phase)
            }

            logger.error("Failed to buffer live system audio: \(error.localizedDescription, privacy: .public)")
            Task {
                await publish(failureSnapshot)
            }
        }
    }

    func stop() async -> PersistedTranscriptPayload? {
        let finalSnapshot = withStateLock { () -> LiveTranscriptSnapshot in
            discardCurrentSegmentLocked()

            let finalSnapshot = makeSnapshot(phaseOverride: snapshot.phase)

            resolvedLocale = nil
            queuedTranscriptionTask = nil
            finalSegments.removeAll()
            hasLoggedFirstBuffer = false
            nextSegmentIndex = 0
            snapshot = .hidden

            return finalSnapshot
        }

        let combinedText = finalSnapshot.combinedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let payload = finalSnapshot.persistedTranscriptPayload {
            return payload
        }

        guard !combinedText.isEmpty else { return nil }
        let segments = TranscriptBrowserSegmentation
            .segments(from: combinedText)
            .map {
                TranscriptSegmentPayload(
                    orderIndex: $0.id,
                    text: $0.text,
                    startTimeSeconds: nil,
                    endTimeSeconds: nil
                )
            }

        guard !segments.isEmpty else { return nil }
        return PersistedTranscriptPayload(segments: segments)
    }

    private func appendBufferLocked(_ buffer: AVAudioPCMBuffer) throws -> QueuedLiveTranscriptSegment? {
        guard case .listening = snapshot.phase else {
            return nil
        }

        if !hasLoggedFirstBuffer {
            hasLoggedFirstBuffer = true
            logger.notice(
                "Received first live system audio buffer: sourceRate=\(buffer.format.sampleRate, privacy: .public) channels=\(Int(buffer.format.channelCount), privacy: .public) frames=\(Int(buffer.frameLength), privacy: .public)"
            )
        }

        let incomingSignature = AudioFormatSignature(buffer.format)
        var sealedSegment: QueuedLiveTranscriptSegment?

        if currentSegmentFile != nil, currentSegmentFormatSignature != incomingSignature {
            sealedSegment = finalizeCurrentSegmentLocked(minimumDuration: minimumSegmentDuration)
        }

        if currentSegmentFile == nil {
            try openNewSegmentLocked(using: buffer.format)
        }

        try currentSegmentFile?.write(from: buffer)
        currentSegmentFrameCount += AVAudioFramePosition(buffer.frameLength)

        if currentSegmentDurationLocked() >= segmentDuration {
            return finalizeCurrentSegmentLocked(minimumDuration: minimumSegmentDuration) ?? sealedSegment
        }

        return sealedSegment
    }

    private func openNewSegmentLocked(using format: AVAudioFormat) throws {
        let segmentURL = fileManager.temporaryDirectory
            .appendingPathComponent("attentus-live-\(UUID().uuidString)")
            .appendingPathExtension("caf")

        currentSegmentFile = try AVAudioFile(forWriting: segmentURL, settings: format.settings)
        currentSegmentURL = segmentURL
        currentSegmentFormatSignature = AudioFormatSignature(format)
        currentSegmentSampleRate = format.sampleRate
        currentSegmentFrameCount = 0
    }

    private func finalizeCurrentSegmentLocked(minimumDuration: TimeInterval) -> QueuedLiveTranscriptSegment? {
        guard let currentSegmentURL else {
            return nil
        }

        let segmentIndex = nextSegmentIndex
        nextSegmentIndex += 1
        let segmentDuration = currentSegmentDurationLocked()

        currentSegmentFile = nil
        self.currentSegmentURL = nil
        currentSegmentFormatSignature = nil
        currentSegmentSampleRate = 0
        currentSegmentFrameCount = 0

        guard segmentDuration >= minimumSegmentDuration else {
            try? fileManager.removeItem(at: currentSegmentURL)
            return nil
        }

        return QueuedLiveTranscriptSegment(
            index: segmentIndex,
            url: currentSegmentURL,
            duration: segmentDuration
        )
    }

    private func discardCurrentSegmentLocked() {
        guard let currentSegmentURL else {
            currentSegmentFile = nil
            currentSegmentFormatSignature = nil
            currentSegmentSampleRate = 0
            currentSegmentFrameCount = 0
            return
        }

        currentSegmentFile = nil
        self.currentSegmentURL = nil
        currentSegmentFormatSignature = nil
        currentSegmentSampleRate = 0
        currentSegmentFrameCount = 0
        try? fileManager.removeItem(at: currentSegmentURL)
    }

    private func currentSegmentDurationLocked() -> TimeInterval {
        guard currentSegmentSampleRate > 0 else { return 0 }
        return Double(currentSegmentFrameCount) / currentSegmentSampleRate
    }

    private func enqueueTranscription(for segment: QueuedLiveTranscriptSegment) {
        let previousTask = withStateLock { queuedTranscriptionTask }
        let resolvedLocale = withStateLock { self.resolvedLocale ?? locale }
        let logger = self.logger
        let savedTranscriber = self.savedTranscriber
        let fileManager = self.fileManager

        let task = Task { [weak self, previousTask] in
            _ = await previousTask?.result

            do {
                let transcriptPayload = try await savedTranscriber.transcribeSystemAudioFile(
                    at: segment.url,
                    locale: resolvedLocale
                ) { _ in }

                guard let self else { return }
                await self.commitTranscriptSegment(
                    transcriptPayload.text.trimmingCharacters(in: .whitespacesAndNewlines),
                    segmentIndex: segment.index
                )
            } catch is CancellationError {
                return
            } catch {
                if !Self.isNoSpeechDetected(error) {
                    logger.error(
                        "Live transcript segment \(segment.index, privacy: .public) failed after \(segment.duration, privacy: .public)s: \(error.localizedDescription, privacy: .public)"
                    )
                }
            }

            try? fileManager.removeItem(at: segment.url)
        }

        withStateLock {
            queuedTranscriptionTask = task
        }
    }

    private func commitTranscriptSegment(_ transcriptText: String, segmentIndex: Int) async {
        guard !transcriptText.isEmpty else { return }

        let nextSnapshot = withStateLock { () -> LiveTranscriptSnapshot in
            finalSegments.append(
                LiveTranscriptSegment(
                    id: segmentIndex,
                    text: transcriptText
                )
            )
            finalSegments.sort { $0.id < $1.id }
            snapshot.phase = .listening
            return makeSnapshot(phaseOverride: .listening)
        }

        logger.notice(
            "Committed live transcript segment \(segmentIndex, privacy: .public) characters=\(transcriptText.count, privacy: .public)"
        )
        await publish(nextSnapshot)
    }

    @MainActor
    private func markUnavailable(with message: String) async {
        logger.notice("\(message, privacy: .public)")
        let unavailableSnapshot = withStateLock { () -> LiveTranscriptSnapshot in
            snapshot.phase = .unavailable(message)
            return makeSnapshot(phaseOverride: .unavailable(message))
        }
        await publish(unavailableSnapshot)
    }

    private func ensureAssetsInstalledIfNeeded(for transcriber: SpeechTranscriber, locale: Locale) async throws {
        switch await AssetInventory.status(forModules: [transcriber]) {
        case .installed:
            return
        case .supported:
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
                throw LiveTranscriptionAvailabilityError.assetInstallationUnavailable(localeDisplayName(for: locale))
            }

            try await request.downloadAndInstall()
        case .downloading:
            throw LiveTranscriptionAvailabilityError.assetsStillDownloading(localeDisplayName(for: locale))
        case .unsupported:
            throw LiveTranscriptionAvailabilityError.unsupportedLocale
        @unknown default:
            throw LiveTranscriptionAvailabilityError.assetStatusUnavailable
        }
    }

    private func makeSnapshot(phaseOverride: LiveTranscriptPhase) -> LiveTranscriptSnapshot {
        LiveTranscriptSnapshot(
            phase: phaseOverride,
            segments: finalSegments,
            volatileText: ""
        )
    }

    private func publish(_ snapshot: LiveTranscriptSnapshot) async {
        await MainActor.run {
            updateHandler(snapshot)
        }
    }

    private func localeDisplayName(for locale: Locale) -> String {
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    private static func isNoSpeechDetected(_ error: Error) -> Bool {
        error.localizedDescription == "No recognizable speech was found in the saved system audio track."
    }

    private func withStateLock<T>(_ body: () throws -> T) rethrows -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return try body()
    }
}

private enum LiveTranscriptionAvailabilityError: LocalizedError {
    case unsupportedLocale
    case assetsStillDownloading(String)
    case assetInstallationUnavailable(String)
    case assetStatusUnavailable

    var errorDescription: String? {
        switch self {
        case .unsupportedLocale:
            return "The selected speech locale is unavailable for live transcription."
        case .assetsStillDownloading(let localeName):
            return "Speech assets for \(localeName) are still downloading."
        case .assetInstallationUnavailable(let localeName):
            return "Speech assets for \(localeName) could not be installed."
        case .assetStatusUnavailable:
            return "Attentus could not determine speech asset availability for live transcription."
        }
    }
}
