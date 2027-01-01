import AppKit

// 译图在选区内预览。原图、标注和历史记录都保持不变。
final class ImageTranslationView: TopView {
    let original: CGImage
    let area: CGRect
    private var zoom: ShotZoom? { (superview as? ShotCanvas)?.zoom }
    let bar = ShotBar(frame: .zero)
    let back = ShotButton(glyph: "chevron.left", hint: tr("shot.back") + " (Esc)")
    let language = ShotButton(glyph: "chevron.down", hint: tr("image.language"))
    let source = ShotButton(tr("image.original"), hint: tr("image.compare"))
    let result = ShotButton(tr("image.translated"), hint: tr("image.compare"))
    let copyText = ShotButton(glyph: "doc.on.doc", hint: tr("image.copyText"))
    let pin = ShotButton(glyph: ShotAction.pin.icon, hint: ShotAction.pin.title)
    let save = ShotButton(glyph: ShotAction.save.icon, hint: ShotAction.save.title)
    let copy = ShotButton(glyph: ShotAction.copy.icon, hint: ShotAction.copy.title, style: .accent)
    private let retry = ActionButton(tr("image.retry"), style: .link)
    private let status = label("", size: 13, weight: .medium)
    private let progress = NSProgressIndicator()
    private let separator = NSBox()
    private let translator: TranslationEngine
    private let safeFrame: CGRect
    private var work: Task<Void, Never>?
    private var host: NSView?
    private var revision = 0
    private var exporting = false
    private var paragraphs = [ImageParagraph]()
    private(set) var pair: TranslationPair?
    private(set) var translated: CGImage?
    private(set) var outputText = ""
    private(set) var showingOriginal = true
    private var preview: NSImage
    var onBack: (() -> Void)?
    var onOutput: ((ShotAction, CGImage) -> Void)?
    var onCopyText: ((String) -> Void)?

