import AppKit
import Carbon.HIToolbox

func testPasteIntroduction() throws {
    print("初次使用、升级和辅助功能授权")
    let suite = "com.lineknit.Talic.PasteIntroduction.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    let board = NSPasteboard.withUniqueName()
    let originalMenu = NSApp.mainMenu
    defer {
        NSApp.mainMenu = originalMenu
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
    }
    var trusted = false
    var prompts = 0
    var opened = 0
    var canOpen = true
    let access = PasteAccess(authorized: { trusted }, prompt: { prompts += 1 }, openSettings: {
        opened += 1
        return canOpen
    })
    func session(_ test: (App, Browser, Preferences) throws -> Void) throws {
        let prefs = Preferences(defaults)
        prefs.shortcut = Shortcut(key: 31, flags: UInt32(cmdKey | optionKey | controlKey | shiftKey))
        prefs.screenshotShortcut = nil
        let app = App(prefs: prefs, library: try Library(file: nil), board: board, pasteAccess: access)
        let browser = app.prepareBrowser()
        browser.panel.alphaValue = 0
        browser.panel.ignoresMouseEvents = true
        app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        defer {
            browser.dismiss()
            app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        }
        try test(app, browser, prefs)
    }
    func captions(_ view: NSView) -> [String] {
        view.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }.map(\.stringValue)
    }
    func checkWelcome(_ browser: Browser) {
        let welcome = browser.welcome
        welcome.layoutSubtreeIfNeeded()
        check(welcome.start.title == (Localization.isChinese ? "开始使用" : "Get Started"), "欢迎页主按钮")
        check(!captions(welcome).contains { $0.contains("辅助功能") || $0.contains("Accessibility") }, "欢迎页不显示权限说明")
        check(captions(welcome).contains(tr("welcome.local")), "本机保存说明")
        let labels = welcome.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }
        check(labels.allSatisfy { welcome.bounds.contains($0.frame) && $0.frame.width >= $0.intrinsicContentSize.width },
              "欢迎页文案不截断")
    }

    try session { app, browser, prefs in
        check(!prefs.enabled && !browser.monitor.isRunning && browser.showsWelcome, "欢迎页不提前记录")
        checkWelcome(browser)
        browser.welcome.close.tap?()
        check(!prefs.didOfferPasteAccess && !prefs.enabled && prompts == 0, "关闭欢迎页不弹权限请求")
        app.show()
        browser.welcome.start.tap?()
        check(prefs.enabled && browser.monitor.isRunning && !browser.panel.isVisible, "开始使用后记录并收起欢迎页")
        check(prompts == 1 && opened == 0 && prefs.didOfferPasteAccess, "点击后只请求一次系统弹窗")
        browser.welcome.start.tap?()
        app.show()
        check(!browser.showsWelcome && browser.panel.isVisible && prompts == 1, "未授权仍可查看历史")
        browser.onPause?()
        browser.onPause?()
        check(prompts == 1 && !prefs.paused, "暂停恢复不重复请求")
    }
    try session { _, browser, prefs in
        check(prefs.didOfferPasteAccess && !browser.panel.isVisible && prompts == 1, "跳过后重启不再提示")
        let settings = Settings(prefs: prefs, pasteAccess: access)
        let general = settings.page[.general]
        let grant = general.subviews.compactMap { $0 as? ActionButton }.first { $0.title == tr("settings.allow") }
        check(grant?.isHidden == false, "未授权时仍可主动授权")
        try snapshot(settings.page, "settings-permission")
        grant?.tap?()
        check(opened == 1 && prompts == 1, "再次授权直达系统设置")
        canOpen = false
        grant?.tap?()
        check(opened == 2 && prompts == 2, "系统设置无法打开时使用原生提示")
        trusted = true
        settings.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        check(grant?.isHidden == true && captions(general).contains(tr("settings.granted")), "回到设置自动识别授权")
    }
    defaults.removePersistentDomain(forName: suite)
    try session { _, browser, prefs in
        checkWelcome(browser)
        let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: browser.panel.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36)!
        check(browser.key(enter) && prefs.enabled && !browser.showsWelcome && browser.panel.isVisible,
              "已有权限时欢迎页按回车直接开始")
        check(prompts == 2 && opened == 2 && prefs.didOfferPasteAccess, "已授权不会请求权限")
    }
    trusted = false
    try session { _, _, _ in check(prompts == 2, "主动撤销权限后不自动重复请求") }
    defaults.removePersistentDomain(forName: suite)
    let old = Preferences(defaults)
    old.enabled = true
    old.paused = true
    try session { app, browser, prefs in
        check(!prefs.didOfferPasteAccess && prefs.paused && prompts == 2, "暂停的旧版用户不受打扰")
        // 从透明面板恢复，避免在用户桌面弹出独立提示。
        app.show()
        browser.view.resume.tap?()
        check(prompts == 3 && !prefs.paused && prefs.didOfferPasteAccess, "恢复记录时为老用户补一次引导")
        check(browser.view.message == tr("panel.resumed") && browser.panel.alphaValue == 0, "恢复记录提示只在透明测试面板中显示")
    }
    defaults.removePersistentDomain(forName: suite)
    old.enabled = true
    try session { _, browser, prefs in
        check(prompts == 4 && prefs.didOfferPasteAccess && browser.monitor.isRunning, "已启用的旧版升级时补一次引导")
        check(!browser.panel.isVisible && opened == 2, "不打开历史或重复跳转")
    }
    try session { _, _, _ in check(prompts == 4, "下次启动不再重复引导") }
}
