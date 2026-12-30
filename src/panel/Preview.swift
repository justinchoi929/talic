import AppKit
import UniformTypeIdentifiers

final class TextPane: NSScrollView {
    let textView = NSTextView()
    private static let syntax = try! NSRegularExpression(
        pattern: #"(//[^\n]*|#[^\n]*)|("(?:\\.|[^"\\\n])*"|'[^'\n]*')|\b(func|class|struct|import|if|else|let|var|guard|case|switch|for|in|while|public|private|static|enum|const|return|async|await|try|catch|true|false|nil|self|def|function|export|from|type|interface|final|new|throws)\b|\b([0-9]+\.?[0-9]*)\b"#)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = .width
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.minSize = .zero
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainerInset = NSSize(width: 0, height: 4)
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.layoutManager?.allowsNonContiguousLayout = true
        documentView = textView
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ string: String, kind: ClipKind, search: String, large: Bool = false) {
        let code = kind == .code
        let style = NSMutableParagraphStyle()
        style.lineSpacing = code ? 4 : 5
        style.lineBreakMode = kind == .link || code ? .byCharWrapping : .byWordWrapping
        let f = code ? NSFont.monospacedSystemFont(ofSize: large ? 14.5 : 13, weight: .regular) : uiFont(large ? 17 : 15)
        let attributed = NSMutableAttributedString(string: string, attributes: [
            .font: f, .foregroundColor: kind == .link ? Ink.accent : Ink.text, .paragraphStyle: style
        ])
        let range = NSRange(location: 0, length: min(attributed.length, 16_384))
        if code && attributed.length <= 4096 {
            let colors = [Ink.adaptive(0x388461, 0x82B99E), Ink.adaptive(0xB84D27, 0xFFAB90),
                          Ink.adaptive(0x8341B8, 0xCCA0FF), Ink.adaptive(0x1E61D8, 0x82B6FF)]
            Self.syntax.enumerateMatches(in: string, range: range) { match, _, _ in
                guard let match else { return }
                for (index, color) in colors.enumerated() where match.range(at: index+1).location != NSNotFound {
                    attributed.addAttribute(.foregroundColor, value: color, range: match.range)
                }
            }
        }
        var firstHit: NSRange?
        for term in ClipText.terms(search) {
            let substring = string as NSString
            var cursor = 0
            for _ in 0..<80 {
                let hit = substring.range(of: term, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                          range: NSRange(location: cursor, length: range.length-cursor))
                if hit.location == NSNotFound || hit.length == 0 { break }
                firstHit = firstHit ?? hit
                attributed.addAttribute(.backgroundColor, value: Ink.star.withAlphaComponent(0.23), range: hit)
                cursor = NSMaxRange(hit)
            }
        }
        textView.textStorage?.setAttributedString(attributed)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scrollToBeginningOfDocument(nil)
        if let firstHit { textView.scrollRangeToVisible(firstHit) }
    }

    func clear() { textView.string = "" }
}

enum PreviewValue {
    case text(TextPreview)
    case files([String])
    case image(NSImage)
    case failed
}

