import AppKit

private extension RGB {
    // 只把目标像素转换一次。NSBitmapImageRep.colorAt 会把部分 sRGB 图片当成校准 RGB。
    init?(tile: CGImage, x: Int, y: Int) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(tile, in: CGRect(x: -x, y: 1 + y - tile.height, width: tile.width, height: tile.height))
        let alpha = Int(bytes[3])
        func channel(_ index: Int) -> Int {
            alpha == 0 ? 0 : min(255, (Int(bytes[index]) * 255 + alpha/2) / alpha)
        }
        r = channel(0)
        g = channel(1)
        b = channel(2)
        a = alpha
        withExtendedLifetime(context) {}
    }
}

// 放大镜和滴管使用同一块原图像素。只合成指针附近的标注，不读取屏幕上的遮罩和工具栏。
struct ShotSample {
    let color: RGB
    let tile: CGImage
    let offset: CGPoint
    static let radius = CGPoint(x: 9, y: 5)

    init?(_ image: ShotImage, at point: CGPoint, marks: [ShotMark]) {
        guard image.frame.contains(point) else { return nil }
        let x = floor((point.x - image.frame.minX) * image.scaleX)
        let y = floor((point.y - image.frame.minY) * image.scaleY)
        let rect = CGRect(x: x - Self.radius.x, y: y - Self.radius.y,
                          width: 2 * Self.radius.x + 1, height: 2 * Self.radius.y + 1)
        let pixels = rect.intersection(CGRect(x: 0, y: 0, width: image.original.width, height: image.original.height))
        let region = CGRect(x: image.frame.minX + pixels.minX / image.scaleX,
                            y: image.frame.minY + pixels.minY / image.scaleY,
                            width: pixels.width / image.scaleX, height: pixels.height / image.scaleY)
        guard let tile = image.render(region, marks: marks),
              let pixel = RGB(tile: tile, x: Int(x-pixels.minX), y: Int(y-pixels.minY)) else { return nil }
        self.tile = tile
        offset = CGPoint(x: pixels.minX - rect.minX, y: pixels.minY - rect.minY)
        color = pixel
    }
}

final class ShotLoupe: TopView {
    private var sample: ShotSample?
    private let step: CGFloat = 7
    private let caption: CGFloat = 30
    var rgb = false { didSet { if rgb != oldValue { needsDisplay = true } } }
    var color: RGB? { isHidden ? nil : sample?.color }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: (2 * ShotSample.radius.x+1) * step,
                                 height: (2 * ShotSample.radius.y+1) * step + caption))
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.masksToBounds = true
        layer?.borderWidth = 0.7
        layer?.borderColor = NSColor.white.withAlphaComponent(0.5).cgColor
        isHidden = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ sample: ShotSample, near p: CGPoint, within safe: CGRect, avoiding bar: CGRect) {
        self.sample = sample
        let dx = frame.width + 17, dy = frame.height + 17
        let x = p.x+dx <= safe.maxX ? p.x+17 : p.x-dx
        let y = p.y+dy <= safe.maxY ? p.y+17 : p.y-dy
        var box = CGRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: frame.size).moved(by: .zero, within: safe)
        if box.intersects(bar) {
            let other = box.offsetBy(dx: 0, dy: y > p.y ? -dy-17 : dy+17)
            if safe.contains(other) { box = other }
        }
        frame = box
        isHidden = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let sample else { return }
        fill(bounds, NSColor(hex: 0x17191F))
        let pixels = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height-caption)
        let rect = CGRect(x: sample.offset.x * step, y: sample.offset.y * step,
                          width: CGFloat(sample.tile.width)*step, height: CGFloat(sample.tile.height)*step)
        NSImage(cgImage: sample.tile, size: rect.size).draw(in: rect, from: .zero, operation: .sourceOver,
            fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none])
        let cross = NSColor.systemBlue.withAlphaComponent(0.28)
        fill(CGRect(x: pixels.midX-step/2, y: 0, width: step, height: pixels.height), cross)
        fill(CGRect(x: 0, y: pixels.midY-step/2, width: pixels.width, height: step), cross)
        let center = CGRect(x: pixels.midX-step/2, y: pixels.midY-step/2, width: step, height: step)
        fill(center, sample.color.color)
        outline(center.insetBy(dx: -1, dy: -1), .black, radius: 0, width: 1)
        outline(center, .white, radius: 0, width: 1)
        let swatch = CGRect(x: 11, y: pixels.maxY+8, width: 14, height: 14)
        fill(swatch, sample.color.color, radius: 4)
        outline(swatch, .white.withAlphaComponent(0.55), radius: 4)
        let color = sample.color
        let text = rgb ? "\(color.r), \(color.g), \(color.b)" : color.hex
        drawCenteredGlyphs(text, in: CGRect(x: 26, y: pixels.maxY, width: bounds.width-32, height: caption),
                           font: NSFont.monospacedSystemFont(ofSize: rgb ? 11 : 12.5, weight: .medium),
                           color: .white, view: self)
    }
}
