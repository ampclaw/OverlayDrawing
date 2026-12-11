import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

/// Captures microphone and Mac system audio as two independent sources. Each
/// source is rotated into roughly 45-second PCM chunks that are handed to the
/// caller for on-device recognition.
final class AudioCaptureController: AudioCapturing {

    /// Called on a background queue whenever a chunk is closed.
    var onChunk: ((TranscriptChunk) -> Void)?

    static let targetSampleRate: Double = 16_000
    static let chunkDuration: TimeInterval = 45

    private let engine = AVAudioEngine()
    private let systemQueue = DispatchQueue(label: "com.ampclaw.OverlayDrawing.system-audio")
    private var micWriter: PCMChunkWriter?
    private var micStarted = false
    private var systemWriter: PCMChunkWriter?
    private var stream: SCStream?
    private var systemOutput: SystemAudioOutput?

    /// Uptime at which the session started, used to compute chunk offsets.
    private var startUptime: TimeInterval = 0

    private func sessionOffset() -> TimeInterval {
        max(0, ProcessInfo.processInfo.systemUptime - startUptime)
    }

    // MARK: - Start

    /// Starts every requested source that actually works and returns the ones
    /// that are recording. Throws when no source could be started.
    func start(capturedSources: [TranscriptAudioSource],
               sessionDirectory: URL) async throws -> [TranscriptAudioSource] {
        startUptime = ProcessInfo.processInfo.systemUptime

        let handler: (TranscriptChunk) -> Void = { [weak self] chunk in
            self?.onChunk?(chunk)
        }

        var started: [TranscriptAudioSource] = []

        if capturedSources.contains(.microphone) {
            let writer = PCMChunkWriter(source: .microphone,
                                        sessionDirectory: sessionDirectory,
                                        sessionOffset: { [weak self] in self?.sessionOffset() ?? 0 },
                                        onChunk: handler)
            do {
                try startMicrophone(writer: writer)
                micWriter = writer
                started.append(.microphone)
            } catch {
                // Degrade to system audio only.
            }
        }

        if capturedSources.contains(.systemAudio) {
            let writer = PCMChunkWriter(source: .systemAudio,
                                        sessionDirectory: sessionDirectory,
                                        sessionOffset: { [weak self] in self?.sessionOffset() ?? 0 },
                                        onChunk: handler)
            do {
                try await startSystemAudio(writer: writer)
                systemWriter = writer
                started.append(.systemAudio)
            } catch {
                // Degrade to microphone only.
            }
        }

        guard !started.isEmpty else {
            throw AudioCaptureError.noSources
        }
        return TranscriptAudioSource.ordered(started)
    }

    // MARK: - Stop

    func stop() async {
        if engine.isRunning {
            engine.stop()
        }
        if micStarted {
            engine.inputNode.removeTap(onBus: 0)
            micStarted = false
        }

        if let stream {
            try? await stream.stopCapture()
            self.stream = nil
        }
        systemOutput = nil

        micWriter?.finish()
        systemWriter?.finish()
        micWriter = nil
        systemWriter = nil
    }

    // MARK: - Microphone

    private func startMicrophone(writer: PCMChunkWriter) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw AudioCaptureError.microphoneUnavailable
        }

        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            writer.append(buffer, sessionOffset: self.sessionOffset())
        }

        engine.prepare()
        do {
            try engine.start()
            micStarted = true
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    // MARK: - System audio

    private func startSystemAudio(writer: PCMChunkWriter) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false,
                                                                           onScreenWindowsOnly: true)
        guard let display = content.displays.first else {
            throw AudioCaptureError.systemAudioUnavailable
        }

        let ownApplication = content.applications.first {
            $0.processID == ProcessInfo.processInfo.processIdentifier
        }
        let filter = SCContentFilter(display: display,
                                     excludingApplications: ownApplication.map { [$0] } ?? [],
                                     exceptingWindows: [])

        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.sampleRate = 48_000
        configuration.channelCount = 2
        configuration.excludesCurrentProcessAudio = true

        let output = SystemAudioOutput { [weak self] buffer in
            guard let self else { return }
            writer.append(buffer, sessionOffset: self.sessionOffset())
        }

        let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
        try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: systemQueue)
        try await stream.startCapture()

        self.stream = stream
        self.systemOutput = output
    }
}

// MARK: - Chunk writer

/// Converts each source's native format to 16 kHz mono 16-bit PCM and rotates
/// it into temporary CAF files.
final class PCMChunkWriter {

    private let source: TranscriptAudioSource
    private let sessionDirectory: URL
    private let sessionOffset: () -> TimeInterval
    private let onChunk: (TranscriptChunk) -> Void
    private let queue: DispatchQueue
    private let targetFormat: AVAudioFormat?

    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private var chunkIndex = 0
    private var framesInChunk: AVAudioFramePosition = 0
    private var currentChunkOffset: TimeInterval = 0
    private var currentFileName: String?
    private var isClosed = false