final class Preview: TopView {
    let text = TextPane()
    let favorite = ActionButton(glyph: "star", help: tr("preview.favorite"))
    let expand = ActionButton(tr("preview.expand"), style: .link)
    let previous = ActionButton(glyph: "chevron.left", help: tr("preview.previous"))
    let next = ActionButton(glyph: "chevron.right", help: tr("preview.next"))
    private var page = 0
    var onExpand: (() -> Void)?
    private(set) var item: Clip?
    private(set) var value: PreviewValue?
    private var appIcon: NSImage?
    private var fileIcon: NSImage?
    private var displayedColor: RGB?
    private var large = false
    private var match = ""
    private var metaStart: CGFloat { bounds.height - 46 }
    private var headingY: CGFloat { large ? 27 : PanelLayout.filterCenter }
    private var contentRect: NSRect {
        let top: CGFloat = large ? 56 : PanelLayout.contentTop
        let bottom = item == nil ? bounds.height - 22 : metaStart - 6
        return NSRect(x: 22, y: top, width: bounds.width - 44, height: bottom - top)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        add(text, favorite, expand, previous, next)
        previous.tap = { [weak self] in self?.turnPage(-1) }
        next.tap = { [weak self] in self?.turnPage(1) }
        expand.tap = { [weak self] in self?.onExpand?() }
        clear()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func clear() {
        item = nil
        value = nil
        appIcon = nil
        fileIcon = nil
        displayedColor = nil
        text.clear()
        for view in subviews { view.isHidden = true }
        needsDisplay = true
    }

    func prepare(_ clip: Clip, large: Bool, search: String) {
        clear()
        item = clip
        self.large = large
        match = search
        let saved = clip.starred
        favorite.controlSize = large ? .regular : .small
        favorite.bezelInset = large ? .zero : .init(width: 1, height: 1)
        favorite.glyph = saved ? "star.fill" : "star"
        favorite.tint = saved ? Ink.star : nil
        favorite.toolTip = saved ? tr("preview.unfavorite") : tr("preview.favorite")
        favorite.setAccessibilityLabel(favorite.toolTip)
        favorite.isHidden = false
        if !clip.source.bundle.isEmpty {
            AppIcons.shared.icon(for: clip.source.bundle) { [weak self] icon in
                guard self?.item?.id == clip.id else { return }
                self?.appIcon = icon
                self?.needsDisplay = true
            }
        }
        needsLayout = true
        needsDisplay = true
    }

    func showBatch(_ content: TextPreview, large: Bool) {
        clear()
        self.large = large
        match = ""
        show(.text(content))
    }

    func show(_ value: PreviewValue) {
        self.value = value
        switch value {
        case let .text(content):
            page = content.firstPage
            displayedColor = item?.kind == .color ? RGB(content[0]) : nil
            if displayedColor == nil {
                text.isHidden = false
                expand.isHidden = content.count == 1 || large
                previous.isHidden = content.count == 1 || !large
                next.isHidden = previous.isHidden
                needsLayout = true
                layoutSubtreeIfNeeded()
                turnPage(0)
            }
        case let .files(paths):
            if let first = paths.first {
                fileIcon = NSWorkspace.shared.icon(for: UTType(filenameExtension: (first as NSString).pathExtension) ?? .item)
            }
            if paths.count > 1 {
                text.isHidden = false
                text.show(paths.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n"), kind: .text, search: match)
            }
        case .image, .failed: break
        }
        needsLayout = true
        needsDisplay = true
    }

    func turnPage(_ delta: Int) {
        guard case let .text(content) = value, (0..<content.count).contains(page + delta) else { return }
        page += delta
        previous.isEnabled = page > 0
        next.isEnabled = page + 1 < content.count
        var query = match
        if let hit = content.matchedText, !query.localizedCaseInsensitiveContains(hit) { query += " " + hit }
        text.show(content[page], kind: item?.kind ?? .text, search: query, large: large)
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let trailing = large ? 32 : PanelLayout.inset + PanelLayout.toolSize / 2
        favorite.frame = NSRect(x: w-trailing-15, y: headingY-15, width: 30, height: 30)
        previous.frame = NSRect(x: bounds.midX-80, y: 12, width: 30, height: 30)
        next.frame = NSRect(x: bounds.midX+50, y: 12, width: 30, height: 30)
        var rect = contentRect
        if !expand.isHidden { rect.size.height -= 32 }
        if item?.kind == .file { rect.origin.y += 90; rect.size.height -= 90 }
        if item?.kind == .link { rect.origin.y += 51; rect.size.height -= 51 }
        text.frame = rect
        expand.frame = NSRect(x: bounds.midX-52, y: contentRect.maxY-29, width: 104, height: 28)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onExpand?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        fill(bounds, Ink.paper.withAlphaComponent(dark ? 0.38 : 0.54))
        let scale = large ? 1 : window?.backingScaleFactor ?? 1
        if !previous.isHidden, case let .text(content) = value {
            drawLine("\(page+1) / \(content.count)", in: NSRect(x: bounds.midX-50, y: 12, width: 100, height: 30),
                     font: uiFont(12.5), color: Ink.second, align: .center)
        }
        guard let clip = item else {
            if case .text = value {
                drawLine(tr("batch.preview"), in: NSRect(x: 22, y: headingY-14, width: bounds.width-44, height: 28),
                         font: PanelFont.filter, color: Ink.second, scale: scale)
            }
            return
        }
        drawIcon(clip.kind.icon, at: .init(x: 30, y: headingY), size: 14,
                 color: Ink.second, alignedIn: large ? nil : self)
        let info = clip.kind == .link || clip.kind == .file ? "" : clip.displayDetail
        let type = clip.format.isEmpty || !clip.kind.hasText ? clip.kind.name : tr("kind.rich")
        let font = large ? uiFont(13, .medium) : PanelFont.filter
        let title = NSRect(x: 45, y: headingY-14, width: textWidth(type, font)+2, height: 28)
        drawLine(type, in: title, font: font, color: Ink.second, scale: scale)
        let infoX = title.maxX + 6
        let infoEnd = previous.isHidden ? favorite.frame.minX - 8 : previous.frame.minX - 8
        drawLine(info, in: NSRect(x: infoX, y: title.minY, width: infoEnd - infoX, height: title.height),
                 font: uiFont(12), color: Ink.quiet, scale: scale)
        let rect = contentRect
        switch value {
        case .image(let image):
            let factor = min(rect.width / image.size.width, rect.height / image.size.height, 1)
            let target = NSRect(x: rect.midX - image.size.width*factor/2, y: rect.midY - image.size.height*factor/2,
                                width: image.size.width*factor, height: image.size.height*factor)
            drawImage(image, in: target, radius: 10)
            outline(target, Ink.divider, radius: 10)
        case .files(let paths):
            let y = paths.count == 1 ? rect.midY - 78 : rect.minY
            if let fileIcon {
                drawImage(fileIcon, in: .init(x: rect.midX-38, y: y, width: 76, height: 76))
            }
            if paths.count == 1 {
                centered(clip.displayTitle, y: y+85, font: uiFont(16, .semibold))
                centered((clip.displayDetail as NSString).abbreviatingWithTildeInPath, y: y+115, font: uiFont(13), color: Ink.second)
            }
        case .text:
            if let rgb = displayedColor {
                let colorRect = NSRect(x: rect.minX, y: rect.minY+3, width: rect.width, height: rect.height-95)
                fill(colorRect, rgb.color, radius: 13)
                outline(colorRect, Ink.divider, radius: 13)
                centered(rgb.css, y: rect.maxY-42, font: uiFont(13), color: Ink.second)
                centered(rgb.hex, y: rect.maxY-76, font: .monospacedSystemFont(ofSize: 21, weight: .medium))
            } else if clip.kind == .link {
                drawLine(clip.displayDetail, in: NSRect(x: rect.minX, y: rect.minY+5, width: rect.width, height: 37),
                         font: uiFont(23, .semibold), color: Ink.text)
            }
        case .failed: centered(tr("preview.unavailable"), y: rect.midY-14, font: uiFont(14), color: Ink.second)
        case nil: break
        }
        let y = metaStart
        fill(NSRect(x: 22, y: y, width: bounds.width-44, height: 0.5), Ink.divider)
        if let appIcon {
            drawImage(appIcon, in: NSRect(x: 20, y: y+13, width: 20, height: 20))
        } else {
            drawIcon("app", at: .init(x: 30, y: y+23), size: 14, color: Ink.quiet)
        }
        let date = clip.date.shortStamp
        let stampW = textWidth(date, uiFont(12)) + 2
        let size = clip.kind == .file ? clip.displayDetail : clip.sizeLabel
        let caption = clip.kind == .file && clip.displayDetail.hasPrefix("/") ? "" : "  ·  " + size
        drawLine(clip.source.displayName+caption, in: .init(x: 46, y: y, width: bounds.width-83-stampW, height: 46),
                 font: uiFont(12), color: Ink.second)
        drawLine(date, in: .init(x: bounds.width-22-stampW, y: y, width: stampW, height: 46),
                 font: uiFont(12), color: Ink.quiet, align: .right)
    }

    private func centered(_ string: String, y: CGFloat, font: NSFont, color: NSColor = Ink.text) {
        drawLine(string, in: .init(x: 23, y: y, width: bounds.width-46, height: 28), font: font, color: color, align: .center)
    }
}

private final class AppIcons {
    static let shared = AppIcons()
    private var images: [String: NSImage] = [:]
    func icon(for bundle: String, then: @escaping (NSImage?) -> Void) {
        if let image = images[bundle] { then(image); return }
        DispatchQueue.global(qos: .utility).async {
            let location = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
            let icon = location.map { NSWorkspace.shared.icon(forFile: $0.path) }
            DispatchQueue.main.async {
                if let icon { self.images[bundle] = icon }
                then(icon)
            }
        }
    }
}
