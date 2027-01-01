import AppKit
import ScreenCaptureKit
import VideoToolbox
import Vision

enum ShotMode: String, CaseIterable {
    case capture, display, scroll, record

    var title: String { tr("shot." + rawValue) }
    var icon: String {
        switch self {
        case .capture: return "viewfinder"
        case .display: return "display"
        case .scroll: return "arrow.up.and.down.square"
        case .record: return "video"
        }
    }
}

struct ShotAccess {
    var allowed: () -> Bool = { CGPreflightScreenCaptureAccess() }
    var request: () -> Bool = { CGRequestScreenCaptureAccess() }
    var settings: () -> Void = {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct ShotDisplay {
    let id: CGDirectDisplayID
    let frame: CGRect
    let scale: CGFloat
    let inset: CGFloat
    private let profile: CGColorSpace

    init?(_ screen: NSScreen) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        id = number.uint32Value
        frame = screen.frame
        scale = screen.backingScaleFactor
        inset = max(12, screen.safeAreaInsets.top + 6)
        profile = CGDisplayCopyColorSpace(id)
    }

    // ScreenCaptureKit 默认输出屏幕色域，但部分系统只标为 DeviceRGB。
    // 补上来源屏幕的描述文件，保留宽色域原图；只有取色时才换算成 sRGB。
    func tagged(_ image: CGImage) -> CGImage {
        guard image.colorSpace == CGColorSpaceCreateDeviceRGB() else { return image }
        return image.copy(colorSpace: profile) ?? image
    }
}

struct ShotWindow {
    let window: SCWindow
    let rect: CGRect
}

struct ShotScene {
    let display: ShotDisplay
    let image: CGImage
    let windows: [ShotWindow]
}

enum ShotError: Error {
    case capture, encoding, tooLarge, recognition
    var message: String {
        switch self {
        case .capture: return tr("shot.captureError")
        case .encoding: return tr("shot.imageError")
        case .tooLarge: return tr("shot.tooLarge")
        case .recognition: return tr("shot.readError")
        }
    }
}

// 普通截图只取一帧，长截图只在选区内连续取帧。两者都不写临时图片，也不请求音频。
enum ShotSource {
    static func hiddenApps(_ content: SCShareableContent, _ excluded: Set<String>) -> [SCRunningApplication] {
        content.applications.filter {
            $0.processID == getpid() || excluded.contains($0.bundleIdentifier) ||
                PasteboardIO.passwordApps.contains($0.bundleIdentifier)
        }
    }

    static func displayFilter(_ screen: ShotDisplay, ignoring excluded: Set<String>) async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == screen.id }) else { throw ShotError.capture }
        return SCContentFilter(display: display, excludingApplications: hiddenApps(content, excluded), exceptingWindows: [])
    }

    static func region(_ rect: CGRect, on screen: ShotDisplay, ignoring excluded: Set<String>) async throws -> CGImage {
        let filter = try await displayFilter(screen, ignoring: excluded)
        return try await screen.tagged(image(filter: filter, size: rect.size, scale: screen.scale, region: rect))
    }

    static func scenes(_ screens: [ShotDisplay], ignoring excluded: Set<String>,
                       including visible: Set<CGWindowID>) async throws -> [ShotScene] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        let hidden = hiddenApps(content, excluded)
        let excludedPIDs = Set(hidden.map(\.processID))
        let byID = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
        // 只保留按键时指定的本进程窗口。忽略列表仍然优先，贴图、设置和其他浮窗不会进入截图。
        let exceptions = visible.compactMap { byID[$0] }.filter { window in
            guard let owner = window.owningApplication else { return false }
            return owner.processID == getpid() && !excluded.contains(owner.bundleIdentifier)
        }
        let kept = Set(exceptions.map(\.windowID))
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let windows: [SCWindow] = list.compactMap { info in
            guard let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let win = byID[id], win.isOnScreen, let owner = win.owningApplication,
                  kept.contains(id) || (win.windowLayer == 0 && !excludedPIDs.contains(owner.processID)),
                  win.frame.width > 8, win.frame.height > 8 else { return nil }
            return win
        }
        var scenes = [ShotScene]()
        for screen in screens {
            try Task.checkCancellation()
            guard let display = content.displays.first(where: { $0.displayID == screen.id }) else { continue }
            let filter = SCContentFilter(display: display, excludingApplications: hidden, exceptingWindows: exceptions)
            let result = try await image(filter: filter, size: screen.frame.size, scale: screen.scale)
            let bounds = CGDisplayBounds(screen.id)
            let choices = windows.compactMap { window -> ShotWindow? in
                guard bounds.intersects(window.frame) else { return nil }
                return ShotWindow(window: window, rect: window.frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY))
            }
            scenes.append(ShotScene(display: screen, image: screen.tagged(result), windows: choices))
        }
        return scenes
    }

    static func window(_ window: SCWindow, on screen: ShotDisplay) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        return try await screen.tagged(image(filter: filter, size: window.frame.size, scale: screen.scale))
    }

    static func configuration(size: CGSize, scale: CGFloat, region: CGRect?) throws -> SCStreamConfiguration {
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard width > 0, height > 0, width <= 100_000_000 / height else { throw ShotError.tooLarge }
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        if let region { config.sourceRect = region }
        config.showsCursor = false
        config.capturesAudio = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.scalesToFit = true
        return config
    }

    static func image(filter: SCContentFilter, size: CGSize, scale: CGFloat, legacy: Bool = false,
                      region: CGRect? = nil) async throws -> CGImage {
        let config = try configuration(size: size, scale: scale, region: region)
        if #available(macOS 14.0, *), !legacy {
            config.ignoreShadowsSingleWindow = true
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }
        // macOS 13 没有单帧 API，取得首个完整帧立即停止。
        return try await FirstScreenFrame().read(filter, config)
    }

    static func screenImage(_ sample: CMSampleBuffer) throws -> CGImage? {
        guard sample.isValid,
              let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              info.first?[.status] as? Int == SCFrameStatus.complete.rawValue,
              let pixels = sample.imageBuffer else { return nil }
        var image: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &image) == noErr, let image else {
            throw ShotError.capture
        }
        return image
    }
}

