import AppKit

final class WelcomeView: TopView {
    static let size = NSSize(width: 404, height: 354)
    let start = ActionButton(tr("welcome.start"), style: .accent)
    let settings = ActionButton(glyph: "gearshape", help: tr("panel.settings"))
    let close = ActionButton(glyph: "xmark", help: tr("welcome.later"))
    private let heading = label("Talic", size: 27, weight: .bold)
    private let intro = label("", size: 13.5, color: Ink.second)
    private let privacy = label(tr("welcome.local"), size: 12, color: Ink.second)
    private let art: NSImage = {
        #if CHECKS
        return NSImage(contentsOfFile: ".build/Talic.icns")!
        #else
        return Bundle.main.image(forResource: "Talic") ?? NSApp.applicationIconImage
        #endif
    }()
    private let keyFont = uiFont(13.5, .medium)
    private var keyCaps: [(label: String, frame: NSRect)] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        start.pointSize = 14
        start.radius = 20
        close.symbolSize = 12
        for text in [heading, intro, privacy] { text.alignment = .center }
        add(heading, intro, privacy, start, settings, close)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }

    func configure(openMethod: OpenMethod) {
        keyCaps.removeAll()
        let keyY: CGFloat = 176
        switch openMethod {
        case .keys(let shortcut):
            let modifiers = ["⌃": "⌃ Control", "⇧": "⇧ Shift", "⌥": "⌥ Option", "⌘": "⌘ Command"]
            let parts = shortcut.parts
            let keys = parts.count > 3 ? parts : parts.map { modifiers[$0] ?? $0 }
            let widths = keys.map { max(33, textWidth($0, keyFont) + 21) }
            intro.stringValue = tr("shortcut.open")
            let width = ceil(intro.intrinsicContentSize.width) + 4
            let total = widths.reduce(0, +) + CGFloat(keys.count - 1) * 6 + 12 + width
            var x = round((Self.size.width - total) / 2)
            for (key, length) in zip(keys, widths) {
                keyCaps.append((key, .init(x: x, y: keyY, width: length, height: 31)))
                x += length + 6
            }
            intro.frame = .init(x: x + 6, y: keyY + 7, width: width, height: 22)
            intro.setAccessibilityLabel(tr("welcome.keys", keys.joined(separator: " + ")))
        case .menu:
            intro.stringValue = tr("welcome.conflict")
            intro.frame = .init(x: 12, y: keyY + 6, width: Self.size.width-24, height: 22)
            intro.setAccessibilityLabel(intro.stringValue)
        }
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        heading.frame = .init(x: 12, y: 113, width: bounds.width-24, height: 38)
        start.frame = .init(x: bounds.midX-84, y: 241, width: 168, height: 40)
        privacy.frame = .init(x: 12, y: start.frame.maxY+15, width: bounds.width-24, height: 22)
        settings.frame = .init(x: bounds.width-49, y: 14, width: 32, height: 32)
        close.frame = .init(x: 14, y: 14, width: 32, height: 32)
    }

    override func draw(_ dirtyRect: NSRect) {
        fill(bounds, Ink.paper.withAlphaComponent(dark ? 0.09 : 0.16))
        drawImage(art, in: .init(x: bounds.midX-46, y: 18, width: 92, height: 92))
        for (key, rect) in keyCaps {
            fill(rect.offsetBy(dx: 0, dy: 1.5), Ink.divider, radius: 8)
            fill(rect, dark ? NSColor(hex: 0x3E4148) : .white, radius: 8)
            outline(rect, Ink.divider, radius: 8, width: 0.8)
            drawLine(key, in: rect, font: keyFont, color: Ink.text, align: .center)
        }
    }
}

enum PanelMode: String {
    case compact, expanded, enlarged

    var initialSize: NSSize {
        switch self {
        case .compact: return BrowserView.compact
        case .expanded: return BrowserView.expanded
        case .enlarged: return BrowserView.enlarged
        }
    }

    var minimum: NSSize {
        switch self {
        case .compact: return NSSize(width: 340, height: 300)
        case .expanded: return NSSize(width: 640, height: 350)
        case .enlarged: return NSSize(width: 460, height: 350)
        }
    }
}

