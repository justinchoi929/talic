import AppKit

enum ShotAction: String, CaseIterable {
    case undo, redo, read, translate, pin, save, cancel, copy

    var title: String { tr("shot." + rawValue) }
    var icon: String {
        switch self {
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .read: return "text.viewfinder"
        case .translate: return "character.bubble"
        case .pin: return "pin"
        case .save: return "square.and.arrow.down"
        case .cancel: return "xmark"
        case .copy: return "checkmark"
        }
    }
}

// 磨砂取自冻结的画面，不会透出截图之后发生的变化。
class ShotBar: TopView {
    let glass = NSVisualEffectView()
    private let border = TopView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shadow = NSShadow()
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOffset = CGSize(width: 0, height: -3)
        layer?.shadowRadius = 12
        layer?.shadowOpacity = 0.24
        glass.material = .popover
        glass.blendingMode = .withinWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 15
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        border.wantsLayer = true
        border.layer?.cornerRadius = 15
        border.layer?.cornerCurve = .continuous
        border.layer?.borderWidth = 0.75
        add(glass, border)
        updateTint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }
    private func updateTint() {
        border.layer?.backgroundColor = (dark ? NSColor(hex: 0x22242B) : .white).withAlphaComponent(0.68).cgColor
        border.layer?.borderColor = NSColor.white.withAlphaComponent(dark ? 0.24 : 0.95).cgColor
    }

    func separator(_ x: CGFloat, y: CGFloat) {
        let line = NSBox(frame: CGRect(x: x, y: y, width: 1, height: 18))
        line.boxType = .separator
        addSubview(line)
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        border.frame = bounds
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 15, cornerHeight: 15, transform: nil)
    }
}

final class ShotModes: ShotBar {
    var choose: ((ShotMode) -> Void)?
    var later: ((Int) -> Void)?
    var cancel: (() -> Void)?
    private var choices = [ActionButton]()
    private let delay = ShotButton(glyph: "timer", hint: tr("shot.timer"))
    private let close = ShotButton(glyph: "xmark", hint: ShotAction.cancel.title)
    private let divider = NSBox()

    init() {
        super.init(frame: .zero)
        for mode in ShotMode.allCases {
            let hint = mode.title + (mode == .record ? " (V)" : "")
            let button = ShotButton(mode.title, glyph: mode.icon, hint: hint)
            button.symbolSize = 13
            button.pointSize = 12.5
            button.radius = 10
            button.tap = { [weak self] in self?.choose?(mode) }
            choices.append(button)
            addSubview(button)
        }
        divider.boxType = .separator
        delay.tap = { [weak self] in
            guard let self else { return }
            let menu = NSMenu()
            for seconds in [3, 5, 10] {
                menu.command(tr("shot.after", seconds), icon: "timer") { [weak self] in self?.later?(seconds) }
            }
            menu.present(at: self.delay)
        }
        close.tap = { [weak self] in self?.cancel?() }
        add(divider, delay, close)
    }

    func place(in safe: CGRect, atBottom: Bool) {
        let normal: CGFloat = Localization.isChinese ? 74 : 88
        let count = CGFloat(choices.count)
        let step = safe.width >= normal * count + 90 ? normal : min(46, floor((safe.width - 90) / count))
        let width = step * count
        frame = CGRect(x: (safe.midX - (width+90)/2).rounded(), y: atBottom ? safe.maxY-52 : safe.minY+8,
                       width: width+90, height: 44)
        for (i, button) in choices.enumerated() {
            button.title = step == normal ? ShotMode.allCases[i].title : ""
            button.frame = CGRect(x: 6 + CGFloat(i)*step, y: 6, width: step-2, height: 32)
        }
        divider.frame = CGRect(x: width+10, y: 13, width: 1, height: 18)
        delay.frame = CGRect(x: width+16, y: 6, width: 33, height: 32)
        close.frame = delay.frame.offsetBy(dx: 34, dy: 0)
    }

    func select(_ mode: ShotMode) {
        for (i, button) in choices.enumerated() {
            let selected = ShotMode.allCases[i] == mode
            button.style = selected ? .accent : .plain
            button.setAccessibilitySelected(selected)
        }
    }
}

