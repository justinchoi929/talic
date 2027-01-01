import AppKit
import ScreenCaptureKit
import UniformTypeIdentifiers

enum ImageAction { case markup, read, translate, pin, save }

final class Screenshots {
    private let prefs: Preferences
    private let monitor: ClipboardMonitor
    let access: ShotAccess
    private var generation = 0
    private var requested = false
    private var work: Task<Void, Never>?
    private var countdown: Panel?
    private var result: Panel?
    private var savePanel: NSSavePanel?
    private var scrolling: ShotScrollSession?
    private var floating = [Panel]()
    private(set) var panels = [Panel]()
    private var capturing = false
    var isActive: Bool { capturing || !panels.isEmpty || result != nil || countdown != nil || savePanel != nil || scrolling != nil }
    var hasPins: Bool { !floating.isEmpty }
    var isScrolling: Bool { scrolling != nil }
    var onError: ((String) -> Void)?
    var onDismiss: (() -> Void)?
    var onRecord: ((RecordingTarget) -> Void)?
    var makePanel: (CGSize) -> Panel = Panel.init(size:)
    var capture: ([ShotDisplay], Set<String>, Set<CGWindowID>) async throws -> [ShotScene] = ShotSource.scenes
    var translationEngine = TranslationEngine.system

    init(prefs: Preferences, monitor: ClipboardMonitor, access: ShotAccess) {
        self.prefs = prefs
        self.monitor = monitor
        self.access = access
    }

    func start(_ mode: ShotMode = .capture, delay: Int = 0, including windows: Set<CGWindowID> = [],
               beforeSelection: (() -> Void)? = nil) {
        guard savePanel == nil else { return }
        cancel()
        if !access.allowed() {
            guard !requested else { permissionHelp(); return }
            requested = true
            guard access.request() && access.allowed() else { return }
        }
        begin(mode, delay: delay, including: windows, beforeSelection: beforeSelection)
    }

