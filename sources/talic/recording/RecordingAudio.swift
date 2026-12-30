import AVFoundation

// 两个声源都请求 48 kHz 浮点 PCM，按时间戳叠到同一条 AAC 音轨。
// 保留约 120 毫秒，容纳麦克风与系统音频分批到达的时间差。
final class RecordingAudio {
    static let rate: Int32 = 48_000
    private static let frames = 1024
    private final class Block {
        var samples = [SIMD2<Float>](repeating: .zero, count: frames)
    }

    let input: AVAssetWriterInput
    private let format: CMAudioFormatDescription
    private var pending: [Int: Block] = [:]
    private var writtenUntil = 0

    init() {
        let stream = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Self.rate),
                                   channels: 2, interleaved: true)!
        format = stream.formatDescription
        input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Int(Self.rate),
            AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000
        ], sourceFormatHint: format)
        input.expectsMediaDataInRealTime = true
    }

    func append(_ sample: CMSampleBuffer, at time: CMTime) throws {
        guard let info = sample.formatDescription?.audioStreamBasicDescription,
              info.mFormatID == kAudioFormatLinearPCM, info.mSampleRate == Double(Self.rate),
              info.mBitsPerChannel == 32, info.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              (1...2).contains(info.mChannelsPerFrame) else { throw RecordingError.encoding }
        let start = Int(time.convertScale(Self.rate, method: .default).value)
        let end = start + sample.numSamples
        var position = max(start, writtenUntil)
        if position >= end { return }
        try sample.withAudioBufferList { buffers, _ in
            let stride = buffers.count == 1 ? Int(info.mChannelsPerFrame) : 1
            guard let left = buffers.first?.mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers.last?.mData?.assumingMemoryBound(to: Float.self),
                  buffers.allSatisfy({ Int($0.mDataByteSize) >= sample.numSamples * stride * 4 })
            else { throw RecordingError.encoding }
            while position < end {
                let base = position - (position - writtenUntil) % Self.frames
                let block = pending[base] ?? Block()
                pending[base] = block
                let next = min(end, base + Self.frames)
                for frame in position..<next {
                    let i = (frame - start) * stride
                    block.samples[frame - base] += SIMD2(left[i], right[i + stride - 1])
                }
                position = next
            }
        }
        try advance(to: end)
    }

    func advance(to frame: Int) throws {
        // 间歇性的系统声音可能不发送静音包。保留原来的间隔，避免下一段声音提前。
        let limit = frame - 6 * Self.frames
        while writtenUntil + Self.frames <= limit, input.isReadyForMoreMediaData {
            try write(Self.frames)
        }
    }

    func endSegment(at time: CMTime, writer: AVAssetWriter) async throws {
        let limit = Int(time.convertScale(Self.rate, method: .default).value)
        while writtenUntil < limit {
            try await writer.waitForCapacity(input)
            try write(min(limit - writtenUntil, Self.frames))
        }
        pending.removeAll()
    }

    private func write(_ count: Int) throws {
        let stride = MemoryLayout<SIMD2<Float>>.stride
        let bytes = try CMBlockBuffer(length: count * stride, flags: .assureMemoryNow)
        let block = pending.removeValue(forKey: writtenUntil)
        try bytes.withUnsafeMutableBytes { raw in
            let output = raw.bindMemory(to: SIMD2<Float>.self)
            guard let block else {
                output.initialize(repeating: .zero)
                return
            }
            for i in 0..<count {
                output[i] = block.samples[i].clamped(lowerBound: SIMD2(repeating: -1), upperBound: SIMD2(repeating: 1))
            }
        }
        let timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Self.rate),
                                        presentationTimeStamp: CMTime(value: Int64(writtenUntil), timescale: Self.rate),
                                        decodeTimeStamp: .invalid)
        let buffer = try CMSampleBuffer(dataBuffer: bytes, formatDescription: format, numSamples: count,
                                        sampleTimings: [timing], sampleSizes: [stride])
        guard input.append(buffer) else { throw RecordingError.encoding }
        writtenUntil += count
    }
}
