import AppKit

func testCaptureReliability() {
    print("短间隔连写、延后填充和暂停")
    let board = NSPasteboard.withUniqueName()
    let monitor = ClipboardMonitor(board: board)
    defer { monitor.stop(); board.releaseGlobally() }
    var captured = [String]()
    monitor.onClip = { captured.append($0.title) }
    monitor.start()
    let burst = (0..<10).map { "连续记录-\($0)" }
    for text in burst {
        board.clearContents()
        board.setString(text, forType: .string)
        pump(0.08)
    }
    check(waitFor { captured.last == burst.last }, "连写后可取回最后一条")
    check(captured == burst, "间隔 80 ms 的十条记录完整且有序，收到 \(captured.count) 条")

    // 部分应用先接管粘贴板，再写入内容，两步共用同一个变更编号。
    captured.removeAll()
    board.clearContents()
    var whenReady: [String]?
    monitor.synchronized { whenReady = captured }
    pump(0.025)
    board.setString("稍后填充", forType: .string)
    check(waitFor({ whenReady != nil }, timeout: 0.5), "等待本次填充后恢复交互")
    check(whenReady == ["稍后填充"], "刚清空时立即打开，应等到本次真内容")
    pump(0.12)
    check(captured == ["稍后填充"], "延后写入恰好捕获一次")

    captured.removeAll()
    board.clearContents()
    monitor.poll()
    pump(0.01)
    board.clearContents()
    board.setString("取代空白的新条目", forType: .string)
    monitor.poll()
    pump(0.16)
    check(captured == ["取代空白的新条目"], "旧版重读不重复写入新版")
    captured.removeAll()
    board.clearContents()
    monitor.poll()
    pump(0.008)
    monitor.stop()
    board.setString("暂停期间", forType: .string)
    monitor.start()
    pump(0.14)
    check(captured.isEmpty, "暂停时废弃旧的待处理内容")
    board.clearContents()
    var cleared = false
    monitor.synchronized { cleared = true }
    check(waitFor({ cleared }, timeout: 0.5) && captured.isEmpty, "真正清空时等待有界且不写历史")
}

