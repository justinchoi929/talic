import AppKit

func testModel() throws {
    print("内容识别与搜索")
    for (value, expected): (String, ClipKind) in [
        ("备忘录", .text), ("\n  #0137FB\n", .color), ("#DaA", .color), ("#FA0F", .color),
        ("#FF77EE80", .color), ("#ax1", .text), ("#12345", .text), ("#abc 和蓝色", .text),
        ("https://example.org/docs?a=b#go", .link), ("https://example.org 一段话", .text),
        ("javascript:doSomething()", .text), ("func test() {\n return 0\n}", .code),
        ("import AppKit", .code), ("let x = 42", .code), ("🐦‍🔥", .text)
    ] {
        check(PreparedClip(.text(value), source: input)?.kind == expected, "分类 \(value)")
    }
    check(RGB("#ab1")?.hex == "#AABB11", "短色号转完整值")
    check(RGB("#0F08")?.css == "rgba(0, 255, 0, 0.53)", "透明度")
    check(PreparedClip(.text(" \n  "), source: input) == nil, "空白文本")
    check(PreparedClip(.files([]), source: input) == nil, "空文件列表")
    check(PreparedClip(.image(Data([0,1]), type: "public.png"), source: input) == nil, "无效图片")
    check(PreparedClip(.text(String(repeating: "x", count: ClipBody.maxTextBytes + 1)), source: input) == nil, "超大文本")
    check(ClipText.fold("Ｃafé") == "cafe", "重音及全角")
}