private final class InkButton: ShotButton {
    var ink: NSColor?
    var thickness: CGFloat = 0
    var selected = false { didSet { needsDisplay = true; setAccessibilitySelected(selected) } }

    override func draw(_ dirtyRect: NSRect) {
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let side = ink != nil ? CGFloat(15) : thickness + 2
        let dot = NSBezierPath(ovalIn: CGRect(x: center.x-side/2, y: center.y-side/2, width: side, height: side))
        (ink ?? Ink.text).setFill()
        dot.fill()
        Ink.divider.setStroke()
        dot.lineWidth = 0.8
        dot.stroke()
        if selected || hovering {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2))
            (selected ? Ink.accent : Ink.second.withAlphaComponent(0.5)).setStroke()
            ring.lineWidth = selected ? 1.5 : 1
            ring.stroke()
        }
    }
}

final class ShotPickerButton: ShotButton {
    var swatch: NSColor? { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let swatch else { return }
        let dot = CGRect(x: bounds.maxX-11, y: bounds.maxY-11, width: 9, height: 9)
        fill(dot, swatch, radius: 4.5)
        outline(dot, dark ? .darkGray : .white, radius: 4.5, width: 1)
        outline(dot.insetBy(dx: 0.75, dy: 0.75), .black.withAlphaComponent(0.14), radius: 4)
    }
}

final class ShotTools: ShotBar {
    var action: ((ShotAction) -> Void)?
    var toolChanged: (() -> Void)?
    var tool: ShotTool? { didSet { pickingColor = false; refresh() } }
    let picker = ShotPickerButton(glyph: "eyedropper", hint: tr("shot.eyedropper") + " (I)")
    private(set) var pickingColor = false
    private(set) var actions = [ShotAction: ShotButton]()
    private(set) var tools = [ShotTool: ShotButton]()
    private let colors = [(0xF04450, "red"), (0xFF8B2E, "orange"), (0xFFD23F, "yellow"), (0x19B873, "green"),
                          (0x2875FC, "blue"), (0x8653EC, "purple"), (0xFFFFFF, "white"), (0x171A20, "black")]
    private let widths: [(CGFloat, String)] = [(2, "thin"), (3.5, "medium"), (6, "thick")]
    private var dots = [InkButton]()
    private var weights = [InkButton]()
    private let custom = InkButton(hint: "")
    private var sampled: Int?
    private(set) var color = 0xF04450
    private var selectedWeight = 1
    private let options = TopView()
    private let dividers = [NSBox(), NSBox(), NSBox()]
    private var wide = true
    var weight: CGFloat { widths[selectedWeight].0 }
    private var hasOptions: Bool { tool != nil && tool != .cover }
    private var rowHeight: CGFloat { wide ? 44 : 79 }

    init() {
        super.init(frame: .zero)
        for divider in dividers { divider.boxType = .separator; addSubview(divider) }
        for item in ShotTool.allCases {
            // textformat 在中文系统上会显示成「格式」。
            let button = ShotButton(item == .text ? "T" : "", glyph: item.icon, hint: "\(item.title) (\(item.shortcut))")
            button.pointSize = 17
            button.tap = { [weak self] in
                guard let self else { return }
                self.tool = !self.pickingColor && self.tool == item ? nil : item
                self.toolChanged?()
            }
            button.radius = 9
            button.symbolSize = 15
            tools[item] = button
            addSubview(button)
        }
        picker.symbolSize = 15
        picker.radius = 9
        picker.tap = { [weak self] in
            guard let self else { return }
            self.pickingColor.toggle()
            self.refresh()
            self.toolChanged?()
        }
        addSubview(picker)
        for command in ShotAction.allCases {
            let button = ShotButton(glyph: command.icon, hint: command.title)
            button.tap = { [weak self] in self?.action?(command) }
            button.symbolSize = 14
            button.radius = 9
            if command == .copy { button.style = .accent }
            actions[command] = button
            addSubview(button)
        }
        addSubview(options)
        for (i, (value, name)) in colors.enumerated() {
            let dot = InkButton(hint: tr("shot.color." + name))
            dot.ink = NSColor(hex: value)
            dot.frame = CGRect(x: CGFloat(i)*24, y: 0, width: 24, height: 25)
            dot.tap = { [weak self] in self?.setColor(value) }
            dots.append(dot)
            options.addSubview(dot)
        }
        custom.frame = CGRect(x: 192, y: 0, width: 24, height: 25)
        custom.tap = { [weak self] in
            if let self, let value = self.sampled { self.setColor(value) }
        }
        options.addSubview(custom)
        for (i, (weight, name)) in widths.enumerated() {
            let dot = InkButton(hint: tr("shot.weight." + name))
            dot.thickness = weight
            dot.frame = CGRect(x: 220 + CGFloat(i)*26, y: 0, width: 25, height: 25)
            dot.tap = { [weak self] in self?.selectedWeight = i; self?.refresh() }
            weights.append(dot)
            options.addSubview(dot)
        }
        canUndo(false, redo: false)
        refresh()
    }

