import AppKit

final class ShotReadout: ShotBar {
    let editor = NSTextView()
    let back = ActionButton(tr("shot.back"))
    let translate = ActionButton(tr("shot.translateAction"), glyph: "character.bubble", help: tr("shot.translateHelp"), style: .filled)
    let copy = ActionButton(tr("shot.copyText"), style: .accent)
    private let title = label("", size: 14, weight: .semibold)
    var result: String {
        let selected = editor.selectedRange()
        return selected.length > 0 ? (editor.string as NSString).substring(with: selected) : editor.string
    }

    init(_ text: String, within bounds: CGRect, fromImage: Bool = true) {
        let w = min(440, bounds.width-28), h = min(322, bounds.height-36)
        super.init(frame: CGRect(x: (bounds.midX-w/2).rounded(), y: (bounds.midY-h/2).rounded(), width: w, height: h))
        title.stringValue = tr(fromImage ? "shot.result" : "shot.translateAction")
        if !fromImage { back.title = tr("action.cancel") }
        title.frame = CGRect(x: 19, y: 14, width: w-38, height: 23)
        let scroll = NSScrollView(frame: CGRect(x: 16, y: 47, width: w-32, height: h-111))
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 10
        scroll.backgroundColor = .textBackgroundColor
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        editor.frame = CGRect(origin: .zero, size: scroll.contentSize)
        editor.isEditable = false
        editor.isSelectable = !text.isEmpty
        editor.isRichText = false
        editor.font = uiFont(14)
        editor.textContainerInset = CGSize(width: 8, height: 10)
        editor.textContainer?.widthTracksTextView = true
        editor.autoresizingMask = .width
        editor.string = text.isEmpty ? tr("shot.noText") : text
        editor.isAutomaticLinkDetectionEnabled = false
        scroll.documentView = editor
        copy.isEnabled = !text.isEmpty
        translate.isEnabled = !text.isEmpty
        translate.frame = CGRect(x: w-248, y: h-49, width: 108, height: 33)
        translate.tap = { [weak self] in self?.showTranslation() }
        copy.frame = CGRect(x: w-131, y: h-49, width: 115, height: 33)
        back.frame = CGRect(x: 12, y: h-49, width: 65, height: 33)
        add(title, scroll, back, translate, copy)
    }

    // 从当前文本视图的原生菜单调用系统翻译。保留系统的选语种、朗读、拷贝译文和离线偏好。
    func showTranslation() {
        guard translate.isEnabled, let window else { return }
        window.makeFirstResponder(editor)
        if editor.selectedRange().length == 0 { editor.selectAll(nil) }
        let range = editor.selectedRange()
        editor.scrollRangeToVisible(NSRange(location: range.location, length: 0))
        let point = editor.firstRect(forCharacterRange: NSRange(location: range.location, length: 1), actualRange: nil)
        guard let event = NSEvent.mouseEvent(with: .rightMouseDown,
                  location: window.convertPoint(fromScreen: CGPoint(x: point.midX, y: point.midY)),
                  modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
              let menu = editor.menu(for: event) else { title.stringValue = tr("shot.translateHint"); return }
        menu.update()
        let names = ["翻译", "翻譯", "Translate"]
        guard let index = menu.items.firstIndex(where: { item in
            item.isEnabled && names.contains(where: { item.title.hasPrefix($0) })
        }) else { title.stringValue = tr("shot.translateHint"); return }
        menu.performActionForItem(at: index)
    }
}

final class ShotPin: TopView {
    private let image: NSImage
    private let close = ActionButton(glyph: "xmark", help: tr("shot.pinClose"), style: .filled)
    private var tracking: NSTrackingArea?
    var onAction: ((ShotAction) -> Void)?
    private(set) var originalSize: CGSize
    private var zoom: CGFloat = 1

    init(image: CGImage, size: CGSize) {
        self.image = NSImage(cgImage: image, size: size)
        originalSize = size
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.masksToBounds = true
        layer?.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
        layer?.borderWidth = 0.5
        close.isHidden = true
        close.symbolSize = 10
        close.radius = 12
        close.wantsLayer = true
        close.layer?.cornerRadius = 12
        close.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.94).cgColor
        close.tint = .black
        close.style = .plain
        close.tap = { [weak self] in self?.onAction?(.cancel) }
        addSubview(close)
        toolTip = tr("shot.pinInfo")
        setAccessibilityLabel(tr("shot.pinAction"))
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        drawImage(image, in: bounds)
    }
    override func layout() {
        super.layout()
        close.frame = CGRect(x: 5, y: 5, width: 24, height: 24)
    }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        tracking = area
        addTrackingArea(area)
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { close.isHidden = false }
    override func mouseExited(with event: NSEvent) { close.isHidden = true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { resize(1) }
        else { window?.performDrag(with: event) }
    }
    override func magnify(with event: NSEvent) { resize(zoom * (1 + event.magnification)) }
    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY / (event.hasPreciseScrollingDeltas ? 380 : 18)
        resize(zoom * exp(delta))
    }
    func resize(_ factor: CGFloat) {
        guard let window, let available = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        let maxZoom = min(available.width/originalSize.width, available.height/originalSize.height)
        let minZoom = min(maxZoom, max(40/originalSize.width, 40/originalSize.height, 0.08))
        zoom = min(maxZoom, max(minZoom, factor))
        let w = round(originalSize.width*zoom), h = round(originalSize.height*zoom)
        let frame = CGRect(x: window.frame.midX-w/2, y: window.frame.midY-h/2, width: w, height: h)
        window.setFrame(frame.moved(by: .zero, within: available), display: true)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.command(tr("menu.copy"), icon: "doc.on.doc", key: "c") { [weak self] in self?.onAction?(.copy) }
        menu.command(tr("shot.saveAction"), icon: "square.and.arrow.down", key: "s") { [weak self] in self?.onAction?(.save) }
        menu.divider()
        menu.command(tr("shot.actual"), icon: "arrow.up.left.and.arrow.down.right") { [weak self] in self?.resize(1) }
        let item = NSMenuItem(title: tr("shot.opacity"), action: nil, keyEquivalent: "")
        let opacity = NSMenu()
        for amount in [100, 80, 60, 40] {
            let alpha = CGFloat(amount)/100
            opacity.command("\(amount)%", checked: window?.alphaValue == alpha) { [weak self] in self?.window?.alphaValue = alpha }
        }
        item.submenu = opacity
        menu.addItem(item)
        menu.divider()
        menu.command(tr("shot.close"), icon: "xmark", key: "w") { [weak self] in self?.onAction?(.cancel) }
        return menu
    }
}
