import AppKit
import CoreText

extension NSView {
    var dark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    func add(_ children: NSView...) { for child in children { addSubview(child) } }
}

class TopView: NSView {
    override var isFlipped: Bool { true }
}

enum Ink {
    static func adaptive(_ light: Int, _ dark: Int) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light) }
    }

    static let text = adaptive(0x17191F, 0xF3F4F7)
    static let second = adaptive(0x343944, 0xE8EAEE)
    static let quiet = adaptive(0x333841, 0xE1E3E7)
    static let accent = adaptive(0x184FED, 0x80A6FF)
    static let selection = adaptive(0xBDD4FF, 0x2763BC)
    static let selectedText = adaptive(0x10234D, 0xF0F5FF)
    static let selectedInfo = adaptive(0x243C63, 0xE4EEFF)
    static let paper = adaptive(0xFFFFFF, 0x242529)
    static let surface = adaptive(0xF6F7FA, 0x1C1D21)
    static let hover = NSColor.labelColor.withAlphaComponent(0.055)
    static let divider = NSColor.labelColor.withAlphaComponent(0.105)
    static let star = adaptive(0xE29308, 0xFFD058)
    static let warning = adaptive(0xBF511C, 0xFFAD68)
    static let destructive = adaptive(0xCE3137, 0xFF7373)
}

extension ClipKind {
    var icon: String {
        switch self {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .color: return "paintpalette"
        case .image: return "photo"
        case .file: return "folder"
        }
    }

    var tint: NSColor {
        switch self {
        case .text: return Ink.adaptive(0x3366ED, 0x86ACFF)
        case .link: return Ink.adaptive(0x068E80, 0x67D4C2)
        case .code: return Ink.adaptive(0x8250CD, 0xC2A4FF)
        case .image: return Ink.adaptive(0x418AAF, 0x90C8FF)
        case .file: return Ink.adaptive(0xC47812, 0xFFBC62)
        case .color: return Ink.adaptive(0xDC5E85, 0xFF9FBC)
        }
    }
}

extension RGB {
    var color: NSColor {
        NSColor(srgbRed: CGFloat(r)/255, green: CGFloat(g)/255, blue: CGFloat(b)/255, alpha: CGFloat(a)/255)
    }
}

func uiFont(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
    NSFont.systemFont(ofSize: size, weight: weight)
}

enum PanelFont {
    static let search = uiFont(15.5)
    static let filter = uiFont(12.5, .medium)
    static let title = uiFont(13.5, .medium)
    static let code = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .medium)
    static let detail = uiFont(11.5)
    static let shortcut = NSFont.monospacedDigitSystemFont(ofSize: detail.pointSize, weight: .regular)
}

func fill(_ rect: NSRect, _ color: NSColor, radius: CGFloat = 0) {
    color.setFill()
    if radius == 0 { rect.fill() }
    else { NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill() }
}

func outline(_ rect: NSRect, _ color: NSColor, radius: CGFloat, width: CGFloat = 0.5) {
    let line = NSBezierPath(roundedRect: rect.insetBy(dx: width / 2, dy: width / 2), xRadius: radius, yRadius: radius)
    color.setStroke()
    line.lineWidth = width
    line.stroke()
}

func textWidth(_ string: String, _ font: NSFont) -> CGFloat {
    ceil((string as NSString).size(withAttributes: [.font: font]).width)
}

// 单个按键和计时数字按字形的可见边界居中，不计字体为下行字母留出的空白。
func drawCenteredGlyphs(_ string: String, in rect: NSRect, font: NSFont, color: NSColor, view: NSView) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let text = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
    let line = CTLineCreateWithAttributedString(text)
    let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    let scale = view.window?.backingScaleFactor ?? 1
    context.saveGState()
    if view.isFlipped {
        context.translateBy(x: 0, y: rect.midY*2)
        context.scaleBy(x: 1, y: -1)
    }
    context.textMatrix = .identity
    context.textPosition = CGPoint(x: round((rect.midX-ink.midX)*scale)/scale,
                                   y: round((rect.midY-ink.midY)*scale)/scale)
    CTLineDraw(line, context)
    context.restoreGState()
}

func drawLine(_ string: String, in rect: NSRect, font: NSFont, color: NSColor,
              align: NSTextAlignment = .left, match: [String] = [], scale: CGFloat = 1) {
    guard rect.width > 0, !string.isEmpty else { return }
    let style = NSMutableParagraphStyle()
    style.alignment = align
    style.lineBreakMode = .byTruncatingTail
    let attributed = NSMutableAttributedString(string: string,
        attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    for token in match {
        let range = (string as NSString).range(of: token, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive])
        if range.location != NSNotFound {
            attributed.addAttributes([.foregroundColor: Ink.accent, .underlineStyle: NSUnderlineStyle.single.rawValue], range: range)
        }
    }
    let height = ceil(attributed.size().height)
    let y = round((rect.midY - height / 2) * scale) / scale
    attributed.draw(in: NSRect(x: rect.minX, y: y, width: rect.width, height: height + 2))
}

