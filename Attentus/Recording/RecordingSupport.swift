
import Foundation
import NaturalLanguage

enum AudioExportKind: String, CaseIterable, Identifiable {
    case microphone
    case systemAudio

    var id: String { rawValue }

    var title: String {
        switch self {
        case .microphone:
            "Export microphone audio"
        case .systemAudio:
            "Export system audio"
        }
    }

    var exportSuffix: String {
        switch self {
        case .microphone:
            "microphone"
        case .systemAudio:
            "system-audio"
        }
    }
}

enum LiveTranscriptPhase: Equatable, Sendable {
    case hidden
    case preparing
    case listening
    case unavailable(String)
    case failed(String)
}

struct LiveTranscriptSegment: Identifiable, Equatable, Sendable {
    let id: Int
    let text: String
}

struct TranscriptSegmentPayload: Identifiable, Equatable, Sendable {
    let orderIndex: Int
    let text: String
    let startTimeSeconds: Double?
    let endTimeSeconds: Double?

    nonisolated var id: Int { orderIndex }

    nonisolated var liveTranscriptSegment: LiveTranscriptSegment {
        LiveTranscriptSegment(id: orderIndex, text: text)
    }
}

struct PersistedTranscriptPayload: Equatable, Sendable {
    let segments: [TranscriptSegmentPayload]

    nonisolated var text: String {
        segments
            .map(\.text)
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum TranscriptBrowserSegmentation {
    static func segments(
        from transcriptText: String,
        preferredLength: Int = 240,
        maximumLength: Int = 420
    ) -> [LiveTranscriptSegment] {
        let trimmedTranscript = transcriptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTranscript.isEmpty else { return [] }

        let normalizedPreferredLength = max(80, preferredLength)
        let normalizedMaximumLength = max(normalizedPreferredLength, maximumLength)

        var result: [LiveTranscriptSegment] = []
        var nextID = 0

        for paragraph in normalizedParagraphs(from: trimmedTranscript) {
            appendParagraph(
                paragraph,
                preferredLength: normalizedPreferredLength,
                maximumLength: normalizedMaximumLength,
                segments: &result,
                nextID: &nextID
            )
        }

        return result
    }

    private static func normalizedParagraphs(from transcriptText: String) -> [String] {
        transcriptText
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func appendParagraph(
        _ paragraph: String,
        preferredLength: Int,
        maximumLength: Int,
        segments: inout [LiveTranscriptSegment],
        nextID: inout Int
    ) {
        let sentences = sentenceUnits(in: paragraph)
        guard !sentences.isEmpty else {
            appendWordChunks(
                from: paragraph,
                maximumLength: maximumLength,
                segments: &segments,
                nextID: &nextID
            )
            return
        }

        var currentChunk = ""

        for sentence in sentences {
            let trimmedSentence = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedSentence.isEmpty else { continue }

            if trimmedSentence.count > maximumLength {
                flushCurrentChunk(into: &segments, nextID: &nextID, currentChunk: &currentChunk)
                appendWordChunks(
                    from: trimmedSentence,
                    maximumLength: maximumLength,
                    segments: &segments,
                    nextID: &nextID
                )
                continue
            }

            if currentChunk.isEmpty {
                currentChunk = trimmedSentence
                continue
            }

            let candidate = "\(currentChunk) \(trimmedSentence)"
            if candidate.count <= maximumLength && currentChunk.count < preferredLength {
                currentChunk = candidate
            } else {
                flushCurrentChunk(into: &segments, nextID: &nextID, currentChunk: &currentChunk)
                currentChunk = trimmedSentence
            }
        }

        flushCurrentChunk(into: &segments, nextID: &nextID, currentChunk: &currentChunk)
    }

    private static func appendWordChunks(
        from text: String,
        maximumLength: Int,
        segments: inout [LiveTranscriptSegment],
        nextID: inout Int
    ) {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return }

        var currentChunk = ""

        for word in words {
            let candidate = currentChunk.isEmpty ? word : "\(currentChunk) \(word)"
            if candidate.count <= maximumLength {
                currentChunk = candidate
            } else {
                flushCurrentChunk(into: &segments, nextID: &nextID, currentChunk: &currentChunk)
                currentChunk = word
            }
        }

        flushCurrentChunk(into: &segments, nextID: &nextID, currentChunk: &currentChunk)
    }

    private static func flushCurrentChunk(
        into segments: inout [LiveTranscriptSegment],
        nextID: inout Int,
        currentChunk: inout String
    ) {
        let trimmedChunk = currentChunk.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedChunk.isEmpty else {
            currentChunk = ""
            return
        }

        segments.append(
            LiveTranscriptSegment(
                id: nextID,
                text: trimmedChunk
            )
        )
        nextID += 1
        currentChunk = ""
    }

    private static func sentenceUnits(in text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text

        var sentences: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty {
                sentences.append(sentence)
            }
            return true
        }

        return sentences
    }
}

struct LiveTranscriptSnapshot: Equatable {
    var phase: LiveTranscriptPhase
    var segments: [LiveTranscriptSegment]
    var volatileText: String

