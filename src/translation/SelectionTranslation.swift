import AppKit

struct TranslationAnchor {
    let selection: CGRect
    let screen: CGRect

    static func resolve(_ bounds: CGRect?, mouse: CGPoint, screens: [NSScreen] = NSScreen.screens) -> TranslationAnchor? {
        guard let first = screens.first else { return nil }
        if let bounds {
            let rect = CGRect(x: bounds.minX, y: first.frame.maxY - bounds.maxY, width: bounds.width, height: bounds.height)
            if let best = screens.max(by: { rect.area(in: $0.visibleFrame) < rect.area(in: $1.visibleFrame) }),
               rect.intersects(best.visibleFrame) {
                return TranslationAnchor(selection: rect.intersection(best.visibleFrame), screen: best.visibleFrame)
            }
        }
        let display = screens.first(where: { $0.frame.contains(mouse) }) ?? first
        return TranslationAnchor(selection: CGRect(origin: mouse, size: .zero), screen: display.visibleFrame)
    }

    func place(_ size: CGSize) -> CGRect {
        let available = screen.insetBy(dx: 8, dy: 8)
        let below = selection.minY - 10 - size.height
        let above = selection.maxY + 10
        let useBelow = below >= available.minY ||
            (above + size.height > available.maxY && selection.midY >= available.midY)
        return CGRect(x: round(selection.midX-size.width/2), y: round(useBelow ? below : above),
                      width: min(size.width, available.width), height: min(size.height, available.height))
            .moved(by: .zero, within: available)
    }
}

private extension CGRect {
    func area(in screen: CGRect) -> CGFloat {
        let overlap = intersection(screen)
        return overlap.isNull ? 0 : overlap.width * overlap.height
    }
}

// 结果窗不激活 Talic，用户仍然可以在原应用里继续输入。
final class SelectionTranslation {
    let panel: Panel
    private let surface = Surface()
    private let language = ActionButton(glyph: "chevron.down", help: tr("image.language"))
    let copy = ActionButton(glyph: "doc.on.doc", help: tr("image.copyText"))
    let clipboard = ActionButton(glyph: "clipboard", help: tr("shortcut.open"))
    private let close = ActionButton(glyph: "xmark", help: tr("selection.close"))
    private let source = label("", size: 12.5, color: Ink.second)
    private let scroll = NSScrollView()
    private let output = NSTextView()
    private let retry = ActionButton(tr("image.retry"), style: .link)
    private let text: String
    private let engine: TranslationEngine
    private let anchor: TranslationAnchor
    private var pair: TranslationPair
    private var host: NSView?
    private var session = 0
    private var outside: Any?
    private var inMenu = false
    private(set) var translation: String?
    var captureShortcut: Shortcut?
    var isCapturing: () -> Bool = { false }
    var onDismiss: (() -> Void)?
    var onCopy: ((String) -> Void)?
    var onClipboard: (() -> Void)?

    init(_ selection: String, anchor: TranslationAnchor, engine: TranslationEngine) {
        let text = TranslationText.reflow(selection)
        self.text = text
        self.anchor = anchor
        self.engine = engine
        pair = TranslationPair.detect(text)
        panel = Panel(size: NSSize(width: 310, height: 112))
        panel.title = tr("selection.title")
        panel.contentView = surface
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = false
        surface.corner = 17
        surface.content.add(language, copy, clipboard, close, source, scroll, retry)
        for button in [language, copy, clipboard, close] { button.symbolSize = 13 }
        language.symbolSize = 10
        language.pointSize = 12
        language.tint = Ink.accent
        source.stringValue = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        source.maximumNumberOfLines = 1
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        output.isEditable = false
        output.isSelectable = true
        output.isRichText = false
        output.drawsBackground = false
        output.isHorizontallyResizable = false
        output.isVerticallyResizable = true
        output.textContainer?.lineFragmentPadding = 0
        output.textContainer?.widthTracksTextView = true
        output.textContainerInset = .zero
        output.isAutomaticLinkDetectionEnabled = false
        scroll.documentView = output
        close.tap = { [weak self] in self?.onDismiss?() }
        copy.tap = { [weak self] in
            guard let self, let translation = self.translation else { return }
            self.onCopy?(translation)
        }
        clipboard.tap = { [weak self] in self?.onClipboard?() }
        retry.tap = { [weak self] in self?.translate() }
        language.tap = { [weak self] in self?.chooseLanguage() }
        panel.keyHandler = { [weak self] event in
            guard event.keyCode == 53 else { return false }
            self?.onDismiss?()
            return true
        }
    }

