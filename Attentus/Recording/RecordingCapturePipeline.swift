
import AVFAudio
import CoreMedia
import Foundation
import ScreenCaptureKit

struct CapturedTrackSummary {
    let kind: AudioTrackKind
    let status: AudioTrackStatus
    let url: URL
    let fileFormat: String
    let sampleRate: Double?
    let channelCount: Int?
    let duration: Double?
    let byteCount: Int64?
    let errorMessage: String?
}

enum CapturedAudioBufferFactory {
    static func makePCMBuffer(from sampleBuffer: CMSampleBuffer) throws -> AVAudioPCMBuffer {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer) else {
            throw CaptureWriterError.invalidFormatDescription
        }

        let audioFormat = AVAudioFormat(cmAudioFormatDescription: formatDescription)
        let sampleCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard sampleCount > 0 else {
            throw CaptureWriterError.emptySampleBuffer
        }

        let sourceBufferCount = max(audioFormat.isInterleaved ? 1 : Int(audioFormat.channelCount), 1)
        let audioBufferListSize = MemoryLayout<AudioBufferList>.size + (sourceBufferCount - 1) * MemoryLayout<AudioBuffer>.size
        let audioBufferListPointer = UnsafeMutableRawPointer.allocate(
            byteCount: audioBufferListSize,
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { audioBufferListPointer.deallocate() }

        let audioBufferList = audioBufferListPointer.assumingMemoryBound(to: AudioBufferList.self)
        var blockBuffer: CMBlockBuffer?

        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: audioBufferList,
            bufferListSize: audioBufferListSize,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: UInt32(kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment),
            blockBufferOut: &blockBuffer
        )

        guard status == noErr else {
            throw CaptureWriterError.audioBufferExtractionFailed(status)
        }

        guard let pcmBuffer = AVAudioPCMBuffer(
            pcmFormat: audioFormat,
            frameCapacity: AVAudioFrameCount(sampleCount)
        ) else {
            throw CaptureWriterError.bufferCreationFailed
        }

        pcmBuffer.frameLength = AVAudioFrameCount(sampleCount)

        let sourceBuffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
        let destinationBuffers = UnsafeMutableAudioBufferListPointer(pcmBuffer.mutableAudioBufferList)
        guard sourceBuffers.count == destinationBuffers.count else {
            throw CaptureWriterError.channelLayoutMismatch
        }

        for (sourceBuffer, destinationBuffer) in zip(sourceBuffers, destinationBuffers) {
            guard let sourceData = sourceBuffer.mData, let destinationData = destinationBuffer.mData else {
                throw CaptureWriterError.bufferCopyFailed
            }

            memcpy(destinationData, sourceData, Int(sourceBuffer.mDataByteSize))
        }

        return pcmBuffer
    }

    static func clone(_ sourceBuffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        guard let clonedBuffer = AVAudioPCMBuffer(
            pcmFormat: sourceBuffer.format,
            frameCapacity: sourceBuffer.frameCapacity
        ) else {
            throw CaptureWriterError.bufferCreationFailed
        }

        clonedBuffer.frameLength = sourceBuffer.frameLength

        let sourceBuffers = UnsafeMutableAudioBufferListPointer(sourceBuffer.mutableAudioBufferList)
        let destinationBuffers = UnsafeMutableAudioBufferListPointer(clonedBuffer.mutableAudioBufferList)
        guard sourceBuffers.count == destinationBuffers.count else {
            throw CaptureWriterError.channelLayoutMismatch
        }

        for (sourceAudioBuffer, destinationAudioBuffer) in zip(sourceBuffers, destinationBuffers) {
            guard let sourceData = sourceAudioBuffer.mData, let destinationData = destinationAudioBuffer.mData else {
                throw CaptureWriterError.bufferCopyFailed
            }

            memcpy(destinationData, sourceData, Int(sourceAudioBuffer.mDataByteSize))
        }

        return clonedBuffer
    }
}

