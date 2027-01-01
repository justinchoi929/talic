import AppKit

// 选区和标注始终使用原尺寸下的点坐标。只有预览需要在画布和图片之间换算。
final class ShotZoom: ShotBar {
    let viewport: CGRect
    let smaller = ShotButton(glyph: "minus", hint: tr("shot.zoomOut") + " (⌘−)")
    let actual = ShotButton(hint: tr("shot.zoomActual") + " (⌘1)")
    let larger = ShotButton(glyph: "plus", hint: tr("shot.zoomIn") + " (⌘+)")
    let fit = ShotButton(glyph: "arrow.down.right.and.arrow.up.left", hint: tr("shot.zoomFit") + " (⌘0)")
    private let size: CGSize
    private let minimum: CGFloat
    private let maximum: CGFloat = 4
    private var readingPosition: (CGFloat, CGPoint)?
    private(set) var factor: CGFloat
    private(set) var origin = CGPoint.zero
    var changed: (() -> Void)?

    init(size: CGSize, screen: CGSize, topInset: CGFloat) {
        self.size = size
        let top = max(54, topInset + (screen.width < 780 ? 56 : 34))
        let bottom: CGFloat = screen.width < 616 ? 134 : 98
        let sides: CGFloat = 24
        viewport = CGRect(x: sides, y: top, width: screen.width - 2 * sides, height: screen.height - top - bottom)
        factor = min(1, viewport.width / size.width)
        minimum = min(factor, viewport.height / size.height)
        super.init(frame: CGRect(x: 0, y: 0, width: 154, height: 44))
        smaller.frame = CGRect(x: 5, y: 6, width: 30, height: 32)
        actual.frame = CGRect(x: 35, y: 6, width: 48, height: 32)
        larger.frame = CGRect(x: 83, y: 6, width: 30, height: 32)
        separator(116, y: 13)
        fit.frame = CGRect(x: 119, y: 6, width: 30, height: 32)
        for button in [smaller, actual, larger, fit] {
            button.controlSize = .small
            button.symbolSize = 13
            button.pointSize = 12.5
            addSubview(button)
        }
        smaller.tap = { [weak self] in self?.step(closer: false) }
        larger.tap = { [weak self] in self?.step(closer: true) }
        actual.tap = { [weak self] in self?.setFactor(1) }
        fit.tap = { [weak self] in self?.toggleFit() }
        move(to: viewport.origin)
        updateControls()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var page: CGRect {
        CGRect(x: origin.x, y: origin.y, width: size.width * factor, height: size.height * factor)
    }

    func project(_ rect: CGRect) -> CGRect {
        CGRect(x: origin.x + rect.minX * factor, y: origin.y + rect.minY * factor,
               width: rect.width * factor, height: rect.height * factor)
    }

    func point(inImage p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - origin.x) / factor, y: (p.y - origin.y) / factor)
    }

    // 只把可见部分交给绘图上下文，放大长图时不生成整张放大位图。
    func drawImage(_ image: CGImage, in area: CGRect) {
        let rect = project(area)
        let visible = rect.intersection(viewport)
        guard !visible.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        let sx = rect.width / CGFloat(image.width), sy = rect.height / CGFloat(image.height)
        let pixels = CGRect(x: (visible.minX - rect.minX) / sx, y: (visible.minY - rect.minY) / sy,
                            width: visible.width / sx, height: visible.height / sy).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let part = image.cropping(to: pixels) else { return }
        context.saveGState()
        context.clip(to: visible)
        context.translateBy(x: rect.minX + pixels.minX * sx, y: rect.minY + pixels.maxY * sy)
        context.scaleBy(x: sx, y: -sy)
        context.interpolationQuality = .high
        context.draw(part, in: CGRect(origin: .zero, size: pixels.size))
        context.restoreGState()
    }

    private func updateControls() {
        actual.title = "\(Int((factor * 100).rounded()))%"
        smaller.isEnabled = factor > minimum
        larger.isEnabled = factor < maximum
        fit.isEnabled = factor > minimum || readingPosition != nil || minimum < 1
        fit.glyph = factor == minimum ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left"
        fit.style = factor == minimum ? .selected : .plain
        fit.setAccessibilitySelected(factor == minimum)
        fit.hint = tr(factor == minimum ? "shot.zoomRestore" : "shot.zoomFit") + " (⌘0)"
    }

    func move(to position: CGPoint) {
        let x = page.width <= viewport.width ? (viewport.midX - page.width / 2).rounded() :
            max(viewport.maxX - page.width, min(position.x, viewport.minX))
        let y = page.height <= viewport.height ? (viewport.midY - page.height / 2).rounded() :
            max(viewport.maxY - page.height, min(position.y, viewport.minY))
        origin = CGPoint(x: x, y: y)
        changed?()
    }

    func scroll(x: CGFloat, y: CGFloat) {
        move(to: CGPoint(x: origin.x + x, y: origin.y + y))
    }

    // 重新编辑时移动视口，不把屏外的文字框裁成当前可见的部分。
    func reveal(_ rect: CGRect) {
        let safe = viewport.insetBy(dx: 6, dy: 6)
        let fit = min(safe.width / rect.width, safe.height / rect.height)
        let box = project(rect)
        let tooSmall = box.width < 32 || box.height < 24
        let scale = min(tooSmall ? max(1, factor) : factor, fit)
        setFactor(scale, at: CGPoint(x: box.midX, y: box.midY))
        let projected = project(rect)
        let target = projected.moved(by: .zero, within: safe)
        if target.origin != projected.origin {
            scroll(x: target.minX - projected.minX, y: target.minY - projected.minY)
        }
    }

    func setFactor(_ value: CGFloat, at anchor: CGPoint? = nil) {
        let next = min(maximum, max(minimum, value))
        guard next != factor else { return }
        // 用按钮缩放时保留正在读的页首或页尾。双指缩放始终跟随指针。
        let y = page.minY == viewport.minY ? viewport.minY :
            (page.maxY == viewport.maxY ? viewport.maxY : viewport.midY)
        let focus = anchor.map { page.intersection(viewport).clamp($0) } ?? CGPoint(x: viewport.midX, y: y)
        let point = point(inImage: focus)
        if next == minimum { readingPosition = (factor, origin) }
        factor = next
        updateControls()
        move(to: CGPoint(x: focus.x - point.x * factor, y: focus.y - point.y * factor))
    }

    private func step(closer: Bool) {
        let next = closer ? factor * 1.25 : factor / 1.25
        setFactor((factor - 1) * (next - 1) < 0 ? 1 : next)
    }

    func toggleFit(at anchor: CGPoint? = nil) {
        if factor > minimum { setFactor(minimum); return }
        if let anchor { setFactor(1, at: anchor); return }
        let (scale, position) = readingPosition ?? (1, viewport.origin)
        factor = scale
        updateControls()
        move(to: position)
    }

    func key(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if flags == .command || flags == [.command, .shift] {
            switch event.charactersIgnoringModifiers {
            case "=", "+": step(closer: true)
            case "-", "_": step(closer: false)
            case "0": if !event.isARepeat { toggleFit() }
            case "1": setFactor(1)
            default: return false
            }
        } else if flags.isEmpty {
            switch event.keyCode {
            case 115: move(to: CGPoint(x: origin.x, y: viewport.minY))
            case 119: move(to: CGPoint(x: origin.x, y: viewport.maxY - page.height))
            case 116: scroll(x: 0, y: viewport.height * 0.9)
            case 121: scroll(x: 0, y: -viewport.height * 0.9)
            default: return false
            }
        } else { return false }
        return true
    }

    func place(beside tools: NSView, inside safe: CGRect, above: Bool) {
        let width = frame.width + 10 + tools.frame.width
        let y = min(viewport.maxY + 20, safe.maxY - tools.frame.height)
        if width <= safe.width {
            let x = (safe.midX - width / 2).rounded()
            setFrameOrigin(CGPoint(x: x, y: above ? safe.minY + 6 : y))
            tools.setFrameOrigin(CGPoint(x: frame.maxX + 10, y: frame.minY))
        } else {
            setFrameOrigin(CGPoint(x: safe.maxX - frame.width, y: safe.minY))
            tools.setFrameOrigin(CGPoint(x: (safe.midX - tools.frame.width / 2).rounded(), y: y))
        }
    }

    var thumb: CGRect? {
        guard page.height > viewport.height + 0.5 else { return nil }
        let length = max(28, viewport.height * viewport.height / page.height)
        let progress = (viewport.minY - origin.y) / (page.height - viewport.height)
        return CGRect(x: min(page.maxX, viewport.maxX) + 9,
                      y: viewport.minY + progress * (viewport.height - length), width: 4, height: length)
    }

    func hitsThumb(_ point: CGPoint) -> Bool {
        thumb?.insetBy(dx: -6, dy: -3).contains(point) == true
    }

    func dragThumb(to y: CGFloat) {
        guard let thumb else { return }
        let progress = (y - viewport.minY) / (viewport.height - thumb.height)
        move(to: CGPoint(x: origin.x, y: viewport.minY - (page.height - viewport.height) * progress))
    }
}
