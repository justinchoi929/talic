import AppKit

// Finder 负责文件名和图标。背景只有方向提示，不依赖系统语言。
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let width = 580, height = 330
func color(_ rgb: Int, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func drawBackground() {
    let bounds = NSRect(x: 0, y: 0, width: width, height: height)
    NSGradient(colors: [color(0xF6FAFF), color(0xE6F0FF), color(0xD3E4FF)])!.draw(in: bounds, angle: 122)
    func glint(_ tint: Int, _ opacity: CGFloat, _ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
        let center = NSPoint(x: x, y: y)
        NSGradient(starting: color(tint, alpha: opacity), ending: color(tint, alpha: 0))!
            .draw(fromCenter: center, radius: 0, toCenter: center, radius: radius, options: [])
    }
    glint(0xFFFFFF, 0.96, 300, 152, 245)
    glint(0xFFFFFF, 0.85, 490, 30, 244)
    glint(0x9AC7FF, 0.48, 4, 295, 260)

    func curve(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ top: Bool,
               _ start: Int, _ end: Int) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: -2, y: a))
        path.curve(to: NSPoint(x: 582, y: d), controlPoint1: NSPoint(x: 147, y: b),
                   controlPoint2: NSPoint(x: 382, y: c))
        path.line(to: NSPoint(x: 582, y: top ? 332 : -2))
        path.line(to: NSPoint(x: -2, y: top ? 332 : -2))
        path.close()
        NSGradient(starting: color(start, alpha: 0.53), ending: color(end, alpha: 0.45))!
            .draw(in: path, angle: 15)
        color(0xFFFFFF, alpha: 0.62).setStroke()
        path.lineWidth = 0.65
        path.stroke()
    }
    curve(233, 365, 248, 372, true, 0xFFFFFF, 0xD9EDFF)
    curve(-14, 78, 2, 104, false, 0xDAEAFF, 0xB3D6FF)
    curve(58, -22, 101, 8, false, 0xBBD9FF, 0xE7E5FF)

    let arrow = NSBezierPath()
    arrow.lineWidth = 3.5
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.move(to: NSPoint(x: 271, y: 184))
    arrow.line(to: NSPoint(x: 308, y: 184))
    arrow.move(to: NSPoint(x: 296, y: 196))
    arrow.line(to: NSPoint(x: 308, y: 184))
    arrow.line(to: NSPoint(x: 296, y: 172))
    color(0x477EF4, alpha: 0.88).setStroke()
    arrow.stroke()
}

for scale in 1...2 {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width * scale, pixelsHigh: height * scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    drawBackground()
    NSGraphicsContext.restoreGraphicsState()
    let name = scale == 1 ? "background.png" : "background@2x.png"
    try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name))
}