    func canUndo(_ undo: Bool, redo: Bool) {
        actions[.undo]?.isEnabled = undo
        actions[.redo]?.isEnabled = redo
    }

    func useSample(_ rgb: RGB) {
        let value = rgb.r << 16 | rgb.g << 8 | rgb.b
        if !colors.contains(where: { $0.0 == value }) {
            sampled = value
            custom.ink = NSColor(hex: value)
            custom.hint = rgb.hex
        }
        setColor(value)
    }

    private func setColor(_ value: Int) {
        color = value
        picker.swatch = NSColor(hex: value)
        pickingColor = false
        refresh()
        toolChanged?()
    }

    private func refresh() {
        for (value, button) in tools {
            let active = !pickingColor && value == tool
            button.style = active ? .selected : .plain
            button.tint = active ? Ink.accent : nil
            button.setAccessibilitySelected(active)
        }
        picker.style = pickingColor ? .selected : .plain
        picker.tint = pickingColor ? Ink.accent : nil
        picker.setAccessibilitySelected(pickingColor)
        for (i, item) in dots.enumerated() { item.selected = colors[i].0 == color }
        custom.isHidden = sampled == nil
        custom.selected = sampled == color
        for (i, item) in weights.enumerated() { item.selected = i == selectedWeight }
        options.isHidden = !hasOptions
        needsLayout = true
    }

    func place(near area: CGRect, inside rect: CGRect, above: Bool) {
        wide = rect.width >= 596
        let size = CGSize(width: wide ? 596 : min(314, rect.width), height: rowHeight + (hasOptions ? 30 : 0))
        let x = max(rect.minX, min(area.maxX - size.width, rect.maxX - size.width))
        let top = area.minY-size.height-12, bottom = area.maxY+12
        let y: CGFloat
        if above { y = top >= rect.minY ? top : area.minY+12 }
        else if bottom + size.height <= rect.maxY { y = bottom }
        else if top >= rect.minY { y = top }
        else { y = area.maxY-size.height-12 }
        frame = CGRect(x: x.rounded(), y: max(rect.minY, min(y, rect.maxY-size.height)).rounded(), width: size.width, height: size.height)
    }

    override func layout() {
        super.layout()
        let step: CGFloat = wide ? 31 : 33
        var x: CGFloat = 7
        var y: CGFloat = 6
        let drawing = ShotTool.allCases.compactMap { tools[$0] } + [picker]
        let spacing = wide ? step : floor((bounds.width - 12) / CGFloat(drawing.count))
        if !wide { x = round((bounds.width - CGFloat(drawing.count) * spacing) / 2) }
        for button in drawing {
            button.frame = CGRect(x: x, y: y, width: spacing-1, height: 32)
            x += spacing
        }
        if !wide { x = 13; y = 41 }
        for (index, command) in ShotAction.allCases.enumerated() {
            if let group = [0, 2, 6].firstIndex(of: index) {
                dividers[group].isHidden = !wide && group == 0
                dividers[group].frame = CGRect(x: x+3.5, y: y+7, width: 1, height: 18)
                x += wide ? 7 : 8
            }
            actions[command]?.frame = CGRect(x: x, y: y, width: step-1, height: 32)
            x += step
        }
        options.frame = CGRect(x: round((bounds.width-298)/2), y: rowHeight-1, width: 298, height: 25)
    }
}
