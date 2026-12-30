import AppKit
import CoreText

// 在原图的像素空间内排版。预览、贴图、PNG 及复制都使用同一份结果。
enum ImageTypesetter {
    static func render(_ image: CGImage, paragraphs: [ImageParagraph], translations: [String]) throws -> CGImage {
        guard !paragraphs.isEmpty, paragraphs.count == translations.count else { throw ShotError.recognition }
        let width = image.width, height = image.height
        let rgb = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ShotError.tooLarge
        }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        canvas.draw(image, in: bounds)
        canvas.textMatrix = .identity
        for (paragraph, translation) in zip(paragraphs, translations) {
            try Task.checkCancellation()
            let text = translation.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text != paragraph.value, let first = paragraph.lines.first else { continue }
            let lines = paragraph.lines
            let style = sample(image, in: first.rect)
            let height = lines.map { $0.rect.height }.min() ?? first.rect.height
            let font = uiFont(height*0.92, style.bold ? .semibold : .regular)
            let attributed = NSAttributedString(string: text.replacingOccurrences(of: "\n", with: " "),
                attributes: [.font: font, .foregroundColor: style.ink])
            let typesetter = CTTypesetterCreateWithAttributedString(attributed)
            var start = 0
            let measured = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed), nil, nil, nil)
            let available = lines.reduce(CGFloat.zero) { $0 + $1.rect.width }
            let ratio = max(1, measured / max(1, available))
            for (i, row) in lines.enumerated() {
                let rect = row.rect
                let margin = min(10, max(2, height*0.22))
                let cover = rect.insetBy(dx: -margin, dy: -margin*0.61).integral.intersection(bounds)
                guard !cover.isEmpty else { continue }
                let background = i == 0 ? style.paper : sample(image, in: rect).paper
                canvas.setFillColor(background.cgColor)
                canvas.fill(cover.flipped(in: bounds))
                guard start < attributed.length else { continue }
                var count = attributed.length - start
                if i != lines.count-1 {
                    let fit = CTTypesetterSuggestLineBreak(typesetter, start, rect.width * ratio)
                    if fit > 0 { count = fit }
                }
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
                let ink = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
                start += count
                guard !ink.isEmpty, ink.width.isFinite, ink.height.isFinite else { continue }
                let centered = lines.count == 1 && (abs(rect.midX - bounds.midX) < height || style.paper.saturationComponent > 0.52)
                var target = rect.flipped(in: bounds)
                if lines.count == 1, ink.width > rect.width {
                    let desired = min(ink.width-rect.width, rect.height*22)
                    let room = space(image, after: cover, paper: background, desired: desired)
                    if centered {
                        let left = space(image, after: cover, paper: background, desired: desired, left: true)
                        target = target.insetBy(dx: -min(left,room,desired/2), dy: 0)
                    } else { target.size.width += room }
                }
                let scale = min(1, target.width/ink.width, target.height/ink.height)
                let left = centered ? target.midX - ink.width*scale/2 : target.minX
                canvas.saveGState()
                canvas.clip(to: cover.flipped(in: bounds).union(target))
                canvas.translateBy(x: left - ink.minX*scale, y: target.midY - ink.midY*scale)
                canvas.scaleBy(x: scale, y: scale)
                canvas.textPosition = .zero
                CTLineDraw(line, canvas)
                canvas.restoreGState()
            }
        }
        guard let output = canvas.makeImage() else { throw ShotError.encoding }
        return output
    }

    // 英文比原文长时，只向同色空白处排字。遇到另一列、图标或背景变化就停下。
    private static func space(_ image: CGImage, after cover: CGRect, paper: NSColor, desired: CGFloat,
                              left: Bool = false) -> CGFloat {
        let gap = min(24, ceil(cover.height*0.4))
        let extent = left ? cover.minX : CGFloat(image.width) - cover.maxX
        let width = Int(min(extent, ceil(desired)+gap, 2048)), height = min(48, Int(cover.height))
        guard width > Int(gap), height > 0 else { return 0 }
        let rect = CGRect(x: left ? cover.minX - CGFloat(width) : cover.maxX, y: cover.minY,
                          width: CGFloat(width), height: cover.height)
        guard let raster = pixels(image, in: rect, width: width, height: height),
              let data = raster.data?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        defer { withExtendedLifetime(raster) {} }
        let r = Int(paper.redComponent*255), g = Int(paper.greenComponent*255), b = Int(paper.blueComponent*255)
        for i in 0..<width {
            let x = left ? width-1-i : i
            for y in 0..<height {
                let idx = (y*width+x)*4
                if abs(Int(data[idx])-r) + abs(Int(data[idx+1])-g) + abs(Int(data[idx+2])-b) > 33 {
                    return max(0, CGFloat(i) - gap)
                }
            }
        }
        return CGFloat(width) - gap
    }

    private struct Swatch {
        var count = 0
        var r = 0, g = 0, b = 0
        mutating func add(_ red: Int, _ green: Int, _ blue: Int) {
            count += 1
            r += red
            g += green
            b += blue
        }
        var luminance: CGFloat { CGFloat(r * 2126 + g * 7152 + b * 722) / (2550000 * CGFloat(count)) }
        var color: NSColor {
            let weight = 255 * CGFloat(count)
            return NSColor(srgbRed: CGFloat(r)/weight, green: CGFloat(g)/weight, blue: CGFloat(b)/weight, alpha: 1)
        }
    }

    private static func pixels(_ image: CGImage, in rect: CGRect, width w: Int, height h: Int) -> CGContext? {
        guard let crop = image.cropping(to: rect),
              let raster = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        raster.interpolationQuality = .none
        raster.setFillColor(gray: 1, alpha: 1)
        raster.fill(CGRect(x: 0, y: 0, width: w, height: h))
        raster.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        return raster
    }

    // 对每行做小块取样，底色取主色，文字优先沿用对比明显的原色。
    private static func sample(_ image: CGImage, in rect: CGRect) -> (paper: NSColor, ink: NSColor, bold: Bool) {
        let fallback = (NSColor(hex: 0xFFFFFF), NSColor.black, false)
        let w = min(224, max(1, Int(rect.width))), h = min(42, max(1, Int(rect.height)))
        guard let raster = pixels(image, in: rect, width: w, height: h),
              let data = raster.data?.assumingMemoryBound(to: UInt8.self) else { return fallback }
        defer { withExtendedLifetime(raster) {} }
        var bins = [Int: Swatch]()
        for index in stride(from: 0, to: w*h*4, by: 4) {
            let r = Int(data[index]), g = Int(data[index+1]), b = Int(data[index+2])
            let key = (r >> 4)*256 + (g >> 4)*16 + (b >> 4)
            bins[key, default: Swatch()].add(r, g, b)
        }
        guard let paper = bins.values.max(by: { $0.count < $1.count }) else { return fallback }
        let foreground = bins.values.filter { abs($0.luminance - paper.luminance) > 0.34 }
        let ink = foreground.max(by: { $0.count < $1.count })?.color ??
            (paper.luminance > 0.55 ? NSColor(hex: 0x14161B) : .white)
        let weight = foreground.reduce(0) { $0 + $1.count }
        return (paper.color, ink, weight * 10 > w*h*3)
    }
}

private extension CGRect {
    func flipped(in bounds: CGRect) -> CGRect {
        CGRect(x: minX, y: bounds.height-maxY, width: width, height: height)
    }
}
