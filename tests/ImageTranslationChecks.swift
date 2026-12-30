import AppKit

// 离线回归使用固定译文，真实调用 Vision 和排版，不在测试时申请下载系统语言包。
private func translationPage(dark: Bool = false) -> CGImage {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 690, bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let paper = NSColor(hex: dark ? 0x191B23 : 0xFFFFFF)
    let ink = NSColor(hex: dark ? 0xEEF1F8 : 0x172136)
    let blue = NSColor(hex: dark ? 0x8FA7FF : 0x2356E3)
    let gray = NSColor(hex: dark ? 0xB4BDCD : 0x535F73)
    fill(CGRect(x: 0, y: 0, width: 1200, height: 690), paper)
    func line(_ value: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: NSColor,
              _ weight: NSFont.Weight = .regular) {
        (value as NSString).draw(at: CGPoint(x: x, y: 690-y-1.15*size),
                                 withAttributes: [.font: uiFont(size, weight), .foregroundColor: color])
    }
    fill(CGRect(x: 64, y: 578, width: 62, height: 62), blue, radius: 18)
    drawIcon("calendar", at: CGPoint(x: 95, y: 609), size: 32, color: paper)
    line("Design team", 148, 59, 32, blue, .semibold)
    line("10:30", 1044, 60, 30, gray)
    line("Friday design review", 64, 160, 64, ink, .bold)
    line("The meeting has moved to Friday at 3 pm.", 64, 278, 36, ink)
    line("Please bring your latest designs.", 64, 332, 36, ink)
    fill(CGRect(x: 64, y: 161, width: 358, height: 86), NSColor(hex: 0x2B5CEE), radius: 22)
    line("Add to calendar", 112, 464, 34, .white, .semibold)
    line("Remind me later", 482, 465, 32, blue, .medium)
    fill(CGRect(x: 64, y: 104, width: 1072, height: 2), gray.withAlphaComponent(0.15))
    line("https://example.org/design", 64, 615, 27, gray)
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.cgImage!
}

private func translatedLines(_ lines: [String]) -> [String] {
    lines.map { text in
        switch text {
        case _ where text.contains("team"): return "设计团队"
        case _ where text.contains("review"): return "周五的设计评审"
        case _ where text.contains("meeting"): return "会议改到周五下午三点。"
        case _ where text.contains("bring"): return "请带上最新的设计稿。"
        case _ where text.contains("calendar"): return "添加到日历"
        case _ where text.contains("later"): return "稍后提醒我"
        default: return text
        }
    }
}

private func inputKey(_ code: UInt16, _ text: String = "", command: Bool = false) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: command ? .command : [], timestamp: 0,
                     windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
                     isARepeat: false, keyCode: code)!
}

func testImageTranslation(_ prefs: Preferences) throws {
    print("原图内翻译、对照和译图导出")
    let frame = CGRect(x: 40, y: 22, width: 320, height: 20)
    let prose = ImageLine(value: "A new time for the next design", rect: frame)
    let next = ImageLine(value: "review", rect: frame.offsetBy(dx: 1, dy: 25))
    let side = ImageLine(value: "Another column", rect: frame.offsetBy(dx: 420, dy: 48))
    let grouped = ImageParagraph.group([prose, next, side])
    check(grouped.count == 2 && grouped[0].value == "A new time for the next design review", "续行合并且不同栏分开")
    let safe = ["10:30", "https://example.org/a", "u@x.org", "/Users/Talic", "#016AFF", "——"]
    check(safe.allSatisfy { !ImageLine(value: $0, rect: frame).translatable }, "保留时间、地址、邮箱、路径、色值和符号")
    let chinese = ImageParagraph(lines: [ImageLine(value: "请把会议改到周五下午三点。", rect: frame)])
    let en = TranslationPair.detect(grouped, chinese: true), zh = TranslationPair.detect([chinese])
    check(en.from == "en" && en.to == "zh-Hans" && zh.from.hasPrefix("zh") && zh.to == "en", "中英文自动选择目标语言")

    for dark in [false,true] {
        let picture = translationPage(dark: dark)
        let groups = ImageParagraph.group(try ImageLine.read(picture))
        guard let title = groups.flatMap(\.lines).first(where: { $0.value.contains("review") }) else {
            check(false,"识别图片标题")
            continue
        }
        check(title.rect.contains(CGPoint(x: 260, y: 200)), "Vision 左下角坐标转换为图像左上角坐标")
        let values = translatedLines(groups.map(\.value))
        let output = try ImageTypesetter.render(picture, paragraphs: groups, translations: values)
        check(output.width == picture.width && output.height == picture.height, "译图保留原始大小")
        let ocr = try ShotReader.text(in: output)
        check(ocr.contains("设计评审") && ocr.contains("日历") && !ocr.contains("Friday"), "原位置译文可再识别")
        let ref = NSBitmapImageRep(cgImage: picture), actual = NSBitmapImageRep(cgImage: output)
        let points = [(76,74),(1070,82),(288,622),(40,390),(1120,529)]
        check(points.allSatisfy { x,y in
            let a = ref.colorAt(x:x,y:y)!.usingColorSpace(.sRGB)!, b = actual.colorAt(x:x,y:y)!.usingColorSpace(.sRGB)!
            return abs(a.redComponent-b.redComponent) < 0.01 && abs(a.blueComponent-b.blueComponent) < 0.01
        }, "图标、数字、网址和留白的颜色保持不变")
        do {
            _ = try ImageTypesetter.render(picture, paragraphs: groups, translations: [])
            check(false, "不允许译文错位")
        } catch { check(true, "不允许译文错位") }
    }
    try testTranslationSession(prefs, translationPage())
}

