import Foundation
import AppKit

@discardableResult
func measure(_ name: String, iterations: Int, between: ((Int) -> Void)? = nil, _ work: (Int) throws -> Void) rethrows -> [Double] {
    var ms: [Double] = []
    for i in 0..<iterations {
        let t = DispatchTime.now().uptimeNanoseconds
        try autoreleasepool { try work(i) }
        ms.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1_000_000)
        between?(i)
    }
    ms.sort()
    let stats = [ms[iterations/2], ms[Int(Double(iterations)*0.95)], ms[iterations-1]]
    print("\(name) ×\(iterations) p50 / p95 / max (ms): " + stats.map { String(format: "%.2f", $0) }.joined(separator: " / "))
    return stats
}

func benchmarkHistory(file: URL) throws {
    print("历史记录性能基准")
    let storage = try History(file: file)
    let retention = Retention(count: 10_000, days: 0)
    let large = String(repeating: "func main() { return \"剪贴板测试\" }\n", count: 95_000) + "尾部匹配"
    let prepared = PreparedClip(.text(large), source: input)!
    print("长文本 \(prepared.data.count) B")
    try measure("插入历史", iterations: 10_000) { i in
        let value = "Project #\(i) Release notes, task \(i % 9) — " + String(repeating: "Talic macOS UI ", count: i%20)
        let item = PreparedClip(.text(value), source: input)!
        try storage.save(item, retention: retention, starred: i % 100 == 0)
    }
    measure("准备长文本", iterations: 3) { _ in
        _ = PreparedClip(.text(large), source: input)
    }
    let longID = try storage.save(prepared, retention: retention)
    try check(storage.ids(Filter(text: "尾部匹配")) == [longID], "可以找到长文末尾")
    try measure("查询最近 48 条和全部 ID", iterations: 50) { _ in
        let ids = try storage.ids()
        _ = try storage.rows(ids.prefix(48))
    }
    for term in ["project","9999","尾部匹配","project 7829 notes","不存在的词"] {
        try measure("搜索「\(term)」", iterations: 20) { _ in
            let ids = try storage.ids(Filter(text: term))
            _ = try storage.rows(ids.prefix(48))
        }
    }
    try measure("收藏过滤", iterations: 50) { _ in
        _ = try storage.ids(Filter(starred: true))
    }
    try measure("读回长文", iterations: 10) { _ in _ = try storage.body(longID) }
    let all = try storage.ids()
    try measure("翻页", iterations: 150) { i in
        _ = try storage.rows(all[(i*48)..<(i*48+48)])
    }
    try measure("收藏状态切换", iterations: 100) { i in try storage.setStarred(longID, i%2 == 0) }
    try measure("重复复制", iterations: 50) { _ in
        _ = try storage.save(PreparedClip(.text("新增记录"), source: input)!, retention: retention)
    }
}

private func waitFast(_ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(6)
    while !condition() && Date() < deadline {
        _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.00025))
    }
    return condition()
}

