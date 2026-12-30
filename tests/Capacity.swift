import Foundation

// 单独运行，短时间内会写入约 1 GiB 的测试原文和检索数据。
func benchmarkCapacity(file: URL) throws {
    print("接近原始内容容量上限的长文本检索")
    let db = try History(file: file)
    let source = Origin(name: "测试", bundle: "app.local")
    let line = "Guide to the natural landscape of California. 来自海岸的风，穿过一片松林…\n"
    let base = String(repeating: line, count: (ClipBody.maxTextBytes - 4096) / line.utf8.count)
    let limits = Retention()
    for i in 0..<128 {
        try autoreleasepool {
            let text = base + "\n最后的字段 \(i)"
            guard let item = PreparedClip(.text(text), source: source) else {
                throw HistoryFailure(message: "未能创建长文样本")
            }
            try db.save(item, retention: limits)
        }
    }
    let ids = try db.ids()
    check(ids.count == 128, "容量测试记录数正确")
    guard let id = ids.first else { throw HistoryFailure(message: "未生成样本") }
    for (term, expected) in [("127",1), ("guide",128), ("松林",128), ("没有",0), ("测试",128), ("terrain",0)] {
        try measure("容量检索「\(term)」", iterations: 5) { _ in
            try check(db.ids(Filter(text: term)).count == expected, "容量检索命中数量正确")
        }
    }
    try measure("按来源匹配长文时读取预览", iterations: 5) { _ in
        try check(db.previewText(id, matching: "测试")?.firstPage == 0, "只按来源匹配从开头预览")
    }
}
