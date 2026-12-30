import AppKit
import Carbon.HIToolbox

func testRapidUse() throws {
    print("复制后立刻打开、回车以及跨会话隔离")
    let defaults = UserDefaults(suiteName: "com.lineknit.Talic.Test")!
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally(); defaults.removePersistentDomain(forName: "com.lineknit.Talic.Test") }
    let prefs = Preferences(defaults)
    let file = scratch.appendingPathComponent("burst.db")
    let library = try Library(file: file)
    let monitor = ClipboardMonitor(board: board)
    let browser = Browser(library: library, prefs: prefs, monitor: monitor)
    library.onError = { print("ERROR", $0); failures.append($0.localizedDescription) }
    browser.panel.alphaValue = 0
    browser.panel.ignoresMouseEvents = true
    monitor.onClip = { clip in library.run { try $0.save(clip, retention: Retention()) } }
    monitor.start()
    let db = try History(file: file)
    try db.save(PreparedClip(.text("old"), source: input)!, retention: Retention())
    let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                                 windowNumber: browser.panel.windowNumber, context: nil, characters: "\r",
                                 charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
    let latest = "new " + String(repeating: "clip", count: 340_000)
    board.clearContents()
    board.setString(latest, forType: .string)
    let count = board.changeCount
    browser.show(from: nil)
    _ = browser.key(enter)
    check(waitFor { !browser.panel.isVisible }, "回车后能关闭")
    check(board.changeCount != count && board.string(forType: .string) == latest, "复制完直接唤起并回车选择最新一条")
    monitor.stop()
    library.finish()
    browser.show(from: nil)
    check(waitFor { browser.list.ready }, "再次打开")
    let held = DispatchSemaphore(value: 0)
    library.run { _ in _ = held.wait(timeout: .now()+1) }
    let n = board.changeCount
    browser.useSelection(copyOnly: true)
    browser.dismiss()
    browser.show(from: nil)
    held.signal()
    library.finish()
    pump(0.075)
    check(browser.panel.isVisible && board.changeCount == n, "关闭再打开时，上次的慢请求不能粘贴到新窗口")
    browser.dismiss()
    let selfKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 1,
                                  windowNumber: browser.panel.windowNumber, context: nil, characters: ";",
                                  charactersIgnoringModifiers: ";", isARepeat: false, keyCode: UInt16(kVK_ANSI_Semicolon))!
    browser.show(from: nil)
    _ = browser.key(selfKey)
    check(!browser.panel.isVisible, "再次按全局组合键收起")
    browser.dismiss()
}

