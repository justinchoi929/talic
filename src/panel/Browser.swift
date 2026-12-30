import AppKit

final class Browser: NSObject, NSWindowDelegate {
    let panel = Panel(size: BrowserView.expanded)
    let surface = Surface()
    let view: BrowserView
    let welcome = WelcomeView()
    let library: Library
    let prefs: Preferences
    let monitor: ClipboardMonitor
    private let updater: Updater?
    var list: HistoryList { view.list }
    var onSettings: (() -> Void)?
    var onStart: (() -> Void)?
    var onPause: (() -> Void)?
    var onScreenshot: (() -> Void)?
    var isCapturing: () -> Bool = { false }
    var onImageAction: ((Data, ImageAction) -> Void)?
    var onTranslate: ((String) -> Void)?
    var target: NSRunningApplication?
    var filter = Filter()
    private(set) var batch = PasteBatch() {
        didSet {
            // 取消后即使按相同顺序重新选择，旧的读取和菜单也不能作用于新选择。
            session += 1
            deferredKey = nil
            view.updateBatch(batch)
        }
    }
    private(set) var showsWelcome = false
    var canPaste: Bool { PasteTarget.isDestination(target) }
    var deleted: DeletedClip?
    private let processing = OperationQueue()
    private(set) var session = 0
    private(set) var waitingForCapture = false
    private var previewRequest = 0
    private var messageID = 0
    private var deferredKey: (() -> Void)?
    private var searchTask: DispatchWorkItem?
    private var activeDropDown = false

    init(library: Library, prefs: Preferences, monitor: ClipboardMonitor, updater: Updater? = nil) {
        self.library = library
        self.prefs = prefs
        self.monitor = monitor
        self.updater = updater
        view = BrowserView(library: library)
        super.init()
        panel.delegate = self
        processing.qualityOfService = .userInitiated
        processing.maxConcurrentOperationCount = 1
        panel.contentView = surface
        surface.content.add(view, welcome)
        welcome.isHidden = true
        view.openMethod = .keys(prefs.shortcut)
        panel.title = "Talic"
        panel.keyHandler = { [weak self] in self?.key($0) ?? false }
        panel.onResign = { [weak self] in
            // 截图画布会暂时接管键盘，快速取消时下一轮事件循环里截图可能已经结束。
            guard self?.isCapturing() == false else { return }
            DispatchQueue.main.async {
                guard let self, !self.panel.isKeyWindow, !self.activeDropDown,
                      self.panel.isVisible else { return }
                self.dismiss()
            }
        }
        welcome.start.tap = { [weak self] in self?.onStart?() }
        welcome.settings.tap = { [weak self] in self?.settings() }
        welcome.close.tap = { [weak self] in self?.dismiss() }
        view.preferences.tap = welcome.settings.tap
        view.camera.tap = { [weak self] in self?.onScreenshot?() }
        if let updater {
            view.updateButton.tap = { [weak updater] in updater?.perform() }
            updater.onChange = { [weak self, weak updater] in
                guard let self, let updater else { return }
                self.view.updateAvailable(updater)
            }
            view.updateAvailable(updater)
        }
        view.recent.tap = { [weak self] in self?.setStarFilter(false) }
        view.stars.tap = { [weak self] in self?.setStarFilter(true) }
        view.toggle.tap = { [weak self] in self?.toggleLayout() }
        view.types.tap = { [weak self] in
            guard let self else { return }
            self.present(self.filterMenu(), at: self.view.types)
        }
        view.reset.tap = { [weak self] in self?.resetFilter() }
        view.resume.tap = { [weak self] in self?.onPause?() }
        view.undo.tap = { [weak self] in self?.undoRemove() }
        view.onSearch = { [weak self] text in self?.search(text) }
        view.back.tap = { [weak self] in self?.toggleZoom() }
        list.onChange = { [weak self] in self?.selectionChanged() }
        list.onActivate = { [weak self] clip, command in
            guard let self, self.canActOnRow, !self.view.zoomed else { return }
            if command || !self.batch.isEmpty {
                self.toggleBatch(clip)
            } else {
                self.use([clip.id], copyOnly: false)
            }
        }
        view.batchBar.cancel.tap = { [weak self] in self?.cancelBatch() }
        view.batchBar.paste.tap = { [weak self] in self?.useSelection() }
        view.batchBar.separator.tap = { [weak self] in
            guard let self else { return }
            self.present(self.separatorMenu(), at: self.view.batchBar.separator)
        }
        list.onMenu = { [weak self] in self?.actions() }
        let preview = view.preview
        preview.onExpand = view.back.tap
        preview.favorite.tap = { [weak self] in self?.star() }
    }

