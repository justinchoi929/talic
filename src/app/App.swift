import AppKit

final class App: NSObject, NSApplicationDelegate {
    private let prefs: Preferences
    private let library: Library
    private let monitor: ClipboardMonitor
    private let pasteAccess: PasteAccess
    private let hotKey = GlobalShortcut()
    private let shotKey = GlobalShortcut(identifier: 2)
    private weak var openMenu: NSMenu?
    let selectionLookup = SelectionLookup()
    private(set) var selectionTranslation: SelectionTranslation?
    let screenshots: Screenshots
    let recorder = ScreenRecorder()
    private var quitAfterRecording = false
    private var status: NSStatusItem?
    private var browser: Browser?
    private var settings: Settings?
    private var suspended = false
    private var toast: Panel?
    private var toastDismissal: DispatchWorkItem?
    private var expirationTimer: Timer?

    init(prefs: Preferences, library: Library, board: NSPasteboard, pasteAccess: PasteAccess = PasteAccess(),
         shotAccess: ShotAccess = ShotAccess()) {
        self.prefs = prefs
        self.library = library
        self.pasteAccess = pasteAccess
        monitor = ClipboardMonitor(board: board)
        screenshots = Screenshots(prefs: prefs, monitor: monitor, access: shotAccess)
        super.init()
        screenshots.onError = { [weak self] message in self?.error(message) }
        screenshots.onRecord = { [weak self] target in
            guard let self else { return }
            self.dismissSelection()
            if self.browser?.panel.isVisible == true { self.browser?.dismiss() }
            self.recorder.start(target, shortcut: self.shotKey.current)
        }
        recorder.onError = screenshots.onError
        recorder.onChange = { [weak self] in
            guard let self else { return }
            self.updateStatus()
            self.refreshCamera()
            if self.quitAfterRecording && !self.recorder.isActive {
                NSApp.reply(toApplicationShouldTerminate: true)
            }
        }
        screenshots.onDismiss = { [weak self] in
            guard let self, !self.suspended, let browser = self.browser, browser.panel.isVisible else { return }
            // 截图期间切到其他应用时，不把焦点抢回旧面板。
            if let target = browser.target, !target.isActive && !NSApp.isActive { browser.dismiss() }
            else { browser.panel.makeKey() }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let edit = NSMenu(title: tr("menu.edit"))
        for (label, action, key) in [(tr("menu.cut"), #selector(NSText.cut(_:)), "x"), (tr("menu.copy"), #selector(NSText.copy(_:)), "c"),
                                     (tr("menu.paste"), #selector(NSText.paste(_:)), "v"), (tr("menu.selectAll"), #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: label, action: action, keyEquivalent: key)
        }
        let main = NSMenu()
        let appMenu = NSMenu()
        appMenu.command(tr("menu.settings"), key: ",") { [weak self] in self?.openSettings() }
        appMenu.command(tr("menu.quit"), key: "q") { NSApp.terminate(nil) }
        main.addItem(withTitle: "Talic", action: nil, keyEquivalent: "").submenu = appMenu
        main.addItem(withTitle: tr("menu.edit"), action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = main

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status?.button?.target = self
        status?.button?.action = #selector(statusClicked)
        status?.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        hotKey.onFire = { [weak self] in self?.useShortcut() }
        shotKey.onFire = { [weak self] in
            guard let self else { return }
            if self.recorder.isActive { self.recorder.stop() }
            else if self.screenshots.isActive { self.screenshots.cancel() }
            else { self.takeScreenshot(fromShortcut: true) }
        }
        _ = hotKey.set(prefs.shortcut)
        library.onError = { [weak self] error in self?.error(error.localizedDescription) }
        monitor.onClip = { [weak self] clip in self?.store(clip) }
        configure()

        let center = NSWorkspace.shared.notificationCenter
        for note in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(menuTracking(_:)), name: note, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(spaceChanged),
                           name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(foregroundChanged),
                           name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(applicationLaunching(_:)),
                           name: NSWorkspace.willLaunchApplicationNotification, object: nil)
        for note in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification] {
            center.addObserver(self, selector: #selector(sleep), name: note, object: nil)
        }
        for note in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.didWakeNotification] {
            center.addObserver(self, selector: #selector(wake), name: note, object: nil)
        }
        if !prefs.enabled {
            show()
        } else if !prefs.paused {
            // 旧版已开始记录的用户不会再经过欢迎页，首次升级时也引导一次。
            pasteAccess.request(prefs)
        }
    }

    private func configure() {
        monitor.excluded = prefs.excluded
        recorder.excluded = prefs.excluded
        if prefs.enabled, let shortcut = prefs.screenshotShortcut, shortcut != prefs.shortcut {
            _ = shotKey.set(shortcut)
        } else { shotKey.clear() }
        refreshCamera()
        if prefs.enabled && !prefs.paused && !suspended { monitor.start() }
        else { monitor.stop() }
        let limits = prefs.retention
        library.run { try $0.prune(limits) }
        expirationTimer?.invalidate()
        expirationTimer = nil
        if prefs.enabled && limits.days > 0 && !suspended {
            // 打开面板、写入和唤醒时都会立即清理。长时间没有操作时每小时检查一次。
            let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.library.run({ try $0.removeExpired(limits) }, then: { [weak self] count in
                    guard count > 0, let browser = self?.browser, browser.panel.isVisible, !browser.showsWelcome else { return }
                    browser.reload(keeping: browser.list.selection)
                })
            }
            timer.tolerance = 60
            RunLoop.main.add(timer, forMode: .default)
            expirationTimer = timer
        }
        browser?.view.openMethod = openMethod
        updateStatus()
    }

    private var openMethod: OpenMethod {
        return hotKey.current.map(OpenMethod.keys) ?? .menu
    }

    private func updateStatus() {
        if recorder.isActive, recorder.phase != .saving {
            let paused = recorder.phase == .paused
            let title = tr(paused ? "record.paused" : "record.active")
            status?.button?.image = symbol(paused ? "pause.circle" : "record.circle", size: 17,
                                           color: paused ? .systemOrange : .systemRed)
            status?.button?.toolTip = tr("menu.tip", title)
            status?.button?.setAccessibilityLabel(tr("menu.accessibility", title))
            return
        }
        let paused = prefs.enabled && prefs.paused
        let title = paused ? tr("menu.paused") : openMethod.title
        status?.button?.image = Artwork.menuIcon(paused: paused)
        status?.button?.toolTip = tr("menu.tip", title)
        status?.button?.setAccessibilityLabel(tr("menu.accessibility", title))
    }

    @objc private func statusClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            guard let status, let button = status.button else { return }
            status.menu = statusMenu()
            button.performClick(nil)
            status.menu = nil
        } else {
            toggle()
        }
    }

