import AppKit
import Carbon.HIToolbox
import CoreImage
import ScreenCaptureKit

func shotKey(_ code: UInt16, _ char: String = "", _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                    context: nil, characters: char, charactersIgnoringModifiers: char, isARepeat: false, keyCode: code)!
}

private func testDualShortcuts() {
    let first = GlobalShortcut()
    let second = GlobalShortcut(identifier: 2)
    let flags = UInt32(cmdKey | optionKey | controlKey | shiftKey)
    let hot = Shortcut(key: 11, flags: flags)
    let shot = Shortcut(key: 45, flags: flags)
    check(first.set(hot) && second.set(shot), "剪贴板和截图两条热键可以共存")
    check(!second.set(hot) && second.current == shot, "相同组合不抢占另一条热键")
    var fired = [Int]()
    first.onFire = { fired.append(1) }
    second.onFire = { fired.append(2) }
    func fire(_ key: UInt32, queued: Bool = false) {
        var hotID = EventHotKeyID(signature: 0x544C4943, id: key)
        var event: EventRef?
        CreateEvent(nil, UInt32(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        guard let event else { check(false, "热键事件构造失败"); return }
        defer { ReleaseEvent(event) }
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          MemoryLayout<EventHotKeyID>.size, &hotID)
        if !queued { SendEventToEventTarget(event, GetApplicationEventTarget()); return }
        let queue = GetMainEventQueue()
        check(PostEventToQueue(queue, event, EventPriority(kEventPriorityStandard)) == noErr, "模拟菜单跟踪期间按键")
        // 一直运行到菜单循环准备休眠，不能在首个输入源返回时就结束。
        CFRunLoopRunInMode(CFRunLoopMode(RunLoop.Mode.eventTracking.rawValue as CFString), 0.03, false)
        let pending = RemoveEventFromQueue(queue, event) == noErr
        check(pending == (key != 2), "菜单只消费截图键且不会在关闭后重复投递")
    }
    fire(2); fire(1); fire(2)
    check(fired == [2,1,2], "两种快捷键各自送达一次，实际 \(fired)")
    second.trackMenu(true)
    fire(1, queued: true)
    fire(2, queued: true)
    check(fired == [2,1,2,2], "菜单还在跟踪时就能收到截图键")
    second.trackMenu(false)
    second.clear()
    fire(2); fire(1)
    check(fired == [2,1,2,2,1], "停用截图快捷键不影响剪贴板")
}

private func testShotSettings(_ preferences: Preferences) throws {
    let quote = Shortcut(key: UInt32(kVK_ANSI_Quote), flags: UInt32(cmdKey))
    check(preferences.screenshotShortcut == quote && Shortcut.screenshot.title == "⌘'", "默认用 Command 加单引号截图")
    for character in ["'", "‘", "’"] {
        check(Shortcut.from(shotKey(UInt16(kVK_ANSI_Quote), character, .command)) == quote,
              "中英文输入法均按单引号物理键录入")
    }
    check(Shortcut.from(shotKey(UInt16(kVK_ANSI_Quote), "'")) == nil, "不拦截单独输入单引号")
    var requested = 0, opened = 0, allowed = false, probed = 0
    let access = ShotAccess(allowed: { probed += 1; return allowed },
                            request: { requested += 1; return false }, settings: { opened += 1 })
    let settings = Settings(prefs: preferences, shotAccess: access)
    check(requested == 0 && probed == 0, "不打开截图页不查询或触发屏幕权限")
    settings.select(.screenshots)
    let buttons = settings.page[.screenshots].subviews.compactMap { $0 as? ActionButton }
    guard let grant = buttons.first(where: { $0.title == tr("settings.allow") }),
          let capture = buttons.first(where: { $0.accessibilityLabel() == tr("shot.changeKey") }) else {
        check(false, "截图设置显示权限和快捷键")
        return
    }
    try snapshot(settings.page, "settings-screenshots")
    check(requested == 0 && !grant.isHidden, "打开截图页只查询权限")
    grant.tap?()
    check(requested == 1 && opened == 1, "用户主动点按授权后才触发请求")
    allowed = true
    settings.reload()
    check(grant.isHidden, "授予屏幕权限后隐藏去授权入口")
    let original = preferences.shortcut
    settings.onSetShotKey = { _ in true }
    capture.tap?()
    settings.page.window?.sendEvent(shotKey(41, ";", .command))
    check(settings.recording && preferences.shortcut == original && preferences.screenshotShortcut == .screenshot,
          "截图快捷键不能与打开剪贴板相同")
    settings.page.window?.sendEvent(shotKey(8, "c", [.command,.shift]))
    check(preferences.screenshotShortcut == Shortcut(key:8, flags:UInt32(cmdKey|shiftKey)), "可自定义截图快捷键")
    capture.tap?()
    settings.page.window?.sendEvent(shotKey(51))
    check(!settings.recording && preferences.screenshotShortcut == nil && preferences.shortcut == original, "删除键单独停用截图")
    capture.tap?()
    settings.page.window?.sendEvent(shotKey(UInt16(kVK_ANSI_Quote), "‘", .command))
    check(!settings.recording && preferences.screenshotShortcut == quote && capture.title == "⌘  '",
          "停用后可用中文单引号恢复默认截图快捷键")
}

func sampleDocument() -> CGImage {
    let rep = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide: 1000, pixelsHigh: 600,
                               bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false,
                               colorSpaceName:.deviceRGB, bytesPerRow:0, bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
    fill(CGRect(x:0,y:0,width:1000,height:600), .white)
    fill(CGRect(x:0,y:505,width:1000,height:95), .systemBlue)
    fill(CGRect(x:0,y:0,width:1000,height:80), .systemOrange)
    ("Talic 2026" as NSString).draw(at:CGPoint(x:90,y:346),withAttributes:[.font:uiFont(70,.bold),.foregroundColor:NSColor.black])
    ("设计评审" as NSString).draw(at:CGPoint(x:90,y:206),withAttributes:[.font:uiFont(66,.medium),.foregroundColor:NSColor.black])
    NSGraphicsContext.restoreGraphicsState()
    return rep.cgImage!
}

private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> NSColor {
    NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
}

private func testShotPixels(_ picture: CGImage) throws {
    let frame = CGRect(x: 38,y: 43,width: 500,height:300)
    let image = ShotImage(picture, frame: frame)
    let offset = CGRect(x: 88,y: 63,width: 170,height:105)
    check(image.pixels(offset) == CGRect(x: 100,y:40,width:340,height:210), "Retina 和非零画布起点")
    check(image.pixels(CGRect(x:400,y:375,width:20,height:20)).isEmpty, "图片外不产生无效裁切")
    check(image.pixels(CGRect(x:5,y:2,width:61,height:60)) == CGRect(x:0,y:0,width:56,height:38), "边缘裁切被限制到原图")
    let crop = image.render(offset, marks:[])!
    check(crop.width == 340 && crop.height == 210 && pixel(crop, 12, 8).blueComponent > 0.7, "保留原图分辨率、方向和颜色")
    var cover = ShotMark(.cover,from: .init(x:75,y:115),color:0x000000,width:2)
    cover.extend(to:.init(x:320,y:178))
    var mosaic = ShotMark(.mosaic,from:.init(x:60,y:100),color:0xFFFFFF,width:2)
    mosaic.extend(to:.init(x:350,y:192))
    let blocked = image.render(frame, marks:[cover,mosaic])!
    let color = pixel(blocked, 170,180)
    check(color.redComponent < 0.15 && color.greenComponent < 0.15 && color.blueComponent < 0.2 &&
          color.alphaComponent == 1, "马赛克不泄露已遮挡区域")
    check(pixel(blocked,40,30).blueComponent > 0.7 && pixel(blocked,50,565).redComponent > 0.7, "合成标注后没有上下翻转")
    let text = try ShotReader.text(in: picture)
    check(text.contains("Talic") && text.contains("2026") && text.contains("设计"), "识别中英文测试图")
    let redacted = try ShotReader.text(in: blocked)
    check(!redacted.contains("2026") && redacted.contains("设计"), "只识别已遮挡的合成结果")
    let qr = CIFilter(name:"CIQRCodeGenerator")!
    qr.setValue(Data("https://example.org/shot".utf8), forKey:"inputMessage")
    let code = qr.outputImage!.transformed(by:CGAffineTransform(scaleX:10,y:10))
    let rendered = CIContext().createCGImage(code,from:code.extent)!
    try check(ShotReader.text(in:rendered).contains("https://example.org/shot"), "二维码按文本读取")
    for tool in ShotTool.allCases {
        var mark = ShotMark(tool,from:CGPoint(x:130,y:110),color:0xF04450,width:3)
        mark.extend(to:CGPoint(x:225,y:188))
        mark.text = "1"
        let result = image.render(offset, marks:[mark])
        check(result?.width == 340 && result?.height == 210, "标注工具可导出 " + tool.rawValue)
    }
    let png = Picture.encodePNG(picture)!
    check(Picture.fullImage(png)?.width == picture.width && Picture.fullImage(Data([1,3,5])) == nil, "历史图片保持原有精度，拒绝损坏的内容")
}

func testScreenshots() throws {
    print("截图、快捷键、标注导出和本地文字识别")
    let domain = "com.lineknit.Talic.ShotTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName:domain)!
    let prefs = Preferences(defaults)
    defer { defaults.removePersistentDomain(forName:domain) }
    testDualShortcuts()
    try testShotSettings(prefs)
    let picture = sampleDocument()
    try testShotPixels(picture)
    try testShotStitching()
    try testShotZoom()
    try testShotCanvas(picture)
    try testShotInteractions()
    try testTextBoxControls()
    try testShotController(prefs,picture)
    try testPanelCapture(picture)
    try testImageMenu(prefs,picture)
    try testImageTranslation(prefs)
}

private func testPanelCapture(_ picture: CGImage) throws {
    let domain = "com.lineknit.Talic.PanelCapture.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    let prefs = Preferences(defaults)
    prefs.enabled = true
    prefs.excluded = ["example.hidden"]
    let board = NSPasteboard.withUniqueName()
    let library = try Library(file: nil)
    let access = ShotAccess(allowed: { true }, request: { false }, settings: {})
    let app = App(prefs: prefs, library: library, board: board, shotAccess: access)
    let browser = app.prepareBrowser()
    let panel = browser.panel
    panel.alphaValue = 0
    panel.ignoresMouseEvents = true
    let shots = app.screenshots
    defer {
        shots.cancel()
        browser.dismiss()
        library.finish()
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: domain)
    }
    shots.makePanel = { size in
        let canvas = Panel(size: size)
        canvas.alphaValue = 0
        canvas.ignoresMouseEvents = true
        return canvas
    }
    var included = [Set<CGWindowID>]()
    shots.capture = { screens, excluded, windows in
        guard let first = screens.first, excluded == ["example.hidden"] else { throw ShotError.capture }
        included.append(windows)
        return [ShotScene(display: first, image: picture, windows: [])]
    }
    let count = board.changeCount
    browser.show(from: nil)
    browser.view.setQuery("Blue")
    let session = browser.session
    NSCursor.iBeam.set()
    app.takeScreenshot(fromShortcut: true)
    check(NSCursor.current == .iBeam, "准备截图时不把面板里的文字光标重置为箭头")
    check(waitFor { !shots.panels.isEmpty }, "面板打开时允许快捷键截图")
    pump(0.03)
    check(included == [[CGWindowID(panel.windowNumber)]] && panel.isVisible, "快捷键只保留当前剪贴板窗口")
    shots.cancel()
    check(panel.isVisible && browser.session == session && browser.view.search.stringValue == "Blue",
          "取消截图保留原搜索和面板会话")
    browser.view.camera.tap?()
    check(!panel.isVisible && waitFor { !shots.panels.isEmpty }, "相机按钮先隐藏面板再截图")
    shots.cancel()
    check(included.count == 2 && included.last?.isEmpty == true && !panel.isVisible, "相机截图不额外带入窗口")
    check(board.changeCount == count, "取消两种截图都不写入剪贴板")
}