    func show(from app: NSRunningApplication?, welcomeOnly: Bool = false) {
        session += 1
        if !batch.isEmpty { batch = PasteBatch() }
        target = app
        showsWelcome = welcomeOnly
        welcome.isHidden = !welcomeOnly
        view.isHidden = welcomeOnly
        view.paused = prefs.paused
        view.zoomed = false
        view.compact = !prefs.preview
        view.message = ""
        if welcomeOnly {
            panel.styleMask.remove(.resizable)
            panel.minSize = .zero
            welcome.configure(openMethod: view.openMethod)
            welcome.frame = NSRect(origin: .zero, size: WelcomeView.size)
            panel.place(size: welcome.frame.size, recenter: true)
        } else {
            filter = Filter()
            view.setQuery("", notify: false)
            layout(recenter: true)
            let ticket = session
            waitingForCapture = true
            view.loading = true
            monitor.synchronized { [weak self] in
                guard let self, self.session == ticket else { return }
                self.waitingForCapture = false
                self.reload()
            }
        }
        panel.makeKeyAndOrderFront(nil)
        if !welcomeOnly {
            view.focus()
            if updater?.phase == .failed(.rollback) { showMessage(UpdateError.rollback.localizedDescription) }
            updater?.checkIfNeeded()
        }
    }

    func layout(recenter: Bool = false) {
        if !panel.styleMask.contains(.resizable) { panel.styleMask.insert(.resizable) }
        panel.minSize = view.mode.minimum
        panel.place(size: prefs.panelSize(view.mode), recenter: recenter)
        surface.layoutSubtreeIfNeeded()
        view.frame = surface.content.bounds
        view.update(filter: filter, canPaste: canPaste)
        surface.layoutSubtreeIfNeeded()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard !showsWelcome else { return }
        prefs.rememberSize(panel.frame.size, for: view.mode)
    }

    func dismiss() {
        session += 1
        if !batch.isEmpty { batch = PasteBatch() }
        waitingForCapture = false
        view.loading = false
        panel.orderOut(nil)
        target = nil
        deferredKey = nil
        searchTask?.cancel()
        searchTask = nil
        deleted = nil
        messageID += 1
        previewRequest += 1
        processing.cancelAllOperations()
        view.preview.clear()
        list.reset()
        view.setQuery("", notify: false)
        view.canUndo = false
    }

    func settings() {
        dismiss()
        onSettings?()
    }

    func present(_ menu: NSMenu, at anchor: NSView) {
        activeDropDown = true
        menu.present(at: anchor)
        activeDropDown = false
    }

    private func showActions() {
        guard let menu = actions() else { return }
        activeDropDown = true
        defer { activeDropDown = false }
        if view.zoomed {
            menu.popUp(positioning: nil, at: .init(x: view.bounds.midX, y: 48), in: view)
        } else {
            list.presentMenu(menu)
        }
    }

    func showMessage(_ text: String, duration: TimeInterval = 2.8, undo: Bool = false) {
        messageID += 1
        let id = messageID
        view.message = text
        view.canUndo = undo
        if !undo { deleted = nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.messageID == id else { return }
            self.view.message = ""
            self.view.canUndo = false
            self.deleted = nil
        }
    }

    func reload(keeping id: ClipID? = nil, fallback: Int = 0) {
        guard !waitingForCapture else { return }
        searchTask?.cancel()
        searchTask = nil
        list.refresh(filter, keep: id, fallback: fallback, preferredSource: target?.bundleIdentifier)
    }

