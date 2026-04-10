import Foundation
import SwiftData

@MainActor
final class RecordingLibrary {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func insertSession(_ session: AudioCapture) throws {
        modelContext.insert(session)
        session.tracks.forEach { modelContext.insert($0) }
        session.transcriptSegments.forEach { modelContext.insert($0) }
        try modelContext.save()
    }

    func discardSession(_ session: AudioCapture) throws {
        modelContext.delete(session)
        try modelContext.save()
    }

    func fetchAllSessions() throws -> [AudioCapture] {
        try modelContext.fetch(FetchDescriptor<AudioCapture>())
    }

    func fetchSession(id: UUID) throws -> AudioCapture? {
        let descriptor = FetchDescriptor<AudioCapture>(
            predicate: #Predicate { $0.id == id }
        )
        return try modelContext.fetch(descriptor).first
    }

    func rename(_ session: AudioCapture, to title: String) throws {
        let previousTitle = session.title
        session.title = title

        do {
            try modelContext.save()
        } catch {
            session.title = previousTitle
            throw error
        }
    }

    func saveUserNotes(_ notes: String?, for session: AudioCapture) throws {
        let previousNotes = session.userNotes
        session.userNotes = notes

        do {
            try modelContext.save()
        } catch {
            session.userNotes = previousNotes
            throw error
        }
    }

    func removeSessions(_ sessions: [AudioCapture]) throws {
        for session in sessions {
            modelContext.delete(session)
        }

        try modelContext.save()
    }

    func removeSavedAudio(for session: AudioCapture, removedKinds: Set<AudioTrackKind>) throws {
        guard !removedKinds.isEmpty else { return }

        for kind in removedKinds {
            guard let track = session.track(for: kind) else { continue }
            track.filePath = nil
            track.byteCount = nil
        }

        try modelContext.save()
    }

    func saveLiveTranscript(
        _ transcriptPayload: PersistedTranscriptPayload,
        for session: AudioCapture,
        updatedAt: Date = Date()
    ) throws {
        session.transcriptUpdatedAt = updatedAt
        replaceTranscriptSegments(for: session, using: transcriptPayload.segments)
        try modelContext.save()
    }

    @discardableResult
    func applyRecognitionPayload(
        _ transcriptPayload: PersistedTranscriptPayload,
        toSessionWithID sessionID: UUID,
        updatedAt: Date = Date()
    ) throws -> Bool {
        guard let session = try fetchSession(id: sessionID) else { return false }

        session.transcriptUpdatedAt = updatedAt
        replaceTranscriptSegments(for: session, using: transcriptPayload.segments)
        try modelContext.save()
        return true
    }

    func clearRecognitionData() throws -> Int {
        let sessions = try fetchAllSessions()
        var updatedSessionCount = 0

        for session in sessions {
            guard session.hasRecognitionData else { continue }

            session.transcriptUpdatedAt = nil
            replaceTranscriptSegments(for: session, using: [])
            updatedSessionCount += 1
        }

        try modelContext.save()
        return updatedSessionCount
    }

    func finalizePendingSessions(
        _ sessions: [AudioCapture],
        finalizedAt: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> Int {
        let pendingSessions = sessions.filter(\.hasPendingFinalization)
        guard !pendingSessions.isEmpty else { return 0 }

        for session in pendingSessions {
            finalizePendingSession(session, finalizedAt: finalizedAt, fileManager: fileManager)
        }

        try modelContext.save()
        return pendingSessions.count
    }

    func finalize(
        session: AudioCapture,
        endedAt: Date,
        summaries: [AudioTrackKind: CapturedTrackSummary],
        transcriptPayload: PersistedTranscriptPayload?
    ) throws {
        session.endedAt = endedAt
        session.status = summaries.values.contains(where: { $0.status == .recorded }) ? .recorded : .failed
        session.transcriptUpdatedAt = transcriptPayload?.segments.isEmpty == false ? endedAt : session.transcriptUpdatedAt
        replaceTranscriptSegments(for: session, using: transcriptPayload?.segments ?? [])

        let failedKinds = AudioTrackKind.allCases.compactMap { kind -> String? in
            guard let summary = summaries[kind], summary.status == .failed else {
                return nil
            }
            return kind.title
        }
        session.note = sessionNote(for: session.status, failedKinds: failedKinds)

        for track in session.tracks {
            guard let summary = summaries[track.kind] else {
                track.status = .failed
                track.endedAt = endedAt
                track.errorMessage = "Track writer did not produce a result."
                continue
            }

            track.status = summary.status
            track.endedAt = endedAt
            track.filePath = summary.url.path
            track.fileFormat = summary.fileFormat
            track.sampleRate = summary.sampleRate
            track.channelCount = summary.channelCount
            track.durationSeconds = summary.duration
            track.byteCount = summary.byteCount
            track.errorMessage = summary.errorMessage
        }

        try modelContext.save()
    }

    private func finalizePendingSession(
        _ session: AudioCapture,
        finalizedAt: Date,
        fileManager: FileManager
    ) {
        session.endedAt = session.endedAt ?? finalizedAt

        var hasRecordedTrack = false
        var failedKinds: [String] = []

        for kind in AudioTrackKind.allCases {
            guard let track = session.track(for: kind) else {
                failedKinds.append(kind.title)
                continue
            }

            let fileExists = track.fileURL.map { fileManager.fileExists(atPath: $0.path) } ?? false
            track.endedAt = track.endedAt ?? session.endedAt

            if fileExists {
                track.status = .recorded
                track.errorMessage = nil
                hasRecordedTrack = true
            } else {
                track.status = .failed
                track.errorMessage = track.errorMessage ?? "Track file is missing."
                failedKinds.append(kind.title)
            }
        }

        session.status = hasRecordedTrack ? .recorded : .failed
        session.note = sessionNote(for: session.status, failedKinds: failedKinds)
    }

    private func replaceTranscriptSegments(
        for session: AudioCapture,
        using payloads: [TranscriptSegmentPayload]
    ) {
        for existingSegment in Array(session.transcriptSegments) {
            modelContext.delete(existingSegment)
        }
        session.transcriptSegments.removeAll()

        for payload in payloads.sorted(by: { $0.orderIndex < $1.orderIndex }) {
            let trimmedText = payload.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedText.isEmpty else { continue }

            let segment = TranscriptSegment(
                orderIndex: payload.orderIndex,
                text: trimmedText,
                startTimeSeconds: payload.startTimeSeconds,
                endTimeSeconds: payload.endTimeSeconds
            )
            segment.session = session
            session.transcriptSegments.append(segment)
            modelContext.insert(segment)
        }
    }

    private func sessionNote(for status: AudioCaptureStatus, failedKinds: [String]) -> String? {
        if status == .recorded, !failedKinds.isEmpty {
            return "Saved partially. Missing track: \(failedKinds.joined(separator: ", "))."
        }

        if status == .failed {
            return "Recording could not be saved."
        }

        return nil
    }
}