func shotEvent(_ canvas: ShotCanvas, _ kind: NSEvent.EventType, _ x: CGFloat,
                       _ y: CGFloat, clicks: Int = 1) -> NSEvent {
    NSEvent.mouseEvent(with: kind, location: canvas.convert(CGPoint(x: x, y: y), to:nil),
                       modifierFlags:[], timestamp: ProcessInfo.processInfo.systemUptime,
                       windowNumber: canvas.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                       clickCount: clicks, pressure: 1)!
}

func dragShot(_ canvas: ShotCanvas, _ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
    canvas.mouseDown(with:shotEvent(canvas,.leftMouseDown,x,y))
    canvas.mouseDragged(with:shotEvent(canvas,.leftMouseDragged,x2,y2))
    canvas.mouseUp(with:shotEvent(canvas,.leftMouseUp,x2,y2))
    canvas.layoutSubtreeIfNeeded()
}

private func testShotHints(_ canvas: ShotCanvas) throws {
    let hint = canvas.hint
    let bar = canvas.toolbar
    let mosaic = bar.tools[.mosaic]!
    let first = bar.tools[.rectangle]!
    let entered = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: canvas.window!.windowNumber, context: nil, eventNumber: 1, trackingNumber: 1, userData: nil)!
    let exited = NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: canvas.window!.windowNumber, context: nil, eventNumber: 2, trackingNumber: 1, userData: nil)!
    let selection = canvas.area
    first.mouseEntered(with: entered)
    check(hint.isHidden, "快速经过时不立即弹提示")
    mosaic.mouseEntered(with: entered)
    first.mouseExited(with: exited)
    check(waitFor { !hint.isHidden } && hint.text == (Localization.isChinese ? "马赛克 (M)" : "Pixelate (M)"),
          "按钮切换只显示当前工具和快捷键")
    let button = mosaic.convert(mosaic.bounds, to: canvas)
    check(abs(hint.frame.midX - button.midX) <= 0.5 && hint.frame.maxY < bar.frame.minY, "提示居中显示在按钮上方")
    check(hint.hitTest(.init(x: hint.frame.midX, y: hint.frame.midY)) == nil && mosaic.toolTip == nil &&
          mosaic.accessibilityLabel() == hint.text, "提示不挡选区、不重叠系统提示，保留辅助功能名称")
    try snapshot(canvas, "shot-hint")
    mosaic.mouseExited(with: exited)
    check(hint.isHidden, "移出图标立即收起")
    first.mouseEntered(with: entered)
    first.mouseExited(with: exited)
    pump(0.26)
    check(hint.isHidden, "离开后不再弹出待显示的提示")
    check(!canvas.key(shotKey(46, "m", .command)) && bar.tool == nil, "不接管带修饰键的标注按键")
    for tool in ShotTool.allCases {
        let button = bar.tools[tool]!
        check(button.hint == "\(tool.title) (\(tool.shortcut))" && !tool.title.hasPrefix("shot."), "标注提示已本地化")
        let key = shotKey(0, tool.shortcut.lowercased())
        check(canvas.key(key) && bar.tool == tool, "提示与标注按键一致 " + tool.shortcut)
        check(canvas.key(key) && bar.tool == nil, "再次按键回到移动选区")
    }
    check(canvas.area == selection && canvas.marks.isEmpty, "查看提示和切换工具不改变截图")
    canvas.layoutSubtreeIfNeeded()

    let normal = bar.frame
    bar.frame.origin = CGPoint(x: 10, y: 12)
    first.mouseEntered(with: entered)
    check(waitFor { !hint.isHidden } && hint.frame.minY > bar.frame.maxY && hint.frame.minX >= 10,
          "贴近屏幕左上角时提示改在下方并避开屏幕边缘")
    first.mouseExited(with: exited)
    bar.frame.origin = CGPoint(x: canvas.bounds.maxX - bar.frame.width - 10, y: normal.minY)
    let copy = bar.actions[.copy]!
    copy.mouseEntered(with: entered)
    check(waitFor { !hint.isHidden } && hint.frame.maxX <= canvas.bounds.maxX - 10 &&
          hint.text == ShotAction.copy.title, "最右侧的复制提示完整可见")
    bar.frame = normal
    _ = canvas.key(shotKey(46, "m"))
    check(hint.isHidden && bar.tool == .mosaic, "按键立即取消悬停提示")
    copy.mouseExited(with: exited)
    _ = canvas.key(shotKey(46, "m"))
    check(bar.tool == nil, "再次按 M 恢复移动选区")
    canvas.layoutSubtreeIfNeeded()
}