    init(image: CGImage, area: CGRect, bounds: CGRect, safeFrame: CGRect, translator: TranslationEngine) {
        self.original = image
        self.area = area
        self.safeFrame = safeFrame
        self.translator = translator
        preview = NSImage(cgImage: image, size: area.size)
        super.init(frame: bounds)
        setAccessibilityLabel(tr("image.translate"))
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        separator.boxType = .separator
        for button in [back, source, result, language, copyText, pin, save, copy] {
            button.radius = 9
            button.pointSize = 12.5
        }
        language.symbolSize = 10
        bar.add(progress, status, retry, back, language, source, result, separator, copyText, pin, save, copy)
        back.tap = { [weak self] in self?.onBack?() }
        retry.tap = { [weak self] in self?.translate() }
        language.tap = { [weak self] in self?.languageMenu() }
        source.tap = { [weak self] in self?.compare(original: true) }
        result.tap = { [weak self] in self?.compare(original: false) }
        pin.tap = { [weak self] in self?.export(.pin) }
        save.tap = { [weak self] in self?.export(.save) }
        copy.tap = { [weak self] in self?.export(.copy) }
        copyText.tap = { [weak self] in
            guard let self, !self.outputText.isEmpty else { return }
            self.onCopyText?(self.outputText)
        }
        addSubview(bar)
        message(tr("image.reading"), busy: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func start() {
        let token = revision
        let image = original
        work = Task { @MainActor [weak self] in
            let scan = Task.detached(priority: .userInitiated) { () -> ([ImageParagraph], TranslationPair) in
                let paragraphs = ImageParagraph.group(try ImageLine.read(image))
                return (paragraphs, TranslationPair.detect(paragraphs))
            }
            let response = await withTaskCancellationHandler(operation: { await scan.result }, onCancel: { scan.cancel() })
            guard let self, self.revision == token else { return }
            switch response {
            case .failure: self.message(tr("shot.readError"))
            case .success(let (paragraphs, languages)):
                guard !paragraphs.isEmpty else { self.message(tr("image.noText")); return }
                self.paragraphs = paragraphs
                self.pair = languages
                self.translate()
            }
        }
    }

    func stop() {
        revision += 1
        work?.cancel()
        work = nil
        host?.removeFromSuperview()
        host = nil
        progress.stopAnimation(nil)
    }

    private func translate() {
        guard let pair, !paragraphs.isEmpty else { return }
        stop()
        let token = revision
        translated = nil
        outputText = ""
        compare(original: true)
        message(tr("image.working"), busy: true)
        let view = translator.makeView(pair, paragraphs.map(\.value)) { [weak self] answer in
            DispatchQueue.main.async {
                guard let self, self.revision == token else { return }
                self.host?.removeFromSuperview()
                self.host = nil
                switch answer {
                case .success(let values): self.render(values, token: token)
                case .failure: self.message(tr("image.failed"), retry: true)
                }
            }
        }
        // translationTask 随视图创建和撤销。缺少语言包时由系统在当前窗口请求下载。
        view.frame = CGRect(x: bounds.midX, y: bounds.midY, width: 1, height: 1)
        host = view
        addSubview(view, positioned: .below, relativeTo: bar)
    }

    private func render(_ values: [String], token: Int) {
        let image = original, blocks = paragraphs
        work = Task { @MainActor [weak self] in
            let paint = Task.detached(priority: .userInitiated) {
                try ImageTypesetter.render(image, paragraphs: blocks, translations: values)
            }
            let response = await withTaskCancellationHandler(operation: { await paint.result }, onCancel: { paint.cancel() })
            guard let self, self.revision == token else { return }
            switch response {
            case .failure: self.message(tr("image.failed"), retry: true)
            case .success(let image):
                self.translated = image
                self.outputText = values.joined(separator: "\n")
                self.compare(original: false)
                self.message("")
            }
        }
    }

    private func compare(original: Bool) {
        showingOriginal = original
        let image = original ? self.original : translated ?? self.original
        preview = NSImage(cgImage: image, size: area.size)
        source.style = original ? .selected : .plain
        result.style = original ? .plain : .selected
        source.setAccessibilitySelected(original)
        result.setAccessibilitySelected(!original)
        needsDisplay = true
    }

    private func message(_ value: String, busy: Bool = false, retry canRetry: Bool = false) {
        progress.isHidden = !busy
        if busy { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
        status.stringValue = value
        status.isHidden = value.isEmpty
        retry.isHidden = !canRetry
        let ready = translated != nil
        for item in [source, result, copyText, pin, save, copy] { item.isHidden = !ready }
        separator.isHidden = !ready
        language.isHidden = !ready && !canRetry
        if let pair {
            let names = pair.title
            language.title = names
            language.setAccessibilityLabel(names)
        }
        needsLayout = true
    }

    private func languageMenu() {
        guard let pair else { return }
        let menu = pair.menu { [weak self] in self?.change($0) }
        menu.present(at: language)
    }

    func change(_ languages: TranslationPair) {
        guard languages != pair, languages.from != languages.to else { return }
        pair = languages
        translate()
    }

    private func export(_ action: ShotAction) {
        guard !exporting, let translated else { return }
        if action == .copy {
            exporting = true
            bar.isHidden = true
        }
        onOutput?(action, showingOriginal ? original : translated)
    }

    func key(_ event: NSEvent) -> Bool {
        let key = event.charactersIgnoringModifiers?.lowercased()
        if event.keyCode == 53 { onBack?(); return true }
        if exporting { return true }
        if event.modifierFlags.contains(.command) {
            switch key {
            case "s": export(.save)
            case "c": export(.copy)
            case "w": onBack?()
            default: return false
            }
        } else if event.keyCode == 36 || event.keyCode == 76 { export(.copy) }
        else if key == "p" { export(.pin) }
        else if key == "g" || event.keyCode == 49 {
            if translated != nil { compare(original: !showingOriginal) }
        } else { return false }
        return true
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let visible = zoom.map { $0.project(area).intersection($0.viewport) } ?? area
        if event.clickCount == 2 && visible.contains(point) { export(.copy) }
        else if let zoom, visible.contains(point) || zoom.hitsThumb(point) {
            (superview as? ShotCanvas)?.beginPan(at: point)
        }
    }

    override func rightMouseDown(with event: NSEvent) { onBack?() }

    override func draw(_ dirtyRect: NSRect) {
        if let zoom {
            zoom.drawImage(showingOriginal ? original : translated ?? original, in: area)
            return
        }
        preview.draw(in: area, from: .zero, operation: .copy, fraction: 1, respectFlipped: true,
                     hints: [.interpolation: NSImageInterpolation.high])
        outline(area.insetBy(dx: -1, dy: -1), NSColor(hex: 0x287BFF), radius: 3, width: 1.2)
    }

    override func layout() {
        super.layout()
        back.frame = CGRect(x: 6, y: 6, width: 30, height: 32)
        let ready = translated != nil
        var x: CGFloat = 40
        let available = safeFrame.width
        if !language.isHidden {
            let needed = min(218, max(112, textWidth(language.title, uiFont(12.5,.medium))+35))
            let width = min(needed, max(88, available - (ready ? 328 : 274)))
            language.frame = CGRect(x: x, y: 6, width: width, height: 32)
            x += width+4
        }
        if ready {
            let tab: CGFloat = Localization.isChinese ? 48 : 75
            let compact = available < x + 2*tab + 157
            let start: CGFloat = compact ? 6 : x
            let y: CGFloat = compact ? 42 : 6
            source.frame = CGRect(x: start, y: y, width: tab, height: 32)
            result.frame = source.frame.offsetBy(dx: tab, dy: 0)
            separator.frame = CGRect(x: result.frame.maxX+7, y: y+7, width: 1, height: 18)
            var right = result.frame.maxX+15
            for item in [copyText, pin, save, copy] {
                item.frame = CGRect(x: right, y: y, width: 32, height: 32)
                right += 34
            }
            x = max(right+4, x)
        } else {
            if !progress.isHidden {
                progress.frame = CGRect(x: x+4, y: 14, width: 16, height: 16)
                x += 28
            }
            let extra: CGFloat = retry.isHidden ? 19 : 70
            let width = min(textWidth(status.stringValue, uiFont(13, .medium))+3, max(36, available-x-extra))
            status.frame = CGRect(x: x, y: 12, width: width, height: 20)
            retry.frame = CGRect(x: status.frame.maxX+6, y: 6, width: 56, height: 32)
            x = status.frame.maxX + extra
        }
        let height: CGFloat = ready && source.frame.minY > 10 ? 80 : 44
        let y = area.maxY + height + 12 <= safeFrame.maxY ? area.maxY + 12 :
            (area.minY - height - 12 >= safeFrame.minY ? area.minY - height - 12 : area.maxY-height-12)
        bar.frame = CGRect(x: round(area.midX-x/2), y: round(y), width: x, height: height)
            .moved(by: .zero, within: safeFrame)
        zoom?.place(beside: bar, inside: safeFrame, above: false)
    }
}