// 只占一个工具栏按钮的位置。进度沿图标外圈绘制，不改变搜索框或列表的高度。
final class UpdateButton: ActionButton {
    private(set) var progress: Int?

    func refresh(_ updater: Updater) {
        let phase = updater.phase
        progress = nil
        symbolSize = 16
        tint = Ink.accent
        isEnabled = true
        switch phase {
        case .downloading(let percent):
            glyph = "stop.fill"
            symbolSize = 7
            progress = percent
        case .ready: glyph = "arrow.clockwise"
        case .failed:
            glyph = "exclamationmark.circle"
            tint = Ink.warning
        case .checking, .verifying, .installing:
            glyph = "ellipsis.circle"
            isEnabled = false
        default: glyph = "arrow.down.circle"
        }
        toolTip = updater.caption
        setAccessibilityLabel(updater.caption)
        needsDisplay = true
    }

    // 下载在本地可能瞬间完成，双击的第二下不能触发重启。
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1 { super.mouseDown(with: event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let progress else { return }
        let center = NSPoint(x: round(bounds.midX), y: round(bounds.midY))
        let track = NSBezierPath(ovalIn: NSRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16))
        track.lineWidth = 2
        Ink.accent.withAlphaComponent(0.18).setStroke()
        track.stroke()
        guard progress > 0 else { return }
        let arc = NSBezierPath()
        arc.lineWidth = 2
        arc.lineCapStyle = .round
        arc.appendArc(withCenter: center, radius: 8, startAngle: -90, endAngle: -90 + CGFloat(progress) * 3.6)
        Ink.accent.setStroke()
        arc.stroke()
    }
}

// 双栏共用筛选行的中线和正文起点，纵坐标相对于搜索栏下方的分界线。
enum PanelLayout {
    static let filterTop: CGFloat = 8
    static let filterHeight: CGFloat = 28
    static let filterCenter = filterTop + filterHeight / 2
    static let contentTop = filterTop + filterHeight + 12
    static let toolSize: CGFloat = 39
    static let inset: CGFloat = 13
}

final class BrowserView: TopView, NSTextFieldDelegate {
    static let expanded = NSSize(width: 812, height: 512)
    static let compact = NSSize(width: 414, height: 512)
    static let enlarged = NSSize(width: 850, height: 586)

    private let header: CGFloat = 61
    private var footer: CGFloat { !message.isEmpty || (paused && !initial) ? 44 : 0 }
    var mode: PanelMode { zoomed ? .enlarged : (compact ? .compact : .expanded) }
    private var split: CGFloat { min(480, max(300, round(bounds.width * 0.44))) }
    private var short: Bool { bounds.height < 340 }
    private var listWidth: CGFloat { compact ? bounds.width : split }
    var footerTop: CGFloat { bounds.height - footer }
    private var emptyCenter: CGFloat { header + (footerTop - header) / 2 - (short ? 21 : 0) }
    private var showsUpdate = false
    private(set) var searchRect: NSRect = .zero
    private static func placeholder(_ key: String) -> NSAttributedString {
        NSAttributedString(string: tr(key), attributes: [.font: PanelFont.search, .foregroundColor: Ink.quiet])
    }
    private let fullPlaceholder = BrowserView.placeholder("search.placeholder")
    private let shortPlaceholder = BrowserView.placeholder("search.short")
    let search = NSTextField()
    let updateButton = UpdateButton()
    let clearSearch = ActionButton(glyph: "xmark.circle", help: tr("search.clear"))
    let camera = ActionButton(glyph: "camera", help: tr("shot.start"))
    let toggle = ActionButton(glyph: "sidebar.right", help: tr("panel.toggle"))
    let preferences = ActionButton(glyph: "gearshape", help: tr("panel.settings"))
    let recent = ActionButton(tr("panel.recent"), glyph: "clock", help: tr("panel.recentHelp"))
    let stars = ActionButton(tr("panel.favorites"), glyph: "star", help: tr("panel.favoritesHelp"))
    let types = ActionButton(tr("panel.all"), glyph: "line.3.horizontal.decrease", help: tr("panel.filter"))
    let back = ActionButton(tr("panel.back"), glyph: "chevron.left", help: tr("panel.backHelp"))
    let reset = ActionButton(tr("panel.reset"), style: .link)
    let resume = ActionButton(tr("panel.resume"), style: .link)
    let undo = ActionButton(tr("action.undo"), style: .link)
    let list: HistoryList
    let preview = Preview()
    let batchBar = BatchBar(frame: .zero)
    private var picking = false
    var onSearch: ((String) -> Void)?
    var compact = false { didSet { needsLayout = true; needsDisplay = true } }
    var zoomed = false { didSet { needsLayout = true; needsDisplay = true } }
    var paused = false { didSet { needsDisplay = true; needsLayout = true } }
    var loading = false { didSet { needsDisplay = true } }
    var openMethod = OpenMethod.menu { didSet { needsDisplay = true } }
    var message = "" { didSet { needsDisplay = true; needsLayout = true } }
    var canUndo = false { didSet { needsLayout = true } }
    private var empty = true
    private var initial = true
    private var chosen = Filter()

