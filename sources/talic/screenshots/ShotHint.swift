import AppKit

// 截图窗口覆盖普通系统提示，把说明放在画布上，保留按钮的辅助功能名称。
class ShotButton: ActionButton {
    var hint: String { didSet { setAccessibilityLabel(hint) } }
    private var canvas: ShotCanvas? { window?.contentView as? ShotCanvas }

    init(_ title: String = "", glyph: String? = nil, hint: String, style: Style = .plain) {
        self.hint = hint
        super.init(title, glyph: glyph, style: style)
        setAccessibilityLabel(hint)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        canvas?.showHint(for: self)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        canvas?.hint.hide(for: self)
    }

    override func mouseDown(with event: NSEvent) {
        canvas?.hint.hide()
        super.mouseDown(with: event)
    }
}

final class ShotHint: TopView {
    private let font = uiFont(12, .semibold)
    private weak var target: ShotButton?
    private var pending: DispatchWorkItem?
    private(set) var text = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        wantsLayer = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // 提示可以跨过选区的边线，但不拦截拖动、标注或双击。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(for button: ShotButton, in bar: ShotBar, within safe: CGRect) {
        hide()
        target = button
        let work = DispatchWorkItem { [weak self, weak bar, weak button] in
            guard let self, let button, let bar, let canvas = self.superview,
                  self.target === button, button.hovering, !button.isHiddenOrHasHiddenAncestor,
                  button.isDescendant(of: bar), bar.isDescendant(of: canvas) else { return }
            let anchor = button.convert(button.bounds, to: canvas)
            let toolbar = bar.convert(bar.bounds, to: canvas)
            let width = min(safe.width, textWidth(button.hint, self.font) + 22)
            let height: CGFloat = 25
            let x = min(max(safe.minX, (anchor.midX - width/2).rounded()), safe.maxX - width)
            let top = toolbar.minY - height - 5, bottom = toolbar.maxY + 5
            let below = top < safe.minY || (anchor.midY > toolbar.midY && bottom + height <= safe.maxY)
            let y = below ? bottom : top
            guard y >= safe.minY, y + height <= safe.maxY else { return }
            self.text = button.hint
            self.frame = CGRect(x: x, y: y, width: width, height: height)
            self.isHidden = false
            self.needsDisplay = true
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    func hide(for button: ShotButton? = nil) {
        guard button == nil || target === button else { return }
        pending?.cancel()
        pending = nil
        target = nil
        isHidden = true
    }

    override func draw(_ dirtyRect: NSRect) {
        fill(bounds, NSColor(hex: 0x202124).withAlphaComponent(0.94), radius: 7)
        outline(bounds, .white.withAlphaComponent(0.14), radius: 7)
        drawLine(text, in: bounds, font: font, color: .white, align: .center, scale: window?.backingScaleFactor ?? 1)
    }
}
