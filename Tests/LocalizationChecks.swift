import AppKit

// 两个语言环境均用 macOS 自身的资源查找路径，避免测试在缺少翻译时仍然通过。
func testLocalizations() throws {
    let zh = Localization.isChinese
    print("本地化", Bundle.main.preferredLocalizations)
    if let index = arguments.firstIndex(of: "-AppleLanguages"), index + 1 < arguments.count {
        check(zh == arguments[index + 1].contains("zh-Hans"), "使用指定的应用语言")
    }
    let root = URL(fileURLWithPath: "Resources", isDirectory: true)
    func table(_ language: String, _ name: String) throws -> [String: String] {
        let path = root.appendingPathComponent("\(language).lproj/\(name).strings")
        let contents = try PropertyListSerialization.propertyList(from: Data(contentsOf: path), format: nil)
        return contents as! [String: String]
    }
    let pattern = try NSRegularExpression(pattern: "%(?:@|ld|%)")
    func tokens(_ text: String) -> [String] {
        let value = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: value.length)).map { value.substring(with: $0.range) }
    }
    for name in ["Localizable", "InfoPlist"] {
        let english = try table("en", name)
        let chinese = try table("zh-Hans", name)
        check(!english.isEmpty && Set(english.keys) == Set(chinese.keys), "\(name) 两种语言键名一致")
        let incorrect = english.keys.filter {
            let en = english[$0]!, cn = chinese[$0] ?? ""
            return en.isEmpty || cn.isEmpty || tokens(en) != tokens(cn) ||
                en.range(of: "\\p{Han}", options: .regularExpression) != nil ||
                Bundle.main.localizedString(forKey: $0, value: nil, table: name) != (zh ? cn : en)
        }
        check(incorrect.isEmpty, "\(name) 占位符和实际载入的语言一致 \(incorrect.sorted())")
    }
    check(ClipKind.allCases.map(\.name) == (zh ? ["文本","图片","链接","文件","代码","颜色"]
          : ["Text","Image","Link","File","Code","Color"]), "类型筛选")
    check(Origin.unknown.displayName == (zh ? "剪贴板" : "Clipboard"), "未知来源按当前语言显示")
    check(tr("action.pasteTo", "A&B 100%") == (zh ? "粘贴到A&B 100%" : "Paste into A&B 100%"), "应用名原样插入")
    check(tr("update.progress", 30) == (zh ? "已下载 30% · 点击取消" : "30% downloaded · Click to cancel"), "进度百分号")
    check(UpdateError.network.localizedDescription == (zh ? "暂时无法连接更新源" : "Can’t reach the update server"), "更新失败原因")
    let now = Date()
    check(now.age(at: now) == (zh ? "刚刚" : "Just now"), "刚刚")
    check(now.age(at: now.addingTimeInterval(86400)) == (zh ? "1 天前" : "1 day ago"), "一天前")
    check(now.age(at: now.addingTimeInterval(172800)) == (zh ? "2 天前" : "2 days ago"), "两天前")
    check(now.shortStamp.hasPrefix(zh ? "今天 " : "Today, "), "今天的时间")
    check(tr("storage.deleteOne", 1) == (zh ? "清理 1 条过期记录？" : "Delete 1 expired clip?"), "清理一条")
    check(tr("storage.deleteMany", 24) == (zh ? "清理 24 条过期记录？" : "Delete 24 expired clips?"), "清理多条")

    let db = try History(file: nil)
    func add(_ body: ClipBody) throws -> Clip {
        let id = try db.save(PreparedClip(body, source: .unknown)!, retention: Retention())
        return try db.rows([id][...])[id]!
    }
    let letter = try add(.text("🦊"))
    check(letter.displayDetail == (zh ? "1 个字符" : "1 character"), "字符单数")
    let code = try add(.text("let x = 1\nlet y = 2"))
    check(code.displayDetail == (zh ? "2 行" : "2 lines"), "行数")
    let paths = ["/tmp/例子 等 3 项", "/tmp/b", "/tmp/c"]
    let files = try add(.files(paths))
    check(files.displayTitle == (zh ? "例子 等 3 项 等 3 项" : "例子 等 3 项 + 2 more")
          && files.displayDetail == (zh ? "3 个项目" : "3 items"), "多文件名只翻译自动生成部分")
    try check(db.body(files.id) == .files(paths), "原始路径不变")
    let single = try add(.files(["/tmp/例子 等 3 项"]))
    check(single.displayTitle == "例子 等 3 项" && single.displayDetail == "/tmp", "单个文件名不改写")
    let raw = "PNG 图片 · 200 × 200"
    let userText = try add(.text(raw))
    check(userText.displayTitle == raw, "复制的文字不翻译")
    let data = sampleImage()
    let image = try add(.image(data, type: "public.png"))
    check(image.displayTitle == "PNG " + (zh ? "图片" : "image") + " · " + image.detail, "旧格式图片标题")
    try check(db.body(image.id) == .image(data, type: "public.png"), "原图字节不变")
    for word in ["image", "图片"] {
        try check(db.ids(Filter(text: word, kind: .image)) == [image.id], "按中英类型检索 " + word)
    }
    let longText = String(repeating: "one two three ", count: 8500) + "needle-97"
    let long = try add(.text(longText))
    for word in ["text", "文本"] {
        try check(db.ids(Filter(text: word + " needle-97")) == [long.id], "跨语言匹配长文末尾 " + word)
        try check(db.ids(Filter(text: word + " nothing-97")).isEmpty, "类型命中仍检查全文")
    }
}