    init(library: Library) {
        list = HistoryList(library: library)
        super.init(frame: NSRect(origin: .zero, size: Self.expanded))
        autoresizingMask = [.width, .height]
        search.font = PanelFont.search
        search.textColor = Ink.text
        search.focusRingType = .none
        search.isBordered = false
        search.isBezeled = false
        search.backgroundColor = .clear
        search.drawsBackground = false
        search.lineBreakMode = .byTruncatingTail
        search.maximumNumberOfLines = 1
        search.cell?.usesSingleLineMode = true
        search.cell?.isScrollable = true
        search.placeholderAttributedString = fullPlaceholder
        search.setAccessibilityLabel(tr("search.accessibility"))
        search.delegate = self
        clearSearch.tap = { [weak self] in self?.setQuery("") }
        clearSearch.isHidden = true
        clearSearch.controlSize = .small
        clearSearch.symbolSize = 14
        clearSearch.bezelInset = .init(width: 3, height: 3)
        for button in [recent, stars, types] {
            button.controlSize = .small
            button.pointSize = PanelFont.filter.pointSize
            button.symbolSize = 12
            button.radius = 14
        }
        recent.setFrameSize(.init(width: Localization.isChinese ? 69 : 80, height: PanelLayout.filterHeight))
        stars.setFrameSize(.init(width: Localization.isChinese ? 69 : 94, height: PanelLayout.filterHeight))
        for button in [updateButton, camera, toggle, preferences] { button.controlSize = .small }
        // 相机和侧栏的符号偏宽，按实际图形宽度和齿轮对齐。
        camera.symbolSize = 15
        toggle.symbolSize = 16
        preferences.symbolSize = 16
        updateButton.isHidden = true
        add(list, preview, back, search, clearSearch, updateButton, camera, toggle, preferences,
            recent, stars, types, batchBar, reset, resume, undo)
        update(filter: Filter(), canPaste: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !zoomed && searchRect.contains(point) { focus() }
        else if point.y < header || point.y > footerTop { window?.performDrag(with: event) }
        else { focus() }
    }

    func focus() {
        guard !zoomed else { return }
        window?.makeFirstResponder(search)
        let count = (search.stringValue as NSString).length
        search.currentEditor()?.selectedRange = NSRange(location: count, length: 0)
    }

    private func updateClearButton() {
        let hidden = zoomed || search.stringValue.isEmpty
        if clearSearch.isHidden != hidden {
            clearSearch.isHidden = hidden
            needsLayout = true
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        updateClearButton()
        if (search.currentEditor() as? NSTextView)?.hasMarkedText() != true { onSearch?(search.stringValue) }
    }

    func setQuery(_ text: String, notify: Bool = true) {
        search.stringValue = text
        updateClearButton()
        if notify { onSearch?(text) }
        if window?.isKeyWindow == true { focus() }
    }

    func updateAvailable(_ updater: Updater) {
        if showsUpdate != updater.hasUpdate {
            showsUpdate = updater.hasUpdate
            updateButton.isHidden = zoomed || !showsUpdate
            needsLayout = true
            needsDisplay = true
        }
        if showsUpdate { updateButton.refresh(updater) }
    }

    func updateBatch(_ batch: PasteBatch) {
        picking = !batch.isEmpty
        if picking { batchBar.update(batch) }
        list.markBatch(batch.ids)
        needsLayout = true
        needsDisplay = true
    }

    func update(filter: Filter, canPaste: Bool) {
        chosen = filter
        empty = list.ids.isEmpty
        initial = empty && filter.isEmpty && !picking
        list.configure(previewOnHover: !compact && !zoomed && !empty && !picking, canPaste: canPaste)
        stars.style = filter.starred ? .selected : .plain
        recent.style = filter.starred ? .plain : .selected
        types.title = filter.kind?.name ?? tr("panel.all")
        types.tint = filter.kind != nil ? Ink.accent : nil
        toggle.toolTip = compact ? tr("panel.show") : tr("panel.hide")
        toggle.setAccessibilityLabel(toggle.toolTip)
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let lw = listWidth
        let footY = footerTop + 6
        search.isHidden = zoomed
        clearSearch.isHidden = zoomed || search.stringValue.isEmpty
        back.isHidden = !zoomed
        toggle.isHidden = zoomed || initial
        camera.isHidden = zoomed
        preferences.isHidden = zoomed
        updateButton.isHidden = zoomed || !showsUpdate
        for button in [recent, stars, types] { button.isHidden = zoomed || initial || picking }
        batchBar.isHidden = zoomed || !picking
        reset.isHidden = zoomed || !empty || initial
        resume.isHidden = !paused || (!initial && !message.isEmpty)
        list.isHidden = empty || zoomed
        preview.isHidden = (empty && !picking) || (compact && !zoomed)
        undo.isHidden = !canUndo || message.isEmpty
        let tools = [updateButton, camera, toggle, preferences].filter { !$0.isHidden }
        let side = PanelLayout.toolSize, gap: CGFloat = 1
        let inset = PanelLayout.inset, searchGap: CGFloat = 6
        let toolsWidth = CGFloat(tools.count) * side + CGFloat(max(0, tools.count - 1)) * gap
        searchRect = .init(x: inset, y: 12, width: w - 2 * inset - toolsWidth - searchGap, height: side)
        for (index, button) in tools.enumerated() {
            let x = searchRect.maxX + searchGap + CGFloat(index) * (side + gap)
            button.frame = .init(x: x, y: searchRect.minY, width: side, height: side)
        }
        clearSearch.frame = .init(x: searchRect.maxX-35, y: searchRect.midY-15, width: 30, height: 30)
        let end = clearSearch.isHidden ? searchRect.maxX - 12 : clearSearch.frame.minX - 3
        let textX = searchRect.minX + 37
        // 在这个字号下，苹方的字面比英文高约一点，输入时保留同一基线。
        let textY = searchRect.midY - (Localization.isChinese ? 9.5 : 10.5)
        search.frame = .init(x: textX, y: textY, width: end-textX, height: 24)
        let placeholder = search.frame.width >= fullPlaceholder.size().width + 8 ? fullPlaceholder : shortPlaceholder
        if search.placeholderString != placeholder.string { search.placeholderAttributedString = placeholder }
        back.frame = .init(x: 15, y: 13, width: 77, height: 35)
        let filterY = header + PanelLayout.filterTop
        batchBar.frame = NSRect(x: inset, y: filterY, width: lw-2*inset, height: PanelLayout.filterHeight)
        recent.setFrameOrigin(.init(x: 15, y: filterY))
        stars.setFrameOrigin(.init(x: recent.frame.maxX, y: filterY))
        types.frame = .init(x: lw-107, y: filterY, width: 92, height: recent.frame.height)
        let listTop = header + PanelLayout.contentTop
        list.frame = NSRect(x: 0, y: listTop, width: lw, height: max(0, footerTop-listTop-10))
        let left: CGFloat = zoomed ? 0 : lw + 0.5
        if !preview.isHidden { preview.frame = NSRect(x: left, y: header, width: w-left, height: footerTop-header) }
        reset.frame = .init(x: lw/2 - 52, y: bounds.midY + 62, width: 104, height: 27)
        resume.frame = initial
            ? .init(x: w/2 - 53, y: emptyCenter + 66, width: 106, height: 32)
            : .init(x: w-102, y: footY, width: 90, height: 32)
        undo.frame = .init(x: w-70, y: footY, width: 55, height: 32)
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        if !zoomed {
            let field = searchRect
            fill(field, dark ? .black.withAlphaComponent(0.17) : .white.withAlphaComponent(0.49), radius: field.height/2)
            outline(field, .white.withAlphaComponent(dark ? 0.16 : 0.72), radius: field.height/2, width: 0.75)
            drawIcon("magnifyingglass", at: .init(x: field.minX + 20, y: field.midY), size: 15, color: Ink.second, alignedIn: self)
            if !initial && !picking {
                let track = recent.frame.union(stars.frame).insetBy(dx: -2, dy: -2)
                fill(track, .black.withAlphaComponent(dark ? 0.16 : 0.055), radius: track.height/2)
            }
        } else {
            let title = picking ? batchBar.count.stringValue : list.current?.displayTitle ?? tr("preview.title")
            drawLine(title, in: .init(x: 110, y: 0, width: w-220, height: header),
                     font: uiFont(14, .medium), color: Ink.text, align: .center)
        }
        if footer > 0 {
            fill(.init(x: 0, y: footerTop, width: w, height: footer), .white.withAlphaComponent(dark ? 0.045 : 0.22))
            fill(.init(x: 0, y: footerTop, width: w, height: 0.5), .white.withAlphaComponent(dark ? 0.14 : 0.56))
        }
        if !compact && !zoomed && !initial {
            fill(.init(x: split, y: header, width: 0.5, height: footerTop-header), Ink.divider)
        }
        if empty && loading {
            drawLine(tr("panel.loading"), in: .init(x: 0, y: bounds.midY-14, width: w, height: 28),
                     font: uiFont(13), color: Ink.second, align: .center)
        } else if empty && !zoomed {
            if initial {
                let mid = emptyCenter
                let art: CGFloat = short ? 132 : 196
                Artwork.papers(in: .init(x: (w-art)/2, y: mid+17-art*116/196, width: art, height: art*116/196), dark: dark)
                drawLine(paused ? tr("panel.paused") : tr("panel.empty"), in: .init(x: 0, y: mid+31, width: w, height: 29),
                         font: uiFont(18, .semibold), color: Ink.text, align: .center)
                if !paused {
                    drawLine(openMethod.emptyHint, in: .init(x: 0, y: mid+67, width: w, height: 25),
                             font: uiFont(13.5), color: Ink.second, align: .center)
                }
            } else {
                let favor = chosen.starred && chosen.text.isEmpty && chosen.kind == nil
                let x = listWidth/2
                let y = bounds.midY
                drawIcon(favor ? "star" : "magnifyingglass", at: .init(x: x, y: y-24), size: 27, color: Ink.quiet)
                drawLine(favor ? tr("panel.noFavorites") : tr("panel.noMatches"), in: .init(x: 0, y: y+8, width: listWidth, height: 27),
                         font: uiFont(15, .semibold), color: Ink.text, align: .center)
                if favor {
                    drawLine(tr("panel.addFavorite"), in: .init(x: 0, y: y+34, width: listWidth, height: 22),
                             font: uiFont(12.5), color: Ink.second, align: .center)
                }
                if !compact && !picking {
                    Artwork.papers(in: .init(x: split+(w-split)/2-98, y: y-55, width: 196, height: 116), dark: dark)
                }
            }
        }
        if footer > 0 {
            let limit = canUndo ? undo.frame.minX : (resume.isHidden || initial ? w-20 : resume.frame.minX)
            drawLine(message.isEmpty ? tr("panel.paused") : message,
                     in: .init(x: 20, y: footerTop, width: limit-20, height: footer),
                     font: uiFont(12.5, .medium), color: message.isEmpty ? Ink.second : Ink.accent)
        }
    }
}
