import AppKit
import Carbon.HIToolbox

func testShortcutSettings() throws {
    print("快捷键录入和设置入口")
    let domain = "com.lineknit.Talic.ActivationTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let preferences = Preferences(defaults)
    let expected = Shortcut(key: UInt32(kVK_ANSI_Semicolon), flags: UInt32(cmdKey))
    check(preferences.shortcut == expected && preferences.shortcut.title == "⌘;", "默认使用 Command 加分号")
    func pressed(_ key: Int, _ text: String, _ flags: NSEvent.ModifierFlags = .command) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1,
                         windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
                         isARepeat: false, keyCode: UInt16(key))!
    }
    check(Shortcut.from(pressed(kVK_ANSI_Semicolon, ";")) == expected, "录入 Command 加分号")
    check(Shortcut.from(pressed(kVK_ANSI_Semicolon, "；")) == expected, "中文标点使用同一物理键")
    check(Shortcut.from(pressed(kVK_ANSI_Semicolon, ";", [])) == nil, "单独按分号仍然输入标点")
    for (code, key) in [(kVK_ANSI_C, "c"), (kVK_ANSI_V, "v"), (kVK_ANSI_X, "x"), (kVK_ANSI_Q, "q")] {
        check(Shortcut.from(pressed(code, key)) == nil, "常用 Command 组合不覆盖 \(key)")
    }
    let settings = Settings(prefs: preferences)
    settings.page.layoutSubtreeIfNeeded()
    let navigation = settings.page.subviews.compactMap { $0 as? ActionButton }
    check(navigation.map(\.title) == (Localization.isChinese ? ["通用", "快捷键", "截图与录屏", "存储", "隐私"] : ["General", "Shortcuts", "Screen Capture", "Storage", "Privacy"]), "设置按实际功能分组")
    check(settings.page.current == .general && !settings.page[.general].isHidden, "默认打开通用")
    let switches = settings.page[.general].subviews.compactMap { $0 as? NSSwitch }
    check(switches.compactMap { $0.accessibilityLabel() }.sorted() == [tr("settings.login"), tr("settings.preview")].sorted(),
          "快速粘贴没有独立开关")
    try snapshot(settings.page, "settings")
    for section in SettingsSection.allCases {
        navigation.first { $0.title == section.title }?.tap?()
        check(settings.page.current == section && SettingsSection.allCases.filter { !settings.page[$0].isHidden } == [section],
              "侧边栏正确切换到" + section.title)
        let views = settings.page[section].subviews
        check(views.allSatisfy { settings.page[section].bounds.contains($0.frame) }, "控件不超出" + section.title)
        check(!views.compactMap { $0 as? NSButton }.contains { $0.title.contains(Localization.isChinese ? "更新" : "Update") }, "设置不提供更新入口")
    }
    preferences.excluded = ["com.apple.Safari", "com.apple.Notes"]
    settings.reload()
    try snapshot(settings.page, "settings-privacy")
    if let ignored = settings.page[.privacy].subviews.compactMap({ $0 as? NSScrollView }).first?.documentView,
       let remove = ignored.subviews.compactMap({ $0 as? ActionButton }).first {
        remove.tap?()
        check(preferences.excluded.count == 1, "可以直接从隐私页移除忽略项")
    } else { check(false, "隐私页显示忽略列表") }
    settings.select(.shortcuts)
    let controls = settings.page[.shortcuts].subviews.compactMap { $0 as? NSButton }
    guard let shortcut = controls.compactMap({ $0 as? ActionButton }).first(where: { $0.title.contains(";") }) else {
        check(false, "设置中可录入组合键")
        return
    }
    check(controls.filter { $0.frame.intersects(shortcut.frame.insetBy(dx: -280, dy: 0)) }.count == 1,
          "打开剪贴板一行只保留自定义组合键")
    check(!controls.contains(where: { $0.title.contains(Localization.isChinese ? "更新" : "Update") }), "设置不提供更新按钮")
    try snapshot(settings.page, "settings-shortcuts")
    shortcut.performClick(nil)
    settings.select(.general)
    check(!settings.recording, "离开快捷键页退出录制")
    settings.select(.shortcuts)
    let custom = Shortcut(key: UInt32(kVK_ANSI_V), flags: UInt32(controlKey | shiftKey))
    preferences.shortcut = custom
    check(Preferences(defaults).shortcut == custom, "保留用户明确录入的组合")
    settings.onSetShortcut = { $0 == expected }
    shortcut.performClick(nil)
    settings.page.window?.sendEvent(pressed(kVK_ANSI_Semicolon, "；"))
    check(!settings.recording && Preferences(defaults).shortcut == expected, "设置可从其他组合改回 ⌘;")
    let welcome = WelcomeView(frame: .init(origin: .zero, size: WelcomeView.size))
    welcome.configure(openMethod: .keys(.standard))
    try snapshot(welcome, "welcome-keys")
    for flags in [cmdKey, optionKey | cmdKey, controlKey | optionKey | cmdKey, controlKey | optionKey | shiftKey | cmdKey] {
        let shortcut = Shortcut(key: UInt32(kVK_Space), flags: UInt32(flags))
        welcome.configure(openMethod: .keys(shortcut))
        let caption = welcome.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == tr("shortcut.open") }
        check(caption.map { $0.frame.width >= $0.intrinsicContentSize.width && $0.frame.maxX < welcome.bounds.maxX - 8 } == true,
              "自定义快捷键旁完整显示打开剪贴板")
    }
    try snapshot(welcome, "welcome-custom")
    welcome.configure(openMethod: .menu)
    try snapshot(welcome, "welcome-menu")
}
