import AppKit

extension NSColor {
    convenience init(hex: Int, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                  green: CGFloat((hex >> 8) & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
}

// 所有尺寸共用同一组曲线，菜单栏与面板不需要加载大图。
enum Artwork {
    // 只收窄夹板，图标底板和菜单栏点击范围不变。
    static let clipboardWidthScale: CGFloat = 0.94

    // 菜单栏使用单色剪影，留出纸夹与内页之间的缝。
    static func mark(in box: NSRect, dark: Bool = false) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let width = box.width * clipboardWidthScale
        context.translateBy(x: box.midX - width / 2, y: box.minY)
        context.scaleBy(x: width / 100, y: box.height / 100)
        let path = CGMutablePath()
        path.move(to: .init(x: 21, y: 10))
        path.addQuadCurve(to: .init(x: 8, y: 25), control: .init(x: 8, y: 10))
        path.addLine(to: .init(x: 8, y: 84))
        path.addQuadCurve(to: .init(x: 24, y: 100), control: .init(x: 8, y: 100))
        path.addLine(to: .init(x: 76, y: 100))
        path.addQuadCurve(to: .init(x: 92, y: 84), control: .init(x: 92, y: 100))
        path.addLine(to: .init(x: 92, y: 25))
        path.addQuadCurve(to: .init(x: 79, y: 10), control: .init(x: 92, y: 10))
        path.addLine(to: .init(x: 79, y: 27))
        path.addLine(to: .init(x: 21, y: 27))
        path.closeSubpath()
        path.addRoundedRect(in: .init(x: 20, y: 36, width: 60, height: 52), cornerWidth: 6, cornerHeight: 6)
        let color = NSColor(hex: dark ? 0x3E68FF : 0x0137FB)
        context.setFillColor(color.cgColor)
        context.addPath(path)
        context.drawPath(using: .eoFill)
        context.addPath(CGPath(roundedRect: .init(x: 26, y: 9, width: 48, height: 13), cornerWidth: 4, cornerHeight: 4, transform: nil))
        context.addPath(CGPath(roundedRect: .init(x: 39, y: 0, width: 22, height: 15), cornerWidth: 5, cornerHeight: 5, transform: nil))
        context.fillPath()
    }

    static func menuIcon(paused: Bool) -> NSImage {
        let icon = NSImage(size: .init(width: 19, height: 18), flipped: true) { rect in
            if paused {
                let image = NSImage(systemSymbolName: "pause.circle", accessibilityDescription: tr("panel.paused"))
                image?.draw(in: NSRect(x: 1, y: 0.5, width: 17, height: 17), from: .zero,
                            operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else {
                mark(in: NSRect(x: 0.5, y: 0, width: 18, height: 18))
            }
            return true
        }
        icon.isTemplate = true
        return icon
    }

    private static func gradient(_ path: NSBezierPath, _ from: Int, _ to: Int, start: NSPoint, end: NSPoint) {
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSGradient(starting: NSColor(hex: from), ending: NSColor(hex: to))?
            .draw(from: start, to: end, options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func shadow(blur: CGFloat, offset: CGFloat, opacity: CGFloat, drawing: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(hex: 0x071646, alpha: opacity)
        shadow.shadowBlurRadius = blur
        shadow.shadowOffset = .init(width: 0, height: offset)
        shadow.set()
        drawing()
        NSGraphicsContext.restoreGraphicsState()
    }

    static func papers(in rect: NSRect, dark: Bool) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let t = NSAffineTransform()
        t.translateX(by: rect.midX, yBy: rect.midY)
        t.scale(by: rect.width / 196)
        t.concat()

        func rotate(_ angle: CGFloat, x: CGFloat, y: CGFloat, layers: () -> Void) {
            NSGraphicsContext.saveGraphicsState()
            let placement = NSAffineTransform()
            placement.translateX(by: x, yBy: y)
            placement.rotate(byDegrees: angle)
            placement.concat()
            layers()
            NSGraphicsContext.restoreGraphicsState()
        }
        func card(_ from: Int, _ to: Int) {
            let page = NSBezierPath(roundedRect: .init(x: -36, y: -43, width: 72, height: 86), xRadius: 11, yRadius: 11)
            shadow(blur: 13, offset: 6, opacity: dark ? 0.48 : 0.16) {
                NSColor(hex: to).setFill()
                page.fill()
            }
            gradient(page, from, to, start: .init(x: -23, y: -43), end: .init(x: 10, y: 45))
            NSColor.white.withAlphaComponent(0.55).setStroke()
            page.lineWidth = 1
            page.stroke()
        }
        rotate(-19, x: -22, y: -5) {
            card(0x67B7FF, 0x1345F8)
        }
        rotate(12, x: 17, y: 5) {
            card(0xFFFFFF, 0xF0F5FF)
            for (i, width) in [41, 29, 37, 22].enumerated() {
                let line = NSBezierPath(roundedRect: .init(x: -21, y: -13 + 11 * i, width: width, height: 5), xRadius: 2.5, yRadius: 2.5)
                NSColor(hex: i == 0 ? 0x3268FB : 0xC6D5EF).setFill()
                line.fill()
            }
            let clip = NSBezierPath()
            clip.move(to: .init(x: 18, y: -45))
            clip.line(to: .init(x: 18, y: -25))
            clip.curve(to: .init(x: 9, y: -25), controlPoint1: .init(x: 18, y: -19), controlPoint2: .init(x: 9, y: -19))
            clip.line(to: .init(x: 9, y: -46))
            clip.curve(to: .init(x: 24, y: -46), controlPoint1: .init(x: 9, y: -56), controlPoint2: .init(x: 24, y: -56))
            clip.lineWidth = 3.5
            clip.lineCapStyle = .round
            NSColor(hex: 0x2045CC).setStroke()
            clip.stroke()
        }
    }
}
