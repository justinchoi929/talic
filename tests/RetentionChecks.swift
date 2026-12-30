import AppKit

func testRetention() throws {
    print("到期预估、保护最近记录和清理确认")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let day: TimeInterval = 86400
    let unlimited = Retention(days: 0)
    let one = Retention(days: 1)
    let protected = Retention(days: 1, keepRecent: true)
    let db = try History(file: nil)
    @discardableResult
    func put(_ value: String, age: TimeInterval, star: Bool = false) throws -> ClipID {
        let clip = PreparedClip(.text(value), source: input, date: now.addingTimeInterval(-age))!
        return try db.save(clip, retention: unlimited, starred: star)
    }
    let star1 = try put("很久以前的收藏", age: 300 * day, star: true)
    let star2 = try put("今天收藏", age: 10, star: true)
    var ordinary = [ClipID]()
    for i in 0..<55 { ordinary.append(try put("记录 \(i)", age: 2 * day)) }
    let edge = try put("正好一天", age: day)
    let current = try put("刚复制", age: 0)
    let all = try db.ids()
    try check(db.expiredCount(unlimited, now: now) == 0, "不限时间时不预估删除")
    try check(db.expiredCount(one, now: now) == 55, "正好一天的内容尚未过期")
    try check(db.expiredCount(one, now: now.addingTimeInterval(1)) == 56, "超过一天才到期")
    try check(db.expiredCount(protected, now: now) == 7, "保护 50 条时收藏不占名额")
    try check(db.ids() == all, "预估不更改历史")
    try check(put("记录 0", age: 1) == ordinary[0], "再次复制保留原标识")
    try check(db.expiredCount(one, now: now) == 54, "重复复制从新时间计算")
    try check(db.removeExpired(protected, now: now) == 7, "按相同条件清理和预估数量一致")
    let kept = try db.ids()
    check(kept.count == 52 && [star1, star2, edge, current, ordinary[0]].allSatisfy(kept.contains), "最近 50 条加所有收藏")
    check(!kept.contains(ordinary[7]) && kept.contains(ordinary[8]), "同一时间的记录以较新的 ID 优先")
    try check(db.expiredCount(protected, now: now.addingTimeInterval(100*day)) == 0, "不足或等于 50 条时没有可过期记录")
    try db.prune(Retention(count: 3, days: 1, keepRecent: true), now: now)
    try check(db.ids().count == 5, "时间保护不绕过数量限制")
    try db.prune(Retention(days: 1, bytes: 1, keepRecent: true), now: now)
    try check(db.ids() == [star2, star1], "时间保护不绕过容量限制，收藏独立")
    check(one.mayRemoveRecords(comparedTo: protected) && protected.mayRemoveRecords(comparedTo: unlimited), "减少保护或缩短时长需要检查")
    check(!protected.mayRemoveRecords(comparedTo: one) && !unlimited.mayRemoveRecords(comparedTo: one), "延长或增加保护不会误清理")
    try testRetentionSettings()
}

