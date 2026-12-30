import AVFoundation
import ScreenCaptureKit

// 一个输入对应一次连续采集。暂停会关闭屏幕流和麦克风，恢复时重新检查录制对象。
final class RecordingInput: NSObject, SCStreamDelegate, SCStreamOutput, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "com.lineknit.Talic.recording", qos: .userInitiated)
    private let writer: RecordingWriter
    private var stream: SCStream?
    private var microphone: AVCaptureSession?
    private var accepting = false
    private var hasFrame = false
    var onInterruption: ((Error) -> Void)?

    init(writer: RecordingWriter) { self.writer = writer }

    func start(filter: SCContentFilter, configuration: SCStreamConfiguration, microphone: Bool) async throws {
        let capture = SCStream(filter: filter, configuration: configuration, delegate: self)
        try capture.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if configuration.capturesAudio {
            try capture.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        }
        if microphone { try startMicrophone() }
        stream = capture
        queue.sync { accepting = true }
        try await capture.startCapture()
        checkFirstFrame()
    }

    private func checkFirstFrame() {
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, !self.hasFrame else { return }
            self.interrupt(RecordingError.noFrames)
        }
    }

    private func startMicrophone() throws {
        guard let device = AVCaptureDevice.default(for: .audio) else { throw RecordingError.microphone }
        let mic = try AVCaptureDeviceInput(device: device)
        let session = AVCaptureSession()
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Int(RecordingAudio.rate),
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(mic) else { throw RecordingError.microphone }
        session.addInput(mic)
        guard session.canAddOutput(output) else { throw RecordingError.microphone }
        session.addOutput(output)
        session.startRunning()
        guard session.isRunning else { throw RecordingError.microphone }
        microphone = session
    }

    func stop(at time: CMTime) async throws {
        queue.sync { accepting = false }
        stopMicrophone()
        if let stream {
            // 系统的停止共享按钮也会关闭流，此时仍要把已录好的部分写完。
            try? await stream.stopCapture()
            self.stream = nil
        }
        try await writer.endSegment(at: time)
    }

    private func stopMicrophone() {
        microphone?.stopRunning()
        microphone = nil
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { self.interrupt(error) }
    }

    private func interrupt(_ error: Error) {
        guard accepting else { return }
        accepting = false
        DispatchQueue.main.async { self.onInterruption?(error) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard accepting, sample.isValid else { return }
        do {
            if type == .audio {
                try writer.appendAudio(sample)
            } else if type == .screen,
                      let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                      info.first?[.status] as? Int == SCFrameStatus.complete.rawValue,
                      let frame = sample.imageBuffer {
                try writer.appendVideo(frame, at: sample.presentationTimeStamp)
                hasFrame = true
            }
        } catch { interrupt(error) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard accepting, sample.isValid, let clock = microphone?.synchronizationClock else { return }
        let time = CMSyncConvertTime(sample.presentationTimeStamp, from: clock, to: CMClockGetHostTimeClock())
        do { try writer.appendAudio(sample, at: time) }
        catch { interrupt(error) }
    }
}