    private func refreshCamera() {
        guard let camera = browser?.view.camera else { return }
        let title = recorder.isActive ? tr(recorder.phase.canCancel ? "record.cancel" : "record.stop") : tr("record.section")
        let hint = title + (shotKey.current.map { "  " + $0.title } ?? "")
        camera.glyph = recorder.isActive ? "stop.circle" : "camera"
        camera.tint = recorder.isActive ? Ink.destructive : nil
        camera.isEnabled = recorder.phase != .finishing && recorder.phase != .saving
        camera.toolTip = hint
        camera.setAccessibilityLabel(hint)
    }

    @objc private func menuTracking(_ note: Notification) {
        guard let menu = note.object as? NSMenu else { return }
        if note.name == NSMenu.didBeginTrackingNotification {
            guard shotKey.current != nil, !screenshots.isActive,
                  browser?.panel.isVisible == true || selectionTranslation?.panel.isVisible == true ||
                  menu === status?.menu else { return }
            openMenu = menu
            shotKey.trackMenu(true)
        } else if menu === openMenu {
            shotKey.trackMenu(false)
            openMenu = nil
        }
    }

    func takeScreenshot(_ mode: ShotMode = .capture, delay: Int = 0, fromShortcut: Bool = false) {
        guard !suspended, prefs.enabled, settings?.recording != true, NSApp.modalWindow == nil else { return }
        if recorder.isActive { recorder.stop(); return }
        toast?.orderOut(nil)
        // 快捷键只带入正在看的浮窗，截图结束后仍可操作原来的译文或历史。
        let menu = fromShortcut ? openMenu : nil
        var windows = Set<CGWindowID>()
        if fromShortcut, let card = selectionTranslation, card.panel.isVisible {
            windows.insert(CGWindowID(card.panel.windowNumber))
        } else { dismissSelection() }
        if let browser, browser.panel.isVisible {
            if fromShortcut {
                browser.list.cancelPointer()
                windows.insert(CGWindowID(browser.panel.windowNumber))
            } else { browser.dismiss() }
        }
        if menu != nil {
            for window in NSApp.windows where window.isVisible && window.level == .popUpMenu {
                windows.insert(CGWindowID(window.windowNumber))
            }
        }
        screenshots.start(mode, delay: delay, including: windows, waitForDismissal: !fromShortcut) { [weak self, weak menu] in
            if let menu, self?.openMenu === menu { menu.cancelTrackingWithoutAnimation() }
        }
    }