    func search(_ text: String) {
        list.cancelPointer()
        filter.text = text
        searchTask?.cancel()
        deferredKey = nil
        guard !waitingForCapture else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.searchTask = nil
            self.list.refresh(self.filter, preferredSource: self.target?.bundleIdentifier)
        }
        searchTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(10), execute: task)
    }

    private func afterSearch(_ work: @escaping () -> Void) {
        if resultsReady { work(); return }
        deferredKey = work
        if searchTask != nil { reload() }
    }

    // 指针操作只作用于眼前稳定的记录。键盘操作则可以等待新查询返回。
    private var resultsReady: Bool { !waitingForCapture && searchTask == nil && list.ready }
    var canActOnRow: Bool { panel.isVisible && !showsWelcome && resultsReady }

    func cancelBatch() {
        batch = PasteBatch()
        selectionChanged()
        view.focus()
    }

    func toggleBatch(_ clip: Clip) {
        guard canActOnRow, !view.zoomed, clip.kind.hasText else { return }
        batch.toggle(clip.id)
        view.update(filter: filter, canPaste: canPaste)
        updatePreview()
    }

    func separatorMenu() -> NSMenu {
        let menu = NSMenu()
        let ticket = session
        for separator in PasteBatch.Separator.allCases {
            menu.command(separator.title, checked: batch.separator == separator) { [weak self] in
                guard let self, self.session == ticket, !self.batch.isEmpty else { return }
                self.batch.separator = separator
                self.updatePreview()
            }
        }
        return menu
    }

    func useSelection(copyOnly: Bool = false, plain: Bool = false) {
        if !batch.isEmpty {
            use(batch.ids, copyOnly: copyOnly, plain: plain)
            return
        }
        afterSearch { [weak self] in
            guard let self, let id = self.list.selection else { return }
            self.use([id], copyOnly: copyOnly, plain: plain)
        }
    }

    func resetFilter() {
        filter = Filter()
        view.setQuery("", notify: false)
        reload()
        view.focus()
    }

    func setStarFilter(_ value: Bool) {
        filter.starred = value
        reload()
        view.focus()
    }

    func toggleLayout() {
        prefs.preview.toggle()
        view.compact = !prefs.preview
        view.zoomed = false
        layout()
        updatePreview()
        view.focus()
    }

    func toggleZoom() {
        guard view.zoomed || list.current != nil || !batch.isEmpty else { return }
        view.zoomed.toggle()
        if view.zoomed { panel.makeFirstResponder(nil) }
        layout()
        updatePreview()
        if !view.zoomed { view.focus() }
    }

    private func selectionChanged() {
        if resultsReady {
            view.loading = false
            let action = deferredKey
            deferredKey = nil
            action?()
        }
        if view.zoomed && list.selection == nil && batch.isEmpty {
            view.zoomed = false
            layout()
            view.focus()
        }
        view.update(filter: filter, canPaste: canPaste)
        if batch.isEmpty { updatePreview() }
    }

    private func updatePreview() {
        previewRequest += 1
        processing.cancelAllOperations()
        let ticket = previewRequest
        let preview = view.preview
        let zoomed = view.zoomed
        guard zoomed || !view.compact else { preview.clear(); return }
        if !batch.isEmpty {
            preview.clear()
            runAction({ [batch] db in
                TextPreview(try db.joinedText(batch.ids, separator: batch.separator.text), search: "")
            }, then: { browser, content in
                guard browser.previewRequest == ticket else { return }
                preview.showBatch(content, large: zoomed)
            })
            return
        }
        guard let clip = list.current else { preview.clear(); return }
        preview.prepare(clip, large: zoomed, search: filter.text)
        if clip.kind.hasText {
            let query = filter.text
            library.run({ try $0.previewText(clip.id, matching: query) }, then: { [weak self] result in
                guard self?.previewRequest == ticket, let result else { return }
                preview.show(.text(result))
            })
        } else if clip.kind == .file {
            library.run({ try $0.body(clip.id) }, then: { [weak self] body in
                guard self?.previewRequest == ticket, case let .files(paths) = body else { return }
                preview.show(.files(paths))
            })
        } else {
            library.run({ try $0.previewImage(clip.id, original: zoomed) }, then: { [weak self] data in
                guard let self, self.previewRequest == ticket, let data else { return }
                self.processing.addOperation { [weak self] in
                    let picture = Picture.scaled(data, maxPixels: zoomed ? 1800 : 940)
                    DispatchQueue.main.async { [weak self] in
                        guard self?.previewRequest == ticket else { return }
                        if let picture { preview.show(.image(NSImage(cgImage: picture, size: .zero))) }
                        else { preview.show(.failed) }
                    }
                }
            })
        }
    }

    func key(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        let code = event.keyCode
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let responder = panel.firstResponder as? NSTextView
        if responder?.hasMarkedText() == true { return false }
        if Shortcut.from(event) == prefs.shortcut { dismiss(); return true }
        if flags == .command && key == "," { settings(); return true }
        if showsWelcome {
            if code == 53 { dismiss(); return true }
            if code == 36 { onStart?(); return true }
            return false
        }
        if flags == .command { return command(key, code: code, responder: responder) }
        guard flags.isEmpty || flags == .shift else { return false }
        switch code {
        case 53:
            if view.zoomed { toggleZoom() }
            else if !batch.isEmpty { cancelBatch() }
            else if !filter.text.isEmpty { view.setQuery("") }
            else if !filter.isEmpty { resetFilter() }
            else { dismiss() }
        case 36, 76:
            useSelection(plain: flags.contains(.shift))
        case 125, 126:
            let step = code == 125 ? 1 : -1
            afterSearch { [weak self] in self?.list.move(step) }
        case 123 where view.zoomed, 124 where view.zoomed:
            view.preview.turnPage(code == 123 ? -1 : 1)
        case 121, 116: list.move(code == 121 ? 6 : -6)
        case 48 where !view.zoomed && batch.isEmpty: setStarFilter(!filter.starred)
        case 49 where view.zoomed || filter.text.isEmpty: toggleZoom()
        default:
            if view.zoomed { return false }
            if (responder == nil || responder !== view.search.currentEditor()) && !key.isEmpty { view.focus() }
            return false
        }
        return true
    }

    private func command(_ key: String, code: UInt16, responder: NSTextView?) -> Bool {
        if let number = Int(key), (1...9).contains(number) {
            let index = number - 1
            afterSearch { [weak self] in
                guard let self, self.list.ids.indices.contains(index) else { return }
                if self.batch.isEmpty {
                    self.use([self.list.ids[index]], copyOnly: false)
                } else {
                    self.list.select(index)
                    if let clip = self.list.current { self.toggleBatch(clip) }
                }
            }
            return true
        }
        let selectedText = (responder?.selectedRange().length ?? 0) > 0
        switch key {
        case "c" where selectedText: responder?.copy(nil)
        case "c": useSelection(copyOnly: true)
        case "v" where !view.zoomed:
            if view.search.currentEditor() == nil { view.focus() }
            view.search.currentEditor()?.paste(nil)
        case "x" where selectedText: responder?.cut(nil)
        case "a": responder?.selectAll(nil)
        case "s": afterSearch { [weak self] in self?.star() }
        case "p": if !view.zoomed && batch.isEmpty { view.types.tap?() }
        case "k": afterSearch { [weak self] in self?.showActions() }
        case "l": toggleLayout()
        case "y": toggleZoom()
        case "f":
            if view.zoomed { toggleZoom() }
            view.focus()
            view.search.selectText(nil)
        case "z" where deleted != nil: undoRemove()
        case "w": dismiss()
        default:
            switch code {
            case 51: remove()
            case 36, 76: useSelection(copyOnly: batch.isEmpty)
            case 125, 126: list.select(code == 126 ? 0 : list.ids.count - 1)
            default: return false
            }
        }
        return true
    }
}
