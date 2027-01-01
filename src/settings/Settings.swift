import AppKit
import ServiceManagement
import UniformTypeIdentifiers

private final class SettingsWindow: NSWindow {
    var record: ((NSEvent) -> Bool)?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, record?(event) == true { return }
        super.sendEvent(event)
    }
}

final class Settings: NSObject, NSWindowDelegate {
    let prefs: Preferences
    private let pasteAccess: PasteAccess
    private let shotAccess: ShotAccess
    private let window = SettingsWindow(contentRect: .init(origin: .zero, size: SettingsPage.size),
        styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
    let page = SettingsPage()
    private let shortcut = ActionButton(style: .filled)
    private let shotShortcut = ActionButton(style: .filled)
    private let shotGrant = ActionButton(tr("settings.allow"), style: .link)
    private let shotStatus = label(tr("settings.granted"), size: 12.5, weight: .medium, color: Ink.accent)
    private var recordingShot = false
    var onSetShotKey: ((Shortcut) -> Bool)?
    var shotKeyAvailable: (() -> Bool)?
    private let granted = label(tr("settings.granted"), size: 12.5, weight: .medium, color: Ink.accent)
    private let grant = ActionButton(tr("settings.allow"), help: tr("settings.allowHelp"), style: .link)
    private let login = NSSwitch()
    private let preview = NSSwitch()
    private let storageValues = (0..<3).map { _ in label("—", size: 21, weight: .semibold) }
    private let ignored = NSScrollView()
    private var storageRequest = 0
    var onReadStorage: ((@escaping (StorageSummary) -> Void) -> Void)?
    private let durationHint = label("", size: 11.5, color: Ink.second)
    private let keepRecent = NSSwitch()
    private let periods = [1, 3, 7, 15, 30, 60, 90, 0]
    private var choices = [ActionButton]()
    private var pendingRetention: UUID?
    private let exclusions = ActionButton(tr("privacy.add"), glyph: "plus", style: .filled)
    private let clear = ActionButton(tr("storage.clearButton"), style: .danger)
    private let hint = label("", size: 11.5, color: Ink.second)
    private let status = label("", size: 12, color: Ink.second)
    private(set) var recording = false
    var onEstimateCleanup: ((Retention, @escaping (Int?) -> Void) -> Void)?
    var onSetShortcut: ((Shortcut) -> Bool)?
    var onChange: (() -> Void)?
    var onClear: ((Bool) -> Void)?
    var onClose: (() -> Void)?
    var isVisible: Bool { window.isVisible }

    init(prefs: Preferences, pasteAccess: PasteAccess = PasteAccess(), shotAccess: ShotAccess = ShotAccess()) {
        self.prefs = prefs
        self.pasteAccess = pasteAccess
        self.shotAccess = shotAccess
        super.init()
        window.isReleasedWhenClosed = false
        window.title = tr("settings.title")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.delegate = self
        window.contentView = page
        window.record = { [weak self] in self?.key($0) ?? false }
        page.onChoose = { [weak self] in self?.select($0) }
        makeGeneral(page[.general])
        makeShortcuts(page[.shortcuts])
        makeScreenshots(page[.screenshots])
        makeStorage(page[.storage])
        makePrivacy(page[.privacy])
        status.frame = .init(x: 205, y: 474, width: 473, height: 21)
        page.addSubview(status)
        reload()
    }

    func select(_ section: SettingsSection) {
        if page.current != section {
            pendingRetention = nil
            recording = false
            page.select(section)
        }
        reload()
        refreshStorage()
    }

    private func makeGeneral(_ pane: SettingsPane) {
        pane.group(86, 80)
        pane.line(tr("settings.login"), 104)
        pane.line(tr("settings.loginHint"), 128, detail: true)
        login.frame = .init(x: 443, y: 113, width: 42, height: 25)
        login.target = self
        login.action = #selector(toggleLogin)
        login.setAccessibilityLabel(tr("settings.login"))
        pane.group(184, 164, lines: [266])
        pane.line(tr("settings.paste"), 203)
        hint.frame = .init(x: 44, y: 227, width: 305, height: 20)
        hint.textColor = .secondaryLabelColor
        hint.font = uiFont(12)
        granted.frame = .init(x: 395, y: 215, width: 88, height: 20)
        granted.alignment = .right
        grant.frame = .init(x: 388, y: 209, width: 104, height: 32)
        grant.tap = { [weak self] in
            guard let self else { return }
            if !self.pasteAccess.request(self.prefs, manually: true) { self.reload() }
        }
        pane.line(tr("settings.preview"), 285)
        pane.line(tr("settings.previewHint"), 309, width: 372, detail: true)
        preview.frame = .init(x: 443, y: 294, width: 42, height: 25)
        preview.target = self
        preview.action = #selector(togglePreview)
        preview.setAccessibilityLabel(tr("settings.preview"))
        pane.add(login, hint, granted, grant, preview)
    }

    private func makeShortcuts(_ pane: SettingsPane) {
        pane.group(86, 78)
        pane.line(tr("shortcut.open"), 103)
        pane.line(tr("settings.shortcutsHint"), 127, width: 287, detail: true)
        shortcut.frame = .init(x: 348, y: 109, width: 136, height: 32)
        shortcut.setAccessibilityLabel(tr("settings.changeShortcut"))
        shortcut.tap = { [weak self] in self?.toggleRecording() }
        pane.addSubview(shortcut)
        let help = [(tr("keys.select"),"↑   ↓"), (tr("keys.paste"),"↩"),
                    (tr("batch.paste"),tr("keys.batch")), (tr("keys.copy"),"⌘C"),
                    (tr("keys.plain"),"⇧↩"), (tr("keys.preview"),"⌘Y"), (tr("keys.actions"),"⌘K"),
                    (tr("keys.favorite"),"⌘S"), (tr("keys.delete"),"⌘⌫")]
        let steps = help.indices.map { 182 + CGFloat($0) * 32 }
        pane.group(182, CGFloat(help.count)*32, lines: Array(steps.dropFirst()))
        for ((text, keys), y) in zip(help, steps) {
            pane.line(text, y+6, width: 300)
            let caption = label(keys, size: 13, weight: .medium, color: Ink.second)
            caption.frame = .init(x: 350, y: y+6, width: 132, height: 20)
            caption.alignment = .right
            pane.addSubview(caption)
        }
    }

    private func makeScreenshots(_ pane: SettingsPane) {
        pane.group(86, 163, lines: [163])
        pane.line(tr("record.section"), 102, width: 270)
        pane.line(tr("shot.keyHelp"), 126, width: 291, detail: true)
        shotShortcut.frame = CGRect(x: 348, y: 108, width: 136, height: 32)
        shotShortcut.setAccessibilityLabel(tr("shot.changeKey"))
        shotShortcut.tap = { [weak self] in self?.toggleRecording(screenshot: true) }
        pane.line(tr("shot.access"), 174, width: 275)
        pane.line(tr("shot.accessHint"), 197, width: 356, detail: true)
        pane.line(tr("shot.ignored"), 217, width: 410, detail: true)
        shotStatus.frame = CGRect(x: 385, y: 177, width: 99, height: 20)
        shotStatus.alignment = .right
        shotGrant.frame = CGRect(x: 383, y: 171, width: 110, height: 32)
        shotGrant.tap = { [weak self] in
            guard let self else { return }
            if !self.shotAccess.allowed(), !self.shotAccess.request() { self.shotAccess.settings() }
            self.reload()
        }
        pane.add(shotShortcut, shotGrant, shotStatus)
        let rows = [(tr("shot.keyShift"), tr("shortcut.space")), (tr("shot.keyMove"), "←  ↑  ↓  →"),
                    (tr("shot.keyResult"), tr("shot.doubleClick")), (tr("shot.keyRead"), "T"),
                    (tr("image.translate"), "G"), (tr("shot.pinAction"), "P"), (tr("record.switch"), "V")]
        let steps = rows.indices.map { 265 + CGFloat($0)*29 }
        pane.group(265, 203, lines: Array(steps.dropFirst()))
        for ((name, key), y) in zip(rows, steps) {
            pane.line(name, y+4, width: 288)
            let caption = label(key, size: 12.5, weight: .medium, color: Ink.second)
            caption.frame = CGRect(x: 332, y: y+4, width: 151, height: 20)
            caption.alignment = .right
            pane.addSubview(caption)
        }
    }

    private func makeStorage(_ pane: SettingsPane) {
        pane.group(86, 180, lines: [191])
        pane.line(tr("storage.retention"), 102, width: 103)
        durationHint.alignment = .right
        durationHint.textColor = .secondaryLabelColor
        durationHint.frame = .init(x: 150, y: 103, width: 334, height: 20)
        for (index, days) in periods.enumerated() {
            let title = days == 0 ? tr("storage.forever") : Localization.days(days)
            let button = ActionButton(title)
            button.pointSize = Localization.isChinese ? 12.5 : 11.5
            button.frame = .init(x: 42 + CGFloat(index) * 56, y: 138, width: 52, height: 34)
            button.setAccessibilityRole(.radioButton)
            button.setAccessibilityLabel(days == 0 ? tr("storage.unlimited") : tr("storage.keep", title))
            button.tap = { [weak self] in
                guard let self else { return }
                var next = self.prefs.retention
                next.days = days
                self.changeRetention(next)
            }
            pane.addSubview(button)
            choices.append(button)
        }
        pane.line(tr("storage.recent", Retention.recentCount), 207)
        pane.line(tr("storage.recentHint"), 230, width: 385, detail: true)
        keepRecent.frame = .init(x: 443, y: 216, width: 42, height: 25)
        keepRecent.target = self
        keepRecent.action = #selector(toggleRecent)
        keepRecent.setAccessibilityLabel(tr("storage.recentLabel", Retention.recentCount))
        pane.group(284, 176, lines: [376])
        for (i, text) in [tr("storage.clips"), tr("storage.favorites"), tr("storage.data")].enumerated() {
            let value = storageValues[i]
            let x = 29 + CGFloat(i) * 158
            value.frame = .init(x: x, y: 301, width: 154, height: 31)
            value.alignment = .center
            if i == 2 { value.textColor = Ink.accent }
            let caption = label(text, size: 12, color: .secondaryLabelColor)
            caption.frame = .init(x: x, y: 335, width: 154, height: 20)
            caption.alignment = .center
            pane.add(value, caption)
        }
        storageValues[2].toolTip = tr("storage.sizeHelp")
        pane.line(tr("storage.clearHistory"), 395)
        pane.line(tr("storage.limit"), 418, detail: true)
        clear.frame = .init(x: 415, y: 402, width: 79, height: 32)
        clear.tap = { [weak self] in self?.confirmClear() }
        pane.add(durationHint, keepRecent, clear)
    }

    func refreshStorage() {
        guard page.current == .storage, let onReadStorage else { return }
        storageRequest += 1
        let request = storageRequest
        onReadStorage { [weak self] summary in
            guard let self, self.page.current == .storage, self.storageRequest == request else { return }
            self.storageValues[0].stringValue = String(summary.count)
            self.storageValues[1].stringValue = String(summary.starred)
            self.storageValues[2].stringValue = summary.bytes < 1000 ? "\(summary.bytes) B" :
                ByteCountFormatter.string(fromByteCount: summary.bytes, countStyle: .file)
        }
    }

    private func makePrivacy(_ pane: SettingsPane) {
        pane.group(86, 100)
        pane.line(tr("privacy.local"), 101)
        pane.line(tr("privacy.skip"), 125, width: 438, detail: true)
        pane.line(tr("privacy.pause"), 148, width: 438, detail: true)
        pane.group(204, 256, lines: [278])
        pane.line(tr("privacy.ignored"), 219)
        pane.line(tr("privacy.ignoredHint"), 242, width: 300, detail: true)
        exclusions.frame = .init(x: 369, y: 225, width: 115, height: 32)
        exclusions.symbolSize = 12
        exclusions.tap = { [weak self] in self?.chooseExcluded() }
        ignored.frame = .init(x: 42, y: 285, width: 446, height: 166)
        ignored.hasVerticalScroller = true
        ignored.scrollerStyle = .overlay
        ignored.autohidesScrollers = true
        ignored.drawsBackground = false
        ignored.setAccessibilityLabel(tr("privacy.ignoredLabel"))
        pane.add(exclusions, ignored)
    }

    private func refreshExcluded() {
        guard page.current == .privacy else { return }
        let ids = prefs.excluded.sorted()
        let body = TopView(frame: NSRect(x: 0, y: 0, width: 440, height: max(CGFloat(ids.count) * 42, 166)))
        if ids.isEmpty {
            let empty = label(tr("privacy.none"), size: 13, color: .secondaryLabelColor)
            empty.frame = .init(x: 0, y: 70, width: 440, height: 24)
            empty.alignment = .center
            body.addSubview(empty)
        }
        for (i, id) in ids.enumerated() {
            let y = CGFloat(i) * 42
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            let name = url?.deletingPathExtension().lastPathComponent ?? id
            let icon = NSImageView(frame: .init(x: 0, y: y+8, width: 26, height: 26))
            icon.image = url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? symbol("app", size: 19)
            let title = label(name, size: 13)
            title.frame = .init(x: 36, y: y+10, width: 350, height: 22)
            let remove = ActionButton(glyph: "minus.circle", help: tr("privacy.remove", name))
            remove.frame = .init(x: 406, y: y+4, width: 33, height: 34)
            remove.tap = { [weak self] in
                self?.prefs.excluded.remove(id)
                self?.onChange?()
                self?.refreshExcluded()
            }
            body.add(icon, title, remove)
        }
        ignored.documentView = body
    }

    func show() {
        if !window.isVisible { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        reload()
        refreshStorage()
    }

    func close() { window.close() }

    func windowWillClose(_ notification: Notification) {
        pendingRetention = nil
        storageRequest += 1
        recording = false
        onClose?()
    }

    func windowDidBecomeKey(_ notification: Notification) { reload() }
    func windowDidResignKey(_ notification: Notification) {
        if recording { toggleRecording() }
    }

    func reload() {
        let trusted = pasteAccess.authorized()
        grant.isHidden = trusted
        granted.isHidden = !trusted
        hint.stringValue = trusted ? tr("settings.pasteOn") : tr("settings.pasteOff")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        preview.state = prefs.preview ? .on : .off
        refreshRetention()
        shortcut.title = recording && !recordingShot ? tr("settings.record") : prefs.shortcut.parts.joined(separator: "  ")
        shortcut.style = recording && !recordingShot ? .selected : .filled
        refreshExcluded()
        status.stringValue = recording ? tr("settings.recordHint") : ""
        status.textColor = Ink.second
        if page.current == .screenshots {
            let allowed = shotAccess.allowed()
            shotGrant.isHidden = allowed
            shotStatus.isHidden = !allowed
            shotShortcut.title = recording ? tr("settings.record") :
                (prefs.screenshotShortcut?.parts.joined(separator: "  ") ?? tr("shot.keyOff"))
            shotShortcut.style = recording ? .selected : .filled
            if !recording {
                if shotKeyAvailable?() == false { report(tr("shot.keyBusy")) }
                else { status.stringValue = tr("shot.keyHint") }
            }
        }
    }

    func report(_ message: String) {
        status.textColor = Ink.accent
        status.stringValue = message
    }

    private func toggleRecording(screenshot: Bool = false) {
        recording.toggle()
        recordingShot = recording && screenshot
        reload()
    }

    private func key(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            if recording { toggleRecording() } else { close() }
            return true
        }
        if !recording { return false }
        if recordingShot && event.keyCode == 51 {
            prefs.screenshotShortcut = nil
            recording = false
            onChange?()
            reload()
            return true
        }
        guard let value = Shortcut.from(event) else {
            let example: Shortcut = recordingShot ? .screenshot : .standard
            report(tr("settings.invalidKeys", example.title))
            return true
        }
        let registered = recordingShot ? (value != prefs.shortcut && onSetShotKey?(value) == true)
                                       : (value != prefs.screenshotShortcut && onSetShortcut?(value) == true)
        guard registered else {
            report(tr("settings.usedKeys"))
            return true
        }
        if recordingShot { prefs.screenshotShortcut = value } else { prefs.shortcut = value }
        recording = false
        onChange?()
        reload()
        return true
    }

    @objc private func togglePreview() { prefs.preview = preview.state == .on }

    @objc private func toggleLogin() {
        do {
            if login.state == .on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            reload()
            if SMAppService.mainApp.status == .requiresApproval {
                report(tr("settings.enableLogin"))
                SMAppService.openSystemSettingsLoginItems()
            }
        } catch {
            reload()
            report(tr("settings.loginFailure"))
        }
    }

    private func refreshRetention() {
        let saved = prefs.retention
        for (period, button) in zip(periods, choices) {
            let selected = period == saved.days
            button.style = selected ? .accent : .filled
            button.setAccessibilityValue(selected)
            button.isEnabled = pendingRetention == nil
        }
        keepRecent.state = saved.keepRecent ? .on : .off
        keepRecent.isEnabled = saved.days > 0 && pendingRetention == nil
        let duration = saved.days == 1 ? tr("storage.hours") : Localization.days(saved.days)
        if saved.days == 0 { durationHint.stringValue = tr("storage.noExpiry") }
        else if saved.keepRecent { durationHint.stringValue = tr("storage.expiryProtected", duration, Retention.recentCount) }
        else { durationHint.stringValue = tr("storage.expiry", duration) }
    }

    @objc private func toggleRecent() {
        var next = prefs.retention
        next.keepRecent = keepRecent.state == .on
        changeRetention(next)
    }

    private func saveRetention(_ limits: Retention) {
        pendingRetention = nil
        prefs.retention = limits
        reload()
        onChange?()
        refreshStorage()
    }

    private func changeRetention(_ next: Retention, approvedCount: Int = 0) {
        let old = prefs.retention
        guard pendingRetention == nil, next != old else { return }
        guard next.mayRemoveRecords(comparedTo: old) else { saveRetention(next); return }
        guard let onEstimateCleanup else { refreshRetention(); return }
        let token = UUID()
        pendingRetention = token
        refreshRetention()
        onEstimateCleanup(next) { [weak self] count in
            guard let self, self.pendingRetention == token else { return }
            guard let count else {
                self.pendingRetention = nil
                self.refreshRetention()
                self.report(tr("storage.estimateError"))
                return
            }
            guard count > approvedCount else { self.saveRetention(next); return }
            let alert = NSAlert()
            alert.messageText = tr(count == 1 ? "storage.deleteOne" : "storage.deleteMany", count)
            let kept = next.keepRecent ? tr("storage.keptRecent", Retention.recentCount) : tr("storage.kept")
            alert.informativeText = tr("storage.deleteInfo", Localization.days(next.days), kept)
            alert.addButton(withTitle: tr("action.cancel"))
            alert.addButton(withTitle: tr("storage.apply")).hasDestructiveAction = true
            alert.beginSheetModal(for: self.window) { [weak self] result in
                guard let self, self.pendingRetention == token else { return }
                self.pendingRetention = nil
                if result == .alertSecondButtonReturn {
                    // 等待确认期间可能又有新复制，受影响条数增加时重新确认。
                    self.changeRetention(next, approvedCount: count)
                } else { self.refreshRetention() }
            }
        }
    }

    private func chooseExcluded() {
        let chooser = NSOpenPanel()
        chooser.allowedContentTypes = [.applicationBundle]
        chooser.allowsMultipleSelection = true
        chooser.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        chooser.prompt = tr("privacy.ignore")
        chooser.message = tr("privacy.choose")
        chooser.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK else { return }
            let ids = chooser.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
            self.prefs.excluded.formUnion(ids)
            self.onChange?()
            self.reload()
        }
    }

    private func confirmClear() {
        let alert = NSAlert()
        alert.messageText = tr("storage.clearQuestion")
        alert.informativeText = tr("storage.clearInfo")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = tr("storage.includeFavorites")
        alert.suppressionButton?.state = .off
        alert.addButton(withTitle: tr("action.cancel"))
        alert.addButton(withTitle: tr("storage.clear")).hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] result in
            if result == .alertSecondButtonReturn {
                self?.onClear?(alert.suppressionButton?.state == .on)
            }
        }
    }
}
