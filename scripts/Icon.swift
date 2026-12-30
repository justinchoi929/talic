import AppKit

@main enum IconGenerator {
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let side = size * scale
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                let icon = Artwork.icon(side: CGFloat(side))
                icon.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
                NSGraphicsContext.restoreGraphicsState()
                let filename = "icon_\(size)x\(size)" + (scale == 1 ? "" : "@2x") + ".png"
                try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(filename))
            }
        }
    }
}

extension Artwork {
    // 以 1024 pt 的图纸绘制，图层从白瓷底、蓝色背板、内页到夹头。
    static func icon(side: CGFloat) -> NSImage {
        NSImage(size: .init(width: side, height: side), flipped: true) { _ in
            let scale = NSAffineTransform()
            let unit = side / 1024
            scale.scale(by: unit)
            scale.concat()

            func shade(_ shape: NSBezierPath, _ color: Int, _ alpha: CGFloat, _ blur: CGFloat, _ dx: CGFloat, _ dy: CGFloat) {
                let shadow = NSShadow()
                shadow.shadowColor = NSColor(hex: color, alpha: alpha)
                shadow.shadowBlurRadius = blur * unit
                shadow.shadowOffset = .init(width: dx * unit, height: dy * unit)
                NSGraphicsContext.saveGraphicsState()
                shadow.set()
                NSColor.white.setFill()
                shape.fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            func stroke(_ shape: NSBezierPath, _ hex: Int, _ opacity: CGFloat, _ width: CGFloat) {
                NSColor(hex: hex, alpha: opacity).setStroke()
                shape.lineWidth = width
                shape.stroke()
            }
            func coat(_ shape: NSBezierPath, _ colors: [Int]) {
                let rect = shape.bounds
                NSGraphicsContext.saveGraphicsState()
                shape.addClip()
                NSGradient(colors: colors.map { NSColor(hex: $0) })!.draw(
                    from: .init(x: rect.midX, y: rect.minY), to: .init(x: rect.midX, y: rect.maxY),
                    options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
                NSGraphicsContext.restoreGraphicsState()
            }
            func glint(_ shape: NSBezierPath, _ color: Int, _ alpha: CGFloat, _ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
                NSGraphicsContext.saveGraphicsState()
                shape.addClip()
                NSGradient(starting: .init(hex: color, alpha: alpha), ending: .init(hex: color, alpha: 0))?
                    .draw(fromCenter: .init(x: x, y: y), radius: 0, toCenter: .init(x: x, y: y), radius: radius, options: [])
                NSGraphicsContext.restoreGraphicsState()
            }
            func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
                NSBezierPath(roundedRect: .init(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
            }

            let tile = NSBezierPath()
            tile.move(to: .init(x: 387, y: 100))
            tile.line(to: .init(x: 637, y: 100))
            tile.curve(to: .init(x: 876, y: 171), controlPoint1: .init(x: 771, y: 100), controlPoint2: .init(x: 834, y: 116))
            tile.curve(to: .init(x: 924, y: 387), controlPoint1: .init(x: 916, y: 222), controlPoint2: .init(x: 924, y: 276))
            tile.line(to: .init(x: 924, y: 637))
            tile.curve(to: .init(x: 854, y: 876), controlPoint1: .init(x: 924, y: 771), controlPoint2: .init(x: 908, y: 834))
            tile.curve(to: .init(x: 637, y: 924), controlPoint1: .init(x: 803, y: 916), controlPoint2: .init(x: 748, y: 924))
            tile.line(to: .init(x: 387, y: 924))
            tile.curve(to: .init(x: 148, y: 853), controlPoint1: .init(x: 253, y: 924), controlPoint2: .init(x: 190, y: 908))
            tile.curve(to: .init(x: 100, y: 637), controlPoint1: .init(x: 108, y: 802), controlPoint2: .init(x: 100, y: 748))
            tile.line(to: .init(x: 100, y: 387))
            tile.curve(to: .init(x: 170, y: 148), controlPoint1: .init(x: 100, y: 253), controlPoint2: .init(x: 116, y: 190))
            tile.curve(to: .init(x: 387, y: 100), controlPoint1: .init(x: 221, y: 108), controlPoint2: .init(x: 276, y: 100))
            tile.close()
            shade(tile, 0x071032, 0.26, 23, 0, 12)
            coat(tile, [0xFFFFFF, 0xF9FAFE, 0xEEF1F9])
            stroke(tile, 0xFFFFFF, 0.82, 4)

            let placement = NSAffineTransform()
            placement.translateX(by: 512, yBy: 512)
            let size: CGFloat = side <= 32 ? 0.95 : 0.89
            placement.scaleX(by: size * clipboardWidthScale, yBy: size)
            placement.translateX(by: -512, yBy: -512)
            placement.concat()
            let board = rounded(226, 224, 572, 626, 104)
            shade(board, 0x17367D, 0.34, 42, 16, 21)
            shade(board, 0x031C72, 0.20, 12, 1, 6)
            coat(board, [0x5396FF, 0x064BFF, 0x012BD5, 0x0027CB])
            let face = rounded(230, 229, 564, 615, 100)
            coat(face, [0x0C59FF, 0x0137FB, 0x002BE2, 0x0032F2])
            glint(face, 0x467DFF, 0.8, 248, 259, 135)
            glint(face, 0x539AFF, 0.5, 765, 779, 110)
            stroke(face, 0x7BB2FF, 0.40, 3)
            stroke(board, 0x0052DA, 0.46, 2)

            let card = rounded(294, 358, 436, 434, 44)
            shade(card, 0x000951, 0.86, 35, 0, 22)
            shade(card, 0x000340, 0.60, 7, 0, 7)
            coat(card, [0x8EBBFF, 0x95C0FF, 0x80AFFF])
            glint(card, 0xD9ECFF, 0.30, 304, 380, 354)
            stroke(card, 0xD2E9FF, 0.73, 2)
            let lip = rounded(295, 359, 434, 431, 43)
            stroke(lip, 0xE8F6FF, 0.34, 2)

            let jaw = NSBezierPath()
            jaw.move(to: .init(x: 359, y: 321))
            jaw.curve(to: .init(x: 325, y: 291), controlPoint1: .init(x: 337, y: 321), controlPoint2: .init(x: 325, y: 311))
            jaw.line(to: .init(x: 325, y: 282))
            jaw.curve(to: .init(x: 365, y: 242), controlPoint1: .init(x: 325, y: 256), controlPoint2: .init(x: 338, y: 242))
            jaw.line(to: .init(x: 392, y: 242))
            jaw.curve(to: .init(x: 427, y: 206), controlPoint1: .init(x: 417, y: 242), controlPoint2: .init(x: 427, y: 231))
            jaw.curve(to: .init(x: 467, y: 166), controlPoint1: .init(x: 427, y: 179), controlPoint2: .init(x: 439, y: 166))
            jaw.line(to: .init(x: 557, y: 166))
            jaw.curve(to: .init(x: 597, y: 206), controlPoint1: .init(x: 585, y: 166), controlPoint2: .init(x: 597, y: 179))
            jaw.curve(to: .init(x: 632, y: 242), controlPoint1: .init(x: 597, y: 231), controlPoint2: .init(x: 607, y: 242))
            jaw.line(to: .init(x: 659, y: 242))
            jaw.curve(to: .init(x: 699, y: 282), controlPoint1: .init(x: 686, y: 242), controlPoint2: .init(x: 699, y: 256))
            jaw.line(to: .init(x: 699, y: 291))
            jaw.curve(to: .init(x: 665, y: 321), controlPoint1: .init(x: 699, y: 311), controlPoint2: .init(x: 687, y: 321))
            jaw.close()
            let metal = jaw.copy() as! NSBezierPath
            let depth = NSAffineTransform()
            depth.translateX(by: 0, yBy: 10)
            metal.transform(using: depth as AffineTransform)
            shade(metal, 0x000E59, 0.92, 25, 0, 23)
            shade(metal, 0x000513, 0.65, 8, 0, 8)
            coat(metal, [0xCAD3E3, 0xFFFFFF, 0x7784A1])
            stroke(metal, 0x17255D, 0.32, 2)
            coat(jaw, [0xF1F3FA, 0xFFFFFF, 0xD8DDEA, 0xF2F4F9, 0xFAFAFC, 0xDAE0ED])
            stroke(jaw, 0xA5AFC6, 0.7, 4)
            stroke(jaw, 0xFFFFFF, 0.85, 2)
            return true
        }
    }

}