private func testRetentionSettings() throws {
    let suite = "com.lineknit.Talic.Retention.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let prefs = Preferences(defaults)
    check(prefs.retention == Retention(), "默认仍保留 30 天，不自动启用 50 条保护")
    let db = try History(file: nil)
    let oldDate = Date(timeIntervalSinceNow: -4 * 86400)
    for i in 0..<54 {
        try db.save(PreparedClip(.text("设置样本 \(i)"), source: input, date: oldDate)!,
                    retention: Retention(days: 0), starred: i == 53)
    }
    let settings = Settings(prefs: prefs)
    let page = settings.page
    var loads = 0
    settings.onReadStorage = { completion in
        loads += 1
        if let summary = try? db.storageSummary() { completion(summary) }
    }
    check(loads == 0, "通用页不读取存储信息")
    settings.select(.storage)
    let storage = page[.storage]
    try check(db.storageSummary().count == 54 && db.storageSummary().starred == 1 &&
              db.storageSummary().bytes > 0 && loads == 1, "进入存储页读取记录数、收藏数和原始大小")
    try snapshot(page, "settings-storage")
    guard let window = page.window,
          let keep = storage.subviews.compactMap({ $0 as? NSSwitch }).first(where: {
              $0.accessibilityLabel()?.contains("50") == true
          }) else { check(false, "有保护最近记录的开关"); return }
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    defer { window.orderOut(nil) }
    let titles = Localization.isChinese
        ? ["1 天", "3 天", "7 天", "15 天", "30 天", "60 天", "90 天", "不限"]
        : ["1 day", "3 days", "7 days", "15 days", "30 days", "60 days", "90 days", "Always"]
    let choices = storage.subviews.compactMap { $0 as? ActionButton }.filter { titles.contains($0.title) }
    guard choices.map(\.title) == titles else { check(false, "保留时长包含所有选项"); return }
    check(choices.filter { $0.style == .accent }.map(\.title) == [titles[4]], "只高亮当前选择")
    check(zip(choices,choices.dropFirst()).allSatisfy { $0.frame.maxX < $1.frame.minX }, "各时长按钮不重叠")
    check(choices.allSatisfy { storage.bounds.contains($0.frame) && textWidth($0.title, uiFont($0.pointSize, .semibold)) < $0.frame.width }, "所有选项可完整显示")
    var count: Int?
    var applied = 0
    settings.onEstimateCleanup = { policy, completion in
        count = try? db.expiredCount(policy)
        completion(count)
    }
    settings.onChange = {
        applied += 1
        do { try db.prune(prefs.retention) }
        catch { check(false, "设置清理失败") }
    }
    func protect(_ value: Bool) {
        keep.state = value ? .on : .off
        _ = keep.sendAction(keep.action, to: keep.target)
    }
    func respond(_ code: NSApplication.ModalResponse, expectsAnother: Bool = false) {
        guard let sheet = window.attachedSheet else { check(false, "应先出现清理确认"); return }
        window.endSheet(sheet, returnCode: code)
        check(waitFor {
            if expectsAnother { return window.attachedSheet != nil && window.attachedSheet !== sheet }
            return window.attachedSheet == nil && choices[0].isEnabled
        }, "确认后状态更新")
        pump(0.03)
    }
    choices[7].tap?()
    check(prefs.retention.days == 0 && !keep.isEnabled && applied == 1, "不限时关闭无效的保护开关")
    choices[5].tap?()
    check(prefs.retention.days == 60 && count == 0 && window.attachedSheet == nil, "无到期记录时直接切换")
    protect(true)
    check(Preferences(defaults).retention.keepRecent && keep.state == .on, "最近记录保护偏好持久化")
    choices[0].tap?()
    check(prefs.retention.days == 60 && count == 3 && window.attachedSheet != nil, "确认前不修改时长并给出清理条数")
    respond(.alertFirstButtonReturn)
    try check(db.ids().count == 54 && prefs.retention.days == 60, "取消时保留原设置和全部记录")
    choices[0].tap?()
    let new = try db.save(PreparedClip(.text("确认框期间的新内容"), source: input)!, retention: prefs.retention)
    respond(.alertSecondButtonReturn, expectsAnother: true)
    try check(db.ids().count == 55 && count == 4 && prefs.retention.days == 60, "预计清理数量增加时重新征求确认")
    respond(.alertFirstButtonReturn)
    try db.delete(new)
    choices[0].tap?()
    respond(.alertSecondButtonReturn)
    try check(db.ids().count == 51 && prefs.retention.days == 1 && prefs.retention.keepRecent, "确认后保留最近 50 条及 1 条收藏")
    try snapshot(page, "retention")
    page.window?.appearance = NSAppearance(named: .darkAqua)
    try snapshot(page, "retention-dark")
    protect(false)
    check(count == 50 && window.attachedSheet != nil, "关闭保护开关前也会检查影响")
    respond(.alertFirstButtonReturn)
    try check(db.ids().count == 51 && prefs.retention.keepRecent && keep.state == .on, "取消关闭保护不删除记录")
    settings.onEstimateCleanup = { _, completion in completion(nil) }
    protect(false)
    check(prefs.retention.keepRecent && keep.isEnabled, "预估失败时保持原值并允许重试")
    var pending: ((Int?) -> Void)?
    settings.onEstimateCleanup = { _, completion in pending = completion }
    protect(false)
    settings.close()
    pending?(0)
    check(prefs.retention.keepRecent, "关窗后丢弃延迟到达的清理结果")
}
