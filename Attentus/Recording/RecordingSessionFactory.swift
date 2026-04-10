import Foundation

struct RecordingSessionFactory {
    func makeRecordingSession(
        title: String,
        startedAt: Date,
        microphoneURL: URL,
        systemAudioURL: URL
    ) -> AudioCapture {
        let session = AudioCapture(
            startedAt: startedAt,
            title: title,
            status: .recording
        )

        let microphoneTrack = AudioTrack(
            kind: .microphone,
            status: .recording,
            filePath: microphoneURL.path,
            fileFormat: microphoneURL.pathExtension.uppercased(),
            startedAt: startedAt
        )
        let systemAudioTrack = AudioTrack(
            kind: .systemAudio,
            status: .recording,
            filePath: systemAudioURL.path,
            fileFormat: systemAudioURL.pathExtension.uppercased(),
            startedAt: startedAt
        )

        microphoneTrack.session = session
        systemAudioTrack.session = session
        session.tracks.append(microphoneTrack)
        session.tracks.append(systemAudioTrack)
        return session
    }

    func makeImportedSystemAudioSession(
        title: String,
        startedAt: Date,
        importedTrack: ImportedAudioTrackFile
    ) -> AudioCapture {
        let endedAt = importedTrack.durationSeconds.map(startedAt.addingTimeInterval) ?? startedAt
        let session = AudioCapture(
            startedAt: startedAt,
            endedAt: endedAt,
            title: title,
            status: .recorded
        )

        let systemTrack = AudioTrack(
            kind: .systemAudio,
            status: .recorded,
            filePath: importedTrack.fileURL.path,
            fileFormat: importedTrack.fileFormat,
            sampleRate: importedTrack.sampleRate,
            channelCount: importedTrack.channelCount,
            durationSeconds: importedTrack.durationSeconds,
            byteCount: importedTrack.byteCount,
            startedAt: startedAt,
            endedAt: endedAt
        )

        systemTrack.session = session
        session.tracks.append(systemTrack)
        return session
    }
}