private func testShotCanvas(_ picture: CGImage) throws {
    let panel = Panel(size: CGSize(width: 800, height: 490))
    panel.alphaValue = 0
    panel.ignoresMouseEvents = true
    let size = panel.frame.size
    let bounds = CGRect(origin:.zero,size:size)
    let canvas = ShotCanvas(size: size,image: ShotImage(picture,frame:bounds))
    panel.contentView = canvas
    var emitted = [ShotAction]()
    var canceled = false
    canvas.onFinish = { action, _, _ in emitted.append(action) }
    canvas.onCancel = { canceled = true }
    canvas.layoutSubtreeIfNeeded()
    check(canvas.toolbar.isHidden && !canvas.modes.isHidden, "选区前只显示模式条")
    check(!canvas.key(shotKey(46, "m")) && canvas.toolbar.tool == nil, "框选前不切换标注工具")
    for mode in ShotMode.allCases {
        check(NSImage(systemSymbolName:mode.icon,accessibilityDescription:nil) != nil, "截图类型图标存在")
    }
    canvas.mouseMoved(with:shotEvent(canvas,.mouseMoved,150,80))
    try snapshot(canvas, "shot-start")
    _ = canvas.key(shotKey(49," "))
    canvas.layoutSubtreeIfNeeded()
    check(canvas.mode == .capture && canvas.modes.frame.midY > bounds.midY, "空格移动工具栏，不切换选取方式")
    _ = canvas.key(shotKey(49," "))
    dragShot(canvas,660,343,80,85)
    check(canvas.area==CGRect(x:80,y:85,width:580,height:258), "反向框选的尺寸")
    check(emitted.isEmpty && !canvas.toolbar.isHidden && canvas.modes.isHidden, "结束框选等待用户确认")
    check(bounds.contains(canvas.toolbar.frame) && canvas.toolbar.frame.minY > 343, "工具栏跟随选区并显示在下方")
    let original = canvas.area!
    try testShotHints(canvas)
    check(emitted.isEmpty, "查看提示和选择工具不导出截图")
    dragShot(canvas, 660,343,680,355)
    check(canvas.area?.maxX == 680 && canvas.area?.maxY == 355, "拖动缩放点不改变原点")
    dragShot(canvas, 220,200,235,215)
    check(canvas.area?.origin == CGPoint(x:95,y:100), "移动选区")
    _ = canvas.key(shotKey(124))
    check(abs(canvas.area!.minX-95.8)<0.001, "按方向键逐像素微调")
    check(ShotHandle.allCases.allSatisfy { edge in
        bounds.contains(edge.resizing(original,to:CGPoint(x:-50,y:-10),within:bounds)) &&
        bounds.contains(edge.resizing(original,to:CGPoint(x:1100,y:620),within:bounds))
    }, "八个方向缩放均不越界")
    for key in ShotTool.allCases {
        let button = canvas.toolbar.tools[key]!
        if let glyph = button.glyph {
            check(NSImage(systemSymbolName:glyph,accessibilityDescription:nil) != nil, "标注图标存在 " + glyph)
        }
        button.tap?()
        check(canvas.toolbar.tool == key, "切换标注 " + key.rawValue)
    }
    canvas.toolbar.tools[.rectangle]?.tap?()
    dragShot(canvas,120,110,370,208)
    check(canvas.marks.first?.tool == .rectangle && canvas.marks.count==1, "矩形只提交一次")
    _ = canvas.key(shotKey(6,"z",.command))
    check(canvas.marks.isEmpty, "撤销标注")
    _ = canvas.key(shotKey(6,"z",[.command,.shift]))
    check(canvas.marks.count==1, "重做标注")
    canvas.toolbar.tools[.text]?.tap?()
    dragShot(canvas,420,185,590,245)
    check(!canvas.key(shotKey(46,"m")) && canvas.toolbar.tool == .text && canvas.field != nil,
          "标注文字时字母只用于输入")
    canvas.field?.string="评审"
    _ = canvas.key(shotKey(36))
    check(canvas.marks.last?.text=="评审" && emitted.isEmpty, "文字输入时回车先结束编辑")
    canvas.toolbar.tools[.arrow]?.tap?()
    dragShot(canvas,426,235,379,198)
    canvas.toolbar.tools[.number]?.tap?()
    dragShot(canvas,390,124,390,124)
    check(canvas.marks.last?.text=="1", "序号自动递增")
    for item in ShotAction.allCases {
        let button = canvas.toolbar.actions[item]!
        check(NSImage(systemSymbolName:item.icon, accessibilityDescription:nil) != nil &&
              canvas.toolbar.bounds.contains(button.frame), "操作可见 " + item.rawValue)
    }
    try snapshot(canvas, "shot-marked")
    panel.appearance = NSAppearance(named:.darkAqua)
    try snapshot(canvas, "shot-marked-dark")
    _ = canvas.key(shotKey(49," "))
    canvas.layoutSubtreeIfNeeded()
    check(canvas.toolbar.frame.maxY < canvas.area!.minY, "空格可避开下方内容")
    _ = canvas.key(shotKey(36))
    canvas.mouseDown(with:shotEvent(canvas,.leftMouseDown,355,120,clicks:2))
    _ = canvas.key(shotKey(17,"t"))
    _ = canvas.key(shotKey(5,"g"))
    _ = canvas.key(shotKey(35,"p"))
    _ = canvas.key(shotKey(1,"s",.command))
    check(emitted == [.copy,.copy,.read,.translate,.pin,.save], "回车、双击、OCR、翻译、贴图和保存")
    _ = canvas.key(shotKey(53))
    check(canceled && emitted.count == 6, "取消无额外输出")
    canvas.select(.display)
    check(canvas.area == canvas.image.frame && canvas.marks.isEmpty, "全屏不包含上次标注")
    let narrow = CGRect(x:10,y:12,width:360,height:280)
    canvas.toolbar.place(near:narrow,inside:narrow,above:false)
    canvas.toolbar.layoutSubtreeIfNeeded()
    check(narrow.contains(canvas.toolbar.frame) &&
          Array(canvas.toolbar.actions.values).allSatisfy { canvas.toolbar.bounds.contains($0.frame) },
          "窄屏换行，按钮不裁切")
    panel.contentView = nil
}

