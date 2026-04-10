
import Foundation
import SwiftData

enum AudioCaptureStatus: String, Codable, CaseIterable {
    case recording
    case recorded
    case failed
}

enum AudioTrackKind: String, Codable, CaseIterable, Identifiable {
    case microphone
    case systemAudio

    var id: String { rawValue }

    var title: String {
        switch self {
        case .microphone:
            "Microphone"
        case .systemAudio:
            "System Audio"
        }
    }
}

enum AudioTrackStatus: String, Codable, CaseIterable {
    case recording
    case recorded
    case failed
}

enum AttentusSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            MeetingSession.self,
            AudioTrack.self,
            TranscriptSegment.self,
        ]
    }

    @Model
    final class MeetingSession {
        var id: UUID
        var startedAt: Date
        var endedAt: Date?
        var title: String
        var statusRawValue: String
        var note: String?
        var userNotes: String?
        var mixedAudioFilePath: String?
        var transcriptUpdatedAt: Date?

        @Relationship(deleteRule: .cascade, inverse: \AudioTrack.session)
        var tracks: [AudioTrack]

        @Relationship(deleteRule: .cascade, inverse: \TranscriptSegment.session)
        var transcriptSegments: [TranscriptSegment]

        init(
            id: UUID = UUID(),
            startedAt: Date,
            endedAt: Date? = nil,
            title: String,
            status: AudioCaptureStatus,
            note: String? = nil,
            userNotes: String? = nil,
            mixedAudioFilePath: String? = nil,
            transcriptUpdatedAt: Date? = nil,
            tracks: [AudioTrack] = [],
            transcriptSegments: [TranscriptSegment] = []
        ) {
            self.id = id
            self.startedAt = startedAt
            self.endedAt = endedAt
            self.title = title
            self.statusRawValue = status.rawValue
            self.note = note
            self.userNotes = userNotes
            self.mixedAudioFilePath = mixedAudioFilePath
            self.transcriptUpdatedAt = transcriptUpdatedAt
            self.tracks = tracks
            self.transcriptSegments = transcriptSegments
        }
    }

    @Model
    final class TranscriptSegment {
        var id: UUID
        var orderIndex: Int
        var text: String
        var startTimeSeconds: Double?
        var endTimeSeconds: Double?

        var session: MeetingSession?

        init(
            id: UUID = UUID(),
            orderIndex: Int,
            text: String,
            startTimeSeconds: Double? = nil,
            endTimeSeconds: Double? = nil
        ) {
            self.id = id
            self.orderIndex = orderIndex
            self.text = text
            self.startTimeSeconds = startTimeSeconds
            self.endTimeSeconds = endTimeSeconds
        }
    }

    @Model
    final class AudioTrack {
        var id: UUID
        var kindRawValue: String
        var statusRawValue: String
        var filePath: String?
        var fileFormat: String?
        var sampleRate: Double?
        var channelCount: Int?
        var durationSeconds: Double?
        var byteCount: Int64?
        var startedAt: Date
        var endedAt: Date?
        var errorMessage: String?

        var session: MeetingSession?

        init(
            id: UUID = UUID(),
            kind: AudioTrackKind,
            status: AudioTrackStatus,
            filePath: String? = nil,
            fileFormat: String? = nil,
            sampleRate: Double? = nil,
            channelCount: Int? = nil,
            durationSeconds: Double? = nil,
            byteCount: Int64? = nil,
            startedAt: Date,
            endedAt: Date? = nil,
            errorMessage: String? = nil
        ) {
            self.id = id
            self.kindRawValue = kind.rawValue
            self.statusRawValue = status.rawValue
            self.filePath = filePath
            self.fileFormat = fileFormat
            self.sampleRate = sampleRate
            self.channelCount = channelCount
            self.durationSeconds = durationSeconds
            self.byteCount = byteCount
            self.startedAt = startedAt
            self.endedAt = endedAt
            self.errorMessage = errorMessage
        }
    }
}