func testSearchRelevance() throws {
    print("标题精确匹配、正文拼音和最近顺序")
    let db = try History(file: nil)
    let examples = [
        "设计评审", "周报\n结尾才写了设计评审", "新产品设计评审会安排", "下周计划\n今天还有一次设计评审。",
        "这次不相关", "今天先和设计团队讨论，然后提交最终评审。", "今晚的组会\n设计评审定在周五", "会议总结\n本周有十场设计评审。"
    ]
    let notes = Origin(name:"备忘录", bundle:"com.apple.Notes")
    let safari = Origin(name:"Safari", bundle:"com.apple.Safari")
    var ids = [ClipID]()
    let time = Date()
    for (i, value) in examples.enumerated() {
        let clip = PreparedClip(.text(value), source: i == 2 ? safari : notes,
                                date: time.addingTimeInterval(Double(i)-60))!
        ids.append(try db.save(clip, retention: Retention(), starred: i == 0))
    }
    func hits(_ text: String) throws -> [ClipID] { try db.ids(Filter(text: text)) }
    try check(db.ids() == Array(ids.reversed()), "没有查询时只按时间排序")
    try check(hits("   ") == Array(ids.reversed()), "空白查询保持时间顺序")
    let wanted = Set([0,1,2,3,6,7].map { ids[$0] })
    for word in ["设计评审", "sjps", "shejipingshen", "ＳＪＰＳ"] {
        let found = try hits(word)
        check(Set(found) == wanted, "标题和正文都能找到 \(word)")
        check(found.prefix(2) == [ids[0],ids[2]], "同名优先，标题包含其次 \(word)")
    }
    try check(hits("sjps 周五") == [ids[6]], "正文简拼和中文可以混合搜索")
    try check(hits("Safari sjps") == [ids[2]], "来源与拼音交集")
    try check(hits("备忘录 sjps").first == ids[0], "多词中标题命中优先")
    try check(hits("设计 评审").count == 7, "多词不必连续出现")
    try check(db.ids(Filter(text:"sjps", starred:true)) == [ids[0]], "拼音与收藏交集")
    try check(db.ids(Filter(text:"sjps", kind:.link)).isEmpty, "拼音不越过类型筛选")
    let late = String(repeating: "甲", count: 85) + "设计评审"
    let lateID = try db.save(PreparedClip(.text(late), source: input)!, retention: Retention())
    try check(hits("sjps").contains(lateID), "标题第 64 个字以后可用简拼")
    let full = try db.save(PreparedClip(.text("交接材料\n" + String(repeating:"正文片段\n",count:1800) + "蓝月亮设计评审"), source:input)!,retention:Retention())
    try check(hits("lylsjps") == [full], "跨页长文本可用正文拼音")
    let pages = try db.previewText(full, matching:"lylsjps")!
    check(pages[pages.firstPage].contains("蓝月亮设计评审"), "正文拼音定位到命中的原文页")
    let plain = try db.save(PreparedClip(.text("收件地址"), source: input)!, retention:Retention())
    let newer = try db.save(PreparedClip(.text("收件地址修改记录"), source: input)!, retention:Retention(), starred:true)
    try check(hits("收件地址") == [plain, newer], "精确标题不被较新的收藏遮住")
    try check(hits("sjdz") == [plain, newer], "精确简拼也按标题优先")
    try check(db.ids().first == newer, "搜索不改变历史顺序")

    let article = "长文测试\n" + String(repeating: "你好世间万物\n", count: 8000) + "蓝月亮设计评审"
    let prepared = PreparedClip(.text(article), source: input)!
    let last = try db.save(prepared, retention: Retention())
    let row = try db.rows([last][...])[last]!
    check(prepared.search.positions != nil, "长文含拼音定位点")
    for query in ["lylsjps", "lanyueliangshejipingshen", "蓝月亮设计评审"] {
        let result = try db.previewText(last, matching: query)!
        let snippet = try db.excerpt(row, matching: [query])
        check(result.firstPage == result.count - 1 && result.matchedText == "蓝月亮设计评审", "长文末页定位 " + query)
        check(snippet?.emphasis == "蓝月亮设计评审", "长文列表片段 " + query)
    }
    try check(db.body(last) == .text(article), "截取片段不会改动原文")
    let partial = Data("中".utf8.prefix(2))
    check(SearchExcerpt(partial, matching: ["�"]) == nil, "截断的 UTF-8 不会生成额外命中")
    try db.delete(last)
    try db.indexExisting([(last,prepared.search), (newer,prepared.search)])
    try check(hits("蓝月亮设计评审") == [full], "补索引时仅保留先前同关键词的另一条记录")
    try check(db.body(last) == nil, "补索引不会恢复已删除的内容")
    try check(hits("收件地址") == [plain, newer], "补索引不会覆盖已有排序字段")
}