    init(source: TranscriptAudioSource,
         sessionDirectory: URL,
         sessionOffset: @escaping () -> TimeInterval,
         onChunk: @escaping (TranscriptChunk) -> Void) {
        self.source = source
        self.sessionDirectory = sessionDirectory
        self.sessionOffset = sessionOffset
        self.onChunk = onChunk
        self.queue = DispatchQueue(label: "com.ampclaw.OverlayDrawing.chunk.\(source.rawValue)")
        self.targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                          sampleRate: AudioCaptureController.targetSampleRate,
                                          channels: 1,
                                          interleaved: true)
    }

    /// Copies the buffer before leaving the audio callback, then converts and
    /// writes it on the writer's serial queue.
    func append(_ buffer: AVAudioPCMBuffer, sessionOffset: TimeInterval) {
        guard let copy = Self.copy(buffer) else { return }
        queue.async { [weak self] in
            self?.appendLocked(copy, sessionOffset: sessionOffset)
        }
    }

    /// Flushes the final chunk and stops accepting buffers.
    func finish() {
        queue.sync {
            guard !isClosed else { return }
            isClosed = true
            closeChunkLocked()
        }
    }

    // MARK: - Internals

    private func appendLocked(_ buffer: AVAudioPCMBuffer, sessionOffset: TimeInterval) {
        guard !isClosed, let targetFormat else { return }

        if file == nil {
            beginChunkLocked(offset: sessionOffset)
        }
        guard let file else { return }

        if converter == nil || inputFormat != buffer.format {
            inputFormat = buffer.format
            converter = AVAudioConverter(from: buffer.format, to: targetFormat)
            converter?.primeMethod = .none
        }
        guard let converter else { return }

        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat,
                                            frameCapacity: max(capacity, 1)) else { return }

        var supplied = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error else { return }

        if output.frameLength > 0 {
            try? file.write(from: output)
            framesInChunk += AVAudioFramePosition(output.frameLength)
        }

        let seconds = Double(framesInChunk) / targetFormat.sampleRate
        if seconds >= AudioCaptureController.chunkDuration {
            closeChunkLocked()
        }
    }

    private func beginChunkLocked(offset: TimeInterval) {
        guard let targetFormat else { return }
        let fileName = "\(source.slug)-\(chunkIndex).caf"
        let url = sessionDirectory.appendingPathComponent(fileName)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: targetFormat.sampleRate,
            AVNumberOfChannelsKey: targetFormat.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        file = try? AVAudioFile(forWriting: url,
                                settings: settings,
                                commonFormat: .pcmFormatInt16,
                                interleaved: true)
        currentFileName = fileName
        currentChunkOffset = offset
        framesInChunk = 0
    }

    private func closeChunkLocked() {
        guard let fileName = currentFileName, let targetFormat else {
            self.file = nil
            return
        }

        let duration = Double(framesInChunk) / targetFormat.sampleRate
        // Releasing the file flushes and closes it.
        self.file = nil
        currentFileName = nil
        framesInChunk = 0
        converter = nil
        inputFormat = nil

        let url = sessionDirectory.appendingPathComponent(fileName)
        guard duration > 0, FileManager.default.fileExists(atPath: url.path) else {
            try? FileManager.default.removeItem(at: url)
            return
        }

        let chunk = TranscriptChunk(source: source,
                                    index: chunkIndex,
                                    sessionOffset: currentChunkOffset,
                                    duration: duration,
                                    fileName: fileName)
        chunkIndex += 1
        onChunk(chunk)
    }

    private static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format,
                                          frameCapacity: buffer.frameLength) else { return nil }
        copy.frameLength = buffer.frameLength

        let sourceList = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        let destinationList = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        let count = min(sourceList.count, destinationList.count)
        for index in 0..<count {
            let source = sourceList[index]
            let destination = destinationList[index]
            guard let sourceData = source.mData, let destinationData = destination.mData else { continue }
            memcpy(destinationData, sourceData, Int(min(source.mDataByteSize, destination.mDataByteSize)))
        }
        return copy
    }
}

// MARK: - System audio output

private final class SystemAudioOutput: NSObject, SCStreamOutput {
    private let handler: (AVAudioPCMBuffer) -> Void

    init(handler: @escaping (AVAudioPCMBuffer) -> Void) {
        self.handler = handler
        super.init()
    }

    func stream(_ stream: SCStream,
                didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }
        guard let formatDescription = sampleBuffer.formatDescription,
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription)
        else { return }

        var asbd = description.pointee
        guard let format = AVAudioFormat(streamDescription: &asbd) else { return }

        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(frames))
        else { return }
        buffer.frameLength = AVAudioFrameCount(frames)

        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer,
                                                                  at: 0,
                                                                  frameCount: Int32(frames),
                                                                  into: buffer.mutableAudioBufferList)
        guard status == noErr else { return }
        handler(buffer)
    }
}

// MARK: - Errors

enum AudioCaptureError: LocalizedError {
    case microphoneUnavailable
    case systemAudioUnavailable
    case noSources

    var errorDescription: String? {
        switch self {
        case .microphoneUnavailable:
            return "The microphone could not be started."
        case .systemAudioUnavailable:
            return "System audio could not be captured."
        case .noSources:
            return "No audio source could be captured. Allow microphone access or Screen Recording, then try again. No transcript was written."
        }
    }
}
