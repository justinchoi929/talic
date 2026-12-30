import AppKit

// 按下开始之前一直留在截图画布上，可以换范围、调选区或直接退回截图。
final class RecordingSetup: ShotBar {
    let back = ShotButton(glyph: "chevron.left", hint: tr("record.back"))
    let system = ShotButton(hint: tr("record.system"))
    let mic = ShotButton(hint: tr("record.mic"))
    let cursor = ShotButton(glyph: "cursorarrow", hint: tr("record.cursor"))
    let cancel = ShotButton(glyph: "xmark", hint: tr("shot.cancel"))
    let start = RecordButton(tr("record.start"), hint: tr("record.enter"))
    private let divider = NSBox()
    private(set) var scopes = [RecordingScope: ShotButton]()
    private(set) var options = RecordingOptions()
    var choose: ((RecordingScope) -> Void)?

    init() {
        super.init(frame: .zero)
        back.frame = CGRect(x: 5, y: 7, width: 31, height: 32)
        back.symbolSize = 13
        separator(38, y: 14)
        for scope in RecordingScope.allCases {
            let mode = scope.mode
            let button = ShotButton(mode.title, glyph: mode.icon, hint: mode.title)
            button.pointSize = 12.5
            button.symbolSize = 13
            button.tap = { [weak self] in self?.choose?(scope) }
            scopes[scope] = button
            addSubview(button)
        }
        divider.boxType = .separator
        for button in [system, mic, cursor] { button.symbolSize = 14 }
        system.tap = { [weak self] in self?.toggle(\.systemAudio) }
        mic.tap = { [weak self] in self?.toggle(\.microphone) }
        cursor.tap = { [weak self] in self?.toggle(\.cursor) }
        cancel.symbolSize = 13
        add(back, divider, system, mic, cursor, cancel, start)
        show(.area)
        updateOptions()
    }

    func show(_ scope: RecordingScope) {
        for (value, button) in scopes {
            button.style = value == scope ? .accent : .plain
            button.setAccessibilitySelected(value == scope)
        }
    }

    private func toggle(_ key: WritableKeyPath<RecordingOptions, Bool>) {
        options[keyPath: key].toggle()
        updateOptions()
    }

    private func updateOptions() {
        system.glyph = options.systemAudio ? "speaker.wave.2.fill" : "speaker.slash"
        mic.glyph = options.microphone ? "mic.fill" : "mic.slash"
        for (button, enabled, title) in [(system, options.systemAudio, "record.system"),
                                          (mic, options.microphone, "record.mic"),
                                          (cursor, options.cursor, "record.cursor")] {
            button.tint = enabled ? Ink.accent : Ink.second
            button.style = enabled ? .selected : .plain
            button.setAccessibilitySelected(enabled)
            button.hint = tr(enabled ? "record.disable" : "record.enable", tr(title))
        }
    }

    func place(near area: CGRect?, in safe: CGRect, above: Bool) {
        let normal: CGFloat = Localization.isChinese ? 68 : 80
        let primary: CGFloat = Localization.isChinese ? 94 : 90
        let wide = 43 + 3*normal + 158 + primary
        let compact = safe.width < wide
        let width = compact ? min(322, safe.width) : wide
        let step = compact ? floor((width-84)/3) : normal
        let end = 43 + 3*step
        for (index, scope) in RecordingScope.allCases.enumerated() {
            let button = scopes[scope]
            button?.title = step < normal ? "" : scope.mode.title
            button?.frame = CGRect(x: 43 + CGFloat(index)*step, y: 7, width: step-1, height: 32)
        }
        divider.isHidden = compact
        divider.frame = CGRect(x: end+4, y: 14, width: 1, height: 18)
        let yControls: CGFloat = compact ? 43 : 7
        for (i, button) in [system, mic, cursor].enumerated() {
            button.frame = CGRect(x: (compact ? 8 : end+10) + CGFloat(i)*34, y: yControls, width: 32, height: 32)
        }
        cancel.frame = CGRect(x: compact ? width-38 : end+115, y: 7, width: 32, height: 32)
        start.frame = CGRect(x: width-primary-7, y: yControls, width: primary, height: 32)
        let size = CGSize(width: width, height: yControls+39)
        let x = (area?.midX ?? safe.midX) - size.width/2
        var y = safe.minY + 8
        if let area {
            let bottom = area.maxY+12, top = area.minY-size.height-12
            if above && top >= safe.minY { y = top }
            else if !above && bottom + size.height <= safe.maxY { y = bottom }
            else if top >= safe.minY { y = top }
            else { y = above ? area.minY+12 : area.maxY-size.height-20 }
        }
        let rect = CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
        frame = rect.moved(by: .zero, within: safe)
    }
}

final class RecordButton: ShotButton {
    override func draw(_ dirtyRect: NSRect) {
        let red = NSColor(hex: isHighlighted ? 0xBD2231 : (hovering ? 0xF5374C : 0xE62D41))
        fill(bounds, isEnabled ? red : Ink.divider, radius: 10)
        let color = isEnabled ? NSColor.white : NSColor.secondaryLabelColor
        let font = uiFont(12.5, .semibold)
        let x = ((bounds.width - textWidth(title, font) - 16) / 2).rounded()
        fill(CGRect(x: x, y: bounds.midY-4.5, width: 9, height: 9), color, radius: 4.5)
        drawLine(title, in: CGRect(x: x+16, y: 0, width: bounds.width-x-16, height: bounds.height),
                 font: font, color: color, scale: window?.backingScaleFactor ?? 1)
    }
}
