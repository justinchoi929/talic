import AppKit
import AVFoundation
import ScreenCaptureKit

private func hiddenPanel(_ size: CGSize) -> Panel {
    let panel = Panel(size: size)
    panel.alphaValue = 0
    panel.ignoresMouseEvents = true
    return panel
}

func testRecording() throws {
    print("录屏范围、控制条、取消和保存")
    guard let screen = NSScreen.main, let display = ShotDisplay(screen) else {
        check(false, "取得测试用显示器")
        return
    }
    let rect = CGRect(x: 41, y: 60, width: 305, height: 181)
    let target = RecordingTarget(display: display, rect: rect, options: RecordingOptions())!
    let config = target.configuration()
    check(!config.capturesAudio && config.showsCursor, "默认静音并显示鼠标")
    check(config.width % 2 == 0 && config.height % 2 == 0 && config.sourceRect == rect, "录屏尺寸与裁切范围")
    check(target.screenFrame.origin == CGPoint(x: display.frame.minX + 41, y: display.frame.maxY - 241), "屏内和全局坐标转换")
    check(RecordingTarget(display: display, rect: .zero, options: .init()) == nil, "过小的选区不能开始录制")
    check(RecordingControls.timeString(65) == "01:05" && RecordingControls.timeString(3601) == "01:00:01", "录制时长跨小时")
    try testRecordingCanvas()
    try testRecordingControls(target)
    try testRecordingSave()
    try testRecordingWriter()
}

private func testRecordingCanvas() throws {
    let size = CGSize(width: 800, height: 490)
    let panel = hiddenPanel(size)
    let image = ShotImage(sampleDocument(), frame: CGRect(origin: .zero, size: size))
    let canvas = ShotCanvas(size: size, image: image)
    panel.contentView = canvas
    var selected: CGRect?
    var audio: RecordingOptions?
    var copies = 0
    canvas.onRecord = { rect, _, options in selected = rect; audio = options }
    canvas.onFinish = { _, _, _ in copies += 1 }
    canvas.layoutSubtreeIfNeeded()
    let button = canvas.modes.subviews.compactMap { $0 as? ActionButton }.first { $0.title == ShotMode.record.title }
    button?.tap?()
    canvas.layoutSubtreeIfNeeded()
    guard let setup = canvas.recording else { check(false, "截图工具栏能切换到录屏"); return }
    try snapshot(canvas, "record-ready")
    check(!setup.start.isEnabled && canvas.modes.isHidden && canvas.toolbar.isHidden, "范围待选择时禁用开始")
    check(setup.options == RecordingOptions(), "两种音源默认关闭")
    setup.system.tap?()
    check(setup.options.systemAudio && !setup.options.microphone, "只开系统音频")
    setup.mic.tap?()
    check(setup.options.systemAudio && setup.options.microphone, "同时开两个音源")
    setup.system.tap?()
    check(!setup.options.systemAudio && setup.options.microphone, "只开麦克风")
    setup.cursor.tap?()
    dragShot(canvas, 160, 120, 178, 140)
    _ = canvas.key(shotKey(36))
    check(!setup.start.isEnabled && selected == nil, "过小范围回车无效")
    dragShot(canvas, 681, 340, 74, 80)
    check(setup.start.isEnabled && !setup.frame.intersects(canvas.area!), "控制条优先放在录制范围外")
    check(setup.subviews.filter { $0 is ActionButton }.allSatisfy { setup.bounds.contains($0.frame) }, "选项与按钮均在工具栏内")
    try snapshot(canvas, "record-area")
    panel.appearance = NSAppearance(named: .darkAqua)
    try snapshot(canvas, "record-area-dark")
    _ = canvas.key(shotKey(36))
    check(selected == canvas.area && audio == setup.options && copies == 0, "按回车只录制，保留所选音源与鼠标设置")
    let old = canvas.area
    _ = canvas.key(shotKey(9, "v"))
    check(canvas.mode == .capture && canvas.area == old, "切回截图保留选区")
    _ = canvas.key(shotKey(9, "v"))
    check(canvas.mode == .record && canvas.area == old && canvas.recording?.options == RecordingOptions(), "重新进入录屏时不沿用上次收音")
    _ = canvas.key(shotKey(0, "a", .command))
    check(canvas.area == image.frame, "录制全屏")
    canvas.recording?.scopes[.window]?.tap?()
    check(canvas.area == nil, "切换窗口录制时清除全屏范围")
    canvas.recording?.scopes[.area]?.tap?()
    dragShot(canvas, 110, 80, 560, 331)
    dragShot(canvas, 560, 331, 610, 348)
    check(canvas.area?.maxX == 610 && canvas.area?.maxY == 348, "录制范围可以缩放")
    var canceled = false
    canvas.onCancel = { canceled = true }
    _ = canvas.key(shotKey(53))
    check(canceled && copies == 0, "取消录屏没有截图输出")
    let history = ShotCanvas(size: size, image: image, canPickScreen: false)
    check(!history.key(shotKey(9, "v")) && history.recording == nil, "历史图片标注不能触发实时录屏")
    let narrow = ShotCanvas(size: CGSize(width: 320, height: 520), image: image)
    narrow.layoutSubtreeIfNeeded()
    check(narrow.bounds.contains(narrow.modes.frame), "窄屏截图模式条完整可见")
    narrow.select(.record)
    narrow.layoutSubtreeIfNeeded()
    if let bar = narrow.recording {
        check(narrow.bounds.contains(bar.frame) && bar.bounds.contains(bar.start.frame), "窄屏录屏按钮始终可见")
        try snapshot(narrow, "record-narrow")
    }
}