func checkBrowserToolbar(_ view: BrowserView) {
    let buttons = [view.updateButton, view.camera, view.toggle, view.preferences].filter { !$0.isHidden }
    let field = view.searchRect
    guard let first = buttons.first, !view.camera.isHidden, !view.preferences.isHidden else {
        check(false, "截图和设置入口保持可见")
        return
    }
    check(field.minX == view.bounds.maxX - view.preferences.frame.maxX, "搜索栏和设置按钮左右留白一致")
    let hint = view.search.placeholderAttributedString?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
    check(field.height == 39 && view.search.font?.pointSize == 15.5 && hint == view.search.font,
          "搜索框高 39 点，提示和输入都用 15.5 点")
    check(buttons.allSatisfy { $0.bezelRect.height == field.height }, "图标悬停底色与搜索框同高")
    check(buttons.allSatisfy { $0.frame.midY == field.midY && $0.frame.width >= 34 && $0.frame.height >= 34 },
          "工具栏按钮与搜索框垂直居中，保留点击范围")
    check(first.frame.minX - field.maxX >= 6 && field.contains(view.search.frame), "搜索与按钮之间留有间隔")
    let gaps = zip(buttons, buttons.dropFirst()).map { $1.frame.minX - $0.frame.maxX }
    check(Set(gaps).count == 1 && gaps.allSatisfy { $0 >= 0 }, "工具栏按钮等距且互不遮挡")
    if !view.clearSearch.isHidden {
        check(field.contains(view.clearSearch.frame) && field.midY == view.clearSearch.frame.midY,
              "有输入时清除按钮仍在搜索框内居中")
    }
    if !view.recent.isHidden {
        let row = view.recent.frame
        check(row.maxX == view.stars.frame.minX && view.stars.frame.maxX < view.types.frame.minX,
              "最近与收藏相连，右边的类型筛选独立")
        if Localization.isChinese {
            check(row.width == 69 && view.stars.frame.width == row.width, "中文分段等宽，底板宽 142 点")
        } else {
            check(row.width == 80 && view.stars.frame.width == 94, "英文分段为长标签留足空间")
        }
        check(row.minY - field.maxY == 18 && view.list.frame.minY - row.maxY == 12, "保留原版筛选栏上下留白")
        for button in [view.recent, view.stars, view.types] {
            let frame = button.frame
            check(button.pointSize == 12.5 && frame.width >= button.labelWidth + 16,
                  "筛选栏字号一致，标签和图标两侧保留间距")
            check(frame.midY == row.midY && button.bezelRect.height == 28, "筛选按钮同高且垂直居中")
        }
    }
}

