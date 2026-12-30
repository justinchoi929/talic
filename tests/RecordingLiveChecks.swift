import AppKit
import AVFoundation
import ScreenCaptureKit

// 仅 make test-recording 执行。过滤器只包括本进程建立的纯色窗口。
func testLiveRecording() throws {
    guard CGPreflightScreenCaptureAccess() else {
        check(false, "测试宿主缺少屏幕录制权限")
        return
    }
    let fixture = Panel(size: CGSize(width: 360, height: 220))
    fixture.level = .normal
    fixture.hasShadow = false
    fixture.ignoresMouseEvents = true
    let view = TopView(frame: CGRect(origin: .zero, size: fixture.frame.size))
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor.systemBlue.cgColor
    fixture.contentView = view
    fixture.center()
    fixture.orderBack(nil)
    fixture.displayIfNeeded()
    defer { fixture.orderOut(nil) }
    guard let screen = fixture.screen, let display = ShotDisplay(screen) else {
        check(false, "测试图所在屏幕不可用")
        return
    }
    let windowID = CGWindowID(fixture.windowNumber)
    let rect = CGRect(x: fixture.frame.minX-display.frame.minX, y: display.frame.maxY-fixture.frame.maxY,
                      width: fixture.frame.width, height: fixture.frame.height).insetBy(dx: 20, dy: 20)
    let target = RecordingTarget(display: display, rect: rect, options: .init(cursor: false))!
    let recorder = ScreenRecorder()
    recorder.excluded = ["example.private"]
    recorder.filter = { _, _ in
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let own = content.windows.first(where: { $0.windowID == windowID && $0.owningApplication?.processID == getpid() }),
              let monitor = content.displays.first(where: { $0.displayID == display.id }) else { throw RecordingError.screen }
        return SCContentFilter(display: monitor, including: [own])
    }
    recorder.makePanel = { size in
        let panel = Panel(size: size)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        return panel
    }
    let output = scratch.appendingPathComponent("capture.mp4")
    var saved = 0
    recorder.onError = { check(false, $0) }
    recorder.save = { file, interrupted, completion in
        do {
            try file.save(to: output)
            saved += 1
            check(!interrupted, "正常停止")
        } catch { check(false, "视频写入失败 \(error)") }
        completion()
    }
    recorder.start(target, shortcut: nil, countdown: 0)
    guard waitFor({ recorder.phase == .recording }, timeout: 5) else {
        check(false, "进入录制状态")
        recorder.stop()
        return
    }
    pump(0.8)
    recorder.applicationLaunching("example.other")
    check(recorder.phase == .recording, "普通应用启动不打断录制")
    recorder.applicationLaunching("example.private")
    check(waitFor { recorder.phase == .paused }, "忽略列表中的应用启动时暂停采集")
    view.layer?.backgroundColor = NSColor.systemRed.cgColor
    pump(1)
    view.layer?.backgroundColor = NSColor.systemGreen.cgColor
    pump(0.2)
    recorder.togglePause()
    check(waitFor({ recorder.phase == .recording }, timeout: 5), "继续录屏")
    pump(0.8)
    recorder.stop()
    recorder.stop()
    guard waitFor({ !recorder.isActive }, timeout: 6), saved == 1 else {
        check(false, "连续停止只保存一份")
        return
    }
    var finished = false
    Task { @MainActor in
        defer { finished = true }
        do {
            let asset = AVURLAsset(url: output)
            let duration = try await asset.load(.duration)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            check(audio.isEmpty && (1.3...2.3).contains(duration.seconds), "纯画面录制没有收音，时长扣除暂停")
            let reader = AVAssetImageGenerator(asset: asset)
            reader.requestedTimeToleranceBefore = .zero
            reader.requestedTimeToleranceAfter = .zero
            for i in 1..<Int(duration.seconds * 10) {
                let (frame, _) = try await reader.image(at: CMTime(value: Int64(i), timescale: 10))
                check(frame.width == target.width && frame.height == target.height, "成片尺寸与选区一致")
                let color = NSBitmapImageRep(cgImage: frame).colorAt(x: 12, y: 12)!.usingColorSpace(.sRGB)!
                check(color.redComponent < max(color.greenComponent, color.blueComponent), "暂停时的红色没有录入")
                if i <= 3 { check(color.blueComponent > 0.7, "开始阶段是蓝色") }
                if i >= 12 { check(color.greenComponent > 0.6, "恢复后是绿色") }
            }
        } catch { check(false, "无法解码录制的 MP4：\(error)") }
    }
    check(waitFor({ finished }, timeout: 8), "逐帧读取成片")
}