private func checkClockPosition(_ view: NSView) {
    view.layoutSubtreeIfNeeded()
    guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
        check(false, "取得录屏计时条位图")
        return
    }
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
    let dark = view.dark
    var digits = CGRect.null
    for x in Int(29*scale)..<Int(104*scale) {
        for y in Int(5*scale)..<bitmap.pixelsHigh-Int(5*scale) {
            guard let value = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.brightnessComponent else { continue }
            if dark ? value > 0.65 : value < 0.55 {
                digits = digits.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
    }
    // 指示灯右沿 22，暂停符号左沿 112。实际字形与两侧图标共用中线。
    check(abs(digits.midX/scale - 67) <= 1 && abs(digits.midY/scale - view.bounds.midY) <= 1, "录屏计时数字横纵居中")
}

private func testRecordingControls(_ target: RecordingTarget) throws {
    let controls = RecordingControls(target: target, shortcut: "  ⌘'", makePanel: hiddenPanel)
    controls.update(.recording, elapsed: 62)
    try snapshot(controls.surface, "record-active")
    checkClockPosition(controls.surface)
    check(!controls.pause.isHidden && controls.stop.toolTip?.contains("⌘'") == true, "录制时可暂停，停止按钮提示按键")
    controls.update(.paused, elapsed: 62)
    try snapshot(controls.surface, "record-paused")
    controls.update(.paused, elapsed: 3723)
    try snapshot(controls.surface, "record-hour")
    checkClockPosition(controls.surface)
    check(controls.pause.glyph == "play.fill", "暂停后可继续")
    controls.close()

    let recorder = ScreenRecorder()
    recorder.makePanel = hiddenPanel
    var requests = 0, saves = 0, errors = 0
    recorder.filter = { _, _ in requests += 1; throw RecordingError.screen }
    recorder.save = { _, _, done in saves += 1; done() }
    recorder.onError = { _ in errors += 1 }
    recorder.start(target, shortcut: .screenshot)
    check(waitFor { recorder.phase == .countdown(3) }, "按下开始后倒计时")
    recorder.stop()
    recorder.stop()
    check(waitFor { !recorder.isActive } && requests == 0 && saves == 0 && errors == 0, "倒数期间取消不采集、不保存")
    recorder.start(target, shortcut: nil, countdown: 0)
    check(waitFor { !recorder.isActive } && requests == 1 && saves == 0 && errors == 1, "录制窗口失效不保存空文件")
}

private func testRecordingSave() throws {
    let data = Data("local recording".utf8)
    let destination = scratch.appendingPathComponent("录屏 01.mp4")
    var file: RecordingFile? = try RecordingFile(root: scratch)
    let url = file!.url
    try data.write(to: url)
    do {
        try file!.save(to: scratch.appendingPathComponent("missing-folder/test.mp4"))
        check(false, "写入不存在的目录时应失败")
    } catch {
        try check(Data(contentsOf: url) == data, "另存失败后临时录屏仍可用")
    }
    try Data("old".utf8).write(to: destination)
    try file!.save(to: destination)
    file = nil
    try check(Data(contentsOf: destination) == data, "确认覆盖后保留完整文件")
    check(!FileManager.default.fileExists(atPath: url.path), "清理录屏临时文件")
}

// 用独立的像素缓冲区和声音样本测试编码，不访问桌面、麦克风或系统声音。
private func testRecordingWriter() throws {
    let file = try RecordingFile(root: scratch)
    let writer = try RecordingWriter(url: file.url, width: 320, height: 180, sound: true)
    let rate: Int32 = 48_000
    let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2)!
    var done = false
    Task { @MainActor in
        defer { done = true }
        do {
            for second in [4, 11] {
                let start = CMTime(value: Int64(second), timescale: 1)
                var storage: CVPixelBuffer?
                CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &storage)
                guard let image = storage else { check(false, "构造测试画面"); return }
                CVPixelBufferLockBaseAddress(image, [])
                memset(CVPixelBufferGetBaseAddress(image), Int32(second*12), CVPixelBufferGetDataSize(image))
                CVPixelBufferUnlockBaseAddress(image, [])
                try writer.appendVideo(image, at: start)
                try writer.appendVideo(image, at: start + CMTime(value: 1, timescale: 60))
                let count = 4800
                let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
                pcm.frameLength = pcm.frameCapacity
                for channel in 0..<2 {
                    for i in 0..<count { pcm.floatChannelData![channel][i] = i.isMultiple(of: 30) ? 0.25 : 0 }
                }
                let timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: rate),
                                                presentationTimeStamp: start, decodeTimeStamp: .invalid)
                let buffer = try CMSampleBuffer(dataBuffer: nil, formatDescription: format.formatDescription,
                                                numSamples: count, sampleTimings: [timing], sampleSizes: [4])
                try buffer.setDataBuffer(fromAudioBufferList: pcm.audioBufferList)
                try writer.appendAudio(buffer)
                try writer.appendAudio(buffer)
                try await writer.endSegment(at: start + CMTime(value: 1, timescale: 1))
            }
            try await writer.finish()
            let movie = AVURLAsset(url: file.url)
            let duration = try await movie.load(.duration)
            let video = try await movie.loadTracks(withMediaType: .video)
            let audio = try await movie.loadTracks(withMediaType: .audio)
            check(abs(duration.seconds - 2) < 0.05, "暂停不计时，静止画面保留到停止")
            check(video.count == 1 && audio.count == 1, "两路声音合并到同一条音轨")
            let sound = try await audio.first?.load(.timeRange)
            check(abs((sound?.duration.seconds ?? 0) - 2) < 0.05, "静音间隔保留原时长，声音不会提前")
            let minimum = try await video.first?.load(.minFrameDuration)
            check(minimum == RecordingWriter.frameDuration, "按 30 帧时基处理显示器送来的不规则帧")
        } catch { check(false, "录屏编码失败 \(error)") }
    }
    check(waitFor({ done }, timeout: 8), "录屏文件可以正常结束")
}
