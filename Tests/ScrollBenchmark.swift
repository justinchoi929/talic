import AppKit

// 使用真实的表格、滚动视口和缩略图，分别测量主线程处理用时及下一次采样前是否补齐了可见行。
func benchmarkScroll(file: URL) throws {
    let db = try History(file: file)
    let library = try Library(file: file)
    let board = NSPasteboard.withUniqueName()
    let name = "com.lineknit.Talic.Scroll.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    let browser = Browser(library: library, prefs: Preferences(defaults), monitor: ClipboardMonitor(board: board))
    let panel = browser.panel, list = browser.list
    panel.alphaValue = 0
    panel.ignoresMouseEvents = true
    defer {
        browser.dismiss()
        library.finish()
        defaults.removePersistentDomain(forName: name)
        board.releaseGlobally()
    }
    guard let scroll = list.subviews.first(where: { $0 is NSScrollView }) as? NSScrollView,
          let table = scroll.documentView as? NSTableView,
          let image = Picture.scaled(sampleImage(), maxPixels: 192),
          let sample = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw HistoryFailure(message: "无法创建滚动样本")
    }
    sample.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let limits = Retention(count: 10000, days: 0)
    let large = String(repeating: "hello world · 设计评审完成，下一次讨论在周五。\n", count: 50000)
    let start = Date()
    func insert(_ i: Int) throws {
        let body: ClipBody
        switch i % 10 {
        case 0:
            sample.setFillColor(red: CGFloat(i % 256) / 255, green: CGFloat(i / 256) / 255, blue: 0.8, alpha: 1)
            sample.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
            body = .image(Picture.encodePNG(sample.makeImage()!)!, type: "public.png")
        case 1: body = .text("https://example.org/\(i)")
        case 2: body = .text(String(format: "#%06X", i * 1613))
        case 3: body = .files(["/tmp/报告-\(i).pdf"])
        case 4: body = .text("let spacing = \(i)")
        default: body = .text(i % 1000 == 999 ? large + "\(i)" : "备忘录第 \(i) 条 · 设计评审")
        }
        let clip = PreparedClip(body, source:input,date:start.addingTimeInterval(-Double(i)))!
        try db.save(clip,retention:limits)
    }
    func update() {
        browser.surface.layoutSubtreeIfNeeded()
        browser.surface.displayIfNeeded()
    }
    func sweep(_ label: String, steps: Int, stride: CGFloat, redraw: Bool = false) {
        let clip = scroll.contentView
        let bottom = table.bounds.height - clip.bounds.height
        let interval = 1.0/60
        let pixels = redraw ? list.bitmapImageRepForCachingDisplay(in: list.bounds) : nil
        if redraw { check(pixels != nil, "能离屏重绘列表") }
        var peakRows = 0, peakMetadata = 0, missing = 0, late = 0, overtime = 0
        var y: CGFloat = 0, delta = stride
        var deadline = Date()
        let times = measure(label, iterations: steps, between: { _ in
            if Date() > deadline { overtime += 1 }
            RunLoop.main.run(until: deadline)
            if list.missingVisibleRowCount > 0 { late += 1 }
        }) { _ in
            deadline = Date(timeIntervalSinceNow: interval)
            if y + delta > bottom || y + delta < 0 { delta = -delta }
            y += delta
            clip.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(clip)
            update()
            if let pixels { list.cacheDisplay(in: list.bounds, to: pixels) }
            peakRows = max(peakRows, list.materializedRowCount)
            peakMetadata = max(peakMetadata, list.preparedRowCount)
            if list.missingVisibleRowCount > 0 { missing += 1 }
        }
        print("  行视图峰值 \(peakRows)，摘要峰值 \(peakMetadata)，刚滚动时待加载 \(missing)/\(steps)，下个采样点仍待加载 \(late)/\(steps)，主线程超过 16.7 ms \(overtime) 次")
        check(peakRows > 0 && peakRows < 32 && peakMetadata <= 250, "滚动时的行视图和摘要数量有界")
        check(abs(clip.bounds.origin.y - y) < 2, "实际视口已滚到预期位置")
        check(waitFor { list.missingVisibleRowCount == 0 }, "停下后内容和缩略图都能补齐")
        check(missing < steps / 5 && late < steps / 20, "连续滚动应预先准备好绝大多数可见行")
        check(times[1] < 50, "滚动处理不发生持续性阻塞")
        clip.scroll(to: .zero)
        scroll.reflectScrolledClipView(clip)
        update()
        pump(0.06)
    }
    var inserted = 0
    for count in [1000, 10000] {
        print("准备图文混合历史，记录数 \(count)，图片 \(count/10)，每篇长文约 \(large.utf8.count) 字节")
        for i in inserted..<count { try autoreleasepool { try insert(i) } }
        inserted = count
        guard try db.ids().count == count, try db.ids(Filter(kind: .image)).count == count/10 else {
            throw HistoryFailure(message: "样本数量与预期不符，停止计时")
        }
        browser.show(from: nil)
        check(waitFor { list.ready && list.ids.count == count }, "历史载入")
        update()
        pump(0.08)
        measure("生成类型菜单", iterations: 30) { _ in
            let menu = browser.filterMenu()
            check(menu.items.count == ClipKind.allCases.count + 1, "菜单项固定")
        }
        try measure("按色值筛选并读取首页", iterations: 20) { _ in
            let ids = try db.ids(Filter(kind: .color))
            check(ids.count == count / 10, "筛选色值数量正确")
            _ = try db.rows(ids.prefix(48))
        }
        sweep("连续滚动混合内容", steps: 120, stride: 84)
        sweep("快速滚动混合内容", steps: 180, stride: 326)
        sweep("快速滚动图文并离屏重绘", steps: 120, stride: 290, redraw: true)
        browser.filter.kind = .image
        browser.reload()
        check(waitFor { list.ready && list.ids.count == count / 10 }, "仅图片列表就绪")
        update()
        pump(0.08)
        sweep("快速滚动纯图片", steps: 120, stride: 280)
        sweep("快速滚动图片并离屏重绘", steps: 120, stride: 280, redraw: true)
        browser.dismiss()
    }
}
