
import Foundation

enum TranscriptBadgeState {
    case live
    case recognized
}

extension AudioCapture {
    var hasRecognitionData: Bool {
        transcriptUpdatedAt != nil ||
        !transcriptSegments.isEmpty
    }

    var hasPendingFinalization: Bool {
        status == .recording
    }

    var sortedTranscriptSegments: [TranscriptSegment] {
        transcriptSegments.sorted { lhs, rhs in
            if lhs.orderIndex == rhs.orderIndex {
                return lhs.id.uuidString < rhs.id.uuidString
            }

            return lhs.orderIndex < rhs.orderIndex
        }
    }

    var resolvedTranscriptText: String? {
        let segmentText = sortedTranscriptSegments
            .map(\.text)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return segmentText.isEmpty ? nil : segmentText
    }

    var transcriptCardSegments: [LiveTranscriptSegment] {
        let storedSegments = sortedTranscriptSegments.compactMap { segment -> LiveTranscriptSegment? in
            let trimmedText = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedText.isEmpty else { return nil }
            return LiveTranscriptSegment(id: segment.orderIndex, text: trimmedText)
        }

        return storedSegments
    }

    var preferredDuration: TimeInterval? {
        duration ?? tracks.compactMap(\.durationSeconds).max()
    }

    var availableSavedAudioTrackCount: Int {
        tracks.reduce(into: 0) { count, track in
            if track.fileURL != nil {
                count += 1
            }
        }
    }

    var deletedSavedAudioTrackCount: Int {
        tracks.reduce(into: 0) { count, track in
            if track.status == .recorded, track.fileURL == nil {
                count += 1
            }
        }
    }

    var hasAvailableSavedAudio: Bool {
        availableSavedAudioTrackCount > 0
    }

    var isTranscriptOnlyArchive: Bool {
        deletedSavedAudioTrackCount > 0 && availableSavedAudioTrackCount == 0
    }

    var hasPartiallyDeletedAudio: Bool {
        deletedSavedAudioTrackCount > 0 && availableSavedAudioTrackCount > 0
    }

    var preferredByteCount: Int64? {
        let byteCounts = tracks.compactMap(\.resolvedByteCount)
        guard !byteCounts.isEmpty else { return nil }
        return byteCounts.reduce(0, +)
    }

    var userNotesPreviewText: String? {
        guard let userNotes else { return nil }

        let trimmed = userNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : userNotes
    }

    var historySearchableTextFragments: [String] {
        [
            title,
            userNotes,
            resolvedTranscriptText,
            note
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    }

    var transcriptBadgeState: TranscriptBadgeState? {
        guard hasTranscript else { return nil }

        if status == .recording {
            return .live
        }

        guard
            let transcriptUpdatedAt,
            let endedAt
        else {
            return .recognized
        }

        return abs(transcriptUpdatedAt.timeIntervalSince(endedAt)) <= 2 ? .live : .recognized
    }
}

private extension AudioTrack {
    var resolvedByteCount: Int64? {
        if let byteCount {
            return byteCount
        }

        guard let fileURL else { return nil }

        do {
            let values = try fileURL.resourceValues(forKeys: [.fileSizeKey])
            return values.fileSize.map(Int64.init)
        } catch {
            return nil
        }
    }
}