func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .medium, color: NSColor = Ink.second) -> NSImage? {
    let scale = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
    let style = scale.applying(.init(paletteColors: [color]))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(style)
}

func drawIcon(_ name: String, at center: NSPoint, size: CGFloat, color: NSColor,
              weight: NSFont.Weight = .medium, alignedIn view: NSView? = nil) {
    guard let icon = symbol(name, size: size, weight: weight, color: color) else { return }
    // SF Symbols 的留白不一定对称。把符号的对齐框换算到翻转坐标，再对齐到设备像素。
    let scale = view?.window?.backingScaleFactor ?? 1
    let box = view == nil ? NSRect(origin: .zero, size: icon.size) : icon.alignmentRect
    let x = round((center.x - box.midX) * scale) / scale
    let y = round((center.y - icon.size.height + box.midY) * scale) / scale
    let rect = NSRect(origin: .init(x: x, y: y), size: icon.size)
    icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

func drawImage(_ image: NSImage, in rect: NSRect, radius: CGFloat = 0, crop: Bool = false) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
    let x = rect.width / image.size.width
    let y = rect.height / image.size.height
    let scale = crop ? max(x, y) : min(x, y)
    let width = image.size.width * scale
    let height = image.size.height * scale
    let target = NSRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    image.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1,
               respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
}

func label(_ value: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = Ink.text) -> NSTextField {
    let field = NSTextField(labelWithString: value)
    field.textColor = color
    field.font = uiFont(size, weight)
    field.lineBreakMode = .byTruncatingTail
    return field
}

class ActionButton: NSButton {
    enum Style { case plain, accent, filled, link, danger, selected }
    var tap: (() -> Void)?
    var style: Style = .plain { didSet { needsDisplay = true } }
    var glyph: String? { didSet { needsDisplay = true } }
    var shortcut: String = "" { didSet { needsDisplay = true } }
    var pointSize: CGFloat = 13
    var symbolSize: CGFloat = 14
    var tint: NSColor? { didSet { needsDisplay = true } }
    var radius: CGFloat = 8
    // 只收窄底色，点击和悬停仍使用整个按钮。
    var bezelInset: NSSize = .zero
    var bezelRect: NSRect { bounds.insetBy(dx: bezelInset.width, dy: bezelInset.height) }
    private var titleFont: NSFont {
        uiFont(pointSize, style == .accent || style == .selected ? .semibold : .medium)
    }
    private var glyphSpace: CGFloat {
        glyph == nil || title.isEmpty ? 0 : symbolSize + 7
    }
    var labelWidth: CGFloat { glyphSpace + textWidth(title, titleFont) }
    private(set) var hovering = false { didSet { needsDisplay = true } }
    private var hoverArea: NSTrackingArea?

