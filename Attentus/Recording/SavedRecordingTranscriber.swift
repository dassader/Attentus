
@preconcurrency import AVFAudio
import CoreMedia
import Foundation
import Speech

private struct SavedTranscriptionSegment {
    let range: CMTimeRange
    let text: String
}

private actor SavedTranscriptionAccumulator {
    private var finalSegments: [SavedTranscriptionSegment] = []
    private var furthestProcessedTime: Double = 0

    func append(_ result: SpeechTranscriber.Result) -> Double {
        let rangeEnd = CMTimeGetSeconds(CMTimeRangeGetEnd(result.range))
        if rangeEnd.isFinite {
            furthestProcessedTime = max(furthestProcessedTime, rangeEnd)
        }

        guard result.isFinal else { return furthestProcessedTime }

        let resolvedText = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedText.isEmpty else { return furthestProcessedTime }

        let segment = SavedTranscriptionSegment(range: result.range, text: resolvedText)
        finalSegments.removeAll { rangesOverlap($0.range, segment.range) }
        finalSegments.append(segment)
        finalSegments.sort { CMTimeCompare($0.range.start, $1.range.start) < 0 }
        return furthestProcessedTime
    }

    func finalPayload() -> PersistedTranscriptPayload? {
        let orderedSegments = finalSegments.enumerated().compactMap { index, segment -> TranscriptSegmentPayload? in
            let trimmedText = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedText.isEmpty else { return nil }

            let startTimeSeconds = CMTimeGetSeconds(segment.range.start)
            let endTimeSeconds = CMTimeGetSeconds(CMTimeRangeGetEnd(segment.range))

            return TranscriptSegmentPayload(
                orderIndex: index,
                text: trimmedText,
                startTimeSeconds: startTimeSeconds.isFinite ? startTimeSeconds : nil,
                endTimeSeconds: endTimeSeconds.isFinite ? endTimeSeconds : nil
            )
        }

        let resolvedText = orderedSegments
            .map(\.text)
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !resolvedText.isEmpty else { return nil }
        return PersistedTranscriptPayload(segments: orderedSegments)
    }

    private func rangesOverlap(_ lhs: CMTimeRange, _ rhs: CMTimeRange) -> Bool {
        CMTimeCompare(lhs.start, CMTimeRangeGetEnd(rhs)) < 0 &&
        CMTimeCompare(rhs.start, CMTimeRangeGetEnd(lhs)) < 0
    }
}

actor SavedRecordingTranscriber {
    typealias ProgressHandler = @MainActor (SavedTranscriptionProgress) -> Void

    func transcribeSystemAudioFile(
        at fileURL: URL,
        locale: Locale,
        progressHandler: @escaping ProgressHandler
    ) async throws -> PersistedTranscriptPayload {
        let resolvedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: locale) ?? locale
        let transcriber = SpeechTranscriber(
            locale: resolvedLocale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults],
            attributeOptions: [.audioTimeRange]
        )

        try await ensureAssetsInstalledIfNeeded(for: transcriber, progressHandler: progressHandler)

        let naturalAudioFile = try AVAudioFile(forReading: fileURL)
        let naturalFormat = naturalAudioFile.processingFormat
        let totalDuration = max(Double(naturalAudioFile.length) / max(naturalFormat.sampleRate, 1), 0.1)

        await progressHandler(
            SavedTranscriptionProgress(
                fractionCompleted: 0.08,
                message: "Preparing transcription"
            )
        )

        let analyzer = SpeechAnalyzer(
            modules: [transcriber],
            options: SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .whileInUse)
        )
        try await analyzer.prepareToAnalyze(in: naturalFormat)

        let accumulator = SavedTranscriptionAccumulator()
        let resultsTask = Task<Void, Error> {
            for try await result in transcriber.results {
                let processedSeconds = await accumulator.append(result)
                let recognitionProgress = Self.recognitionProgress(
                    processedSeconds: processedSeconds,
                    totalDuration: totalDuration
                )

                await progressHandler(
                    SavedTranscriptionProgress(
                        fractionCompleted: recognitionProgress,
                        message: "Recognizing system audio"
                    )
                )
            }
        }

        do {
            if let lastSample = try await analyzer.analyzeSequence(from: naturalAudioFile) {
                try await analyzer.finalizeAndFinish(through: lastSample)
            } else {
                await analyzer.cancelAndFinishNow()
            }

            try await resultsTask.value
        } catch {
            resultsTask.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }

        await progressHandler(
            SavedTranscriptionProgress(
                fractionCompleted: 1,
                message: "Finishing transcript"
            )
        )

        guard let payload = await accumulator.finalPayload() else {
            throw SavedRecordingTranscriberError.noSpeechDetected
        }

        return payload
    }

    private static func recognitionProgress(processedSeconds: Double, totalDuration: Double) -> Double {
        guard totalDuration > 0 else { return 0.9 }
        let normalized = min(max(processedSeconds / totalDuration, 0), 1)
        return 0.12 + normalized * 0.82
    }

    private func ensureAssetsInstalledIfNeeded(
        for transcriber: SpeechTranscriber,
        progressHandler: @escaping ProgressHandler
    ) async throws {
        switch await AssetInventory.status(forModules: [transcriber]) {
        case .installed:
            return
        case .supported:
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
                throw SavedRecordingTranscriberError.assetInstallationUnavailable
            }

            let observation = request.progress.observe(\.fractionCompleted, options: [.initial, .new]) { progress, _ in
                let mappedProgress = progress.fractionCompleted * 0.08
                Task { @MainActor in
                    progressHandler(
                        SavedTranscriptionProgress(
                            fractionCompleted: mappedProgress,
                            message: "Downloading speech assets"
                        )
                    )
                }
            }

            defer {
                observation.invalidate()
            }

            try await request.downloadAndInstall()
        case .downloading:
            throw SavedRecordingTranscriberError.assetsStillDownloading
        case .unsupported:
            throw SavedRecordingTranscriberError.unsupportedLocale
        @unknown default:
            throw SavedRecordingTranscriberError.unsupportedLocale
        }
    }
}

private enum SavedRecordingTranscriberError: LocalizedError {
    case unsupportedLocale
    case assetsStillDownloading
    case assetInstallationUnavailable
    case noSpeechDetected

    var errorDescription: String? {
        switch self {
        case .unsupportedLocale:
            return "The selected speech locale is unavailable for transcription."
        case .assetsStillDownloading:
            return "Speech assets are still downloading. Try again in a moment."
        case .assetInstallationUnavailable:
            return "Speech assets could not be installed for this locale."
        case .noSpeechDetected:
            return "No recognizable speech was found in the saved system audio track."
        }
    }
}
