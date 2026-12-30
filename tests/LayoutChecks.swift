import AppKit

let imagesFolder = URL(fileURLWithPath: Localization.isChinese ? ".build/checks/images" : ".build/checks/images-en", isDirectory: true)

private func render(_ view: NSView) throws -> NSBitmapImageRep {
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
        throw HistoryFailure(message: "无法获得界面位图")
    }
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep
}

func snapshot(_ view: NSView, _ name: String) throws {
    guard arguments.contains("--screens") else { return }
    try FileManager.default.createDirectory(at: imagesFolder, withIntermediateDirectories: true)
    let rep = try render(view)
    try rep.representation(using: .png, properties: [:])!.write(to: imagesFolder.appendingPathComponent("\(name).png"))
}

func sampleImage() -> Data {
    let original = URL(fileURLWithPath: "/System/Library/Desktop Pictures/.thumbnails/Big Sur Coastline.heic")
    let data = (try? Data(contentsOf: original)) ?? (try! Data(contentsOf: URL(fileURLWithPath: ".build/Talic.iconset/icon_512x512.png")))
    return Picture.encodePNG(Picture.scaled(data, maxPixels: 1200)!)!
}

func fixture() -> [(ClipBody, Origin, Int, Bool)] {
    let preview = Origin(name: "预览", bundle: "com.apple.Preview")
    let safari = Origin(name: "Safari", bundle: "com.apple.Safari")
    let finder = Origin(name: "访达", bundle: "com.apple.finder")
    let notes = Origin(name: "备忘录", bundle: "com.apple.Notes")
    let xcode = Origin(name: "Xcode", bundle: "com.apple.dt.Xcode")
    let figma = Origin(name: "Figma", bundle: "com.figma.Desktop")
    return [
        (.image(sampleImage(), type: "public.png"), preview, 0, false),
        (.text("周五的设计评审改到下午三点\n\n请带上新版图标和深色模式的界面稿，我们一起确认最后几个细节。"), notes, 180, true),
        (.text("https://developer.apple.com/design/"), safari, 540, false),
        (.text("#0137FB"), figma, 840, false),
        (.files(["/Users/Shared/Design/Talic 视觉规范.pdf"]), finder, 1860, false),
        (.text("func greeting(_ name: String) -> String {\n    let hello = \"Hello, \"\n    return hello + name\n}"), xcode, 3700, true),
        (.text("Mac 版交互草图"), notes, 4200, false),
        (.text("常用联系人"), notes, 9600, false),
        (.text("线下讨论计划"), notes, 13500, false)
    ]
}

func populate(_ file: URL) throws {
    let db = try History(file: file)
    for (body, source, age, saved) in fixture().reversed() {
        let item = PreparedClip(body, source: source, date: Date().addingTimeInterval(-Double(age)))!
        try db.save(item, retention: Retention(), starred: saved)
    }
}

func testPanelEdge() {
    // 默认外观首次显示不一定触发 viewDidChangeEffectiveAppearance。
    let panel = Panel(size: BrowserView.compact)
    let surface = Surface()
    panel.contentView = surface
    func checkEdge(_ phase: String) {
        surface.layoutSubtreeIfNeeded()
        guard let layer = surface.layer else { check(false, "窗口图层必须存在"); return }
        let rim = layer.borderColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB)
        check(layer.borderWidth == 0 || (rim?.brightnessComponent ?? 0) > 0.9, "\(phase) 无黑色描边")
        check(surface.material.blendingMode == .behindWindow && surface.material.state == .active, "\(phase) 启用原生背景模糊")
        check(!panel.isOpaque && panel.backgroundColor.alphaComponent == 0, "\(phase) 窗口可透出背景")
    }
    checkEdge("默认外观初次挂载")
    panel.appearance = NSAppearance(named: .darkAqua)
    checkEdge("切换深色")
    panel.appearance = NSAppearance(named: .aqua)
    checkEdge("切回浅色")
}