private func testShotController(_ prefs: Preferences, _ picture: CGImage) throws {
    let board = NSPasteboard.withUniqueName()
    let monitor = ClipboardMonitor(board:board)
    let db = try History(file:nil)
    var captured = [PreparedClip]()
    monitor.onClip = { clip in
        captured.append(clip)
        _ = try? db.save(clip,retention:Retention())
    }
    board.setString("prior", forType:.string)
    monitor.start()
    var allowed = false, prompts=0
    let access = ShotAccess(allowed:{allowed},request:{prompts+=1;return false},settings:{})
    let shots = Screenshots(prefs:prefs,monitor:monitor,access:access)
    var current: Panel?
    shots.makePanel = { size in
        let panel = Panel(size:size)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        current = panel
        return panel
    }
    defer { shots.cancel(); shots.closePins(); monitor.stop(); board.releaseGlobally() }
    shots.start()
    check(prompts==1 && !shots.isActive && board.string(forType:.string)=="prior","拒绝截图不读屏或改剪贴板")
    allowed = true
    var requests=0
    var capturedScreen: CGRect?
    prefs.excluded = ["example.hidden"]
    shots.capture = { screens, excluded, windows in
        guard excluded.contains("example.hidden"), windows.isEmpty,
              let screen = screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? screens.first
        else { throw ShotError.capture }
        requests+=1
        capturedScreen = screen.frame
        return [ShotScene(display:screen,image:picture,windows:[])]
    }
    var errors=[String]()
    shots.onError = { errors.append($0) }
    shots.start(.capture,delay:3)
    pump(0.02)
    shots.cancel()
    pump(0.12)
    check(requests==0 && !shots.isActive && board.string(forType:.string)=="prior", "取消倒计时不会提前取帧")
    func activate() -> ShotCanvas? {
        shots.start()
        guard waitFor({!shots.panels.isEmpty}), let panel=shots.panels.first, let canvas = panel.contentView as? ShotCanvas else {
            check(false,"截图浮层可用")
            return nil
        }
        check(panel.frame == capturedScreen, "覆盖所选屏幕完整坐标")
        return canvas
    }
    guard let canceled=activate() else { return }
    if let panel = canceled.window {
        check(waitFor { panel.occlusionState.contains(.visible) }, "截图浮层首次可见")
        let pointer = canceled.convert(panel.mouseLocationOutsideOfEventStream, from: nil)
        let expected: NSCursor = canceled.modes.frame.contains(pointer) ? .arrow : .crosshair
        check(NSCursor.current == expected, "不用移动鼠标就显示指针所在位置对应的光标")
    }
    dragShot(canceled,300,280,40,32)
    _ = canceled.key(shotKey(53))
    check(!shots.isActive && board.string(forType:.string)=="prior" && captured.isEmpty, "取消保留原剪贴板")
    guard let first=activate() else {return}
    dragShot(first,60,40,430,288)
    let area = first.image.pixels(first.area!)
    check(captured.isEmpty && board.string(forType:.string)=="prior", "鼠标松开不写入")
    _ = first.key(shotKey(36))
    check(waitFor {captured.count==1 && !shots.isActive}, "确认后完成复制并只入库一次")
    pump(0.24)
    guard let bytes = board.data(forType:.png), let image = Picture.fullImage(bytes) else {
        check(false,"选区图片可读取")
        return
    }
    check(CGFloat(image.width)==area.width && CGFloat(image.height)==area.height, "系统剪贴板只含选区")
    try check(db.ids().count==1 && captured.count==1 && captured[0].source == .talic,"写入后轮询不会重复")
    guard let second=activate() else {return}
    second.select(.display)
    second.perform(.copy)
    board.clearContents()
    board.setString("newer",forType:.string)
    let finished = waitFor { !shots.isActive }
    // 同名剪贴板共用 AppKit 的类型缓存，等监听器读完再从主线程取字符串。
    var monitorReady = false
    monitor.synchronized { monitorReady = true }
    check(finished && waitFor { monitorReady } && board.string(forType:.string)=="newer" &&
          errors.last==tr("error.changed"), "等待编码时不覆盖新复制的内容")
    monitor.stop()
    let paused = captured.count
    shots.openImage(bytes,action:.markup)
    check(waitFor { !shots.panels.isEmpty }, "可标注历史图片")
    (shots.panels.first?.contentView as? ShotCanvas)?.perform(.copy)
    check(waitFor { !shots.isActive } && board.data(forType:.png) != nil, "暂停期间确认截图仍可复制")
    monitor.start()
    pump(0.12)
    check(captured.count==paused, "暂停期间截图不入库，恢复后不追记")
    let original = Picture.encodePNG(picture)!
    let changes = board.changeCount
    allowed = false
    shots.openImage(original,action:.pin)
    check(waitFor { shots.hasPins }, "贴图无需读取屏幕")
    if let panel=current,let pin = panel.contentView as? ShotPin {
        let width=panel.frame.width
        pin.resize(0.6)
        check(panel.frame.width < width, "贴图可缩放")
        pin.resize(1)
        check(panel.frame.width==width, "贴图可还原")
        pin.onAction?(.cancel)
    } else {check(false,"贴图窗口已就绪")}
    check(!shots.hasPins && board.changeCount==changes, "贴图不改剪贴板")
    shots.openImage(original,action:.read)
    check(waitFor({current?.contentView is ShotReadout},timeout:6), "历史图片直接识别")
    if let result=current?.contentView as? ShotReadout {
        check(result.result.contains("2026") && result.result.contains("设计"),"返回中英文文字")
        let selected = (result.editor.string as NSString).range(of:"2026")
        if selected.location != NSNotFound { result.editor.setSelectedRange(selected) }
        result.copy.tap?()
        check(board.string(forType:.string)=="2026" && !shots.isActive,"仅复制选中的 OCR 结果")
    }
    shots.openImage(original,action:.read)
    shots.cancel()
    pump(0.20)
    check(!shots.isActive && prompts==1 && board.string(forType:.string)=="2026", "取消后不显示过期结果，历史图片不额外触发权限")
    shots.openImage(Data([0,1,2]),action:.read)
    check(waitFor { !shots.isActive && errors.last==tr("shot.imageError") }, "损坏图片不会卡住")
    allowed = true
    guard let colors = activate() else { return }
    let white = CGPoint(x: colors.bounds.width * 0.8, y: colors.bounds.midY)
    let prior = captured.count
    colors.updatePointer(at: white)
    _ = colors.key(shotKey(8, "c"))
    check(!shots.isActive && board.string(forType: .string) == "#FFFFFF" &&
          waitFor { captured.count == prior + 1 && captured.last?.kind == .color },
          "选取前复制颜色结束截图，只记录一条色值")
    guard let picker = activate() else { return }
    picker.select(.display)
    picker.layoutSubtreeIfNeeded()
    picker.toolbar.picker.tap?()
    picker.updatePointer(at: white)
    _ = picker.key(shotKey(8, "c", .shift))
    check(shots.isActive && board.string(forType: .string) == "rgb(255, 255, 255)" && picker.area == picker.image.frame,
          "标注时复制 RGB 不退出或改变选区")
}