func testHistory() throws {
    print("SQLite 文件、持久化、索引、去重和限额")
    let file = scratch.appendingPathComponent("test/History.sqlite3")
    let limits = Retention(count: 4, days: 0)
    let urls = ["/tmp/画册 1.png", "/tmp/☕️.txt", "/tmp/带\n换行.pdf"]
    let rich: ClipBody = .text("你好\0剪贴板", rtf: Data("rtf".utf8), html: Data("<i>talic</i>".utf8))
    let text = "设计评审\n中文正文内容 Café ＣＬＩＰ %_"
    var starredID: Int64 = 0
    var filesID: Int64 = 0
    do {
        let store = try History(file: file)
        try check(store.ids().isEmpty, "新库为空")
        starredID = try store.save(PreparedClip(.text(text), source: input)!, retention: limits)
        try store.setStarred(starredID, true)
        filesID = try store.save(PreparedClip(.files(urls), source: input)!, retention: limits)
        let richID = try store.save(PreparedClip(rich, source: input)!, retention: limits)
        try check(store.body(richID) == rich, "带空字节、HTML、RTF 的文本")
        try check(store.body(filesID) == .files(urls), "多个路径完整往返")
        try check(store.ids(Filter(kind: .file)) == [filesID], "按类型")
        try check(store.ids(Filter(starred: true)) == [starredID], "按收藏")
        try check(store.ids(Filter(text: "%_")) == [starredID], "不把用户输入当 SQL 通配符")
        try check(store.ids(Filter(text: "clip  café NotEs 中文")) == [starredID], "拼接内容和来源多词检索")
        try check(store.ids(Filter(text: "shejipingshen")) == [starredID], "全拼")
        try check(store.ids(Filter(text: "sjps")) == [starredID], "首字母")
        try check(store.ids(Filter(text: "剪贴板", kind: .file)).isEmpty, "类型和文本交集")
        try check(store.ids(Filter(text: "剪贴板")) == [richID], "嵌入零字符后的搜索")
        let sameID = try store.save(PreparedClip(.text(text), source: .talic)!, retention: limits)
        check(sameID == starredID, "去重保留标识")
        try check(store.ids() == [starredID, richID, filesID], "重复项移到最前")
        try check(store.ids(Filter(text: "Talic", starred: true)) == [starredID], "重复保留收藏更新来源")
        let plainID = try store.save(PreparedClip(.text(rich.plain!), source: input)!, retention: limits)
        check(plainID != richID, "保留不同格式")
        try store.delete(plainID)
        try check(store.body(plainID) == nil, "删除清除关联原始内容")
    }
    do {
        let store = try History(file: file)
        try check(store.ids().count == 3, "关闭重新打开")
        try check(store.body(filesID) == .files(urls), "重新加载文件")
        try check(store.rows([starredID][...])[starredID]?.starred == true, "收藏持久化")
        for n in 0..<8 { try store.save(PreparedClip(.text("abc\(n)"), source: input)!, retention: limits) }
        try check(store.ids().count == 5, "条数限制不含收藏")
        try store.prune(Retention(count: 5, days: 0, bytes: 8))
        try check(store.ids().count == 3, "容量限制不含收藏")
        try check(store.ids(Filter(text: "abc7")).count == 1, "先删最旧")
        try store.prune(Retention(count: 5, days: 7), now: Date().addingTimeInterval(8 * 86400))
        try check(store.ids() == [starredID], "到期保留收藏")
        try store.save(PreparedClip(.text("临时"), source: input)!, retention: limits)
        try store.clear(includingStars: false)
        try check(store.ids() == [starredID], "保留收藏清空")
        try store.clear(includingStars: true)
        try check(store.ids().isEmpty, "彻底清空")
    }
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    check((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600, "历史文件权限")
}

func testPasteboard() throws {
    print("隔离的 NSPasteboard 与定时监听")
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    func write(_ body: ClipBody, marker: String? = nil, source: String? = nil) {
        let items = PasteboardIO.items(for: body)
        if let marker { items[0].setData(Data(), forType: .init(marker)) }
        if let source { items[0].setString(source, forType: PasteboardIO.sourceType) }
        board.clearContents()
        check(board.writeObjects(items), "系统写入")
    }
    let files = ClipBody.files(["/tmp/1 a.png", "/tmp/你好.txt"])
    let rich = ClipBody.text("Hello", rtf: Data("{\\rtf1 Hello}".utf8), html: Data("<b>Hello</b>".utf8))
    for item: ClipBody in [files, rich, .text("https://example.org")] {
        write(item)
        check(PasteboardIO.read(board, foreground: input, excluding: [])?.0 == item, "格式往返 \(item)")
    }
    // 旧式类型名在现代 NSPasteboardItem 写入时会被系统拒绝。
    check(PasteboardIO.sensitive.contains(.init("Pasteboard generator type")), "保留旧式临时标记")
    for marker in PasteboardIO.sensitive where !marker.rawValue.contains(" ") {
        write(.text("synthetic"), marker: marker.rawValue)
        check(PasteboardIO.read(board, foreground: input, excluding: []) == nil, "排除标记 \(marker)")
    }
    write(.text("synthetic"), source: "com.apple.Passwords")
    check(PasteboardIO.read(board, foreground: input, excluding: []) == nil, "忽略密码工具")
    write(.text("synthetic"), source: "com.talic.ignore")
    check(PasteboardIO.read(board, foreground: input, excluding: ["com.talic.ignore"]) == nil, "忽略已声明来源")
    check(PasteboardIO.read(board, foreground: input, excluding: [input.bundle]) == nil, "忽略前台")
    let monitor = ClipboardMonitor(board: board)
    var observed: [String] = []
    monitor.onClip = { observed.append($0.title) }
    monitor.start()
    pump(0.28)
    check(observed.isEmpty, "启动不导入旧内容")
    write(.text("第一项"))
    check(waitFor { observed.count == 1 }, "定时器自动记录")
    write(.text("跳过"), marker: "org.nspasteboard.ConcealedType")
    monitor.poll()
    write(.text("第二项"))
    monitor.poll()
    check(waitFor { observed.count == 2 }, "跳过保密内容后正常记录")
    check(monitor.put(.text("写回")), "写回成功")
    monitor.poll()
    pump(0.1)
    monitor.stop()
    write(.text("暂停期间"))
    monitor.start()
    pump(0.26)
    monitor.stop()
    check(observed == ["第一项","第二项"], "跳过、回写和暂停都不记录")
}