// 长截图只在选区存续时订阅屏幕变化。回调和停止都在主队列，不缓存整段滚动。
final class ShotScrollFrames: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private var startup: Task<Void, Never>?
    private(set) var active = false
    var onFrame: ((CMSampleBuffer) -> Void)?
    var onStop: (() -> Void)?

    func start(in rect: CGRect, scale: CGFloat, filter: @escaping () async throws -> SCContentFilter,
               ready: @escaping () -> Void) {
        startup = Task { @MainActor [weak self] in
            defer { ready() }
            do {
                let source = try await filter()
                try Task.checkCancellation()
                guard let self else { return }
                let config = try ShotSource.configuration(size: rect.size, scale: scale, region: rect)
                config.minimumFrameInterval = .zero
                config.queueDepth = 5
                let stream = SCStream(filter: source, configuration: config, delegate: self)
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
                self.stream = stream
                try await stream.startCapture()
                if Task.isCancelled { try? await stream.stopCapture(); return }
                self.active = true
            } catch {
                // 无法启动时沿用单帧取图。
                self?.stop()
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        if self.stream === stream, type == .screen { onFrame?(sample) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.stream === stream else { return }
            self.onStop?()
        }
    }

    func stop() {
        startup?.cancel()
        startup = nil
        if active { stream?.stopCapture { _ in } }
        active = false
        stream = nil
    }
}

private final class FirstScreenFrame: NSObject, SCStreamOutput, SCStreamDelegate {
    private let queue = DispatchQueue(label: "com.lineknit.Talic.frame", qos: .userInitiated)
    private var stream: SCStream?
    private var waiting: CheckedContinuation<CGImage, Error>?

    func read(_ filter: SCContentFilter, _ config: SCStreamConfiguration) async throws -> CGImage {
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                // 启动前在回调队列上登记等待者，取消不能抢在登记之前丢失。
                queue.sync {
                    guard !Task.isCancelled else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    self.stream = stream
                    self.waiting = continuation
                    stream.startCapture { [weak self] error in
                        if let error { self?.fail(error) }
                    }
                    self.queue.asyncAfter(deadline: .now() + 4) { [weak self] in
                        self?.finish(.failure(ShotError.capture))
                    }
                }
            }
        }, onCancel: { self.fail(CancellationError()) })
    }

    private func fail(_ error: Error) { queue.async { self.finish(.failure(error)) } }

    private func finish(_ result: Result<CGImage, Error>) {
        guard let waiting else { return }
        self.waiting = nil
        stream?.stopCapture { _ in }
        stream = nil
        waiting.resume(with: result)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { fail(error) }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard waiting != nil, type == .screen else { return }
        do {
            if let image = try ShotSource.screenImage(sample) { finish(.success(image)) }
        } catch { finish(.failure(error)) }
    }
}

enum ShotReader {
    static func request() -> VNRecognizeTextRequest {
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        // Vision 的中文模型同时识别英文。英文优先时，混排图片里的中文容易被当作字母。
        text.recognitionLanguages = ["zh-Hans", "en-US"]
        text.usesLanguageCorrection = true
        return text
    }

    // 识别始终处理已裁切、已应用遮挡的图像。二维码只作为文本展示，不自动打开。
    static func text(in image: CGImage) throws -> String {
        let text = request()
        let codes = VNDetectBarcodesRequest()
        codes.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([text, codes])
        let lines = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let values = (codes.results ?? []).compactMap(\.payloadStringValue).filter { !lines.contains($0) }
        return (lines + values).joined(separator: "\n")
    }
}
