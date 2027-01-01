import AppKit

// 落笔时确定宽度。向下空间不足时抬高编辑框，导出也用移动后的原图坐标。
final class ShotTextBox: NSTextView {
    private var imageOrigin = CGPoint.zero
    private var factor: CGFloat = 1
    private var top: CGFloat = 0
    private var bottom: CGFloat = 0

    var imageRect: CGRect {
        CGRect(x: (frame.minX - imageOrigin.x) / factor, y: (frame.minY - imageOrigin.y) / factor,
               width: frame.width / factor, height: frame.height / factor)
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        guard bottom > top else { return }
        setFrameOrigin(CGPoint(x: frame.minX, y: min(top, bottom - frame.height)))
    }

    convenience init(mark: ShotMark, area: CGRect, zoom: ShotZoom?) {
        let visible = zoom.map { $0.project(area).intersection($0.viewport) } ?? area
        let scale = zoom?.factor ?? 1
        let font = uiFont(mark.font.pointSize * scale, .semibold)
        let padding = CGSize(width: ShotMark.textInset.width * scale, height: ShotMark.textInset.height * scale)
        let line = ceil(font.ascender - font.descender + font.leading) + padding.height * 2 + 2
        var box = zoom?.project(mark.rect) ?? mark.rect
        if box.width < 3 && box.height < 3 {
            box.origin = zoom?.project(CGRect(origin: mark.start, size: .zero)).origin ?? mark.start
            box.size.width = max(132, visible.maxX - box.minX)
        }
        box.size.width = min(visible.width, max(box.width, font.pointSize * 1.5))
        box.size.height = min(visible.height, max(box.height, line))
        box = box.moved(by: .zero, within: visible)
        self.init(frame: box)
        imageOrigin = zoom?.origin ?? .zero
        factor = scale
        top = box.minY
        bottom = visible.maxY
        isRichText = false
        isHorizontallyResizable = false
        isVerticallyResizable = true
        minSize = box.size
        maxSize = CGSize(width: box.width, height: visible.height)
        textContainerInset = padding
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = true
        self.font = font
        let color = NSColor(hex: mark.ink)
        textColor = color
        insertionPointColor = color
        backgroundColor = NSColor.black.withAlphaComponent(0.07)
        wantsLayer = true
        layer?.borderColor = NSColor.systemBlue.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 4
        setAccessibilityLabel(tr("shot.text"))
    }
}
