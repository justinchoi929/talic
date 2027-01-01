import AppKit

// 不参与命中测试，指针靠近时让出下面的画面。
final class ShotGuide: TopView {
    private let heading = tr("shot.guide")
    private let rows = [(["⌘", "A"], tr("shot.display")), (["C"], tr("shot.copyHex")),
                        (["⇧", "C"], tr("shot.copyRGB")), (["V"], tr("shot.record")),
                        ([tr("shortcut.space")], tr("shot.keyShift")), (["Esc"], tr("action.cancel"))]
    private let labelFont = uiFont(12, .medium)
    private let keyFont = uiFont(11.5, .semibold)

    init() {
        super.init(frame: .zero)
        let width = max(textWidth(heading, uiFont(12.5, .semibold))+28,
                        (rows.map { textWidth($0.1, labelFont) }.max() ?? 0)+88)
        setFrameSize(CGSize(width: width, height: CGFloat(rows.count)*24+54))
        wantsLayer = true
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(([heading] + rows.map { $0.0.joined() + " " + $0.1 }).joined(separator: "\n"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func place(in safe: CGRect, avoiding bar: CGRect, pointer: CGPoint?, loupe: CGRect) {
        var box = CGRect(origin: .init(x: safe.minX+6, y: safe.maxY-frame.height-4), size: frame.size)
        if box.intersects(bar) { box.origin.y = safe.minY+4 }
        if box != frame { frame = box }
        let covered = pointer.map { box.insetBy(dx: -10, dy: -10).contains($0) } ?? false
        isHidden = covered || box.intersects(loupe) || !safe.contains(box) || box.intersects(bar)
    }

    override func draw(_ dirtyRect: NSRect) {
        fill(bounds, NSColor(hex: 0x121419).withAlphaComponent(0.86), radius: 13)
        outline(bounds.insetBy(dx: 0.5, dy: 0.5), .white.withAlphaComponent(0.3), radius: 13, width: 0.75)
        drawLine(heading, in: CGRect(x: 14, y: 3, width: bounds.width-28, height: 33),
                 font: uiFont(12.5, .semibold), color: .white, align: .center)
        fill(CGRect(x: 12, y: 38, width: bounds.width-24, height: 0.5), .white.withAlphaComponent(0.25))
        for (index, row) in rows.enumerated() {
            let top = 45 + CGFloat(index)*24
            var right: CGFloat = 61
            for key in row.0.reversed() {
                let width = max(20, textWidth(key, keyFont)+9)
                let box = CGRect(x: right-width, y: top+3, width: width, height: 18)
                fill(box, .white.withAlphaComponent(0.1), radius: 4.5)
                outline(box, .white.withAlphaComponent(0.45), radius: 4.5)
                drawCenteredGlyphs(key, in: box, font: keyFont, color: .white, view: self)
                right = box.minX-3
            }
            drawLine(row.1, in: CGRect(x: 73, y: top, width: bounds.width-84, height: 24),
                     font: labelFont, color: .white, scale: window?.backingScaleFactor ?? 1)
        }
    }
}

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