func testHotKey() {
    print("全局快捷键注册与应用内投递")
    let shortcut = GlobalShortcut()
    let key = Shortcut(key: 31, flags: UInt32(cmdKey | optionKey | controlKey | shiftKey))
    check(shortcut.set(key), "注册不常用的测试组合")
    check(shortcut.set(key), "重复设置")
    var held: EventHotKeyRef?
    let other = Shortcut(key: UInt32(kVK_ANSI_P), flags: key.flags)
    if RegisterEventHotKey(other.key, other.flags, EventHotKeyID(signature: 0x54455354, id: 2),
                           GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &held) == noErr, let held {
        defer { UnregisterEventHotKey(held) }
        check(!shortcut.set(other) && shortcut.current == key, "录入冲突时保留原组合")
    }
    var hotkeyID = EventHotKeyID(signature: 0x544C4943, id: 1)
    var event: EventRef?
    var fired = 0
    shortcut.onFire = { fired += 1 }
    let created = CreateEvent(nil, UInt32(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
    check(created == noErr, "创建本应用 Carbon 热键事件")
    if let event {
        defer { ReleaseEvent(event) }
        let configured = SetEventParameter(event, EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &hotkeyID)
        check(configured == noErr, "设置内部快捷键标识")
        check(SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr, "快捷键事件交付")
        check(fired == 1, "一次热键只触发一次")
    }
}

func testTextPages() throws {
    print("长文本、跨段检索和字符边界")
    for n in [0, 1, 8190, 8191, 8192, 8193, 16380, 16384, 24575] {
        let text = String(repeating: "x", count: n) + "🚀设计反馈👩‍💻⛅️" + String(repeating: "e\u{301}图\n", count: 3800)
        let raw = Data(text.utf8)
        let pages = TextPreview(raw, search: "设计反馈")
        check(pages[pages.firstPage].contains("设计反馈"), "跨段定位 \(n)")
        let joined = (0..<pages.count).map { pages[$0] }.joined()
        check(Data(joined.utf8) == raw, "分段保全原文 \(n)")
        check(!joined.contains("�"), "合法 UTF-8 \(n)")
    }
    let text = String(repeating: "一行例子\n", count: 8000) + "Product Café"
    let pages = TextPreview(Data(text.utf8), search: "cafe")
    check(pages[pages.firstPage].contains("Café"), "末尾重音字符可定位")
    let db = try History(file: nil)
    let id = try db.save(PreparedClip(.text(text), source: input)!, retention: Retention())
    try check(db.body(id) == .text(text), "分段不改变原始内容")
    try check(db.ids(Filter(text: String(repeating: "word ", count: 2000))).isEmpty, "粘贴大量检索词不会超过 SQL 层数")
}

func testRepresentations() throws {
    print("原生粘贴板类型和敏感数据过滤")
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let image = sampleImage()
    check(PasteboardIO.put(.image(image, type: "public.png"), on: board), "写入图片")
    check(board.data(forType: .png) == image, "图片字节准确")
    check(board.canReadObject(forClasses: [NSImage.self], options: nil), "图片可由系统读取")
    check(PasteboardIO.read(board, foreground: input, excluding: []) == nil, "写回图片不自我触发")
    let paths = [scratch.appendingPathComponent("文件 甲.txt").path, scratch.appendingPathComponent("2#a?.md").path]
    for path in paths { try Data([1]).write(to: URL(fileURLWithPath: path)) }
    check(PasteboardIO.put(.files(paths), on: board), "多文件写入")
    let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    check(urls?.map(\.path) == paths, "多文件可按 macOS 文件 URL 读回")
    check(PasteboardIO.put(.files(paths), on: board, plain: true), "以纯文本写入多个文件路径")
    check(board.string(forType: .string) == paths.joined(separator: "\n") &&
          board.types?.contains(.fileURL) == false, "纯文本路径不再附带原文件")
    let marked = PasteboardIO.items(for: .files(paths))
    marked.last?.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
    board.clearContents()
    check(board.writeObjects(marked), "多项目保密标记")
    check(PasteboardIO.read(board, foreground: input, excluding: []) == nil, "任一项带保密标记整批跳过")
    let link = ClipBody.text("https://example.org/23")
    check(PasteboardIO.put(link, on: board), "正常链接写回")
    check(board.types?.contains(.URL) == true, "保留链接类型")
    check(PasteboardIO.put(link, on: board, plain: true), "仅文本方式写入链接")
    check(board.types?.contains(.URL) == false && board.string(forType: .string) == link.plain, "纯文本不带 URL 类型")
    let contents = ".line  原样保留\n\n"
    let attributed = NSAttributedString(string: contents, attributes: [.font: NSFont.boldSystemFont(ofSize: 16)])
    let rtf = attributed.rtf(from: NSRange(location: 0, length: attributed.length), documentAttributes: [:])!
    let html = Data("<p><b>原样保留</b></p>".utf8)
    let rich = ClipBody.text(contents, rtf: rtf, html: html)
    check(PasteboardIO.put(rich, on: board), "富文本写入")
    check(board.string(forType: .string) == contents, "文本中的空格及尾部换行不丢")
    check(board.data(forType: .rtf) == rtf && board.data(forType: .html) == html, "RTF 和 HTML 原样保留")
    let boardRTF = NSPasteboardItem()
    boardRTF.setData(rtf, forType: .rtf)
    board.clearContents()
    check(board.writeObjects([boardRTF]), "纯 RTF 样本")
    check(PasteboardIO.read(board, foreground: input, excluding: [])?.0.plain == contents, "纯 RTF 提取检索文本")
    let m = ClipboardMonitor(board: board)
    var captured = 0
    m.onClip = { _ in captured += 1 }
    m.start()
    board.clearContents()
    board.setString(String(repeating: "测试", count: 200000), forType: .string)
    m.poll()
    m.stop()
    m.start()
    pump(0.23)
    check(captured == 0, "暂停清空期间，旧写入不会回来")
    m.stop()
    let item = PreparedClip(.image(image, type: "public.png"), source: input)!
    let db = try History(file: nil)
    let identifier = try db.save(item, retention: Retention())
    try check(db.thumbnail(identifier) != nil, "可独立加载缩略图")
    try check(db.previewImage(identifier, original: true) == image, "放大读取原始内容")
    try db.delete(identifier)
    try check(db.thumbnail(identifier) == nil, "删除后无缩略图")
    try check(db.previewImage(identifier, original: false) == nil, "删除后无图像预览")
}

func testInteractions() throws {
    print("模拟搜索、筛选、富文本与快速复制")
    let defaults = UserDefaults(suiteName: "com.lineknit.Talic.Interactions")!
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally(); defaults.removePersistentDomain(forName: "com.lineknit.Talic.Interactions") }
    let file = scratch.appendingPathComponent("interactions.db")
    let db = try History(file: file)
    let prefs = Preferences(defaults)
    let monitor = ClipboardMonitor(board: board)
    let library = try Library(file: file)
    let browser = Browser(library: library, prefs: prefs, monitor: monitor)
    browser.panel.alphaValue = 0
    browser.panel.ignoresMouseEvents = true
    library.onError = { [weak browser] error in browser?.showMessage(error.localizedDescription) }
    let view = browser.view
    let list = browser.list
    let rich = ClipBody.text("混合文本", rtf: Data("RTF".utf8), html: Data("<p>Hi</p>".utf8))
    let long = String(repeating: "中文测试", count: 2048) + "Hello."
    try db.save(PreparedClip(.text(long), source: input)!, retention: Retention())
    try db.save(PreparedClip(.text("https://example.org"), source: input)!, retention: Retention())
    try db.save(PreparedClip(rich, source: input)!, retention: Retention())
    let url = scratch.appendingPathComponent("temp Talic.md")
    try Data([42]).write(to: url)
    try db.save(PreparedClip(.files([url.path]), source: input)!, retention: Retention())
    browser.show(from: nil)
    check(waitFor { list.ready && list.current?.kind == .file }, "最新文件")
    check(view.compact && view.preview.isHidden, "默认紧凑，不读取预览")
    let menu = browser.filterMenu()
    let index = menu.indexOfItem(withTitle: tr("kind.link"))
    check(index != -1, "类型菜单显示")
    menu.performActionForItem(at: index)
    check(waitFor { list.ready && list.current?.kind == .link && list.ids.count == 1 }, "按链接类型筛选")
    browser.resetFilter()
    check(waitFor { list.ready && list.ids.count == 4 }, "取消筛选")
    browser.useSelection()
    check(waitFor { !browser.panel.isVisible }, "复制文件后关闭")
    let result = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    check(result?.first == url, "原文件可用时写文件 URL")
    try FileManager.default.removeItem(at: url)
    browser.show(from: nil)
    check(waitFor { list.ready && list.current?.kind == .file }, "缺失的文件仍有路径记录")
    let prior = board.changeCount
    browser.useSelection()
    check(waitFor { view.message == tr("error.missingFile") && browser.panel.isVisible }, "文件丢失提示")
    check(board.changeCount == prior, "文件丢失不清空系统剪贴板")
    browser.useSelection(plain: true)
    check(waitFor { board.string(forType: .string) == url.path }, "⇧↩ 可以复制原文件路径")
    for plain in [true,false] {
        browser.show(from: nil)
        check(waitFor { list.ready }, "列表")
        list.select(1)
        browser.useSelection(plain: plain)
        check(waitFor { !browser.panel.isVisible && board.string(forType: .string) == rich.plain }, "文字内容完整")
        check((board.data(forType: .rtf) == nil) == plain, "控制 RTF")
        check((board.data(forType: .html) == nil) == plain, "控制 HTML")
    }
    browser.show(from: nil)
    check(waitFor { list.ready }, "预览测试")
    list.select(3)
    browser.toggleZoom()
    check(waitFor { view.preview.value != nil && !view.preview.next.isHidden }, "长文可翻段")
    var text = view.preview.text.textView.string
    for _ in 0..<10 where view.preview.next.isEnabled {
        view.preview.next.tap?()
        text += view.preview.text.textView.string
    }
    check(text == long, "完整预览无丢字")
    view.preview.previous.tap?()
    browser.useSelection()
    check(waitFor { board.string(forType: .string) == long }, "从中间的段落复制也是全文")
    browser.dismiss()
    library.finish()
}

func testLongSearch() throws {
    print("长文索引与逐条全文扫描对照")
    let db = try History(file: nil)
    var items: [(ClipID, PreparedClip)] = []
    let pieces = ["宇宙✨ galaxy ", "Swift, Foundation. café ", "中文/English/测试行 ",
                  "🧑🏽‍💻 横向显示 123.456 ", "Mixed Case ＴＥＳＴ"]
    var queries = ["", "空的查询", "1", "1%", "%_", "尾部", "cafe", "123", "出现", "swift notes", "横向",
                   "Foundation", "ＦＯＵＮＤＡＴＩＯＮ", "测试行", "文 英文", "Mixed", "🧑🏽‍💻", "notes", "图", "xyz"]
    for (n, piece) in pieces.enumerated() {
        let tail = "唯一标记-\(n) 🟡 检索字样 \(n*n+97)"
        let body = String(repeating: piece, count: 75_500 / ClipText.fold(piece).utf8.count) + tail
        let item = PreparedClip(.text(body), source: input, date: Date(timeIntervalSinceNow: Double(n)))!
        let id = try db.save(item, retention: Retention(), starred: n % 2 == 1)
        items.insert((id,item), at: 0)
        check(item.search.bits != nil, "长文启用筛选位图")
        for i in 1...8 { queries.append(String(tail.suffix(i))) }
        queries.append("唯一标记-\(n)")
        queries.append("typo\(n)")
    }
    for term in queries {
        let words = ClipText.terms(term)
        let exact = items.filter { item in
            words.allSatisfy { item.1.search.words.range(of: $0, options: .literal) != nil }
        }.map { $0.0 }
        let actual = try db.ids(Filter(text: term))
        check(actual.count == exact.count && Set(actual) == Set(exact), "检索命中集与逐条扫描一致 \(term)")
    }
    try check(db.ids(Filter(text: "标记", starred: true)) == [items[1].0, items[3].0], "长文与收藏交集")
    try check(db.ids(Filter(text: "检索字样", kind: .file)).isEmpty, "长文与类型交集")
    for (id, _) in items {
        let preview = try db.previewText(id, matching: "检索字样")!
        check(preview[preview.firstPage].contains("检索字样"), "长文尾部定位")
    }
    try db.delete(items[0].0)
    try check(db.ids(Filter(text: "唯一标记-4")).isEmpty, "删除长文后索引也移除")
}

func testStaleResults() throws {
    let board = NSPasteboard.withUniqueName()
    let suite = "com.lineknit.Talic.StaleResults"
    let defaults = UserDefaults(suiteName: suite)!
    defer { board.releaseGlobally(); defaults.removePersistentDomain(forName: suite) }
    let prefs = Preferences(defaults)
    prefs.preview = true
    let db = try Library(file: nil)
    let browser = Browser(library: db, prefs: prefs, monitor: ClipboardMonitor(board: board))
    browser.panel.alphaValue = 0
    browser.panel.ignoresMouseEvents = true
    db.run { db in
        for word in ["公园", "公寓", "公司", "午饭", "王老师"] {
            try db.save(PreparedClip(.text(word), source: input)!, retention: Retention())
        }
    }
    browser.show(from: nil)
    check(waitFor { browser.list.ids.count == 5 }, "搜索初始列表")
    for word in ["gong", "tym", "王", "公", "公司"] { browser.view.setQuery(word) }
    check(waitFor { browser.list.ids.count == 1 && browser.list.current?.title == "公司" }, "只显示最终的查询结果")
    browser.view.setQuery("王老师")
    browser.view.preview.favorite.tap?()
    let cmdDelete = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
        windowNumber: browser.panel.windowNumber, context: nil, characters: "\u{8}", charactersIgnoringModifiers: "\u{8}",
        isARepeat: false, keyCode: 51)!
    _ = browser.key(cmdDelete)
    check(waitFor { browser.list.current?.title == "王老师" }, "搜索未完成时不会删除前一条")
    browser.resetFilter()
    check(waitFor { browser.list.ids.count == 5 }, "全部内容仍在")
    browser.setStarFilter(true)
    check(waitFor { browser.list.ready && browser.list.ids.isEmpty }, "搜索切换时点预览星标不会收藏上一条")
    browser.setStarFilter(false)
    check(waitFor { browser.canActOnRow && browser.list.current != nil }, "恢复全部记录")
    browser.view.preview.favorite.tap?()
    check(waitFor { browser.list.current?.starred == true }, "结果稳定后可正常收藏")
    browser.dismiss()
}
