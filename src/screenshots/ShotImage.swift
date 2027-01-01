import AppKit

// 屏幕与历史图片共用左上角坐标。选区按原图像素对齐，不以面板分辨率导出。
struct ShotImage {
    let original: CGImage
    let frame: CGRect
    let display: NSImage

    init(_ image: CGImage, frame: CGRect) {
        original = image
        self.frame = frame
        display = NSImage(cgImage: image, size: frame.size)
    }

    static func fit(_ image: CGImage, in bounds: CGRect, scale: CGFloat) -> ShotImage {
        let size = CGSize(width: image.width, height: image.height)
        let ratio = min(1 / max(1, scale), bounds.width / size.width, bounds.height / size.height)
        let width = size.width * ratio, height = size.height * ratio
        return ShotImage(image, frame: CGRect(x: (bounds.midX - width / 2).rounded(),
                                              y: (bounds.midY - height / 2).rounded(), width: width, height: height))
    }

    var scaleX: CGFloat { CGFloat(original.width) / frame.width }
    var scaleY: CGFloat { CGFloat(original.height) / frame.height }

    func pixels(_ area: CGRect) -> CGRect {
        let clipped = area.standardized.intersection(frame)
        guard !clipped.isEmpty else { return .zero }
        let x = ((clipped.minX - frame.minX) * scaleX).rounded()
        let y = ((clipped.minY - frame.minY) * scaleY).rounded()
        let right = ((clipped.maxX - frame.minX) * scaleX).rounded()
        let bottom = ((clipped.maxY - frame.minY) * scaleY).rounded()
        return CGRect(x: x, y: y, width: right - x, height: bottom - y)
    }

    func draw(_ marks: [ShotMark], draft: ShotMark? = nil, dirty: CGRect? = nil, editing: Int? = nil) {
        for (index, mark) in marks.enumerated() where mark.tool != .cover && index != editing {
            if let dirty, mark.tool == .mosaic && !dirty.intersects(mark.rect) { continue }
            mark.draw(on: self)
        }
        if let draft, draft.tool != .cover { draft.draw(on: self) }
        // 马赛克从原图采样。即使后来在遮挡之上绘制，也不能带回已遮住的像素。
        for mark in marks where mark.tool == .cover { mark.draw(on: self) }
        if let draft, draft.tool == .cover { draft.draw(on: self) }
    }