enum AttentusSchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            MeetingSession.self,
            AudioTrack.self,
            TranscriptSegment.self,
        ]
    }

    @Model
    final class MeetingSession {
        var id: UUID
        var startedAt: Date
        var endedAt: Date?
        var title: String
        var statusRawValue: String
        var note: String?
        var userNotes: String?
        var transcriptUpdatedAt: Date?

        @Relationship(deleteRule: .cascade, inverse: \AudioTrack.session)
        var tracks: [AudioTrack]

        @Relationship(deleteRule: .cascade, inverse: \TranscriptSegment.session)
        var transcriptSegments: [TranscriptSegment]

        init(
            id: UUID = UUID(),
            startedAt: Date,
            endedAt: Date? = nil,
            title: String,
            status: AudioCaptureStatus,
            note: String? = nil,
            userNotes: String? = nil,
            transcriptUpdatedAt: Date? = nil,
            tracks: [AudioTrack] = [],
            transcriptSegments: [TranscriptSegment] = []
        ) {
            self.id = id
            self.startedAt = startedAt
            self.endedAt = endedAt
            self.title = title
            self.statusRawValue = status.rawValue
            self.note = note
            self.userNotes = userNotes
            self.transcriptUpdatedAt = transcriptUpdatedAt
            self.tracks = tracks
            self.transcriptSegments = transcriptSegments
        }
    }

    @Model
    final class TranscriptSegment {
        var id: UUID
        var orderIndex: Int
        var text: String
        var startTimeSeconds: Double?
        var endTimeSeconds: Double?

        var session: MeetingSession?

        init(
            id: UUID = UUID(),
            orderIndex: Int,
            text: String,
            startTimeSeconds: Double? = nil,
            endTimeSeconds: Double? = nil
        ) {
            self.id = id
            self.orderIndex = orderIndex
            self.text = text
            self.startTimeSeconds = startTimeSeconds
            self.endTimeSeconds = endTimeSeconds
        }
    }

    @Model
    final class AudioTrack {
        var id: UUID
        var kindRawValue: String
        var statusRawValue: String
        var filePath: String?
        var fileFormat: String?
        var sampleRate: Double?
        var channelCount: Int?
        var durationSeconds: Double?
        var byteCount: Int64?
        var startedAt: Date
        var endedAt: Date?
        var errorMessage: String?

        var session: MeetingSession?

        init(
            id: UUID = UUID(),
            kind: AudioTrackKind,
            status: AudioTrackStatus,
            filePath: String? = nil,
            fileFormat: String? = nil,
            sampleRate: Double? = nil,
            channelCount: Int? = nil,
            durationSeconds: Double? = nil,
            byteCount: Int64? = nil,
            startedAt: Date,
            endedAt: Date? = nil,
            errorMessage: String? = nil
        ) {
            self.id = id
            self.kindRawValue = kind.rawValue
            self.statusRawValue = status.rawValue
            self.filePath = filePath
            self.fileFormat = fileFormat
            self.sampleRate = sampleRate
            self.channelCount = channelCount
            self.durationSeconds = durationSeconds
            self.byteCount = byteCount
            self.startedAt = startedAt
            self.endedAt = endedAt
            self.errorMessage = errorMessage
        }
    }
}

enum AttentusMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [
            AttentusSchemaV1.self,
            AttentusSchemaV2.self,
        ]
    }

    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: AttentusSchemaV1.self, toVersion: AttentusSchemaV2.self)
        ]
    }
}

typealias AudioCapture = AttentusSchemaV2.MeetingSession
typealias TranscriptSegment = AttentusSchemaV2.TranscriptSegment
typealias AudioTrack = AttentusSchemaV2.AudioTrack

extension AudioCapture {
    var status: AudioCaptureStatus {
        get { AudioCaptureStatus(rawValue: statusRawValue) ?? .recording }
        set { statusRawValue = newValue.rawValue }
    }

    var duration: TimeInterval? {
        guard let endedAt else { return nil }
        return endedAt.timeIntervalSince(startedAt)
    }

    var isPartiallyRecorded: Bool {
        status == .recorded && tracks.contains(where: { $0.status != .recorded })
    }

    var hasTranscript: Bool {
        transcriptSegments.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    }

    func track(for kind: AudioTrackKind) -> AudioTrack? {
        tracks.first(where: { $0.kind == kind })
    }

    var isImportedSystemAudioRecording: Bool {
        track(for: .systemAudio) != nil && track(for: .microphone) == nil
    }
}

extension AudioTrack {
    var kind: AudioTrackKind {
        get { AudioTrackKind(rawValue: kindRawValue) ?? .microphone }
        set { kindRawValue = newValue.rawValue }
    }

    var status: AudioTrackStatus {
        get { AudioTrackStatus(rawValue: statusRawValue) ?? .recording }
        set { statusRawValue = newValue.rawValue }
    }

    var fileURL: URL? {
        guard let filePath else { return nil }
        return URL(fileURLWithPath: filePath)
    }
}