    private func permissionHelp() {
        let alert = NSAlert()
        alert.messageText = tr("shot.accessTitle")
        alert.informativeText = tr("shot.accessBody")
        alert.addButton(withTitle: tr("shot.openSettings"))
        alert.addButton(withTitle: tr("action.cancel"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { access.settings() }
    }

    private func begin(_ mode: ShotMode, delay: Int, including windows: Set<CGWindowID>, beforeSelection: (() -> Void)?) {
        capturing = true
        let token = generation
        work = Task { @MainActor [weak self] in
            guard let self, token == self.generation else { return }
            do {
                if delay > 0 {
                    let label = self.showCountdown()
                    for seconds in (1...delay).reversed() {
                        label.stringValue = "\(seconds)"
                        try await Task.sleep(nanoseconds: 1_000_000_000)
                    }
                    self.countdown?.orderOut(nil)
                    self.countdown = nil
                }
                // 从菜单命令或相机启动时，给收起动画留出时间。
                if windows.isEmpty { try await Task.sleep(nanoseconds: 90_000_000) }
                let displays = NSScreen.screens.compactMap(ShotDisplay.init)
                let scenes = try await self.capture(displays, self.prefs.excluded, windows)
                guard token == self.generation else { return }
                guard !scenes.isEmpty else { throw ShotError.capture }
                beforeSelection?()
                self.capturing = false
                self.show(scenes, mode: mode)
            } catch {
                guard token == self.generation else { return }
                self.cancel()
                if !self.access.allowed() { self.permissionHelp() }
                else { self.onError?((error as? ShotError ?? .capture).message) }
            }
        }
    }

    private func showCountdown() -> NSTextField {
        let panel = makePanel(NSSize(width: 161, height: 48))
        let surface = Surface(frame: CGRect(origin: .zero, size: panel.frame.size))
        surface.corner = 17
        let number = label("", size: 22, weight: .semibold, color: Ink.accent)
        number.alignment = .center
        number.frame = CGRect(x: 8, y: 9, width: 34, height: 30)
        let hint = label(tr("shot.delayHint"), size: 12, weight: .medium)
        hint.frame = CGRect(x: 43, y: 14, width: 85, height: 20)
        let cancel = ActionButton(glyph: "xmark", help: ShotAction.cancel.title)
        cancel.frame = CGRect(x: 124, y: 9, width: 30, height: 30)
        cancel.tap = { [weak self] in self?.cancel() }
        surface.content.add(number, hint, cancel)
        panel.contentView = surface
        panel.keyHandler = { [weak self] event in
            guard event.keyCode == 53 else { return false }
            self?.cancel()
            return true
        }
        if let frame = currentScreen?.visibleFrame {
            panel.setFrameOrigin(CGPoint(x: round(frame.midX-panel.frame.width/2), y: frame.maxY-70))
        }
        countdown = panel
        panel.makeKeyAndOrderFront(nil)
        return number
    }

    private var currentScreen: NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    }

    private func show(_ scenes: [ShotScene], mode: ShotMode) {
        let focus = scenes.first(where: { $0.display.frame.contains(NSEvent.mouseLocation) })?.display.id
                    ?? scenes.first?.display.id
        for scene in scenes {
            let screen = scene.display
            let image = ShotImage(scene.image, frame: CGRect(origin: .zero, size: screen.frame.size))
            let selected = mode == .display && screen.id != focus ? ShotMode.capture : mode
            let canvas = addCanvas(screen, image: image, windows: scene.windows, mode: selected, canPickScreen: true)
            canvas.onWindow = { [weak self, weak canvas] choice in
                guard let canvas else { return }
                self?.selectWindow(choice, on: screen, in: canvas)
            }
            canvas.onScroll = { [weak self] area, image in self?.startScroll(screen, area, image) }
            canvas.onRecord = { [weak self] area, window, options in
                guard let self, let target = RecordingTarget(display: screen, rect: area,
                                                               window: window, options: options) else { return }
                self.cancel()
                self.onRecord?(target)
            }
        }
        let active = panels.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? panels.first
        active?.makeKeyAndOrderFront(nil)
        if let active, let canvas = active.contentView as? ShotCanvas {
            canvas.layoutSubtreeIfNeeded()
            canvas.updatePointer(at: canvas.convert(active.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil))
        }
    }

    private func startScroll(_ screen: ShotDisplay, _ area: CGRect, _ image: CGImage) {
        // 连续取帧就绪前保留框选画布，避免页面先滚走、首帧却还没送达。
        setBusy(true)
        let session = ShotScrollSession(screen: screen, area: area, image: image)
        let excluded = prefs.excluded
        let region = CGRect(x: (area.minX*screen.scale).rounded()/screen.scale,
                            y: (area.minY*screen.scale).rounded()/screen.scale,
                            width: CGFloat(image.width)/screen.scale, height: CGFloat(image.height)/screen.scale)
        session.nextImage = { try await ShotSource.region(region, on: screen, ignoring: excluded) }
        session.onFinish = { [weak self] joined in
            guard let self else { return }
            self.scrolling = nil
            self.preview(joined, on: screen)
        }
        session.onCancel = { [weak self] in self?.cancel() }
        scrolling = session
        session.follow(region) {
            try await ShotSource.displayFilter(screen, ignoring: excluded)
        } ready: { [weak self, weak session] in
            guard let self, let session else { return }
            self.hideCanvases()
            session.show(makePanel: self.makePanel)
        }
    }

    // 过滤器按进程排除应用。新启动受保护的应用后，每次单帧取图都要重建过滤器。
    func applicationLaunching(_ bundle: String) {
        if scrolling != nil && (prefs.excluded.contains(bundle) || PasteboardIO.passwordApps.contains(bundle)) {
            scrolling?.stopFollowing()
        }
    }

    private func preview(_ image: CGImage, on screen: ShotDisplay, historyAction: ImageAction? = nil) {
        let bounds = CGRect(origin: .zero, size: screen.frame.size).insetBy(dx: 28, dy: 88)
        let natural = CGSize(width: CGFloat(image.width) / screen.scale, height: CGFloat(image.height) / screen.scale)
        let zoomable = historyAction == nil || natural.height > bounds.height || natural.width > bounds.width
        let shot = zoomable ? ShotImage(image, frame: CGRect(origin: .zero, size: natural)) :
            ShotImage.fit(image, in: bounds, scale: screen.scale)
        let view = addCanvas(screen, image: shot, windows: [], mode: .display,
                             translatingHistory: historyAction == .translate, zoomable: zoomable)
        view.window?.makeKeyAndOrderFront(nil)
        if historyAction == .translate { view.perform(.translate) }
    }

    private func addCanvas(_ display: ShotDisplay, image: ShotImage, windows: [ShotWindow], mode: ShotMode,
                           canPickScreen: Bool = false, translatingHistory: Bool = false, zoomable: Bool = false) -> ShotCanvas {
        let size = display.frame.size
        let panel = makePanel(size)
        panel.level = .screenSaver
        panel.setFrame(display.frame, display: false)
        panel.hasShadow = false
        panel.acceptsMouseMovedEvents = true
        panel.title = tr("shot.start")
        let canvas = ShotCanvas(size: size, image: image, windows: windows, topInset: display.inset,
                                canPickScreen: canPickScreen, zoomable: zoomable)
        canvas.select(mode)
        panel.contentView = canvas
        canvas.onCancel = { [weak self] in self?.cancel() }
        canvas.onCopyColor = { [weak self, weak canvas] value in
            self?.copyText(value, dismiss: canvas?.area == nil)
        }
        // 移到另一块屏幕后，C、⌘A 等快捷键跟随指针。开始框选后不再切换。
        canvas.onEnterDisplay = { [weak self, weak panel] in
            guard let self, self.panels.count > 1, self.panels.allSatisfy({
                ($0.contentView as? ShotCanvas)?.canFollowPointer == true
            }) else { return }
            panel?.makeKey()
        }
        canvas.onFailure = { [weak self] message in self?.cancel(); self?.onError?(message) }
        canvas.onFocus = { [weak self, weak canvas] in
            for other in self?.panels ?? [] where other.contentView !== canvas {
                (other.contentView as? ShotCanvas)?.resetOtherScreen()
            }
        }
        canvas.chooseMode = { [weak self, weak canvas] mode in
            for panel in self?.panels ?? [] {
                guard let view = panel.contentView as? ShotCanvas else { continue }
                view.select(mode == .display && view !== canvas ? .capture : mode)
            }
        }
        canvas.onDelay = { [weak self, weak canvas] delay in self?.start(canvas?.mode ?? .capture, delay: delay) }
        canvas.onFinish = { [weak self, weak canvas, weak panel] action, output, area in
            guard let self, let panel, let canvas else { return }
            let placement = canvas.zoom.map {
                CGRect(x: $0.viewport.midX - area.width / 2, y: $0.viewport.midY - area.height / 2,
                       width: area.width, height: area.height)
            } ?? area
            let screenRect = panel.convertToScreen(canvas.convert(placement, to: nil))
            if action == .translate, let engine = self.translationEngine,
               let view = canvas.translate(output, with: engine) {
                for other in self.panels where other !== panel { other.orderOut(nil) }
                if translatingHistory {
                    view.back.glyph = "xmark"
                    view.back.hint = tr("shot.done") + " (Esc)"
                }
                view.onBack = { [weak self, weak canvas] in
                    guard let self else { return }
                    if translatingHistory || self.capturing { self.cancel(); return }
                    canvas?.endTranslation()
                    for other in self.panels { other.orderFrontRegardless() }
                    canvas?.window?.makeKeyAndOrderFront(nil)
                }
                view.onOutput = { [weak self] command, image in
                    self?.finish(command, image: image, frame: screenRect)
                }
                view.onCopyText = { [weak self] text in self?.copyText(text) }
                view.start()
                return
            }
            self.finish(action, image: output, frame: screenRect)
        }
        panel.keyHandler = { [weak canvas] in canvas?.key($0) ?? false }
        panels.append(panel)
        panel.orderFrontRegardless()
        panel.makeFirstResponder(canvas)
        return canvas
    }

    private func selectWindow(_ selected: ShotWindow, on screen: ShotDisplay, in canvas: ShotCanvas) {
        let token = generation
        setBusy(true)
        work = Task { @MainActor [weak self] in
            do {
                let image = try await ShotSource.window(selected.window, on: screen)
                guard let self, self.generation == token else { return }
                let bounds = CGRect(origin: .zero, size: screen.frame.size)
                let shot = bounds.contains(selected.rect) ? ShotImage(image, frame: selected.rect) :
                    ShotImage.fit(image, in: bounds.insetBy(dx: 28, dy: 72), scale: screen.scale)
                self.setBusy(false)
                canvas.showWindow(shot)
            } catch {
                guard let self, self.generation == token else { return }
                self.cancel()
                self.onError?(tr("shot.captureError"))
            }
        }
    }

    private func hideCanvases() {
        for panel in panels {
            (panel.contentView as? ShotCanvas)?.translation?.stop()
            panel.orderOut(nil)
            panel.contentView = nil
        }
        panels.removeAll()
        NSCursor.arrow.set()
    }
    private func setBusy(_ value: Bool) {
        for panel in panels { (panel.contentView as? ShotCanvas)?.busy = value }
    }

    func cancel() {
        let wasActive = isActive
        generation += 1
        work?.cancel()
        work = nil
        scrolling?.end()
        scrolling = nil
        capturing = false
        countdown?.orderOut(nil)
        countdown = nil
        result?.orderOut(nil)
        result = nil
        savePanel?.cancel(nil)
        savePanel = nil
        hideCanvases()
        if wasActive { onDismiss?() }
    }

    func closePins() {
        for panel in floating { panel.orderOut(nil) }
        floating.removeAll()
    }

    func openImage(_ data: Data, action: ImageAction) {
        cancel()
        let token = generation
        capturing = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let image = Picture.fullImage(data)
            DispatchQueue.main.async {
                guard let self, token == self.generation else { return }
                self.capturing = false
                guard let image else { self.onError?(tr("shot.imageError")); return }
                self.openImage(image, action: action)
            }
        }
    }

