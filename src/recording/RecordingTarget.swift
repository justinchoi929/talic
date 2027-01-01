import AppKit
import ScreenCaptureKit

enum RecordingScope: String, CaseIterable {
    case area, window, display

    var title: String { tr("shot." + rawValue) }
    var icon: String {
        switch self {
        case .area: return "viewfinder"
        case .window: return "macwindow"
        case .display: return "display"
        }
    }
}

struct RecordingOptions: Equatable {
    var systemAudio = false
    var microphone = false
    var cursor = true
}

enum RecordingError: Error {
    case screen, microphone, encoding, storage, noFrames

    var message: String {
        switch self {
        case .screen: return tr("record.lostScreen")
        case .microphone: return tr("record.noMic")
        case .encoding: return tr("record.encoding")
        case .storage: return tr("record.storage")
        case .noFrames: return tr("record.noFrames")
        }
    }
}

struct RecordingTarget {
    let display: ShotDisplay
    let rect: CGRect
    let window: ShotWindow?
    let options: RecordingOptions
    let width: Int
    let height: Int

    // 选区使用屏内左上角坐标。只在编码时缩小，不能让取样范围伸到选区外面。
    init?(display: ShotDisplay, rect: CGRect, window: ShotWindow? = nil, options: RecordingOptions) {
        let frame = CGRect(origin: .zero, size: display.frame.size)
        let region = window?.rect ?? rect.intersection(frame)
        guard Self.isUsable(region) else { return nil }
        self.display = display
        self.rect = region
        self.window = window
        self.options = options
        let scale = min(display.scale, 3840 / max(region.width, region.height), 2160 / min(region.width, region.height))
        width = Int(region.width * scale / 2) * 2
        height = Int(region.height * scale / 2) * 2
        guard width >= 16, height >= 16 else { return nil }
    }

    static func isUsable(_ rect: CGRect) -> Bool { rect.width >= 32 && rect.height >= 32 && !rect.isInfinite }

    var screenFrame: CGRect {
        CGRect(x: display.frame.minX + rect.minX, y: display.frame.maxY - rect.maxY,
               width: rect.width, height: rect.height)
    }

    func configuration() -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.minimumFrameInterval = RecordingWriter.frameDuration
        config.queueDepth = 5
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.showsCursor = options.cursor
        config.capturesAudio = options.systemAudio
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        if window == nil { config.sourceRect = rect }
        if #available(macOS 14.0, *) {
            config.ignoreShadowsSingleWindow = true
            config.preservesAspectRatio = true
        }
        return config
    }

    func filter(excluding excluded: Set<String>) async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let hidden = ShotSource.hiddenApps(content, excluded)
        if let window {
            // 窗口关闭时绝不退回录制其下方的桌面。
            guard let match = content.windows.first(where: { $0.windowID == window.window.windowID }),
                  let owner = match.owningApplication, owner.processID == window.window.owningApplication?.processID,
                  !hidden.contains(where: { $0.processID == owner.processID }) else { throw RecordingError.screen }
            return SCContentFilter(desktopIndependentWindow: match)
        }
        guard let screen = content.displays.first(where: { $0.displayID == display.id }) else { throw RecordingError.screen }
        return SCContentFilter(display: screen, excludingApplications: hidden, exceptingWindows: [])
    }
}