private func testShotStitching() throws {
    let region = CGRect(x: 12.5, y: 18.5, width: 925.5, height: 429.5)
    let config = try ShotSource.configuration(size: region.size, scale: 2, region: region)
    check(config.width == 1851 && config.height == 859 && config.sourceRect == region,
          "半点边界的选区在连续取帧时保留原始像素尺寸")
    check(!config.capturesAudio && !config.showsCursor, "长截图不采集声音或指针")
    let width = 720, height = 2348
    let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:height,
                    bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
                    colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
    fill(CGRect(x:0,y:0,width:width,height:height),.white)
    for i in 0..<49 {
        let y = 10 + CGFloat(i)*48
        fill(CGRect(x:40,y:y,width: CGFloat(106 + (i*157)%523),height:38),
             i.isMultiple(of:2) ? .systemBlue : .systemTeal,radius:5)
        ("Line \(i+1)" as NSString).draw(at:CGPoint(x:52,y:y+4), withAttributes:[.font:uiFont(22),.foregroundColor:NSColor.white])
    }
    NSGraphicsContext.restoreGraphicsState()
    let page = bitmap.cgImage!
    func part(_ y:Int) -> CGImage { page.cropping(to:CGRect(x:0,y:y,width:width,height:848))! }
    let base = ShotStrip(part(0))
    func rejects(_ current: ShotStrip, _ frame: CGImage, _ message: String) {
        do { _ = try current.adding(frame); check(false,message) } catch { check(true,message) }
    }
    rejects(base, part(0), "重复画面不追加")
    rejects(base, part(840), "只剩相似的行轮廓时不能误接")
    rejects(base, part(1270), "无重叠不盲目拼接")
    testScrollLayout(page)
    do {
        if let screen = NSScreen.main, let display = ShotDisplay(screen) {
            let session = ShotScrollSession(screen:display, area:CGRect(x:120,y:90,width:360,height:424), image:part(0))
            defer { session.end() }
            var bar: Panel?, stitched: CGImage?
            session.nextImage = { part(415) }
            session.onFinish = { stitched=$0 }
            session.show { size in
                let window=Panel(size:size)
                window.alphaValue=0
                window.ignoresMouseEvents=true
                bar=window
                return window
            }
            if let view=bar?.contentView as? ShotStripBar {
                view.append.tap?()
                check(waitFor {view.append.isEnabled}, "长截图完成拼接后可继续添加")
                try snapshot(view,"shot-scroll")
                checkScrollBarCenter(view)
                view.finish.tap?()
                check(stitched?.height==1263 && bar?.isVisible==false,"长截图进入标注前移除工具栏")
            } else {check(false,"长截图操作条已显示")}
        }
        let second = try base.adding(part(415))
        let third = try second.adding(part(1024))
        let final = try third.adding(part(1500))
        check(second.image.height == 1263 && third.image.height == 1872 && final.image.height == height, "重叠去重后总高度准确")
        check(final.pages == 4, "长截图统计实际帧数")
        let revisited = try third.adding(part(415))
        check(revisited.image === third.image && revisited.pages == third.pages, "向上滚回已截区域不重复内容")
        let actual = NSBitmapImageRep(cgImage:final.image)
        let expected = NSBitmapImageRep(cgImage:page)
        var mismatches = 0
        for y in stride(from:0,to:height,by:7) {
            for x in [102,256,400,570] {
                let a = actual.colorAt(x:x,y:y)!.usingColorSpace(.sRGB)!
                let b = expected.colorAt(x:x,y:y)!.usingColorSpace(.sRGB)!
                if abs(a.redComponent-b.redComponent) > 0.015 || abs(a.blueComponent-b.blueComponent) > 0.015 {mismatches+=1}
            }
        }
        check(mismatches==0,"拼接后多点核对无缺行、倒序或重复像素，异常点 \(mismatches)")
    } catch { check(false,"有重叠的滚动内容应正常拼接 \(error)") }
}

