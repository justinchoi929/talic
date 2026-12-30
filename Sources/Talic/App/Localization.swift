import Foundation

// 让系统选择应用语言。只有应用自己的文案进入字符串表，剪贴板内容始终按原文处理。
func tr(_ key: String, _ arguments: CVarArg...) -> String {
    let value = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
    return arguments.isEmpty ? value : String(format: value, arguments: arguments)
}

enum Localization {
    static let isChinese = Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true

    static func days(_ count: Int) -> String {
        tr(count == 1 ? "storage.day" : "storage.days", count)
    }
}