func testResize() throws {
    print("浮窗尺寸、布局切换和再次唤起")
    let suite = "com.lineknit.Talic.Resize.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    let board = NSPasteboard.withUniqueName()
    defer { defaults.removePersistentDomain(forName: suite); board.releaseGlobally() }
    let library = try Library(file: nil)
    let monitor = ClipboardMonitor(board: board)
    let browser = Browser(library: library, prefs: Preferences(defaults), monitor: monitor)
    let panel = browser.panel
    let view = browser.view
    panel.alphaValue = 0
    panel.ignoresMouseEvents = true
    func resize(_ size: NSSize) {
        panel.setContentSize(size)
        browser.surface.layoutSubtreeIfNeeded()
        NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: panel)
        check(view.frame == browser.surface.bounds, "内容随窗口缩放 \(Int(size.width)) × \(Int(size.height))")
    }
    browser.show(from: nil, welcomeOnly: true)
    check(panel.frame.size == WelcomeView.size, "欢迎页保持固定尺寸")
    browser.show(from: nil)
    check(waitFor { browser.list.ready }, "调整前空库就绪")
    check(panel.styleMask.contains(.resizable), "可直接拖动面板边缘")
    let small = NSSize(width: 350, height: 312)
    resize(small)
    checkBrowserToolbar(view)
    view.paused = true
    browser.surface.layoutSubtreeIfNeeded()
    check(view.resume.frame.maxY <= view.footerTop, "小窗口继续记录按钮不挤到底栏")
    try snapshot(browser.surface, "small-paused")
    view.paused = false
    library.run { db in
        for i in 0..<10 { try db.save(PreparedClip(.text("设计评审 \(i)"), source: input)!, retention: Retention()) }
    }
    browser.reload()
    check(waitFor { browser.list.ids.count == 10 }, "缩小后仍可载入列表")
    browser.surface.layoutSubtreeIfNeeded()
    check(view.footerTop == view.bounds.height && view.list.frame.maxY == view.bounds.height-10, "小窗口列表用满空间")
    checkBrowserToolbar(view)
    resize(.init(width: 351, height: 501))
    check(view.searchRect.width == 200 && view.camera.frame.minX == 219, "窄窗口仍保留搜索与相机之间的间距")
    check(view.types.frame.minX == 244 && view.types.frame.width == 92 && view.types.pointSize == 12.5,
          "全部类型保留原来的位置、宽度和字号")
    let positions = [view.recent.frame, view.stars.frame, view.types.frame]
    view.update(filter: Filter(starred: true), canPaste: false)
    browser.surface.layoutSubtreeIfNeeded()
    check([view.recent.frame, view.stars.frame, view.types.frame] == positions, "切换收藏不改变按钮尺寸和位置")
    view.update(filter: Filter(), canPaste: false)
    check(view.list.frame.minY == 109 && view.list.frame.height >= 6 * 56, "原版双行顶栏下方能完整显示六行记录")
    resize(small)
    view.paused = true
    browser.surface.layoutSubtreeIfNeeded()
    check(!view.resume.isHidden && view.resume.frame.minY > view.list.frame.maxY &&
          view.bounds.contains(view.resume.frame), "小窗口可直接恢复记录")
    view.paused = false
    try snapshot(browser.surface, "small")
    view.setQuery("sjps 9")
    check(waitFor { browser.list.ready && browser.list.ids.count == 1 }, "缩小后搜索可用")
    browser.surface.layoutSubtreeIfNeeded()
    checkBrowserToolbar(view)
    view.setQuery("sjps")
    check(waitFor { browser.list.ready && browser.list.ids.count == 10 }, "改词后列表恢复")
    browser.toggleLayout()
    let wide = NSSize(width: 721, height: 428)
    resize(wide)
    checkBrowserToolbar(view)
    check(waitFor { view.preview.value != nil }, "调整双栏后预览可用")
    check(view.bounds.contains(view.preview.frame) && !view.list.frame.intersects(view.preview.frame), "双栏缩放互不遮挡")
    func checkColumns() {
        browser.surface.layoutSubtreeIfNeeded()
        let preview = view.preview
        let star = preview.convert(preview.favorite.frame, to: view)
        check(star.midY == view.types.frame.midY && star.midY == view.stars.frame.midY, "星标与左栏筛选同一中线")
        check(star.midX == view.preferences.frame.midX, "星标在设置图标正下方")
        check(star.width >= 30 && star.height >= 30 && preview.bounds.contains(preview.favorite.frame),
              "缩小星形仍保留完整点击范围")
        check(preview.convert(preview.text.frame, to: view).minY == view.list.frame.minY, "预览正文与左栏列表对齐")
    }
    checkColumns()
    resize(PanelMode.expanded.minimum)
    checkColumns()
    resize(wide)
    checkColumns()
    try snapshot(browser.surface, "resized-wide")
    browser.toggleZoom()
    let zoom = NSSize(width: 628, height: 391)
    resize(zoom)
    check(view.bounds.contains(view.preview.frame) && view.preview.frame.width == zoom.width, "放大预览铺满窗口")
    check(view.preview.favorite.frame.midY == 27 && view.preview.text.frame.minY == 56, "放大预览保留独立标题行")
    browser.toggleZoom()
    check(panel.frame.size == wide, "从放大还原自定义双栏尺寸")
    checkColumns()
    browser.toggleLayout()
    check(panel.frame.size == small, "独立记忆单栏尺寸")
    check(view.search.stringValue == "sjps", "缩放不清除当前搜索")
    browser.dismiss()
    let reopened = Browser(library: library, prefs: Preferences(defaults), monitor: monitor)
    reopened.panel.alphaValue = 0
    reopened.panel.ignoresMouseEvents = true
    reopened.show(from: nil)
    check(waitFor { reopened.list.ready && reopened.list.current != nil }, "再次打开就绪")
    check(reopened.panel.frame.size == small, "重建面板后还原单栏尺寸")
    reopened.toggleZoom()
    check(reopened.panel.frame.size == zoom, "重建面板后还原放大尺寸")
    reopened.dismiss()
    library.finish()
}