private func testTranslationSession(_ prefs: Preferences, _ image: CGImage) throws {
    let board = NSPasteboard.withUniqueName()
    let monitor = ClipboardMonitor(board: board)
    let shots = Screenshots(prefs: prefs, monitor: monitor, access: ShotAccess(allowed: {
        check(false, "历史图片无需查询屏幕权限")
        return false
    }))
    shots.makePanel = { size in
        let panel = Panel(size: size)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        return panel
    }
    defer { shots.cancel(); shots.closePins(); board.releaseGlobally() }
    board.setString("keep", forType: .string)
    let count = board.changeCount
    var batches = [([String],TranslationEngine.Completion)]()
    shots.translationEngine = TranslationEngine { _, strings, handler in
        batches.append((strings,handler))
        return NSView()
    }
    let data = Picture.encodePNG(image)!
    shots.openImage(data, action: .translate)
    var canvas: ShotCanvas? { shots.panels.first?.contentView as? ShotCanvas }
    guard waitFor({batches.count == 1}, timeout: 8), let view = canvas?.translation else {
        check(false,"图片翻译进入原图预览")
        return
    }
    let request = batches[0]
    check(request.0.contains(where: { $0.contains("review") }) && !request.0.contains("10:30") &&
          !request.0.contains(where: { $0.contains("https") }), "翻译只提交文字段落")
    check(view.bar.window === canvas?.window && view.translated == nil, "处理中原图留在同一个窗口")
    _ = view.key(inputKey(36))
    check(board.changeCount == count, "处理中按回车不误复制")
    request.1(.success(translatedLines(request.0)))
    check(waitFor { view.translated != nil }, "系统翻译返回后生成译图")
    guard let translated = view.translated else { return }
    view.layoutSubtreeIfNeeded()
    check(!view.showingOriginal && view.outputText.contains("设计评审"), "先显示译图")
    check(view.bounds.contains(view.bar.frame) && view.bar.bounds.contains(view.copy.frame),
          "译图工具条完整显示在屏幕内")
    check(board.changeCount == count, "打开译图不改动剪贴板")
    _ = canvas?.key(inputKey(49," "))
    check(view.showingOriginal, "空格对照原图")
    view.result.tap?()
    check(!view.showingOriginal && view.translated === translated, "对照无需重新识别和翻译")
    _ = canvas?.key(inputKey(36))
    guard waitFor({ !shots.isActive }), let png = board.data(forType: .png), let saved = Picture.fullImage(png) else {
        check(false, "回车复制译图")
        return
    }
    check(saved.width == image.width && saved.height == image.height && png != data, "回车复制原始分辨率的译图")
    try check(ShotReader.text(in: saved).contains("设计评审"), "复制内容是排版后的图片")
    try check(ShotReader.text(in: Picture.fullImage(data)!).contains("Friday"), "译图未覆盖原图片")
    shots.openImage(data, action: .markup)
    guard waitFor({canvas != nil}), let editor = canvas else { check(false, "标注窗口可用"); return }
    let selection = editor.area
    _ = editor.key(inputKey(5,"g"))
    guard waitFor({batches.count == 2}, timeout: 8), let preview = editor.translation else {
        check(false, "选区按 G 在图内翻译")
        return
    }
    preview.change(TranslationPair(from: "en", to: "ja"))
    guard batches.count == 3 else { check(false, "切换语言后复用 OCR"); return }
    let old = batches[1]
    let current = batches[2]
    old.1(.success(translatedLines(old.0)))
    current.1(.failure(ShotError.recognition))
    pump(0.08)
    check(preview.translated == nil && !preview.language.isHidden, "翻译失败可切换语言，旧任务不能覆盖新选择")
    _ = editor.key(inputKey(53))
    editor.layoutSubtreeIfNeeded()
    check(editor.translation == nil && editor.area == selection && !editor.toolbar.isHidden, "退出图片翻译回到原选区")
    _ = editor.key(inputKey(5,"g"))
    guard waitFor({batches.count == 4},timeout:8) else {check(false, "再次翻译"); return}
    let last = batches[3]
    let beforeCancel = board.changeCount
    shots.cancel()
    last.1(.success(translatedLines(last.0)))
    pump(0.09)
    check(!shots.isActive && board.changeCount == beforeCancel, "退出后迟到的译文不能打开浮层或复制")
}