// 窗口服务器在显示时才会合成磨砂。隐藏材质后，直接量留白处叠加的颜色和不透明度。
private func testBackdrop(_ surface: Surface) throws {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return }
    surface.material.isHidden = true
    defer { surface.material.isHidden = false }
    let image = try render(surface)
    for x in [1, 5, 9] {
        let pixel = image.colorAt(x: image.pixelsWide * x / 10, y: image.pixelsHigh * 3 / 4)!.usingColorSpace(.sRGB)!
        check(pixel.saturationComponent < 0.025, "中性背景下留白不应被染色")
        check(pixel.alphaComponent <= (surface.dark ? 0.61 : 0.30), "留白的明暗渐变保留背景透色")
    }
}

func testBrowser() throws {
    testPanelEdge()
    print("AppKit 面板、按键和预览")
    let file = scratch.appendingPathComponent("layout.sqlite")
    let suite = "com.lineknit.Talic.Checks.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    let board = NSPasteboard.withUniqueName()
    defer { defaults.removePersistentDomain(forName: suite); board.releaseGlobally() }
    let prefs = Preferences(defaults)
    check(!prefs.preview, "默认使用紧凑布局")
    prefs.preview = true
    let library = try Library(file: file)
    let monitor = ClipboardMonitor(board: board)
    let browser = Browser(library: library, prefs: prefs, monitor: monitor)
    library.onError = { error in failures.append(error.localizedDescription); print(error) }
    let panel = browser.panel
    panel.appearance = NSAppearance(named: .aqua)
    let view = browser.view
    let list = view.list
    let preview = view.preview
    panel.alphaValue = 0
    panel.ignoresMouseEvents = true
    func sample(_ name: String) throws {
        if arguments.contains("--screens") { pump(0.08) }
        try snapshot(browser.surface, name)
    }
    func key(_ code: UInt16, _ char: String, _ flags: NSEvent.ModifierFlags = []) {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                 windowNumber: panel.windowNumber, context: nil, characters: char,
                                 charactersIgnoringModifiers: char, isARepeat: false, keyCode: code)!
        check(browser.key(e), "键盘事件 \(code)")
    }
    browser.show(from: nil, welcomeOnly: true)
    try sample("welcome")
    panel.appearance = NSAppearance(named: .darkAqua)
    try sample("welcome-dark")
    panel.appearance = NSAppearance(named: .aqua)
    check(browser.showsWelcome && browser.welcome.start.title == tr("welcome.start"), "首次需主动点按开始使用")
    prefs.preview = false
    browser.show(from: nil)
    check(waitFor { list.ready }, "空状态就绪")
    try sample("empty")
    check(list.ids.isEmpty, "默认空历史")
    try populate(file)
    browser.toggleLayout()
    browser.reload()
    check(waitFor { list.ready && list.current?.kind == .image && preview.value != nil }, "图片预览就绪")
    check(list.ids.count == 9, "显示 9 项")
    browser.surface.layoutSubtreeIfNeeded()
    check(view.frame == browser.surface.bounds, "主面板贴合窗口")
    check(list.visibleRowCount >= 6, "首屏显示 6 项")
    check(view.footerTop == view.bounds.height, "双栏没有常驻底栏")
    check(view.bounds.contains(view.preview.frame), "预览完整可见")
    check(preview.convert(preview.favorite.frame, to: view).midY == view.types.frame.midY, "图片预览星标与筛选栏对齐")
    try sample("history")
    panel.appearance = NSAppearance(named: .darkAqua)
    try sample("dark")
    key(125, "")
    check(waitFor { list.current?.kind == .text && !preview.text.textView.string.isEmpty }, "用方向键选择文本")
    try sample("text-dark")
    panel.appearance = NSAppearance(named: .aqua)
    for (n, kind) in [ClipKind.text,.link,.color,.file,.code].enumerated() {
        list.select(n+1)
        check(waitFor { list.current?.kind == kind && preview.value != nil }, "\(kind.name)已选择")
        try sample("kind-\(kind.rawValue)")
    }
    key(49, " ")
    check(view.zoomed, "空格放大")
    try sample("zoom")
    key(53, "")
    check(!view.zoomed, "退出放大")
    view.setQuery("sjps")
    check(waitFor { list.ids.count == 1 && list.current?.kind == .text }, "拼音输入")
    try sample("search")
    view.setQuery("无匹配的关键字")
    check(waitFor { list.ids.isEmpty }, "无结果")
    try sample("no-match")
    key(53, "")
    check(waitFor { list.ids.count == 9 }, "退出搜索")
    key(48, "\t")
    check(waitFor { list.ids.count == 2 }, "Tab 切换收藏")
    key(1, "s", .command)
    check(waitFor { list.ids.count == 1 && list.current?.kind == .code }, "收藏页取消收藏")
    key(48, "\t")
    check(waitFor { list.ids.count == 9 }, "Tab 退出收藏")
    key(37, "l", .command)
    check(view.compact && !prefs.preview, "收起预览")
    try sample("compact")
    check(view.frame == browser.surface.bounds, "紧凑模式贴合窗口")
    check(view.footerTop == view.bounds.height, "紧凑模式不保留常驻操作区")
    list.select(1)
    let saved = list.current?.title
    key(51, "", .command)
    check(waitFor { list.ids.count == 8 }, "键盘删除")
    try sample("undo")
    key(6, "z", .command)
    check(waitFor { list.ids.count == 9 && list.current?.title == saved }, "撤销还原")
    view.setQuery("developer")
    key(36, "\r")
    check(waitFor { !panel.isVisible }, "立即回车后关闭")
    check(board.string(forType: .string) == "https://developer.apple.com/design/", "立即回车复制搜索结果")
    browser.show(from: nil)
    check(waitFor { list.ready && list.ids.count == 9 }, "重新打开")
    key(21, "4", .command)
    check(waitFor { board.string(forType: .string) == "#0137FB" }, "⌘4 快速复制")
    browser.dismiss()
    library.finish()
}