    func show() {
        // 仅在浮窗可见时监听外部交互，不读取输入文字或吞掉原应用的操作。
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]) {
            [weak self] event in self?.outsideInteraction(event)
        }
        translate()
    }

    func outsideInteraction(_ event: NSEvent) {
        guard !inMenu, panel.attachedSheet == nil, !isCapturing() else { return }
        // 全局按键事件可能先于截图热键回调送达。
        if event.type == .keyDown, let captureShortcut, Shortcut.from(event) == captureShortcut { return }
        onDismiss?()
    }

    func dismiss() {
        session += 1
        if let outside { NSEvent.removeMonitor(outside) }
        outside = nil
        host?.removeFromSuperview()
        host = nil
        panel.orderOut(nil)
    }

    private func chooseLanguage() {
        let menu = pair.menu { [weak self] selected in
            guard let self, selected != self.pair else { return }
            self.pair = selected
            self.translate()
        }
        inMenu = true
        menu.present(at: language)
        inMenu = false
    }

    private func translate() {
        session += 1
        let version = session
        translation = nil
        host?.removeFromSuperview()
        display(tr("image.working"))
        if !panel.isVisible { panel.orderFrontRegardless() }
        let view = engine.makeView(pair, [text]) { [weak self] response in
            DispatchQueue.main.async {
                guard let self, self.session == version else { return }
                self.host?.removeFromSuperview()
                self.host = nil
                if case .success(let values) = response, let result = values.first, !result.isEmpty {
                    let value = TranslationText.restoreBreaks(in: result, from: self.text)
                    self.translation = value
                    self.display(value)
                } else {
                    self.display(tr("image.failed"), failed: true)
                }
            }
        }
        host = view
        view.frame = CGRect(x: 20, y: 30, width: 1, height: 1)
        surface.content.addSubview(view)
    }

    private func display(_ value: String, failed: Bool = false) {
        let ready = translation != nil
        let short = ready && value.count <= 24 && !value.contains("\n")
        language.title = pair.title
        language.setAccessibilityLabel(pair.title)
        let width = min(anchor.screen.width - 16, max(textWidth(pair.title, uiFont(12, .medium))+146,
            text.count > 45 || value.count > 48 ? 388 : 304))
        let column = width - 36
        language.frame = NSRect(x: 11, y: 8, width: min(column-68, textWidth(pair.title, uiFont(12,.medium))+32), height: 26)
        close.frame = NSRect(x: width-35, y: 8, width: 26, height: 26)
        clipboard.frame = close.frame.offsetBy(dx: -30, dy: 0)
        copy.frame = clipboard.frame.offsetBy(dx: -30, dy: 0)
        copy.isHidden = !ready
        source.frame = NSRect(x: 16, y: 39, width: column+4, height: 19)
        retry.isHidden = !failed
        retry.frame = NSRect(x: width-75, y: 61, width: 62, height: 28)
        let lineWidth = column - (failed ? 60 : 0)
        output.frame = CGRect(x: 0, y: 0, width: lineWidth, height: 24)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = 3
        output.textStorage?.setAttributedString(NSAttributedString(string: value, attributes: [
            .font: uiFont(short ? 19 : 15, short ? .semibold : .regular),
            .foregroundColor: ready ? Ink.text : Ink.second, .paragraphStyle: style
        ]))
        output.setSelectedRange(.init(location: 0, length: 0))
        if let container = output.textContainer, let layout = output.layoutManager {
            layout.ensureLayout(for: container)
            let needed = max(24,ceil(layout.usedRect(for: container).height)+2)
            let height = min(needed, 212, max(24, anchor.screen.height-110))
            scroll.frame = CGRect(x: 18, y: 63, width: lineWidth, height: height)
            output.setFrameSize(NSSize(width: lineWidth, height: needed))
            scroll.contentView.scroll(to: .zero)
            panel.setFrame(anchor.place(CGSize(width: width, height: height+80)), display: true)
            surface.layoutSubtreeIfNeeded()
        }
    }

    deinit {
        if let outside { NSEvent.removeMonitor(outside) }
    }
}