private func checkScrollBarCenter(_ bar: ShotStripBar) {
    bar.layoutSubtreeIfNeeded()
    guard let pixels = bar.bitmapImageRepForCachingDisplay(in: bar.bounds) else {
        check(false, "取得长截图工具条位图")
        return
    }
    bar.cacheDisplay(in: bar.bounds, to: pixels)
    let scale = CGFloat(pixels.pixelsWide) / bar.bounds.width
    let dark = bar.dark
    // NSTextField 的控件框包含额外留白，按两行实际字形检查整体位置。
    let rows = (Int(6 * scale)..<pixels.pixelsHigh - Int(6 * scale)).filter { y in
        stride(from: Int(16 * scale), to: Int(bar.append.frame.minX * scale), by: 2).contains { x in
            guard let ink = pixels.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return dark ? ink.brightnessComponent > 0.65 : ink.brightnessComponent < 0.55
        }
    }
    guard let first = rows.first, let last = rows.last else { check(false, "工具条文字可见"); return }
    let center = CGFloat(first + last + 1) / (2 * scale)
    check(abs(center - bar.finish.frame.midY) <= 1, "长截图两行文字与完成按钮垂直居中，文字中心 \(center)")
}

private func testScrollLayout(_ page: CGImage) {
    let width = page.width, height = 714
    // 固定栏占据选区上下两端，侧栏不跟随正文滚动。
    func viewport(_ offset: Int, _ length: Int = 714, pulse: Int? = nil) -> CGImage {
        let context = CGContext(data: nil, width: width, height: length, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(page, in: CGRect(x: 0, y: length - page.height + offset, width: width, height: page.height))
        context.setFillColor(gray: 0.85, alpha: 1)
        context.fill(CGRect(x: 0, y: length - 108, width: width, height: 108))
        context.fill(CGRect(x: 0, y: 0, width: width, height: 82))
        for y in stride(from: 0, to: length, by: 34) {
            context.setFillColor(gray: 0.42, alpha: 1)
            context.fill(CGRect(x: 0, y: y, width: 96, height: 16))
        }
        if let pulse {
            context.setFillColor(gray: 0.1, alpha: 1)
            context.fill(CGRect(x: 360, y: length - 70 + pulse, width: 32, height: 12))
        }
        return context.makeImage()!
    }
    do {
        let frame = ShotStrip(viewport(0, pulse: 0))
        _ = try frame.adding(viewport(0, pulse: 6))
        check(false, "只有页眉的进度指示变化时不能接图")
    } catch ShotStrip.Failure.unchanged {
        check(true, "停稳后页眉还在动，正文没滚动就不报错")
    } catch { check(false, "只更新进度时不应提示拼接失败，实际 \(error)") }
    // 页面分两次绘制。先交付只有半屏更新的画面，再交付完整帧。
    do {
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        for delta in [-70, 70] {
            let last = viewport(350), next = viewport(350 + delta)
            let start = try ShotStrip(viewport(350 - delta)).adding(last)
            for y in [0, height / 2] {
                let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(last, in: rect)
                context.clip(to: CGRect(x: 0, y: y, width: width, height: height / 2))
                context.draw(next, in: rect)
                var strip = start
                do { strip = try start.adding(context.makeImage()!) }
                catch ShotStrip.Failure.unchanged {}
                strip = try strip.adding(next)
                check(strip.image.height == height + 2 * abs(delta), "半屏先刷新时只接一次，位移 \(delta)，起点 \(y)")
            }
        }
    } catch { check(false, "分段刷新后能接上完整画面，实际 \(error)") }
    var result = ShotStrip(viewport(0))
    do {
        for offset in [122, 363, 694, 1056] {
            result = try result.adding(viewport(offset))
            check(result.image.height == height + offset, "固定栏不影响正文位移 \(offset)")
        }
    } catch {
        check(false, "带固定页眉、页脚和侧栏的 714 px 选区应能拼接，实际 \(error)")
        return
    }
    let full = NSBitmapImageRep(cgImage: viewport(0, height + 1056))
    func matchesPage(_ strip: ShotStrip) -> Bool {
        let joined = NSBitmapImageRep(cgImage: strip.image)
        return joined.pixelsHigh == full.pixelsHigh && (0..<full.pixelsHigh).allSatisfy { y in
            [107, 203, 417, 608].allSatisfy { x in full.colorAt(x: x, y: y) == joined.colorAt(x: x, y: y) }
        }
    }
    check(matchesPage(result), "长图正文逐行核对，页眉页脚只保留一次")
    do {
        var upward = ShotStrip(viewport(1056))
        for offset in [1036, 694, 363, 122, 0] {
            upward = try upward.adding(viewport(offset))
            check(upward.image.height == height + 1056 - offset, "上翻聊天记录时向顶部接图 \(offset)")
        }
        check(matchesPage(upward), "向上和向下截取同一段内容，拼接结果一致")
        let revisit = try upward.adding(viewport(122))
        check(revisit.image === upward.image, "上翻时往回滚不重复已有内容")

        // 从中间开始，先向下，再跨过起点向上，最后反向越过原来的底部。
        var mixed = ShotStrip(viewport(363))
        for (offset, growth) in [(694, 331), (543, 331), (241, 453), (0, 694),
                                 (122, 694), (363, 694), (694, 694), (1056, 1056)] {
            mixed = try mixed.adding(viewport(offset))
            check(mixed.image.height == height + growth, "来回滚动只加未截过的部分，位置 \(offset)")
        }
        check(matchesPage(mixed), "中间起截后向两端扩展，正文顺序与原始页面一致")
        let jump = try mixed.adding(viewport(0))
        check(jump.image === mixed.image, "跨过已截的多屏内容回到顶部不重复接图")
        let extended = try jump.adding(viewport(1190))
        check(extended.image.height == height + 1190, "从顶部跳到底部附近仍能接上新内容")
    } catch {
        check(false, "向上滚动时能从底部开始拼接，实际 \(error)")
    }

    guard let screen = NSScreen.main, let display = ShotDisplay(screen) else { return }
    let area = CGRect(x: 120, y: 90, width: 360, height: 357)
    let session = ShotScrollSession(screen: display, area: area, image: viewport(0))
    defer { session.end() }
    var ready = false
    session.follow(area) { throw ShotError.capture } ready: { ready = true }
    check(waitFor { ready }, "连续取帧不可用时切回单帧采集")
    var controls: Panel?, stitched: CGImage?
    let frames = [viewport(1150), viewport(331), viewport(694)]
    var count = 0
    session.nextImage = {
        let frame = frames[min(count, frames.count - 1)]
        count += 1
        return frame
    }
    session.onFinish = { stitched = $0 }
    session.show { size in
        let panel = Panel(size: size)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        controls = panel
        return panel
    }
    guard let bar = controls?.contentView as? ShotStripBar else { check(false, "长截图工具栏就绪"); return }
    func shows(_ text: String) -> Bool {
        bar.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == text }
    }
    bar.append.tap?()
    check(waitFor { shows(tr("shot.overlap")) } && shows(tr("shot.scrollSize", width, height)),
          "一次滚得过远时保留已经截好的部分")
    // 往回滚到有重叠的位置，接着滚到终点并立刻点完成。只有中间帧能把前后两屏连起来。
    for t in [0.0, 0.03, 0.06, 0.12, 0.15] { session.scrolled(at: t) }
    bar.finish.tap?()
    let completed = waitFor { stitched != nil }
    check(completed && stitched?.height == height + 694 && count == frames.count,
          "连续滚动时取中间帧，点完成时等最后一次拼接，实际 \(count) 帧，\(stitched?.height ?? 0) px")
    let cancelled = ShotScrollSession(screen: display, area: area, image: viewport(0))
    var captured = false, reopened = false
    cancelled.follow(area) { throw ShotError.capture } ready: { reopened = true }
    cancelled.nextImage = { captured = true; return frames[1] }
    cancelled.scrolled(at: 0)
    cancelled.end()
    pump(0.25)
    check(!captured && !reopened, "准备中取消长截图不再取帧或打开工具栏")
}

