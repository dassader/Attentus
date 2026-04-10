
import AVFAudio
import AppKit
import Foundation
import OSLog

struct ImportedAudioTrackFile {
    let fileURL: URL
    let fileFormat: String
    let sampleRate: Double?
    let channelCount: Int?
    let durationSeconds: Double?
    let byteCount: Int64?
}

struct DeletedAudioResult {
    let removedKinds: Set<AudioTrackKind>
    let failedKinds: [AudioTrackKind: String]

    var removedAnyAudio: Bool {
        !removedKinds.isEmpty
    }
}

@MainActor
final class RecordingFileStore {
    private let fileManager: FileManager
    private let logger: Logger

    init(
        fileManager: FileManager = .default,
        logger: Logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Attentus", category: "RecordingFiles")
    ) {
        self.fileManager = fileManager
        self.logger = logger
    }

    func makeTrackURLs(for startedAt: Date) throws -> (microphone: URL, systemAudio: URL) {
        let sessionDirectory = try makeSessionDirectory(for: startedAt)

        return (
            microphone: sessionDirectory.appending(path: "microphone.caf"),
            systemAudio: sessionDirectory.appending(path: "system-audio.caf")
        )
    }

    func importSystemAudioFile(from sourceURL: URL, startedAt: Date) throws -> ImportedAudioTrackFile {
        let sessionDirectory = try makeSessionDirectory(for: startedAt)
        let pathExtension = sourceURL.pathExtension.isEmpty ? "caf" : sourceURL.pathExtension
        let destinationURL = sessionDirectory.appending(path: "system-audio.\(pathExtension)")

        try fileManager.copyItem(at: sourceURL, to: destinationURL)

        let byteCount = (try? fileManager.attributesOfItem(atPath: destinationURL.path)[.size] as? NSNumber)?.int64Value
        let metadata = audioMetadata(for: destinationURL)

        return ImportedAudioTrackFile(
            fileURL: destinationURL,
            fileFormat: destinationURL.pathExtension.uppercased(),
            sampleRate: metadata.sampleRate,
            channelCount: metadata.channelCount,
            durationSeconds: metadata.durationSeconds,
            byteCount: byteCount
        )
    }

    func cleanupFailedStartArtifacts(for session: AudioCapture) {
        guard let sessionDirectory = session.tracks
            .compactMap(\.fileURL)
            .map({ $0.deletingLastPathComponent() })
            .first
        else {
            return
        }

        try? fileManager.removeItem(at: sessionDirectory)
    }

    func removeFiles(for session: AudioCapture) {
        let fileURLs = session.tracks.compactMap(\.fileURL)

        for fileURL in fileURLs {
            guard fileManager.fileExists(atPath: fileURL.path) else { continue }

            do {
                try fileManager.removeItem(at: fileURL)
            } catch {
                logger.error("Failed to delete recording file at \(fileURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }

        cleanupEmptyDirectories(containing: fileURLs)
    }

    func removeAudioFiles(for session: AudioCapture) -> DeletedAudioResult {
        let removableTracks = session.tracks.compactMap { track -> (AudioTrackKind, URL)? in
            guard let fileURL = track.fileURL else { return nil }
            return (track.kind, fileURL)
        }

        var removedKinds = Set<AudioTrackKind>()
        var failedKinds: [AudioTrackKind: String] = [:]

        for (kind, fileURL) in removableTracks {
            guard fileManager.fileExists(atPath: fileURL.path) else {
                removedKinds.insert(kind)
                continue
            }

            do {
                try fileManager.removeItem(at: fileURL)
                removedKinds.insert(kind)
            } catch {
                let message = error.localizedDescription
                failedKinds[kind] = message
                logger.error("Failed to delete recording file at \(fileURL.path, privacy: .public): \(message, privacy: .public)")
            }
        }

        cleanupEmptyDirectories(containing: removableTracks.map(\.1))

        return DeletedAudioResult(
            removedKinds: removedKinds,
            failedKinds: failedKinds
        )
    }

    func exportFile(from sourceURL: URL, suggestedName: String, title: String) -> String? {
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            return "The requested audio file no longer exists on disk."
        }

        let savePanel = NSSavePanel()
        savePanel.title = title
        savePanel.nameFieldStringValue = suggestedName

        guard savePanel.runModal() == .OK, let destinationURL = savePanel.url else { return nil }

        do {
            if fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }

            try fileManager.copyItem(at: sourceURL, to: destinationURL)
            return nil
        } catch {
            return "The file could not be exported: \(error.localizedDescription)"
        }
    }

    func makeSuggestedExportName(
        for session: AudioCapture,
        suffix: String,
        fileExtension: String? = nil
    ) -> String {
        let safeTitle = session.title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")

        let resolvedExtension = fileExtension ?? session.track(for: .microphone)?.fileURL?.pathExtension ?? "caf"
        return "\(safeTitle)-\(suffix).\(resolvedExtension)"
    }

    private func recordingsRootURL() throws -> URL {
        let appSupportURL = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? "Attentus"
        let rootURL = appSupportURL
            .appending(path: bundleIdentifier, directoryHint: .isDirectory)
            .appending(path: "Recordings", directoryHint: .isDirectory)

        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        return rootURL
    }

    private func makeSessionDirectory(for startedAt: Date) throws -> URL {
        let rootURL = try recordingsRootURL()
        let formatter = ISO8601DateFormatter()
        let baseName = formatter.string(from: startedAt).replacingOccurrences(of: ":", with: "-")

        var candidateURL = rootURL.appending(path: baseName, directoryHint: .isDirectory)
        var suffix = 1

        while fileManager.fileExists(atPath: candidateURL.path) {
            candidateURL = rootURL.appending(path: "\(baseName)-\(suffix)", directoryHint: .isDirectory)
            suffix += 1
        }

        try fileManager.createDirectory(at: candidateURL, withIntermediateDirectories: true)
        return candidateURL
    }

    private func audioMetadata(for fileURL: URL) -> (sampleRate: Double?, channelCount: Int?, durationSeconds: Double?) {
        do {
            let audioFile = try AVAudioFile(forReading: fileURL)
            let format = audioFile.processingFormat
            let sampleRate = format.sampleRate
            let durationSeconds: Double?

            if sampleRate > 0 {
                durationSeconds = Double(audioFile.length) / sampleRate
            } else {
                durationSeconds = nil
            }

            return (
                sampleRate: sampleRate > 0 ? sampleRate : nil,
                channelCount: Int(format.channelCount),
                durationSeconds: durationSeconds
            )
        } catch {
            logger.notice("Imported audio metadata unavailable for \(fileURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return (nil, nil, nil)
        }
    }

    private func cleanupEmptyDirectories(containing fileURLs: [URL]) {
        let directoryURLs = Set(fileURLs.map { $0.deletingLastPathComponent() })

        for directoryURL in directoryURLs {
            do {
                let remainingFiles = try fileManager.contentsOfDirectory(
                    at: directoryURL,
                    includingPropertiesForKeys: nil
                )

                if remainingFiles.isEmpty {
                    try fileManager.removeItem(at: directoryURL)
                }
            } catch {
                logger.error("Failed to clean recording directory at \(directoryURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
