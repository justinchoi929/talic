import AppKit

// 编辑框用画布坐标，提交时才换回原图。拖动边框不改变文字的插入点。
final class ShotTextBox: NSTextView {
    enum Grip {
        case move, resize(ShotHandle)

        var cursor: NSCursor {
            switch self {
            case .move: return .openHand
            case .resize(let handle): return handle.cursor
            }
        }
    }

    private var imageOrigin = CGPoint.zero
    private var factor: CGFloat = 1
    private var available = CGRect.zero
    private var requested = CGRect.zero
    private var minimum = CGSize.zero

    // AppKit 会把编辑器边界对齐到屏幕像素，不能直接拿显示后的 frame 反推原图位置。
    private(set) var imageRect = CGRect.zero

    convenience init(mark: ShotMark, area: CGRect, zoom: ShotZoom?) {
        let visible = zoom.map { $0.project(area).intersection($0.viewport) } ?? area
        let scale = zoom?.factor ?? 1
        let box = zoom?.project(mark.rect) ?? mark.rect
        self.init(frame: box)
        imageOrigin = zoom?.origin ?? .zero
        factor = scale
        available = visible
        requested = box
        isRichText = false
        isHorizontallyResizable = false
        isVerticallyResizable = false
        drawsBackground = false
        if #available(macOS 14.0, *) { clipsToBounds = true }
        textContainerInset = CGSize(width: ShotMark.textInset.width * scale, height: ShotMark.textInset.height * scale)
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = false
        textContainer?.heightTracksTextView = false
        setAccessibilityLabel(tr("shot.text"))
        string = mark.text
        applyStyle(mark)
        if !mark.text.isEmpty { imageRect = mark.rect }
        setSelectedRange(NSRange(location: string.utf16.count, length: 0))
    }

    func applyStyle(_ mark: ShotMark) {
        let font = uiFont(CGFloat(mark.fontSize) * factor, .semibold)
        let color = NSColor(hex: mark.ink)
        // 中文回退字体的默认行高比导出时用的系统字体小，换行后会少算高度。
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = ceil(font.ascender - font.descender + font.leading)
        defaultParagraphStyle = paragraph
        textStorage?.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: string.utf16.count))
        self.font = font
        textColor = color
        insertionPointColor = color
        typingAttributes = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
        let line = paragraph.minimumLineHeight + textContainerInset.height * 2 + 2
        minimum = CGSize(width: min(available.width, max(32, ceil(font.pointSize * 1.5))),
                         height: min(available.height, max(24, line)))
        fit()
    }

    override func didChangeText() {
        super.didChangeText()
        fit()
    }

    // 手动高度作为下限。宽度和字号改变时重新折行，底部放不下就向上扩展。
    private func fit(anchoredAtBottom: Bool = false) {
        guard let container = textContainer, let layout = layoutManager else { return }
        func height(for width: CGFloat) -> CGFloat {
            let inner = max(1, width - 2 * textContainerInset.width)
            container.containerSize = CGSize(width: inner, height: CGFloat.greatestFiniteMagnitude)
            layout.ensureLayout(for: container)
            let used = max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY)
            return ceil(used) + 2 * textContainerInset.height
        }
        var box = requested
        box.size.width = min(available.width, max(box.width, minimum.width))
        var needed = height(for: box.width)
        // 整个选区的高度都不够时，只补足能容纳文字的宽度。调小字号后仍用手拉的范围。
        if needed > available.height && box.width < available.width {
            var low = box.width, high = available.width
            if height(for: high) <= available.height {
                while high - low > 1 {
                    let mid = (low + high) / 2
                    if height(for: mid) > available.height { low = mid }
                    else { high = mid }
                }
                box.size.width = min(available.width, ceil(high))
            }
            needed = height(for: box.width)
        }
        box.size.height = min(available.height, max(minimum.height, box.height, needed))
        if anchoredAtBottom { box.origin.y = requested.maxY - box.height }
        let next = box.moved(by: .zero, within: available)
        imageRect = CGRect(x: (next.minX - imageOrigin.x) / factor, y: (next.minY - imageOrigin.y) / factor,
                           width: next.width / factor, height: next.height / factor)
        if frame.size != next.size { superview?.needsLayout = true }
        superview?.setNeedsDisplay(frame.union(next).insetBy(dx: -6, dy: -6))
        frame = next
    }

    func grip(at point: CGPoint) -> Grip? {
        if let handle = ShotHandle.hit(point, in: frame) { return .resize(handle) }
        guard frame.insetBy(dx: -5, dy: -5).contains(point),
              !frame.insetBy(dx: 3, dy: 3).contains(point) else { return nil }
        return .move
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        grip(at: point) == nil ? super.hitTest(point) : nil
    }

    func adjust(_ grip: Grip, from original: CGRect, by delta: CGPoint) {
        switch grip {
        case .move:
            requested = original.moved(by: delta, within: available)
            fit()
        case .resize(let handle):
            let anchor = handle.point(in: original)
            let point = CGPoint(x: anchor.x + delta.x, y: anchor.y + delta.y)
            requested = handle.resizing(original, to: point, within: available, minimum: minimum)
            fit(anchoredAtBottom: anchor.y == original.minY)
        }
    }
}