    private func openImage(_ image: CGImage, action: ImageAction) {
        switch action {
        case .save: saveImage(image)
        case .read: recognize(image, translate: false)
        case .translate where translationEngine == nil: recognize(image, translate: true)
        case .pin, .markup, .translate:
            guard let screen = currentScreen, let display = ShotDisplay(screen) else {
                onError?(tr("shot.imageError"))
                return
            }
            if action == .pin {
                let bounds = CGRect(origin: .zero, size: display.frame.size).insetBy(dx: 28, dy: 88)
                let size = ShotImage.fit(image, in: bounds, scale: display.scale).frame.size
                let origin = CGPoint(x: screen.frame.midX - size.width/2, y: screen.frame.midY - size.height/2)
                pin(image, frame: CGRect(origin: origin, size: size))
                return
            }
            preview(image, on: display, historyAction: action)
        }
    }

    private func finish(_ action: ShotAction, image: CGImage, frame: CGRect) {
        switch action {
        case .copy: copyImage(image)
        case .read, .translate: recognize(image, translate: action == .translate)
        case .save: saveImage(image)
        case .pin:
            cancel()
            pin(image, frame: frame)
        default: break
        }
    }

    private func copyImage(_ image: CGImage) {
        setBusy(true)
        capturing = true
        let count = monitor.board.changeCount
        let token = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = Picture.encodePNG(image)
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.cancel()
                guard self.monitor.board.changeCount == count else { self.onError?(tr("error.changed")); return }
                guard let data else { self.onError?(tr("shot.imageError")); return }
                guard data.count <= ClipBody.maxItemBytes else { self.onError?(tr("shot.tooLarge")); return }
                if !self.monitor.putCapture(.image(data, type: NSPasteboard.PasteboardType.png.rawValue)) {
                    self.onError?(tr("error.write"))
                }
            }
        }
    }

    private func recognize(_ image: CGImage, translate: Bool) {
        let token = generation
        capturing = true
        setBusy(true)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let value = autoreleasepool { try? ShotReader.text(in: image) }
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.capturing = false
                self.setBusy(false)
                guard let value else { self.cancel(); self.onError?(tr("shot.readError")); return }
                self.presentText(value, translating: translate, fromImage: true)
            }
        }
    }

    func translateText(_ text: String) {
        cancel()
        presentText(text, translating: true, fromImage: false)
    }

    private func copyText(_ text: String, dismiss: Bool = true) {
        guard !text.isEmpty else { return }
        if dismiss { cancel() }
        if !monitor.putCapture(.text(text)) { onError?(tr("error.write")) }
    }

    private func presentText(_ text: String, translating: Bool, fromImage: Bool) {
        let previous = panels.first(where: { $0.isKeyWindow }) ?? panels.first
        for panel in panels { panel.orderOut(nil) }
        let available = currentScreen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 640, height: 480)
        let content = ShotReadout(text, within: CGRect(origin: .zero, size: available.size), fromImage: fromImage)
        if previous == nil { content.back.title = tr("shot.done") }
        let panel = makePanel(content.frame.size)
        panel.title = tr(fromImage ? "shot.result" : "shot.translateAction")
        content.setFrameOrigin(.zero)
        panel.contentView = content
        panel.place(size: content.frame.size, recenter: true)
        panel.isMovableByWindowBackground = true
        content.back.tap = { [weak self, weak previous] in
            guard let self else { return }
            self.result?.orderOut(nil)
            self.result = nil
            for panel in self.panels { panel.orderFrontRegardless() }
            previous?.makeKeyAndOrderFront(nil)
        }
        content.copy.tap = { [weak self, weak content] in
            guard let content else { return }
            self?.copyText(content.result)
        }
        panel.keyHandler = { [weak content] event in
            if event.keyCode == 53 { content?.back.tap?(); return true }
            if event.keyCode == 36 || event.keyCode == 76, content?.copy.isEnabled == true {
                content?.copy.tap?(); return true
            }
            if event.modifierFlags.contains(.command) {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "c" where content?.copy.isEnabled == true: content?.copy.tap?(); return true
                case "w": content?.back.tap?(); return true
                default: break
                }
            }
            return false
        }
        result = panel
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(content.editor)
        if translating {
            DispatchQueue.main.async { [weak content] in content?.showTranslation() }
        }
    }

    private func saveImage(_ image: CGImage) {
        guard savePanel == nil else { return }
        let token = generation
        let visible = panels.filter(\.isVisible)
        let previous = visible.first(where: { $0.isKeyWindow }) ?? visible.first
        for panel in visible { panel.orderOut(nil) }
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [.png]
        dialog.canCreateDirectories = true
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        dialog.nameFieldStringValue = "Talic " + formatter.string(from: Date()) + ".png"
        savePanel = dialog
        NSApp.activate(ignoringOtherApps: true)
        dialog.begin { [weak self, weak previous, weak dialog] response in
            guard let self, token == self.generation else { return }
            self.savePanel = nil
            guard response == .OK, let url = dialog?.url else {
                for panel in visible { panel.orderFrontRegardless() }
                previous?.makeKeyAndOrderFront(nil)
                return
            }
            self.cancel()
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                do {
                    guard let data = Picture.encodePNG(image) else { throw ShotError.encoding }
                    try data.write(to: url, options: .atomic)
                } catch {
                    DispatchQueue.main.async { self?.onError?(tr("shot.saveError")) }
                }
            }
        }
    }

    private func pin(_ image: CGImage, frame: CGRect) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) })
                ?? currentScreen else { return }
        let available = screen.visibleFrame
        let fit = min(1, (available.width*0.9)/frame.width, (available.height*0.9)/frame.height)
        let size = CGSize(width: max(40, round(frame.width*fit)), height: max(40, round(frame.height*fit)))
        let panel = makePanel(size)
        panel.title = tr("shot.pinAction")
        let view = ShotPin(image: image, size: size)
        panel.contentView = view
        panel.setFrame(CGRect(x: frame.midX-size.width/2, y: frame.midY-size.height/2,
                              width: size.width, height: size.height).moved(by: .zero, within: available), display: false)
        view.onAction = { [weak self, weak panel] action in
            guard let self, let panel else { return }
            switch action {
            case .cancel:
                panel.orderOut(nil)
                self.floating.removeAll { $0 === panel }
            case .copy: self.copyImage(image)
            case .save: self.saveImage(image)
            default: break
            }
        }
        panel.keyHandler = { [weak view] event in
            if event.keyCode == 53 { view?.onAction?(.cancel); return true }
            guard event.modifierFlags.contains(.command) else { return false }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c": view?.onAction?(.copy)
            case "s": view?.onAction?(.save)
            case "w": view?.onAction?(.cancel)
            default: return false
            }
            return true
        }
        floating.append(panel)
        panel.orderFrontRegardless()
    }
}
