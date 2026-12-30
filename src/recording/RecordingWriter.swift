import AVFoundation

// 音频和画面只在同一条串行队列上写入。不同录制段共用编码器，暂停时间不进入成片。
final class RecordingWriter {
    static let frameDuration = CMTime(value: 1, timescale: 30)
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let pixels: AVAssetWriterInputPixelBufferAdaptor
    private let audio: RecordingAudio?
    private var segmentStart: CMTime?
    private var lastFrame: CVPixelBuffer?
    private var lastTime = CMTime.negativeInfinity
    private(set) var duration = CMTime.zero

    init(url: URL, width: Int, height: Int, sound: Bool) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: min(32_000_000, max(800_000, width * height * 4)),
            AVVideoExpectedSourceFrameRateKey: Self.frameDuration.timescale,
            AVVideoMaxKeyFrameIntervalKey: 2 * Self.frameDuration.timescale,
            AVVideoAllowFrameReorderingKey: false
        ]
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression
        ])
        video.expectsMediaDataInRealTime = true
        pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        audio = sound ? RecordingAudio() : nil
        guard writer.canAdd(video) else { throw RecordingError.encoding }
        writer.add(video)
        if let audio {
            guard writer.canAdd(audio.input) else { throw RecordingError.encoding }
            writer.add(audio.input)
        }
        guard writer.startWriting() else { throw writer.error ?? RecordingError.encoding }
        writer.startSession(atSourceTime: .zero)
    }

    func appendVideo(_ frame: CVPixelBuffer, at time: CMTime) throws {
        guard writer.status == .writing else { throw writer.error ?? RecordingError.encoding }
        let start = segmentStart ?? time
        segmentStart = start
        lastFrame = frame
        // 屏幕流按内容变化送帧。按视频时基取整，静止时不重复编码相同画面。
        let timestamp = (duration + (time - start)).convertScale(Self.frameDuration.timescale, method: .default)
        try audio?.advance(to: Int(timestamp.convertScale(RecordingAudio.rate, method: .default).value))
        guard video.isReadyForMoreMediaData, timestamp > lastTime else { return }
        try write(frame, at: lastTime < duration ? duration : timestamp)
    }

    private func write(_ frame: CVPixelBuffer, at time: CMTime) throws {
        guard pixels.append(frame, withPresentationTime: time) else { throw writer.error ?? RecordingError.encoding }
        lastTime = time
    }

    func appendAudio(_ sample: CMSampleBuffer, at hostTime: CMTime? = nil) throws {
        let time = hostTime ?? sample.presentationTimeStamp
        guard let segmentStart, time.isNumeric, time >= segmentStart else { return }
        try audio?.append(sample, at: duration + (time - segmentStart))
    }

    func endSegment(at time: CMTime) async throws {
        guard let segmentStart, let lastFrame else { return }
        guard writer.status == .writing else { throw writer.error ?? RecordingError.encoding }
        let end = (duration + (time - segmentStart)).convertScale(Self.frameDuration.timescale, method: .default)
        // 恢复后如果编码器一直忙，仍要为这一段保留画面。
        if lastTime < duration {
            try await writer.waitForCapacity(video)
            try write(lastFrame, at: duration)
        }
        duration = max(end, lastTime + Self.frameDuration)
        let tail = duration - Self.frameDuration
        if tail > lastTime {
            try await writer.waitForCapacity(video)
            try write(lastFrame, at: tail)
        }
        try await audio?.endSegment(at: duration, writer: writer)
        self.lastFrame = nil
        self.segmentStart = nil
    }

    func finish() async throws {
        guard writer.status == .writing else { throw writer.error ?? RecordingError.encoding }
        guard duration > .zero else { throw RecordingError.noFrames }
        audio?.input.markAsFinished()
        video.markAsFinished()
        writer.endSession(atSourceTime: duration)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? RecordingError.encoding }
    }

    func discard() {
        if writer.status == .writing { writer.cancelWriting() }
    }
}

// 只在采集已停止时等编码器排空，实时回调不能阻塞其他音视频样本。
extension AVAssetWriter {
    func waitForCapacity(_ input: AVAssetWriterInput) async throws {
        if input.isReadyForMoreMediaData { return }
        let deadline = ContinuousClock.now + .seconds(2)
        repeat {
            guard status == .writing, ContinuousClock.now < deadline else { throw error ?? RecordingError.encoding }
            try await Task.sleep(for: .milliseconds(3))
        } while !input.isReadyForMoreMediaData
    }
}