private func testImageMenu(_ prefs: Preferences, _ picture: CGImage) throws {
    let board = NSPasteboard.withUniqueName()
    let library = try Library(file:nil)
    let browser = Browser(library:library, prefs:prefs, monitor:ClipboardMonitor(board:board))
    browser.panel.alphaValue=0
    browser.panel.ignoresMouseEvents = true
    let image = Picture.encodePNG(picture)!
    let phrase = "Local test phrase"
    defer {browser.dismiss(); library.finish(); board.releaseGlobally()}
    library.run { db in
        try db.save(PreparedClip(.text(phrase),source:.talic)!,retention:Retention())
        try db.save(PreparedClip(.image(image,type:"public.png"),source:.talic)!,retention:Retention())
    }
    library.finish()
    var action: ImageAction?
    var translated: String?
    browser.onImageAction = { data,command in if data==image { action=command } }
    browser.onTranslate = {translated=$0}
    let count = board.changeCount
    for (name,operation) in [("shot.edit", ImageAction.markup), ("shot.readAction", .read),
                              ("image.translate", .translate), ("shot.pinAction", .pin), ("shot.saveAction", .save)] {
        browser.show(from:nil)
        guard waitFor({browser.canActOnRow && browser.list.current?.kind == .image}),
              let menu = browser.actions(), let index = menu.items.firstIndex(where:{$0.title==tr(name)}) else {
            check(false,"图片右键包含 "+name)
            return
        }
        menu.performActionForItem(at:index)
        check(waitFor { action==operation && !browser.panel.isVisible }, "图片菜单操作读取原图 "+name)
    }
    browser.show(from:nil)
    guard waitFor({browser.canActOnRow}),let stale = browser.actions(),
          let item=stale.items.firstIndex(where:{$0.title==tr("shot.edit")}) else {check(false,"右键菜单已准备");return}
    action=nil
    browser.list.select(1)
    stale.performActionForItem(at:item)
    library.finish()
    pump(0.03)
    check(action==nil && browser.panel.isVisible,"旧图片菜单不会作用于新选择")
    if let menu=browser.actions(),let index=menu.items.firstIndex(where:{$0.title==tr("shot.translateAction")}) {
        check(!menu.items.contains { $0.title==tr("shot.edit") }, "文本不显示图片标注")
        menu.performActionForItem(at:index)
        check(waitFor {translated==phrase},"只向翻译节点传递所选文本")
    } else {check(false,"文本可发起翻译")}
    check(board.changeCount==count,"打开功能菜单不改动剪贴板")
    let readout=ShotReadout(phrase,within:CGRect(x:0,y:0,width:600,height:500))
    readout.editor.setSelectedRange(NSRange(location:6,length:4))
    check(readout.result=="test", "翻译与复制支持选中字串")
    let empty=ShotReadout("",within:CGRect(x:0,y:0,width:600,height:500))
    check(!empty.copy.isEnabled && !empty.translate.isEnabled,"空识别结果不提供复制与翻译")
}