final class DualTrackCaptureSession: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream!
    private let outputQueue = DispatchQueue(label: "com.dassader.Attentus.capture-output")
    private let microphoneWriter: CapturedTrackWriter
    private let systemAudioWriter: CapturedTrackWriter
    private let systemAudioBufferHandler: ((AVAudioPCMBuffer) -> Void)?

    init(
        microphoneURL: URL,
        systemAudioURL: URL,
        systemAudioBufferHandler: ((AVAudioPCMBuffer) -> Void)? = nil
    ) async throws {
        let shareableContent = try await SCShareableContent.current
        guard let display = shareableContent.displays.first else {
            throw RecordingControllerError.noShareableDisplay
        }

        let filter = SCContentFilter(
            display: display,
            excludingApplications: [],
            exceptingWindows: []
        )
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.captureMicrophone = true
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 48_000
        configuration.channelCount = 2
        configuration.queueDepth = 1

        microphoneWriter = CapturedTrackWriter(kind: .microphone, url: microphoneURL)
        systemAudioWriter = CapturedTrackWriter(kind: .systemAudio, url: systemAudioURL)
        self.systemAudioBufferHandler = systemAudioBufferHandler

        super.init()

        stream = SCStream(filter: filter, configuration: configuration, delegate: self)

        try addStreamOutput(type: .audio)
        try addStreamOutput(type: .microphone)
    }

    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            stream.startCapture { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func stop() async -> [AudioTrackKind: CapturedTrackSummary] {
        let stopError = await withCheckedContinuation { continuation in
            stream.stopCapture { error in
                continuation.resume(returning: error)
            }
        }

        return await withCheckedContinuation { continuation in
            outputQueue.async {
                let summaries = [
                    AudioTrackKind.microphone: self.microphoneWriter.finish(stopError: stopError),
                    AudioTrackKind.systemAudio: self.systemAudioWriter.finish(stopError: stopError)
                ]
                continuation.resume(returning: summaries)
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferIsValid(sampleBuffer), CMSampleBufferDataIsReady(sampleBuffer) else {
            return
        }

        switch type {
        case .audio:
            do {
                let pcmBuffer = try CapturedAudioBufferFactory.makePCMBuffer(from: sampleBuffer)
                let transcriptionBuffer = try CapturedAudioBufferFactory.clone(pcmBuffer)
                systemAudioWriter.append(pcmBuffer)
                systemAudioBufferHandler?(transcriptionBuffer)
            } catch {
                systemAudioWriter.captureWriteError(error)
            }
        case .microphone:
            do {
                let pcmBuffer = try CapturedAudioBufferFactory.makePCMBuffer(from: sampleBuffer)
                microphoneWriter.append(pcmBuffer)
            } catch {
                microphoneWriter.captureWriteError(error)
            }
        default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        outputQueue.async {
            self.microphoneWriter.captureStopError(error)
            self.systemAudioWriter.captureStopError(error)
        }
    }

    private func addStreamOutput(type: SCStreamOutputType) throws {
        try stream.addStreamOutput(self, type: type, sampleHandlerQueue: outputQueue)
    }
}

private final class CapturedTrackWriter {
    private let kind: AudioTrackKind
    private let url: URL

    private var file: AVAudioFile?
    private var totalFrames: AVAudioFramePosition = 0
    private var sampleRate: Double?
    private var channelCount: Int?
    private var writeError: Error?
    private var stopError: Error?

    init(kind: AudioTrackKind, url: URL) {
        self.kind = kind
        self.url = url
    }

    func append(_ pcmBuffer: AVAudioPCMBuffer) {
        guard writeError == nil else { return }

        do {
            if file == nil {
                try openFile(with: pcmBuffer.format)
            }

            guard let file else { return }

            try file.write(from: pcmBuffer)
            totalFrames += AVAudioFramePosition(pcmBuffer.frameLength)
            sampleRate = pcmBuffer.format.sampleRate
            channelCount = Int(pcmBuffer.format.channelCount)
        } catch {
            writeError = error
        }
    }

    func captureWriteError(_ error: Error) {
        if writeError == nil {
            writeError = error
        }
    }

    func captureStopError(_ error: Error) {
        stopError = error
    }

    func finish(stopError: Error?) -> CapturedTrackSummary {
        if let stopError {
            self.stopError = stopError
        }

        if #available(macOS 15.0, *) {
            file?.close()
        }

        let byteCount = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        let duration = sampleRate.map { Double(totalFrames) / $0 }
        let error = writeError ?? self.stopError
        let status: AudioTrackStatus = totalFrames > 0 ? .recorded : .failed

        return CapturedTrackSummary(
            kind: kind,
            status: status,
            url: url,
            fileFormat: url.pathExtension.uppercased(),
            sampleRate: sampleRate,
            channelCount: channelCount,
            duration: duration,
            byteCount: byteCount,
            errorMessage: status == .failed ? error?.localizedDescription : nil
        )
    }

    private func openFile(with format: AVAudioFormat) throws {
        sampleRate = format.sampleRate
        channelCount = Int(format.channelCount)

        if format.commonFormat == .otherFormat {
            file = try AVAudioFile(forWriting: url, settings: format.settings)
        } else {
            file = try AVAudioFile(
                forWriting: url,
                settings: format.settings,
                commonFormat: format.commonFormat,
                interleaved: format.isInterleaved
            )
        }
    }
}

private enum CaptureWriterError: LocalizedError {
    case invalidFormatDescription
    case emptySampleBuffer
    case bufferCreationFailed
    case audioBufferExtractionFailed(OSStatus)
    case channelLayoutMismatch
    case bufferCopyFailed

    var errorDescription: String? {
        switch self {
        case .invalidFormatDescription:
            "The captured audio stream did not expose a valid audio format."
        case .emptySampleBuffer:
            "The captured audio stream produced an empty sample buffer."
        case .bufferCreationFailed:
            "Attentus could not allocate a PCM buffer for the captured audio."
        case .audioBufferExtractionFailed(let status):
            "Attentus could not read captured audio buffers (\(status))."
        case .channelLayoutMismatch:
            "The captured audio buffer layout did not match the destination PCM buffer."
        case .bufferCopyFailed:
            "Attentus could not copy captured audio into a file buffer."
        }
    }
}