func benchmarkPanel(file: URL) throws {
    print("AppKit 交互基准")
    let db = try History(file: file)
    let original = URL(fileURLWithPath: "/System/Library/Desktop Pictures/Sonoma.heic")
    let source = (try? Data(contentsOf: original)) ?? sampleImage()
    let image = Picture.scaled(source, maxPixels: 3968)!
    let bitmap = NSBitmapImageRep(cgImage: image)
    let tiff = bitmap.representation(using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.none.rawValue])!
    let photo = ClipBody.image(tiff, type: "public.tiff")
    var tooLarge = tiff
    tooLarge.append(Data(count: max(0, ClipBody.maxItemBytes - tiff.count + 1)))
    check(PreparedClip(.image(tooLarge, type: "public.tiff"), source: input) == nil, "超 64 MB 的图片不进入历史")
    tooLarge = Data()
    let limits = Retention(count: 10000, days: 0)
    guard let prepared = PreparedClip(photo, source: input) else {
        throw HistoryFailure(message: "大图样本未能载入，图像字节数为 \(tiff.count)")
    }
    print("图片 \(prepared.detail) · \(prepared.size) B / preview \(prepared.preview?.count ?? 0) B")
    measure("预处理大图", iterations: 4) { _ in
        _ = autoreleasepool { PreparedClip(photo, source: input) }
    }
    let photoID = try db.save(prepared, retention: limits)
    let largeID = try db.ids(Filter(text: "尾部匹配")).first!
    let oneLine = String(repeating: "ThisIsAnUnbrokenLine", count: 200_000)
    let lineID = try db.save(PreparedClip(.text(oneLine), source: input, date: Date().addingTimeInterval(-3600))!, retention: limits)
    let count = try db.ids().count
    let board = NSPasteboard.withUniqueName()
    let suite = "com.lineknit.Talic.Measure"
    let defaults = UserDefaults(suiteName: suite)!
    defer { board.releaseGlobally(); defaults.removePersistentDomain(forName: suite) }
    let prefs = Preferences(defaults)
    prefs.preview = true
    let library = try Library(file: file)
    let browser = Browser(library: library, prefs: prefs, monitor: ClipboardMonitor(board: board))
    let view = browser.view
    let list = view.list
    let preview = view.preview
    browser.panel.alphaValue = 0
    browser.panel.ignoresMouseEvents = true
    var slowest: Double = 0
    var previous = DispatchTime.now().uptimeNanoseconds
    let sample = Timer(timeInterval: 0.002, repeats: true) { _ in
        let now = DispatchTime.now().uptimeNanoseconds
        slowest = max(slowest, Double(now-previous)/1_000_000)
        previous = now
    }
    RunLoop.main.add(sample, forMode: .common)
    defer { sample.invalidate() }
    func mark(_ text: String) {
        let now = DispatchTime.now().uptimeNanoseconds
        slowest = max(slowest, Double(now-previous)/1_000_000)
        pump(0.005)
        print("  \(text) 主线程定时器最大间隔 " + String(format: "%.2f ms", slowest))
        previous = DispatchTime.now().uptimeNanoseconds
        slowest = 0
    }
    func display() {
        browser.surface.layoutSubtreeIfNeeded()
        browser.surface.displayIfNeeded()
    }
    func openPanel() {
        browser.show(from: nil)
        check(waitFast { list.ready && list.current?.id == photoID }, "历史就绪")
        display()
    }
    measure("首次展示（窗口已构造）", iterations: 1) { _ in openPanel() }
    browser.dismiss()
    pump(0.04)
    mark("首次展示及收起")
    let opening = measure("再次打开到列表就绪", iterations: 20, between: { i in
        if i < 19 { browser.dismiss(); pump(0.025) }
    }) { _ in openPanel() }
    check(opening[1] < 150, "列表可交互")
    mark("大量历史反复开关")
    let rest: (Int) -> Void = { _ in pump(0.016) }
    print("  共 \(count) 条，加载 \(list.preparedRowCount) 条元信息，屏幕 \(list.visibleRowCount) 行，实际创建 \(list.materializedRowCount) 行")
    check(list.preparedRowCount <= 96 && list.materializedRowCount < 24, "只实例化少量可见行")
    check(waitFast { preview.value != nil }, "大图出图")
    mark("大图首次显示")
    let longIndex = list.ids.firstIndex(of: largeID)!
    let normalIndex = 8
    print("  选择长文所在行 \(longIndex)，普通文本起始行 \(normalIndex)")
    check(list.ids.indices.contains(normalIndex + 59 * 155), "覆盖滚动范围")
    measure("方向切换普通文本", iterations: 40, between: rest) { i in
        let row = normalIndex+i
        list.select(row)
        check(waitFast { list.selectedIndex == row && preview.value != nil && preview.item?.id == list.ids[row] }, "文本预览同步")
        display()
    }
    mark("切换文本")
    measure("大幅滚动选中", iterations: 60, between: rest) { i in
        let row = normalIndex + i * 155
        list.select(row)
        check(waitFast { list.selectedIndex == row && list.current != nil && preview.value != nil && preview.item?.id == list.ids[row] }, "翻页跳转")
        display()
    }
    print("  已加载元数据 \(list.preparedRowCount)，实际创建 \(list.materializedRowCount) 行")
    mark("翻页")
    measure("快速跳到原图", iterations: 5, between: rest) { _ in
        list.select(normalIndex)
        list.select(0)
        check(waitFast { preview.value != nil && preview.item?.id == photoID }, "切换大图")
        display()
    }
    mark("大图")
    measure("切至近 4MB 文本", iterations: 8, between: rest) { _ in
        list.select(normalIndex)
        list.select(longIndex)
        check(waitFast { preview.value != nil && preview.item?.id == largeID }, "切换长文")
        display()
    }
    mark("长文")
    measure("长文展开并收起", iterations: 3, between: rest) { _ in
        browser.toggleZoom()
        check(waitFast { preview.value != nil && view.zoomed }, "展开长文")
        display()
        browser.toggleZoom()
        check(waitFast { preview.value != nil && !view.zoomed }, "收起长文")
        display()
    }
    mark("长文展开")
    list.select(list.ids.firstIndex(of: lineID)!)
    check(waitFast { preview.item?.id == lineID && preview.value != nil }, "无换行长文可预览")
    measure("4MB 单行文本展开", iterations: 1) { _ in
        browser.toggleZoom()
        check(waitFast { preview.value != nil && view.zoomed }, "无换行长文展开")
        display()
        let v = preview.text.textView
        v.layoutManager?.ensureLayout(forBoundingRect: v.visibleRect, in: v.textContainer!)
    }
    browser.toggleZoom()
    mark("超长单行文字")
    view.setQuery("尾部匹配")
    check(waitFast { list.ready && list.current?.id == largeID && preview.value != nil }, "长文检索结果")
    check(preview.text.textView.string.contains("尾部匹配"), "长文预览定位在命中位置")
    mark("长文末尾匹配")
    measure("搜索输入至有结果", iterations: 15, between: rest) { i in
        let text = "Project #\(7410+i)"
        view.setQuery(text)
        check(waitFast { list.ready && list.ids.count == 1 && list.current?.title.hasPrefix(text) == true }, "输入有结果")
        display()
    }
    mark("检索")
    browser.resetFilter()
    check(waitFast { list.ready && list.ids.count == count }, "清除查询")
    measure("紧凑和双列切换", iterations: 10, between: rest) { _ in browser.toggleLayout(); display() }
    mark("预览开关")
    let before = board.changeCount
    measure("回车写回大图", iterations: 1) { _ in
        browser.use([photoID], copyOnly: true)
        check(waitFast { !browser.panel.isVisible }, "图片写回")
    }
    mark("大图写回")
    check(board.changeCount != before && board.data(forType: .tiff) == tiff, "大图原始内容一致")
    browser.dismiss()
    library.finish()
}