    func statusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.command(tr("menu.open"), icon: "clipboard") { [weak self] in self?.show() }
        if prefs.enabled {
            if recorder.isActive {
                if recorder.phase.canPause {
                    let paused = recorder.phase == .paused
                    menu.command(tr(paused ? "record.resume" : "record.pause"), icon: paused ? "play" : "pause") {
                        [weak self] in self?.recorder.togglePause()
                    }
                }
                if recorder.phase != .saving && recorder.phase != .finishing {
                    menu.command(tr(recorder.phase.canCancel ? "record.cancel" : "record.stop"), icon: "stop.circle") {
                        [weak self] in self?.recorder.stop()
                    }
                }
            } else {
                addCaptureCommands(to: menu)
            }
            if screenshots.hasPins {
                menu.command(tr("shot.closePins"), icon: "pin.slash") { [weak self] in self?.screenshots.closePins() }
            }
            menu.divider()
            menu.command(prefs.paused ? tr("menu.resume") : tr("menu.pause"), icon: prefs.paused ? "play" : "pause") {
                [weak self] in self?.togglePause()
            }
        }
        menu.divider()
        menu.command(tr("menu.settings"), icon: "gearshape", key: ",") { [weak self] in self?.openSettings() }
        menu.command(tr("menu.quit"), key: "q") { NSApp.terminate(nil) }
        return menu
    }

    private func addCaptureCommands(to menu: NSMenu) {
        let shot = NSMenuItem(title: tr("shot.section"), action: nil, keyEquivalent: "")
        shot.image = NSImage(systemSymbolName: "camera", accessibilityDescription: nil)
        let actions = NSMenu()
        for mode in ShotMode.allCases where mode != .record {
            let keys = mode == .capture ? shotKey.current.map { "    " + $0.title } ?? "" : ""
            actions.command((mode == .capture ? tr("shot.pick") : mode.title) + keys, icon: mode.icon) { [weak self] in self?.takeScreenshot(mode) }
        }
        actions.divider()
        let timer = NSMenuItem(title: tr("shot.timer"), action: nil, keyEquivalent: "")
        timer.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
        let delays = NSMenu()
        for seconds in [3, 5, 10] {
            delays.command(tr("shot.after", seconds)) { [weak self] in self?.takeScreenshot(delay: seconds) }
        }
        timer.submenu = delays
        actions.addItem(timer)
        shot.submenu = actions
        menu.addItem(shot)
        menu.command(tr("record.menu"), icon: ShotMode.record.icon) { [weak self] in self?.takeScreenshot(.record) }
    }

    private func togglePause() {
        prefs.paused.toggle()
        configure()
        if !prefs.paused { pasteAccess.request(prefs) }
        let message = tr(prefs.paused ? "panel.paused" : "panel.resumed")
        if let browser, browser.panel.isVisible {
            browser.view.paused = prefs.paused
            browser.showMessage(message)
        } else {
            notify(message)
        }
    }

    // 只有全局快捷键根据选区分流。菜单栏始终能打开历史，方便用历史内容替换选区。
    func useShortcut() {
        guard !suspended, settings?.recording != true, NSApp.modalWindow == nil else { return }
        if selectionTranslation != nil || selectionLookup.pending {
            dismissSelection()
            return
        }
        guard prefs.enabled, browser?.panel.isVisible != true, !screenshots.isActive,
              let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier,
              SelectedText.canRead(bundle: bundle, excluded: prefs.excluded),
              pasteAccess.authorized(), let primary = NSScreen.screens.first else { toggle(); return }
        let mouse = NSEvent.mouseLocation
        let point = CGPoint(x: mouse.x, y: primary.frame.maxY-mouse.y)
        selectionLookup.start(app.processIdentifier, point: point) { [weak self] selected in
            guard let self, !app.isTerminated, NSWorkspace.shared.frontmostApplication == app else { return }
            guard let selected, !self.prefs.excluded.contains(bundle) else { self.show(); return }
            guard let engine = self.screenshots.translationEngine,
                  let anchor = TranslationAnchor.resolve(selected.bounds, mouse: mouse) else {
                self.screenshots.translateText(TranslationText.reflow(selected.text))
                return
            }
            self.presentSelection(selected.text, anchor: anchor, engine: engine)
        }
    }

    private func presentSelection(_ text: String, anchor: TranslationAnchor, engine: TranslationEngine) {
        toast?.orderOut(nil)
        let card = SelectionTranslation(text, anchor: anchor, engine: engine)
        card.captureShortcut = shotKey.current
        card.isCapturing = { [weak screenshots] in screenshots?.isActive == true }
        card.onDismiss = { [weak self] in self?.dismissSelection() }
        card.onClipboard = { [weak self] in self?.show() }
        card.onCopy = { [weak self] text in
            guard let self else { return }
            self.dismissSelection()
            if !self.monitor.putCapture(.text(text)) { self.error(tr("error.write")) }
        }
        selectionTranslation = card
        card.show()
    }

    private func dismissSelection() {
        selectionLookup.cancel()
        selectionTranslation?.dismiss()
        selectionTranslation = nil
    }

    @objc private func applicationLaunching(_ note: Notification) {
        guard recorder.isActive || screenshots.isScrolling,
              let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bundle = app.bundleIdentifier else { return }
        screenshots.applicationLaunching(bundle)
        recorder.applicationLaunching(bundle)
    }

    @objc private func foregroundChanged() {
        // 保存截图时系统会激活 Talic；切到其他应用时仍按原规则收起。
        if screenshots.isActive && NSApp.isActive { return }
        if selectionTranslation?.panel.attachedSheet == nil { dismissSelection() }
    }

    func toggle() {
        guard settings?.recording != true, NSApp.modalWindow == nil else { return }
        dismissSelection()
        if screenshots.isActive {
            screenshots.cancel()
            if browser?.panel.isVisible == true { return }
        }
        if let browser, browser.panel.isVisible { browser.dismiss() }
        else { show() }
    }

    func prepareBrowser() -> Browser {
        if let browser { return browser }
        let updater = Updater()
        updater.onRestart = { [weak self] in
            self?.monitor.synchronized { NSApp.terminate(nil) }
        }
        let browser = Browser(library: library, prefs: prefs, monitor: monitor, updater: updater)
        browser.onSettings = { [weak self] in self?.openSettings() }
        browser.isCapturing = { [weak self] in self?.screenshots.isActive == true }
        browser.onScreenshot = { [weak self] in self?.takeScreenshot() }
        browser.onImageAction = { [weak self] data, action in self?.screenshots.openImage(data, action: action) }
        browser.onTranslate = { [weak self] text in self?.screenshots.translateText(text) }
        browser.onStart = { [weak self] in
            guard let self, !self.prefs.enabled else { return }
            self.prefs.enabled = true
            self.prefs.paused = false
            self.configure()
            if self.pasteAccess.request(self.prefs) {
                // 系统弹窗异步出现，先收起浮窗，避免挡住系统设置或抢回焦点。
                self.browser?.dismiss()
            } else {
                self.show()
            }
        }
        browser.onPause = { [weak self] in self?.togglePause() }
        self.browser = browser
        refreshCamera()
        return browser
    }

    func show() {
        guard !suspended else { return }
        dismissSelection()
        if screenshots.isActive { screenshots.cancel() }
        let foreground = NSWorkspace.shared.frontmostApplication
        if prefs.enabled {
            let limits = prefs.retention
            library.run { try $0.removeExpired(limits) }
        }
        let browser = prepareBrowser()
        toast?.orderOut(nil)
        browser.view.openMethod = openMethod
        browser.show(from: monitor.board.name == .general ? foreground : nil, welcomeOnly: !prefs.enabled)
        if openMethod == .menu && prefs.enabled { browser.showMessage(tr("shortcut.conflict")) }
    }

    private func openSettings() {
        dismissSelection()
        if screenshots.isActive { screenshots.cancel() }
        if browser?.panel.isVisible == true { browser?.dismiss() }
        if settings == nil {
            let page = Settings(prefs: prefs, pasteAccess: pasteAccess, shotAccess: screenshots.access)
            page.onSetShortcut = { [weak self] key in
                guard let self, self.prefs.screenshotShortcut != key else { return false }
                return self.hotKey.set(key)
            }
            page.onSetShotKey = { [weak self] key in
                guard let self, self.prefs.shortcut != key else { return false }
                return self.shotKey.set(key)
            }
            page.shotKeyAvailable = { [weak self] in
                guard let self else { return false }
                return !self.prefs.enabled || self.shotKey.current == self.prefs.screenshotShortcut
            }
            page.onEstimateCleanup = { [weak self] limits, completion in
                self?.library.run({ try? $0.expiredCount(limits) }, then: completion)
            }
            page.onReadStorage = { [weak self] completion in
                self?.library.run({ try $0.storageSummary() }, then: completion)
            }
            page.onChange = { [weak self] in self?.configure() }
            page.onClear = { [weak self] all in
                guard let self else { return }
                let resume = self.monitor.isRunning
                self.monitor.stop()
                self.library.run({ try $0.clear(includingStars: all) }, then: { [weak self] in
                    self?.settings?.refreshStorage()
                    self?.settings?.report(all ? tr("storage.clearedAll") : tr("storage.cleared"))
                })
                if resume { self.monitor.start() }
            }
            page.onClose = { [weak self] in
                guard let self else { return }
                if !self.prefs.enabled { self.show() }
            }
            settings = page
        }
        settings?.show()
    }

    private func store(_ clip: PreparedClip) {
        let retention = prefs.retention
        library.run { try $0.save(clip, retention: retention) }
        guard let browser, browser.panel.isVisible, !browser.showsWelcome, !browser.waitingForCapture else { return }
        let keep = browser.list.selectedIndex > 0 || browser.view.zoomed ? browser.list.selection : nil
        browser.reload(keeping: keep)
    }

    private func error(_ message: String) {
        if let browser, browser.panel.isVisible {
            browser.view.loading = false
            browser.showMessage(message)
        }
        else if let settings, settings.isVisible { settings.report(message) }
        else { notify(message) }
    }

    private func notify(_ message: String) {
        let mouse = NSEvent.mouseLocation
        guard let frame = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame else { return }
        toastDismissal?.cancel()
        toast?.orderOut(nil)
        let width = min(470, textWidth(message, uiFont(13, .medium)) + 45)
        let panel = Panel(size: .init(width: width, height: 39))
        panel.ignoresMouseEvents = true
        let surface = Surface(frame: .init(x: 0, y: 0, width: width, height: 39))
        surface.corner = 14
        let caption = label(message, size: 13, weight: .medium)
        caption.frame = .init(x: 10, y: 10, width: width-20, height: 20)
        caption.alignment = .center
        surface.content.add(caption)
        panel.contentView = surface
        panel.setFrameOrigin(.init(x: round(frame.midX-width/2), y: frame.minY+58))
        panel.orderFrontRegardless()
        toast = panel
        let task = DispatchWorkItem { [weak self] in
            self?.toast?.orderOut(nil)
            self?.toast = nil
        }
        toastDismissal = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: task)
    }

    @objc private func screensChanged() {
        dismissSelection()
        if screenshots.isActive { screenshots.cancel() }
        recorder.screensChanged()
    }

    @objc private func spaceChanged() {
        dismissSelection()
        if screenshots.isScrolling { screenshots.cancel() }
    }

    @objc private func sleep() {
        suspended = true
        dismissSelection()
        screenshots.cancel()
        recorder.stop()
        screenshots.closePins()
        expirationTimer?.invalidate()
        monitor.stop()
        browser?.dismiss()
        toast?.orderOut(nil)
    }

    @objc private func wake() {
        suspended = false
        configure()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard recorder.isActive else { return .terminateNow }
        quitAfterRecording = true
        recorder.stop()
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        dismissSelection()
        screenshots.cancel()
        screenshots.closePins()
        hotKey.clear()
        shotKey.clear()
        expirationTimer?.invalidate()
        monitor.stop()
        library.finish()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        if let status { NSStatusBar.system.removeStatusItem(status) }
    }
}
