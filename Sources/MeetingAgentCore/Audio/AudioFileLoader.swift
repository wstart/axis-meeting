@preconcurrency import AVFoundation
import Foundation

public enum AudioLoadError: Error, LocalizedError {
    case unsupportedFormat
    case converterCreationFailed
    case emptyAudio
    case conversionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat: return "不支持的音频格式"
        case .converterCreationFailed: return "无法创建 16kHz 音频重采样转换器"
        case .emptyAudio: return "音频文件为空或无有效采样"
        case .conversionFailed(let detail): return "音频重采样失败：\(detail)"
        }
    }
}

public struct LoadedAudioData: Sendable {
    public let samples: [Float]
    public let sampleRate: Double
    public let duration: TimeInterval

    public init(samples: [Float], sampleRate: Double, duration: TimeInterval) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.duration = duration
    }
}

/// 纯原生音频加载与重采样器：将任意 macOS 支持的音频文件（m4a/wav/mp3/caf）转为 16kHz Mono Float32 PCM。
public enum AudioFileLoader {
    public static let targetSampleRate: Double = 16_000

    public static func inspectDuration(of url: URL) throws -> TimeInterval {
        let audioFile = try AVAudioFile(forReading: url)
        let sampleRate = audioFile.processingFormat.sampleRate
        guard audioFile.length > 0, sampleRate > 0 else {
            throw AudioLoadError.emptyAudio
        }
        return Double(audioFile.length) / sampleRate
    }

    public static func load16kMonoSamples(from url: URL) throws -> LoadedAudioData {
        let audioFile = try AVAudioFile(forReading: url)
        guard audioFile.length > 0 else {
            throw AudioLoadError.emptyAudio
        }
        return try readAndResampleWindow(
            audioFile: audioFile,
            startFrame: 0,
            maxSourceFrames: audioFile.length
        )
    }

    public static func load16kMonoWindow(
        from url: URL,
        startTime: TimeInterval,
        maxDuration: TimeInterval
    ) throws -> LoadedAudioData {
        let audioFile = try AVAudioFile(forReading: url)
        let sourceFormat = audioFile.processingFormat
        guard audioFile.length > 0, sourceFormat.sampleRate > 0 else {
            throw AudioLoadError.emptyAudio
        }
        let startFrame = AVAudioFramePosition((max(0, startTime) * sourceFormat.sampleRate).rounded(.down))
        let clampedStart = min(startFrame, audioFile.length)
        guard clampedStart < audioFile.length else {
            throw AudioLoadError.emptyAudio
        }
        let maxFrames = AVAudioFramePosition(max(0.1, maxDuration) * sourceFormat.sampleRate)
        return try readAndResampleWindow(
            audioFile: audioFile,
            startFrame: clampedStart,
            maxSourceFrames: maxFrames
        )
    }

    public static func export16kMonoSlice(
        from sourceURL: URL,
        startTime: TimeInterval,
        endTime: TimeInterval,
        to destinationURL: URL
    ) throws {
        let window = try load16kMonoWindow(
            from: sourceURL,
            startTime: startTime,
            maxDuration: max(0.1, endTime - startTime)
        )
        try write16kMonoWAV(samples: window.samples, to: destinationURL)
    }

    private static func readAndResampleWindow(
        audioFile: AVAudioFile,
        startFrame: AVAudioFramePosition,
        maxSourceFrames: AVAudioFramePosition
    ) throws -> LoadedAudioData {
        let sourceFormat = audioFile.processingFormat
        let remainingFrames = audioFile.length - startFrame
        let targetSourceFrames = min(maxSourceFrames, remainingFrames)
        guard targetSourceFrames > 0 else {
            throw AudioLoadError.emptyAudio
        }

        audioFile.framePosition = startFrame

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetSampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw AudioLoadError.unsupportedFormat
        }

        guard let converter = AVAudioConverter(from: sourceFormat, to: targetFormat) else {
            throw AudioLoadError.converterCreationFailed
        }

        let chunkSize: AVAudioFrameCount = 32_768
        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: chunkSize) else {
            throw AudioLoadError.unsupportedFormat
        }

        let ratio = targetSampleRate / sourceFormat.sampleRate
        let outputCapacity = AVAudioFrameCount(Double(chunkSize) * ratio) + 1024
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputCapacity) else {
            throw AudioLoadError.unsupportedFormat
        }

        var samples: [Float] = []
        samples.reserveCapacity(Int(Double(targetSourceFrames) * ratio) + 1024)

        final class WindowReadState: @unchecked Sendable {
            var reachedEOF = false
            var framesRemaining: AVAudioFramePosition
            init(framesRemaining: AVAudioFramePosition) {
                self.framesRemaining = framesRemaining
            }
        }
        let state = WindowReadState(framesRemaining: targetSourceFrames)
        while !state.reachedEOF {
            var error: NSError?
            let status = converter.convert(to: outputBuffer, error: &error) { _, outStatus in
                if state.reachedEOF || state.framesRemaining <= 0 {
                    state.reachedEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    let framesToRead = AVAudioFrameCount(min(AVAudioFramePosition(chunkSize), state.framesRemaining))
                    inputBuffer.frameLength = 0
                    try audioFile.read(into: inputBuffer, frameCount: framesToRead)
                    if inputBuffer.frameLength == 0 {
                        state.reachedEOF = true
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                    state.framesRemaining -= AVAudioFramePosition(inputBuffer.frameLength)
                    outStatus.pointee = .haveData
                    return inputBuffer
                } catch {
                    state.reachedEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
            }

            if let error {
                throw AudioLoadError.conversionFailed(error.localizedDescription)
            }

            if outputBuffer.frameLength > 0, let channelData = outputBuffer.floatChannelData {
                let count = Int(outputBuffer.frameLength)
                let ptr = channelData[0]
                samples.append(contentsOf: UnsafeBufferPointer(start: ptr, count: count))
            }

            if status == .endOfStream {
                break
            }
        }

        guard !samples.isEmpty else {
            throw AudioLoadError.emptyAudio
        }

        let duration = Double(samples.count) / targetSampleRate
        return LoadedAudioData(samples: samples, sampleRate: targetSampleRate, duration: duration)
    }

    /// 将 16kHz Mono Float32 PCM 写为标准 WAV 文件（无额外编解码依赖，且可被 SpeechAnalyzer / FluidAudio / QuickTime 原生读取）
    public static func write16kMonoWAV(samples: [Float], to url: URL) throws {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetSampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw AudioLoadError.unsupportedFormat
        }
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let file = try AVAudioFile(
            forWriting: url,
            settings: format.settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )

        let chunk = 32_768
        var offset = 0
        while offset < samples.count {
            let count = min(chunk, samples.count - offset)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else {
                throw AudioLoadError.unsupportedFormat
            }
            buffer.frameLength = AVAudioFrameCount(count)
            if let dst = buffer.floatChannelData?[0] {
                samples.withUnsafeBufferPointer { src in
                    guard let base = src.baseAddress else { return }
                    dst.update(from: base.advanced(by: offset), count: count)
                }
            }
            try file.write(from: buffer)
            offset += count
        }
    }

    /// 计算一段音频的 RMS 能量（0.0 ~ 1.0）
    public static func computeRMS(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sumSquares: Float = 0
        for s in samples {
            sumSquares += s * s
        }
        return sqrt(sumSquares / Float(samples.count))
    }
}
