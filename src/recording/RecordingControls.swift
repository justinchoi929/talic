import AppKit
import CoreText

// 用可见字形的边界对齐圆点和图标，避免单行文本框为下行字母留出的空白。
private final class RecordingTime: NSView {
    var stringValue = "" {
        didSet {
            setAccessibilityValue(stringValue)
            needsDisplay = true
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        let text = NSAttributedString(string: stringValue, attributes: [.font: font, .foregroundColor: Ink.text])
        let line = CTLineCreateWithAttributedString(text)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let origin = CGPoint(x: bounds.midX-ink.midX, y: bounds.midY-ink.midY)
        let scale = window?.backingScaleFactor ?? 1
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: (origin.x*scale).rounded()/scale, y: (origin.y*scale).rounded()/scale)
        CTLineDraw(line, context)
    }
}

private final class StopButton: ActionButton {
    override func draw(_ dirtyRect: NSRect) {
        if glyph == "xmark" { super.draw(dirtyRect); return }
        let red = NSColor(hex: isHighlighted ? 0xC82736 : (hovering ? 0xFA3F50 : 0xE72E41))
        fill(CGRect(x: bounds.midX-11, y: bounds.midY-11, width: 22, height: 22), red, radius: 11)
        fill(CGRect(x: bounds.midX-4.5, y: bounds.midY-4.5, width: 9, height: 9), .white, radius: 2)
    }
}

// 控制条不接管正在操作的应用，也不出现在导出的视频里。
final class RecordingControls {
    private let panel: Panel
    let surface: Surface
    private let dot = TopView()
    private let time = RecordingTime()
    let pause = ActionButton(glyph: "pause.fill")
    let stop: ActionButton = StopButton()
    private var outline: Panel?
    private var timer: Timer?
    private var start: TimeInterval = 0
    private let shortcut: String

    init(target: RecordingTarget, shortcut: String, makePanel: (CGSize) -> Panel) {
        self.shortcut = shortcut
        let size = CGSize(width: 176, height: 42)
        panel = makePanel(size)
        panel.level = .popUpMenu
        panel.isMovableByWindowBackground = true
        surface = Surface(frame: CGRect(origin: .zero, size: size))
        surface.corner = 18
        panel.contentView = surface
        let frame = target.screenFrame
        let safe = target.display.frame.insetBy(dx: 14, dy: max(44, target.display.inset))
        var origin = CGPoint(x: frame.midX-size.width/2, y: frame.minY-size.height-12)
        if origin.y < safe.minY { origin.y = frame.maxY + 12 }
        if origin.y + size.height > safe.maxY { origin.y = safe.minY + 12 }
        let bar = CGRect(origin: origin, size: size).moved(by: .zero, within: safe)
        panel.setFrameOrigin(CGPoint(x: bar.minX.rounded(), y: bar.minY.rounded()))
        dot.frame = CGRect(x: 14, y: 17, width: 8, height: 8)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        time.setAccessibilityElement(true)
        time.setAccessibilityRole(.staticText)
        pause.frame = CGRect(x: 100, y: 5, width: 32, height: 32)
        pause.symbolSize = 13
        pause.controlSize = .small
        stop.frame = CGRect(x: 134, y: 4, width: 36, height: 34)
        stop.symbolSize = 13
        surface.content.add(dot, time, pause, stop)
        panel.keyHandler = { [weak self] event in
            guard event.keyCode == 53 else { return false }
            self?.stop.tap?()
            return true
        }

        if target.window == nil && frame != target.display.frame {
            let rim = makePanel(frame.size)
            rim.level = .statusBar
            rim.hasShadow = false
            rim.ignoresMouseEvents = true
            rim.setFrame(frame.insetBy(dx: -2, dy: -2), display: false)
            let border = TopView(frame: CGRect(origin: .zero, size: rim.frame.size))
            border.wantsLayer = true
            border.layer?.borderWidth = 2
            border.layer?.cornerRadius = 4
            rim.contentView = border
            outline = rim
        }
    }

    func update(_ phase: ScreenRecorder.Phase, elapsed: TimeInterval) {
        timer?.invalidate()
        timer = nil
        let paused = phase == .paused
        let ink: NSColor = paused ? .systemOrange : .systemRed
        dot.layer?.backgroundColor = ink.cgColor
        outline?.contentView?.layer?.borderColor = ink.withAlphaComponent(0.86).cgColor
        pause.isHidden = !phase.canPause
        pause.glyph = paused ? "play.fill" : "pause.fill"
        pause.toolTip = tr(paused ? "record.resume" : "record.pause")
        pause.setAccessibilityLabel(pause.toolTip)
        stop.isHidden = phase == .finishing
        stop.glyph = phase.canCancel ? "xmark" : nil
        stop.toolTip = tr(phase.canCancel ? "record.cancel" : "record.stop") + shortcut
        stop.setAccessibilityLabel(stop.toolTip)
        let right = stop.isHidden ? surface.bounds.maxX-14 : (pause.isHidden ? stop.frame.midX-6 : pause.frame.midX-4)
        time.frame = CGRect(x: dot.frame.maxX, y: 0, width: right - dot.frame.maxX, height: surface.bounds.height)
        switch phase {
        case .idle, .saving:
            close()
            return
        case .countdown(let seconds):
            time.stringValue = tr("record.countdown", seconds)
            panel.makeKeyAndOrderFront(nil)
        case .recording:
            start = ProcessInfo.processInfo.systemUptime - elapsed
            time.stringValue = Self.timeString(elapsed)
            let tick = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                guard let self else { return }
                let text = Self.timeString(ProcessInfo.processInfo.systemUptime - self.start)
                if self.time.stringValue != text { self.time.stringValue = text }
            }
            RunLoop.main.add(tick, forMode: .common)
            timer = tick
        case .pausing: break
        case .paused: time.stringValue = Self.timeString(elapsed)
        case .finishing: time.stringValue = tr("record.finishing")
        case .starting: time.stringValue = tr("record.prepare")
        }
        if phase == .starting, panel.isKeyWindow { panel.orderOut(nil) }
        if phase != .finishing { outline?.orderFrontRegardless() } else { outline?.orderOut(nil) }
        panel.orderFrontRegardless()
    }

    static func timeString(_ seconds: TimeInterval) -> String {
        let count = max(0, Int(seconds))
        let minutes = String(format: "%02d:%02d", (count / 60) % 60, count % 60)
        return count < 3600 ? minutes : String(format: "%02d:", count / 3600) + minutes
    }

    func close() {
        timer?.invalidate()
        timer = nil
        outline?.orderOut(nil)
        panel.orderOut(nil)
    }

    deinit { close() }
}