    func render(_ area: CGRect, marks: [ShotMark], detach: Bool = false) -> CGImage? {
        let rect = pixels(area)
        guard !rect.isEmpty, let crop = original.cropping(to: rect) else { return nil }
        if marks.isEmpty && !detach { return crop }
        guard let context = bitmap(width: crop.width, height: crop.height) else { return nil }
        context.draw(crop, in: CGRect(origin: .zero, size: rect.size))
        context.translateBy(x: 0, y: rect.height)
        context.scaleBy(x: scaleX, y: -scaleY)
        context.translateBy(x: -frame.minX - rect.minX / scaleX, y: -frame.minY - rect.minY / scaleY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(marks, dirty: area)
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    private func bitmap(width: Int, height: Int) -> CGContext? {
        let rgb = original.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    // 只对马赛克覆盖的小块抽样。需要完全隐藏的信息可用实色遮挡。
    func drawMosaic(_ area: CGRect, block: CGFloat) {
        let region = area.intersection(frame)
        guard !region.isEmpty, let crop = original.cropping(to: pixels(region)),
              let tiny = bitmap(width: max(1, Int(ceil(region.width / block))),
                                     height: max(1, Int(ceil(region.height / block)))) else { return }
        tiny.interpolationQuality = .medium
        tiny.draw(crop, in: CGRect(x: 0, y: 0, width: tiny.width, height: tiny.height))
        guard let small = tiny.makeImage() else { return }
        NSImage(cgImage: small, size: region.size).draw(in: region, from: .zero, operation: .copy,
            fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none])
    }
}

enum ShotTool: String, CaseIterable {
    case rectangle, ellipse, arrow, pen, highlight, text, number, mosaic, cover

    var icon: String? {
        switch self {
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .pen: return "pencil"
        case .highlight: return "highlighter"
        case .text: return nil
        case .number: return "number.circle"
        case .mosaic: return "square.grid.3x3.fill"
        case .cover: return "rectangle.fill"
        }
    }

    var title: String { tr("shot." + rawValue) }

    // 只在已有选区时生效，T、G、P 留给识别、翻译和贴图。
    var shortcut: String {
        switch self {
        case .rectangle: return "R"
        case .ellipse: return "O"
        case .arrow: return "A"
        case .pen: return "B"
        case .highlight: return "H"
        case .text: return "X"
        case .number: return "N"
        case .mosaic: return "M"
        case .cover: return "C"
        }
    }

    var freehand: Bool { self == .pen || self == .highlight }
}

struct ShotMark: Equatable {
    static let textInset = CGSize(width: 4, height: 2)
    static let defaultFontSize = 22
    let tool: ShotTool
    var ink: Int
    let width: CGFloat
    var fontSize = defaultFontSize
    var points: [CGPoint]
    var text = ""

    init(_ tool: ShotTool, from start: CGPoint, color: Int, width: CGFloat) {
        self.tool = tool
        ink = color
        self.width = width
        points = [start]
    }

    var start: CGPoint { points[0] }
    var end: CGPoint { points[points.count - 1] }
    var rect: CGRect { CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).standardized }
    var font: NSFont { uiFont(CGFloat(fontSize), .semibold) }

    var isVisible: Bool {
        switch tool {
        case .number, .text: return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .pen, .highlight: return true
        case .arrow: return hypot(end.x-start.x, end.y-start.y) >= 4
        default: return rect.width >= 2 && rect.height >= 2
        }
    }

    mutating func extend(to point: CGPoint, constrained: Bool = false) {
        if tool.freehand {
            if hypot(end.x-point.x, end.y-point.y) >= 0.7 { points.append(point) }
            return
        }
        if tool == .number { return }
        var target = point
        if constrained && tool != .text {
            let dx = point.x-start.x, dy = point.y-start.y
            if tool == .arrow {
                let a = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
                let distance = hypot(dx, dy)
                target = .init(x: start.x + distance*cos(a), y: start.y + distance*sin(a))
            } else {
                let side = min(abs(dx), abs(dy))
                target = .init(x: start.x + (dx < 0 ? -side : side), y: start.y + (dy < 0 ? -side : side))
            }
        }
        points = [start, target]
    }

    func draw(on image: ShotImage) {
        let color = NSColor(hex: ink)
        let path = NSBezierPath()
        path.lineWidth = width
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        color.set()
        switch tool {
        case .rectangle: path.appendRoundedRect(rect, xRadius: 3, yRadius: 3)
        case .ellipse: path.appendOval(in: rect)
        case .arrow:
            let length = hypot(end.x-start.x, end.y-start.y)
            guard length > 0 else { return }
            let head = min(length * 0.50, 8 + width * 3)
            let dx = (end.x - start.x) / length, dy = (end.y - start.y) / length
            let base = CGPoint(x: end.x - head*dx, y: end.y - head*dy)
            path.move(to: start)
            path.line(to: CGPoint(x: base.x+dx*head*0.35, y: base.y+dy*head*0.35))
            path.stroke()
            path.removeAllPoints()
            path.move(to: end)
            path.line(to: .init(x: base.x - dy*head*0.46, y: base.y + dx*head*0.46))
            path.line(to: .init(x: base.x + dx*head*0.21, y: base.y + dy*head*0.21))
            path.line(to: .init(x: base.x + dy*head*0.46, y: base.y - dx*head*0.46))
            path.close()
            path.fill()
            return
        case .pen, .highlight:
            if tool == .highlight {
                color.withAlphaComponent(0.34).set()
                path.lineWidth = width * 5
            }
            path.move(to: start)
            for p in points.dropFirst() { path.line(to: p) }
            if points.count == 1 { path.relativeLine(to: .init(x: 0.01, y: 0)) }
        case .number:
            let radius = 9 + width
            let badge = NSRect(x: start.x-radius, y: start.y-radius, width: 2*radius, height: 2*radius)
            NSBezierPath(ovalIn: badge).fill()
            let foreground: NSColor = [0xFFFFFF, 0xFFD23F].contains(ink) ? .black : .white
            drawLine(text, in: badge, font: uiFont(min(15, radius+1), .bold), color: foreground, align: .center)
            return
        case .text:
            guard !text.isEmpty else { return }
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
            shadow.shadowBlurRadius = 1.5
            shadow.shadowOffset = .init(width: 0, height: -0.5)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: rect).addClip()
            let box = rect.insetBy(dx: Self.textInset.width, dy: Self.textInset.height)
            (text as NSString).draw(with: box, options: [.usesLineFragmentOrigin, .usesFontLeading],
                                    attributes: [.font: font, .foregroundColor: color, .shadow: shadow])
            NSGraphicsContext.restoreGraphicsState()
            return
        case .mosaic:
            image.drawMosaic(rect, block: 4 + width*2)
            return
        case .cover:
            // 纯色完全遮挡，不含模糊、半透明或保留原始像素的图层。
            fill(rect.integral, NSColor(hex: 0x18191F))
            return
        }
        path.stroke()
    }
}