    init(_ title: String = "", glyph: String? = nil, help: String? = nil, style: Style = .plain) {
        self.glyph = glyph
        self.style = style
        super.init(frame: .zero)
        self.title = title
        self.toolTip = help
        isBordered = false
        focusRingType = .none
        setButtonType(.momentaryChange)
        target = self
        action = #selector(invoke)
        if let help { setAccessibilityLabel(help) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    @objc private func invoke() { tap?() }

    override func updateTrackingAreas() {
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        hoverArea = area
        addTrackingArea(area)
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func viewDidMoveToWindow() { hovering = false }

    override func draw(_ dirtyRect: NSRect) {
        let active = hovering && isEnabled
        let pressed = isHighlighted && isEnabled
        let bezel = bezelRect
        let foreground: NSColor
        switch style {
        case .accent:
            let top = NSColor(hex: active ? 0x367CF8 : 0x4B8BFF)
            let bottom = NSColor(hex: active ? 0x133FEA : 0x2654EF)
            let path = NSBezierPath(roundedRect: bezel, xRadius: radius, yRadius: radius)
            NSGradient(starting: top, ending: bottom)?.draw(in: path, angle: 72)
            outline(bezel, .white.withAlphaComponent(0.38), radius: radius, width: 0.8)
            foreground = .white
        case .filled:
            fill(bezel, active ? Ink.divider : Ink.hover, radius: radius)
            foreground = Ink.text
        case .selected:
            fill(bezel, .white.withAlphaComponent(dark ? 0.17 : 0.70), radius: radius)
            outline(bezel, .white.withAlphaComponent(dark ? 0.19 : 0.75), radius: radius)
            foreground = dark ? Ink.text : Ink.accent
        default:
            if active { fill(bezel, Ink.hover, radius: radius) }
            foreground = tint ?? (style == .link ? Ink.accent : (style == .danger ? Ink.destructive : (active ? Ink.text : Ink.second)))
        }
        if pressed { fill(bezel, .black.withAlphaComponent(0.09), radius: radius) }
        let color = isEnabled ? foreground : foreground.withAlphaComponent(0.45)
        let f = titleFont
        let sf = uiFont(12, .medium)
        let glyphSpace = self.glyphSpace
        let keySpace: CGFloat = shortcut.isEmpty ? 0 : textWidth(shortcut, sf) + 17
        let titleWidth = min(textWidth(title, f) + (controlSize == .small ? 0 : 1), bounds.width - glyphSpace - keySpace)
        let start = round((bounds.width - glyphSpace - keySpace - titleWidth) / 2)
        let alignment = controlSize == .small ? self : nil
        let trailing = imagePosition == .imageTrailing
        if let glyph {
            let x = start + symbolSize / 2 + (trailing ? titleWidth + 7 : 0)
            drawIcon(glyph, at: .init(x: title.isEmpty ? bounds.midX : x, y: bounds.midY),
                     size: symbolSize, color: color, alignedIn: alignment)
        }
        drawLine(title, in: .init(x: trailing ? start : start + glyphSpace, y: 0, width: titleWidth, height: bounds.height),
                 font: f, color: color, scale: alignment?.window?.backingScaleFactor ?? 1)
        if !shortcut.isEmpty {
            let rect = NSRect(x: start + glyphSpace + titleWidth + 7, y: bounds.midY - 9.5, width: keySpace - 7, height: 19)
            let primary = style == .accent
            fill(rect, primary ? .white.withAlphaComponent(0.18) : Ink.hover, radius: 4.5)
            drawCenteredGlyphs(shortcut, in: rect, font: sf, color: primary ? .white : Ink.second, view: self)
        }
    }
}

/// 窗口服务器负责实时模糊和透色。独立图层只调整明暗，滚动时不用重画。
private final class GlassHighlight: TopView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshTransparency(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func refreshTransparency(_ notification: Notification) { needsDisplay = true }

    override func setFrameSize(_ newSize: NSSize) {
        if frame.size != newSize { needsDisplay = true }
        super.setFrameSize(newSize)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width, h = bounds.height
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            fill(bounds, Ink.surface)
            return
        }
        let veil: NSColor = dark ? .black : .white
        let opacity: [CGFloat] = dark ? [0.55, 0.58, 0.56] : [0.32, 0.26, 0.29]
        NSGradient(colors: opacity.map { veil.withAlphaComponent($0) })?
            .draw(from: .zero, to: .init(x: w, y: h), options: [])
        NSGradient(starting: .white.withAlphaComponent(dark ? 0.065 : 0.24), ending: .white.withAlphaComponent(0))?
            .draw(from: .zero, to: .init(x: 0, y: min(95, h * 0.26)), options: [])
    }
}

final class Surface: TopView {
    let material = NSVisualEffectView()
    private let highlight = GlassHighlight()
    let content = TopView()
    var corner: CGFloat = 21 { didSet { layer?.cornerRadius = corner } }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = corner
        layer?.cornerCurve = .continuous
        updateRim()
        layer?.borderWidth = 0.8
        material.blendingMode = .behindWindow
        material.material = .hudWindow
        material.state = .active
        add(material, highlight, content)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // CALayer 默认描边为黑色。初次挂载未必发生外观切换，必须先赋色。
    private func updateRim() {
        layer?.borderColor = NSColor.white.withAlphaComponent(dark ? 0.21 : 0.67).cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateRim()
        redraw(content)
    }

    private func redraw(_ view: NSView) {
        view.needsDisplay = true
        for child in view.subviews { redraw(child) }
    }

    override func layout() {
        super.layout()
        material.frame = bounds
        highlight.frame = bounds
        content.frame = bounds
    }
}

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var keyHandler: ((NSEvent) -> Bool)?
    var onResign: (() -> Void)?

    init(size: NSSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        animationBehavior = .none
        isMovableByWindowBackground = false
        isFloatingPanel = true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyHandler?(event) == true { return }
        super.sendEvent(event)
    }

    override func resignKey() {
        super.resignKey()
        onResign?()
    }

    func place(size: NSSize, recenter: Bool) {
        let mouse = NSEvent.mouseLocation
        let screen = (recenter ? nil : self.screen) ?? NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        guard let available = screen?.visibleFrame else { return }
        let size = NSSize(width: min(size.width, available.width), height: min(size.height, available.height))
        let anchor = recenter ? NSPoint(x: available.midX, y: available.midY + available.height * 0.045)
                              : NSPoint(x: frame.midX, y: frame.midY)
        let x = min(max(available.minX, anchor.x - size.width / 2), available.maxX - size.width)
        let y = min(max(available.minY, anchor.y - size.height / 2), available.maxY - size.height)
        setFrame(.init(x: round(x), y: round(y), width: size.width, height: size.height), display: false)
    }
}