func testCompactStability() throws {
    print("紧凑布局和筛选时的窗口稳定性")
    let name = "com.lineknit.Talic.CompactTest.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally(); defaults.removePersistentDomain(forName: name) }
    let library = try Library(file: nil)
    let browser = Browser(library: library, prefs: Preferences(defaults), monitor: ClipboardMonitor(board: board))
    let panel = browser.panel
    panel.alphaValue = 0
    panel.ignoresMouseEvents = true
    let view = browser.view
    for n in 1...7 {
        library.run { db in
            try db.save(PreparedClip(.text("设计评审第 \(n) 版"), source: input)!, retention: Retention())
        }
        browser.show(from: nil)
        check(waitFor { browser.list.ready && browser.list.ids.count == n }, "显示 \(n) 条历史")
        browser.surface.layoutSubtreeIfNeeded()
        check(panel.frame.size == NSSize(width: 414, height: 512), "不因记录数量改变窗口大小")
        check(view.frame == browser.surface.bounds && view.list.frame.maxY == view.bounds.height-10, "列表延伸到下边缘")
        if n == 1 {
            try snapshot(browser.surface, "single")
            panel.appearance = NSAppearance(named: .aqua)
            try testBackdrop(browser.surface)
            panel.appearance = NSAppearance(named: .darkAqua)
            try testBackdrop(browser.surface)
            panel.appearance = nil
            browser.toggleLayout()
            check(panel.frame.size == BrowserView.expanded, "并排预览")
            browser.toggleLayout()
            check(panel.frame.size == BrowserView.compact, "收起并排预览")
            browser.toggleZoom()
            check(panel.frame.size == BrowserView.enlarged, "放大预览")
            browser.toggleZoom()
            check(panel.frame.size == BrowserView.compact, "返回紧凑列表")
        }
        let original = panel.frame
        view.setQuery("找不到的词")
        check(waitFor { browser.list.ids.isEmpty && browser.list.ready }, "空结果")
        browser.surface.layoutSubtreeIfNeeded()
        check(panel.frame == original, "搜索不改变窗口位置和高度")
        check(!view.reset.isHidden && view.reset.frame.maxY < view.footerTop, "清除筛选不覆盖底栏")
        if n == 1 { try snapshot(browser.surface, "single-empty") }
        browser.resetFilter()
        check(waitFor { browser.list.ids.count == n }, "恢复原始列表")
        check(panel.frame == original, "清除筛选不改变窗口位置")
        browser.dismiss()
    }
    library.finish()
}