enum ShotHandle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    private var minX: Bool { self == .topLeft || self == .left || self == .bottomLeft }
    private var minY: Bool { self == .topLeft || self == .top || self == .topRight }
    private var maxX: Bool { self == .topRight || self == .right || self == .bottomRight }
    private var maxY: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }

    func point(in rect: CGRect) -> CGPoint {
        CGPoint(x: minX ? rect.minX : (maxX ? rect.maxX : rect.midX),
                y: minY ? rect.minY : (maxY ? rect.maxY : rect.midY))
    }

    static func hit(_ point: CGPoint, in rect: CGRect) -> ShotHandle? {
        let radius = min(6, min(rect.width, rect.height) / 3)
        return allCases.first {
            let anchor = $0.point(in: rect)
            return abs(point.x-anchor.x) <= radius && abs(point.y-anchor.y) <= radius
        }
    }

    static func draw(in rect: CGRect) {
        for edge in allCases {
            let p = edge.point(in: rect)
            let dot = CGRect(x: p.x-3.5, y: p.y-3.5, width: 7, height: 7)
            fill(dot, .white, radius: 2.5)
            outline(dot, NSColor(hex: 0x2370EC), radius: 2.5, width: 1)
        }
    }

    var cursor: NSCursor {
        switch self {
        case .top, .bottom: return .resizeUpDown
        case .left, .right: return .resizeLeftRight
        default:
            #if compiler(>=6.0)
            if #available(macOS 15.0, *) {
                return .frameResize(position: minX == minY ? .topLeft : .topRight, directions: .all)
            }
            #endif
            return .crosshair
        }
    }

    func resizing(_ original: CGRect, to point: CGPoint, within bounds: CGRect,
                  minimum: CGSize = CGSize(width: 3, height: 3)) -> CGRect {
        let p = bounds.clamp(point)
        let loX = minX ? min(p.x, original.maxX - minimum.width) : original.minX
        let loY = minY ? min(p.y, original.maxY - minimum.height) : original.minY
        let hiX = maxX ? max(p.x, original.minX + minimum.width) : original.maxX
        let hiY = maxY ? max(p.y, original.minY + minimum.height) : original.maxY
        return CGRect(x: loX, y: loY, width: hiX-loX, height: hiY-loY).intersection(bounds)
    }
}

extension CGRect {
    func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: max(minX, min(p.x, maxX)), y: max(minY, min(p.y, maxY)))
    }

    func moved(by delta: CGPoint, within bounds: CGRect) -> CGRect {
        let x = max(bounds.minX, min(minX + delta.x, bounds.maxX - width))
        let y = max(bounds.minY, min(minY + delta.y, bounds.maxY - height))
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
