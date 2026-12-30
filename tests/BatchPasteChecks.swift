import AppKit

private func checkPasteKey(_ button: ActionButton) throws {
    try snapshot(button, "batch-key")
    guard let bitmap = button.bitmapImageRepForCachingDisplay(in: button.bounds) else {
        check(false, "可读取合并粘贴按钮")
        return
    }
    button.cacheDisplay(in: button.bounds, to: bitmap)
    let scale = CGFloat(bitmap.pixelsWide) / button.bounds.width
    // 只量键帽内的白色箭头，排除按钮描边。
    var ink = CGRect.null
    for x in bitmap.pixelsWide-Int(30*scale)..<bitmap.pixelsWide-Int(9*scale) {
        for y in Int(5*scale)..<bitmap.pixelsHigh-Int(5*scale) {
            if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.redComponent > 0.75 {
                ink = ink.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
    }
    check(button.shortcut == "↩" && !ink.isNull && abs(ink.midY - CGFloat(bitmap.pixelsHigh)/2) <= 0.5,
          "回车箭头与合并粘贴按钮共用中线")
}

func testBatchPaste() throws {
    print("多选、跨搜索合并和取消")
    let domain = "com.lineknit.Talic.Batch.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    let board = NSPasteboard.withUniqueName()
    let file = scratch.appendingPathComponent("batch.db")
    let db = try History(file: file)
    let library = try Library(file: file)
    let browser = Browser(library: library, prefs: Preferences(defaults), monitor: ClipboardMonitor(board: board))
    library.onError = { [weak browser] error in browser?.showMessage(error.localizedDescription) }
    let panel = browser.panel, view = browser.view, list = browser.list
    panel.alphaValue = 0
    panel.ignoresMouseEvents = true
    panel.appearance = NSAppearance(named: .aqua)
    defer {
        browser.dismiss()
        library.finish()
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: domain)
    }
    let a = "周六上午 8:30 出发", b = "在九溪公交站集合", c = "记得带水和防晒霜"
    let items: [ClipBody] = [.image(sampleImage(), type: "public.png"),
                            .files(["/Users/Shared/九溪徒步路线.pdf"]),
                            .text(c), .text(b), .text(a, rtf: Data("RTF".utf8), html: Data("HTML".utf8)),
                            .text("https://example.org/trail"), .text("#316FFF")]
    let now = Date()
    let ids = try items.enumerated().map { index, body in
        try db.save(PreparedClip(body, source: input, date: now.addingTimeInterval(-Double(index * 70)))!,
                    retention: Retention(), starred: index == 3)
    }
    func open() {
        browser.show(from: nil)
        check(waitFor { browser.canActOnRow && list.ids == ids }, "多选测试数据就绪")
        browser.surface.layoutSubtreeIfNeeded()
    }
    open()
    let scroll = list.subviews.compactMap { $0 as? NSScrollView }.first!
    let table = scroll.documentView as! NSTableView
    func send(_ type: NSEvent.EventType, _ row: Int, _ flags: NSEvent.ModifierFlags = []) {
        let point = table.convert(NSPoint(x: 104, y: table.rect(ofRow: row).midY), to: nil)
        let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        panel.sendEvent(event)
    }
    func click(_ row: Int, _ flags: NSEvent.ModifierFlags = []) {
        send(.leftMouseDown, row, flags)
        send(.leftMouseUp, row, flags)
        browser.surface.layoutSubtreeIfNeeded()
    }
    func key(_ code: UInt16, _ value: String, _ flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                    context: nil, characters: value, charactersIgnoringModifiers: value, isARepeat: false,
                                    keyCode: code)!
        panel.sendEvent(event)
    }

    let before = board.changeCount
    let initialFrame = list.frame
    click(1, .command)
    check(browser.batch.isEmpty && board.changeCount == before, "文件不能进入多选或误触粘贴")
    send(.leftMouseDown, 2, .command)
    send(.leftMouseDragged, 3, .command)
    send(.leftMouseUp, 2)
    check(browser.batch.isEmpty, "拖动取消本次选择")
    click(4, .command)
    check(browser.batch.ids == [ids[4]] && !view.batchBar.isHidden, "⌘ 单击从空选择开始")
    click(3, .command)
    click(2, .command)
    check(view.recent.isHidden && list.frame == initialFrame, "多选原位替换筛选栏，记录不移动")
    check(panel.isVisible && board.changeCount == before, "多选阶段不写入剪贴板")
    if arguments.contains("--screens") { pump(0.08) }
    try checkPasteKey(view.batchBar.paste)
    try snapshot(browser.surface, "batch")
    click(0)
    click(1)
    check(browser.batch.ids == [ids[4], ids[3], ids[2]] && board.changeCount == before, "图片与文件不会打断或混入文字")
    click(3)
    check(browser.batch.ids == [ids[4], ids[2]], "再次单击可取消其中一条")
    click(3)
    check(browser.batch.ids == [ids[4], ids[2], ids[3]], "重新选中排到末尾")
    click(2)
    click(2)
    browser.toggleLayout()
    let combined = [a, b, c].joined(separator: "\n")
    let preview = view.preview
    check(waitFor { preview.text.textView.string == combined }, "双栏按点选顺序预览整批文字")
    check(preview.favorite.isHidden && !preview.isHidden, "合并预览不显示单条记录的收藏按钮")
    try snapshot(browser.surface, "batch-preview")
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.setContentSize(PanelMode.expanded.minimum)
    browser.surface.layoutSubtreeIfNeeded()
    let bar = view.batchBar
    check(!bar.count.isHidden && bar.count.frame.width >= bar.count.intrinsicContentSize.width &&
          !bar.count.frame.intersects(bar.separator.frame) && !bar.separator.frame.intersects(bar.paste.frame),
          "双栏最小宽度可容纳数量、分隔符和按钮")
    try snapshot(browser.surface, "batch-small-dark")
    panel.appearance = NSAppearance(named: .aqua)
    browser.toggleZoom()
    check(waitFor { view.zoomed && preview.text.textView.string == combined }, "可查看大幅合并预览")
    key(53, "")
    check(!view.zoomed && browser.batch.ids.count == 3, "退出放大预览后保留多选")
    key(36, "\r")
    check(waitFor { !panel.isVisible }, "回车确认合并")
    check(board.string(forType: .string) == [a, b, c].joined(separator: "\n"), "按点选顺序一次写入完整文字")
    check(board.data(forType: .rtf) == nil && board.data(forType: .html) == nil, "合并后没有单条的富文本格式")
    library.finish()
    let used = try db.rows(ids[...])
    check(ids.enumerated().allSatisfy { used[$1]?.uses == ((2...4).contains($0) ? 1 : 0) }, "只增加所选记录的使用次数")
    try check(db.ids() == ids && db.body(ids[4]) == items[4], "原记录的顺序与格式不变")

    func search(_ query: String, _ results: [ClipID]) {
        view.setQuery(query)
        check(waitFor { browser.canActOnRow && list.ids == results }, "搜索 \(query) 完成")
        browser.surface.layoutSubtreeIfNeeded()
    }
    func separator(_ value: PasteBatch.Separator) {
        let menu = browser.separatorMenu()
        check(menu.items.filter { $0.state == .on }.map(\.title) == [browser.batch.separator.title], "勾选当前分隔符")
        menu.performActionForItem(at: menu.indexOfItem(withTitle: value.title))
    }
    open()
    let written = board.changeCount
    check(view.batchBar.isHidden && browser.batch.isEmpty, "重开面板没有旧的多选")
    search("8:30", [ids[4]])
    click(0, .command)
    search("集合", [ids[3]])
    click(0)
    check(browser.batch.ids == [ids[4], ids[3]], "支持跨搜索点选")
    separator(.space)
    check(waitFor { preview.text.textView.string == a+" "+b }, "分隔符改变后更新预览")
    separator(.comma)
    let comma = Localization.isChinese ? "，" : ", "
    check(waitFor { preview.text.textView.string == a+comma+b }, "逗号跟随界面语言")
    search("NoSuchClipZZZ", [])
    check(!preview.isHidden && preview.text.textView.string == a+comma+b, "没有匹配结果时保留合并预览")
    key(53, "")
    check(browser.batch.isEmpty && !browser.filter.text.isEmpty && panel.isVisible && board.changeCount == written,
          "Esc 只取消多选，保留搜索词，不改动剪贴板")
    search("", ids)
    list.select(3)
    guard let menu = browser.actions(), let start = menu.items.firstIndex(where: { $0.title == tr("batch.start") }) else {
        check(false, "右键菜单提供多选")
        return
    }
    menu.performActionForItem(at: start)
    click(4)
    check(browser.batch.ids == [ids[3], ids[4]] && browser.batch.separator == .newline, "右键多选时默认换行")
    separator(.space)
    view.batchBar.paste.tap?()
    check(waitFor { !panel.isVisible && board.string(forType: .string) == b+" "+a }, "点合并粘贴与回车效果一致")
    open()
    click(2, .command)
    click(2)
    check(browser.batch.isEmpty && view.batchBar.isHidden && !view.recent.isHidden, "取消最后一条恢复普通列表")
    click(4)
    check(waitFor { !panel.isVisible && board.string(forType: .string) == a && board.data(forType: .rtf) != nil },
          "普通单击依然使用富文本")

    open()
    browser.toggleLayout()
    click(5, .command)
    click(6)
    separator(.comma)
    key(8, "c", .command)
    check(waitFor { !panel.isVisible && board.string(forType: .string) == "https://example.org/trail"+comma+"#316FFF" },
          "⌘C 合并链接与颜色，只写纯文本")
    check(board.data(forType: .URL) == nil, "以链接开头的组合仍是普通文字")

    open()
    let untouched = board.changeCount
    click(3, .command)
    click(2)
    key(51, "\u{8}", .command)
    key(1, "s", .command)
    library.finish()
    try check(db.ids() == ids && db.rows(ids[...])[ids[2]]?.starred == false, "多选时不误删或误收藏单条")
    let oldMenu = browser.separatorMenu()
    browser.useSelection()
    view.batchBar.cancel.tap?()
    click(3, .command)
    click(2)
    library.finish()
    pump(0.05)
    check(panel.isVisible && board.changeCount == untouched, "取消后再次选中相同记录时，旧粘贴失效")

    oldMenu.performActionForItem(at: 1)
    check(browser.batch.separator == .newline, "旧菜单不能改变新选择")
    browser.cancelBatch()
    click(2, .command)
    click(4)
    browser.useSelection()
    board.clearContents()
    board.setString("更新的剪贴板", forType: .string)
    check(waitFor { view.message == tr("error.changed") }, "合并时发生新复制需取消写回")
    check(panel.isVisible && board.string(forType: .string) == "更新的剪贴板", "保留新内容")
    browser.dismiss()

    open()
    click(4, .command)
    click(2)
    let oldCount = board.changeCount
    try db.delete(ids[4])
    browser.useSelection()
    check(waitFor { view.message == tr("error.missingClip") }, "任一记录被移除则报告错误")
    check(board.changeCount == oldCount && panel.isVisible, "不会少粘一条或改动剪贴板")
    browser.dismiss()

    let long = String(repeating: "按原文保留空格和换行 🌿\n", count: 1750) + "正文结尾"
    let longID = try db.save(PreparedClip(.text(long), source: input, date: now.addingTimeInterval(-2000))!,
                             retention: Retention())
    for i in 1...260 {
        let clip = PreparedClip(.text("样例 \(i)"), source: input, date: now.addingTimeInterval(Double(i)))!
        try db.save(clip, retention: Retention())
    }
    browser.show(from: nil)
    check(waitFor { browser.canActOnRow && list.ids.last == longID }, "多页历史加载")
    browser.surface.layoutSubtreeIfNeeded()
    click(0, .command)
    for index in [74, 126, 186, 232, list.ids.count - 1] {
        list.select(index)
        check(waitFor { list.current?.id == list.ids[index] }, "预读第 \(index) 行")
    }
    click(list.ids.count-1)
    check(browser.batch.ids == [list.ids[0], longID], "列表回收早先的行后保留点选顺序")
    browser.toggleLayout()
    check(waitFor { !preview.expand.isHidden && preview.text.textView.string.hasPrefix("样例 260\n") },
          "合并长文按页预览")
    check(!preview.text.frame.intersects(preview.expand.frame), "展开按钮不压住文字")
    browser.toggleZoom()
    check(waitFor { !preview.next.isHidden }, "合并长文可以放大翻页")
    preview.turnPage(1)
    check(preview.previous.isEnabled, "长文已翻到下一页")
    key(36, "\r", .command)
    check(waitFor { !panel.isVisible && board.string(forType: .string) == "样例 260\n" + long },
          "按住 ⌘ 确认也能取得超出预览范围的完整正文")
}