    static let hidden = LiveTranscriptSnapshot(
        phase: .hidden,
        segments: [],
        volatileText: ""
    )

    var finalText: String {
        segments
            .map(\.text)
            .joined(separator: "\n\n")
    }

    var combinedText: String {
        let final = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        let volatile = volatileText.trimmingCharacters(in: .whitespacesAndNewlines)

        switch (final.isEmpty, volatile.isEmpty) {
        case (false, false):
            return "\(final)\n\n\(volatile)"
        case (false, true):
            return final
        case (true, false):
            return volatile
        case (true, true):
            return ""
        }
    }

    var persistedTranscriptPayload: PersistedTranscriptPayload? {
        let cleanedSegments = segments
            .map { segment in
                TranscriptSegmentPayload(
                    orderIndex: segment.id,
                    text: segment.text,
                    startTimeSeconds: nil,
                    endTimeSeconds: nil
                )
            }
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        let trimmed = cleanedSegments
            .map(\.text)
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty else { return nil }
        return PersistedTranscriptPayload(segments: cleanedSegments)
    }

    var persistedTranscriptText: String? {
        persistedTranscriptPayload?.text
    }

    var statusTitle: String {
        switch phase {
        case .hidden:
            return ""
        case .preparing:
            return "Preparing Live Transcript"
        case .listening:
            return "Listening to System Audio"
        case .unavailable:
            return "Live Transcript Unavailable"
        case .failed:
            return "Live Transcript Stopped"
        }
    }

    var statusMessage: String {
        switch phase {
        case .hidden:
            return ""
        case .preparing:
            return "Attentus is preparing on-device transcription for system audio."
        case .listening:
            if combinedText.isEmpty {
                return "System audio only. Start your call or playback and the transcript will appear here."
            }
            return "System audio only. Microphone speech is ignored for this live transcript."
        case .unavailable(let message), .failed(let message):
            return message
        }
    }

    var showsWarning: Bool {
        switch phase {
        case .unavailable, .failed:
            return true
        case .hidden, .preparing, .listening:
            return false
        }
    }
}

struct SavedTranscriptionProgress: Equatable {
    var fractionCompleted: Double
    var message: String

    var clampedFraction: Double {
        min(max(fractionCompleted, 0), 1)
    }

    var percentText: String {
        "\(Int((clampedFraction * 100).rounded()))%"
    }
}

enum RecordingControllerError: LocalizedError {
    case microphoneAccessMissing
    case microphoneAccessDenied
    case screenRecordingAccessMissing
    case noShareableDisplay
    case noAudioTrackAvailableForExport

    var errorDescription: String? {
        switch self {
        case .microphoneAccessMissing:
            "Microphone access is still not granted. Finish setup and try again."
        case .microphoneAccessDenied:
            "Microphone access was denied in System Settings."
        case .screenRecordingAccessMissing:
            "Screen Recording access is still not granted, so system audio cannot be captured."
        case .noShareableDisplay:
            "No display is currently available for system audio capture."
        case .noAudioTrackAvailableForExport:
            "No saved audio tracks are available for export."
        }
    }
}