func testSearchUse() throws {
    print("搜索权重、引用片段和快速操作")
    let suite = "com.lineknit.Talic.SearchUse.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    let board = NSPasteboard.withUniqueName()
    defer { defaults.removePersistentDomain(forName:suite); board.releaseGlobally() }
    let file = scratch.appendingPathComponent("relevance.sqlite")
    let db = try History(file:file)
    let other = Origin(name:"Safari", bundle:"com.apple.Safari")
    let ref = "每周进度\n周五上午开设计评审，准备好素材。"
    let older = try db.save(PreparedClip(.text(ref), source:input)!, retention:Retention())
    let newer = try db.save(PreparedClip(.text("今日安排\n开会讨论新界面"), source:other)!, retention:Retention())
    let same = Filter(text:"开")
    try check(db.ids(same) == [newer, older], "同分按最近顺序")
    try check(db.ids(same, preferredSource:input.bundle) == [older,newer], "来源只影响同层")
    try check(db.ids(preferredSource:input.bundle) == [newer,older], "来源不改变最近历史")
    let clip = try db.rows([older][...])[older]!
    let excerpt = try db.excerpt(clip, matching:["sjps"])
    check(excerpt?.line == "周五上午开设计评审，准备好素材。" && excerpt?.emphasis == "设计评审", "列表拼音高亮实际汉字")
    try check(db.body(older) == .text(ref), "检索片段不改变原文")
    let library = try Library(file:file)
    let browser = Browser(library:library, prefs:Preferences(defaults), monitor:ClipboardMonitor(board:board))
    let view = browser.view
    browser.panel.alphaValue = 0
    browser.panel.ignoresMouseEvents = true
    browser.show(from:nil)
    check(waitFor { browser.list.current?.id == newer }, "搜索前就绪")
    view.setQuery("sjps")
    browser.useSelection()
    check(waitFor { !browser.panel.isVisible }, "立即使用搜索结果完成")
    check(board.string(forType:.string) == ref, "输入后立即取用仍使用新结果和全文")
    library.finish()
    try check(db.ids(same) == [older,newer], "成功取用提高同等匹配项的顺序")
    try check(db.ids() == [newer,older], "成功取用不重排空搜索")
    try db.setStarred(newer,true)
    try check(db.ids(same,preferredSource:input.bundle) == [newer,older], "收藏优先于同层来源与单次取用")
    try db.setStarred(newer,false)

    browser.show(from:nil)
    check(waitFor { browser.list.current != nil }, "第二次打开就绪")
    view.setQuery("sjps")
    check(waitFor { browser.list.current?.id == older }, "搜索返回正文命中")
    browser.toggleLayout()
    check(waitFor { view.preview.value != nil }, "搜索预览可用")
    let displayed = view.preview.text.textView
    let hit = (displayed.string as NSString).range(of:"设计评审")
    check(hit.location != NSNotFound && displayed.textStorage?.attribute(.backgroundColor, at:hit.location, effectiveRange:nil) != nil, "预览高亮拼音原文")
    try snapshot(browser.surface,"body-match")
    browser.toggleLayout()
    browser.remove()
    check(waitFor { browser.deleted != nil && browser.list.ids.isEmpty }, "删除后检索不会残留")
    browser.undoRemove()
    check(waitFor { browser.list.current?.title == "每周进度" }, "删后恢复仍能拼音搜索")
    check(browser.list.current?.uses == 1, "撤销删除保留使用次数")
    browser.dismiss()
    browser.show(from:nil)
    check(waitFor { browser.list.current != nil }, "准备模拟新复制")
    let blocker = DispatchSemaphore(value: 0)
    library.run { _ in _ = blocker.wait(timeout:.now()+1) }
    browser.useSelection(copyOnly:true)
    board.clearContents()
    board.setString("用户刚刚复制的内容",forType:.string)
    blocker.signal()
    library.finish()
    pump(0.09)
    check(board.string(forType:.string) == "用户刚刚复制的内容", "异步取回历史时不覆盖更新的系统复制")
    browser.dismiss()
    library.finish()
}
