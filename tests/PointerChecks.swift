import AppKit

func testPointerUse() throws {
    print("单击记录、右键菜单和误触保护")
    let domain = "com.lineknit.Talic.Pointer.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    let board = NSPasteboard.withUniqueName()
    let file = scratch.appendingPathComponent("pointer.db")
    let db = try History(file: file)
    let library = try Library(file: file)
    let prefs = Preferences(defaults)
    let browser = Browser(library: library, prefs: prefs, monitor: ClipboardMonitor(board: board))
    let panel = browser.panel, list = browser.list, view = browser.view
    panel.alphaValue = 0
    panel.ignoresMouseEvents = true
    defer {
        browser.dismiss()
        library.finish()
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: domain)
    }

    let entries = ["项目安排", "设计评审\n周五下午三点", "临时笔记"]
    for (i, value) in entries.enumerated().reversed() {
        let clip = PreparedClip(.text(value), source: input, date: Date().addingTimeInterval(-Double(i*30)))!
        try db.save(clip, retention: Retention(), starred: i == 1)
    }
    func openPanel() {
        browser.show(from: nil)
        check(waitFor { list.ready && list.ids.count == 3 }, "打开三条记录")
        browser.surface.layoutSubtreeIfNeeded()
    }
    openPanel()
    guard let scroll = list.subviews.compactMap({ $0 as? NSScrollView }).first,
          let table = scroll.documentView as? NSTableView else {
        check(false, "历史表格可用")
        return
    }
    let buttons = view.subviews.compactMap { $0 as? NSButton }
    check(table.rowView(atRow: 0, makeIfNecessary: true)?.acceptsFirstMouse(for: nil) == true,
          "非激活面板也接收第一次单击")
    check(!buttons.contains { ["操作","复制","粘贴","Actions","Copy","Paste"].contains($0.title) }, "首页没有固定操作和复制按钮")
    check(view.list.frame.maxY > view.bounds.height-14 && view.footerTop == view.bounds.height, "列表直接延伸到底部")
    func mouse(_ type: NSEvent.EventType, row: Int, clicks: Int = 1, x: CGFloat = 72) -> NSEvent {
        let y = row < table.numberOfRows ? table.rect(ofRow: row).midY : table.rect(ofRow: table.numberOfRows-1).maxY+16
        let location = table.convert(NSPoint(x: x, y: y), to: nil)
        return NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                 windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
    }
    func click(_ row: Int, to destination: Int? = nil, count: Int = 1) {
        let down = mouse(.leftMouseDown, row: row, clicks: count)
        let up = mouse(.leftMouseUp, row: destination ?? row, clicks: count)
        NSApp.postEvent(up, atStart: true)
        if let destination { NSApp.postEvent(mouse(.leftMouseDragged, row: destination), atStart: true) }
        panel.sendEvent(down)
        while let event = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantPast,
                                          inMode: .default, dequeue: true) {
            if event.windowNumber == panel.windowNumber { panel.sendEvent(event) }
        }
        library.finish()
        pump(0.05)
    }

    // 只检查行自己画的底色，排除文字、图标和窗口材质。
    func shadedRows() -> [Int] {
        (0..<table.numberOfRows).filter { index in
            guard let row = table.rowView(atRow: index, makeIfNecessary: false),
                  let bitmap = row.bitmapImageRepForCachingDisplay(in: row.bounds) else { return false }
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSGraphicsContext.current?.cgContext.clear(row.bounds)
            row.drawBackground(in: row.bounds)
            return (bitmap.colorAt(x: bitmap.pixelsWide/2, y: bitmap.pixelsHigh/2)?.alphaComponent ?? 0) > 0
        }
    }

    let count = board.changeCount
    table.mouseMoved(with: mouse(.mouseMoved, row: 1))
    check(shadedRows() == [1], "单栏也显示指针所在行的底色")
    // 滚动重建行时，旧行可能收不到 mouseExited。
    table.rowView(atRow: 1, makeIfNecessary: false)?.updateTrackingAreas()
    table.mouseMoved(with: mouse(.mouseMoved, row: 2))
    pump(0.15)
    check(shadedRows() == [2], "越过旧行不会留下多处悬停底色")
    check(list.selectedIndex == 0 && board.changeCount == count, "单栏移动指针不会改变键盘选择")
    table.mouseMoved(with: mouse(.mouseMoved, row: 3))
    check(shadedRows().isEmpty, "移到空白处清除悬停")
    table.mouseMoved(with: mouse(.mouseMoved, row: 2))
    let origin = scroll.contentView.bounds.origin
    scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: origin.y + 6))
    check(shadedRows().isEmpty, "视口滚动后清除旧行底色")
    scroll.contentView.setBoundsOrigin(origin)
    table.mouseMoved(with: mouse(.mouseMoved, row: 2))
    list.select(0)
    check(shadedRows().isEmpty, "键盘操作清除悬停")
    guard let menu = table.menu(for: mouse(.rightMouseDown, row: 1)),
          let remove = menu.items.firstIndex(where: { $0.title == tr("action.delete") }) else {
        check(false, "存在右键菜单和删除入口")
        return
    }
    check(list.selectedIndex == 1 && menu.indexOfItem(withTitle: tr("action.unfavorite")) >= 0, "右键命中指针下的记录")
    check(panel.isVisible && board.changeCount == count, "右键不触发粘贴")
    check(table.menu(for: mouse(.rightMouseDown, row: 3)) == nil, "右键空白没有菜单")
    list.select(0)
    menu.performActionForItem(at: remove)
    library.finish()
    pump(0.05)
    try check(db.ids().count == 3, "旧菜单不能删除另一条记录")
    if browser.deleted != nil { browser.undoRemove(); _ = waitFor { list.ids.count == 3 } }
    click(3)
    check(panel.isVisible && board.changeCount == count, "单击空白不取用内容")
    click(0, to: 1)
    check(panel.isVisible && board.changeCount == count, "拖到另一行不取用内容")
    panel.sendEvent(mouse(.leftMouseDown, row: 2))
    browser.reload()
    check(waitFor { list.ready }, "按下与松开之间列表可以刷新")
    panel.sendEvent(mouse(.leftMouseUp, row: 2))
    library.finish()
    pump(0.05)
    check(panel.isVisible && board.changeCount == count, "按住期间列表内容变化不误粘贴")
    list.select(0)
    click(1)
    check(!panel.isVisible && board.string(forType: .string) == entries[1], "单击未选中的行直接写入整条记录")
    browser.dismiss()
    openPanel()
    click(0)
    check(!panel.isVisible && board.string(forType: .string) == entries[0], "单击当前高亮行也直接使用")
    browser.dismiss()
    openPanel()
    let before = board.changeCount
    list.move(1)
    pump(0.03)
    check(panel.isVisible && board.changeCount == before, "键盘移动只选择不使用")
    click(1, count: 2)
    check(panel.isVisible && board.changeCount == before, "快速连点第二下不重复取用")
    if !panel.isVisible { openPanel() }
    browser.toggleLayout()
    check(waitFor { view.preview.value != nil }, "双栏可以查看预览")
    table.mouseMoved(with: mouse(.mouseMoved, row: 2))
    list.select(0)
    pump(0.16)
    check(list.selectedIndex == 0 && panel.isVisible, "键盘切换后取消旧的悬停请求")
    table.mouseMoved(with: mouse(.mouseMoved, row: 2))
    check(waitFor({ view.preview.item?.id == list.ids[2] }, timeout: 0.5), "指针在双栏里停留时切换预览")
    let afterHover = board.changeCount
    click(1)
    check(!panel.isVisible && board.changeCount != afterHover &&
          board.string(forType: .string) == entries[1], "双栏也用点击的那一条")
    openPanel()
    if let current = table.menu(for: mouse(.rightMouseDown, row: 2)),
       let index = current.items.firstIndex(where: { $0.title == tr("action.delete") }) {
        current.performActionForItem(at: index)
        check(waitFor { list.ready && list.ids.count == 2 && browser.deleted?.row.title == entries[2] },
              "右键菜单能删除指定行")
        browser.surface.layoutSubtreeIfNeeded()
        check(!view.undo.isHidden && view.footerTop < view.bounds.height, "仅操作后显示撤销区")
        view.undo.tap?()
        check(waitFor { list.ready && list.ids.count == 3 }, "撤销恢复记录")
    } else { check(false, "右键可以删除") }
}
