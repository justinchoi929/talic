import AppKit

extension Date {
    func age(at now: Date = Date()) -> String {
        let elapsed = max(Int(now.timeIntervalSince(self)), 0)
        switch elapsed {
        case 0..<60: return tr("date.now")
        case 60..<3600: return tr("date.minute", elapsed / 60)
        case 3600..<86400: return tr("date.hour", elapsed / 3600)
        case 86400..<(86400 * 7):
            let days = elapsed / 86400
            return tr(days == 1 ? "date.day" : "date.days", days)
        default:
            return Self.monthAndDay.string(from: self)
        }
    }

    var shortStamp: String {
        let time = Self.clock.string(from: self)
        if Calendar.current.isDateInToday(self) { return tr("date.today", time) }
        return Self.monthAndDay.string(from: self) + " " + time
    }

    private static let monthAndDay = formatter("MMMd")
    private static let clock = formatter("jm")
    private static func formatter(_ template: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale.autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }
}

private final class ListTable: NSTableView {
    var context: (() -> NSMenu?)?
    var activate: ((Int, Bool) -> Void)?
    var previewOnHover = false {
        didSet {
            guard previewOnHover != oldValue else { return }
            cancelPointer()
            updateTrackingAreas()
        }
    }
    private var hoverArea: NSTrackingArea?
    private var hoverTask: DispatchWorkItem?
    private var hoverRow = -1
    private var press: (index: Int, point: NSPoint, command: Bool)?
    override var acceptsFirstResponder: Bool { false }

    func cancelPointer() {
        press = nil
        hoverTask?.cancel()
        hoverTask = nil
        hoverRow = -1
    }

    // 按下时只选中。只有在同一行松开才使用，拖动、右键和列表刷新均会取消。
    override func mouseDown(with event: NSEvent) {
        cancelPointer()
        if event.modifierFlags.contains(.control) {
            if let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            return
        }
        guard event.type == .leftMouseDown, event.clickCount == 1 else { return }
        let point = convert(event.locationInWindow, from: nil)
        let index = row(at: point)
        guard index >= 0 else { return }
        if selectedRow != index { selectRowIndexes([index], byExtendingSelection: false) }
        if event.modifierFlags.intersection([.shift, .option]).isEmpty {
            press = (index, point, event.modifierFlags.contains(.command))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press else { return }
        let point = convert(event.locationInWindow, from: nil)
        if hypot(point.x-press.point.x, point.y-press.point.y) > 4 { self.press = nil }
    }

    override func mouseUp(with event: NSEvent) {
        defer { press = nil }
        guard let press, press.index == selectedRow, event.type == .leftMouseUp else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard visibleRect.contains(point), row(at: point) == press.index,
              hypot(point.x-press.point.x, point.y-press.point.y) <= 4 else { return }
        activate?(press.index, press.command)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        cancelPointer()
        let index = row(at: convert(event.locationInWindow, from: nil))
        guard index >= 0 else { return nil }
        if !selectedRowIndexes.contains(index) { selectRowIndexes([index], byExtendingSelection: false) }
        return context?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea); self.hoverArea = nil }
        guard previewOnHover else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .inVisibleRect,
                                  .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    // 仅在双栏、且指针确实移动后切换预览，打开面板不会抢走键盘选择。
    override func mouseMoved(with event: NSEvent) {
        guard previewOnHover, press == nil else { return }
        let index = row(at: convert(event.locationInWindow, from: nil))
        guard index != hoverRow else { return }
        cancelPointer()
        guard index >= 0, index != selectedRow else { return }
        hoverRow = index
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.hoverRow == index, index < self.numberOfRows else { return }
            self.selectRowIndexes([index], byExtendingSelection: false)
        }
        hoverTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(120), execute: task)
    }

    override func mouseExited(with event: NSEvent) { cancelPointer() }
    override func scrollWheel(with event: NSEvent) { cancelPointer(); super.scrollWheel(with: event) }
}

private final class ListRow: NSTableRowView {
    // 浮窗不激活应用。关闭设置或确认框后，首次单击也要交给记录处理。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var hovering = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    override var isEmphasized: Bool { get { true } set {} }

    private var cell: ClipCell? { view(atColumn: 0) as? ClipCell }

    override func drawBackground(in dirtyRect: NSRect) {
        if cell?.order != nil { drawHighlight() }
        else if hovering && !isSelected { fill(bounds.insetBy(dx: 11, dy: 1), Ink.hover, radius: 14) }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        if cell?.picking == true { return }
        drawHighlight()
    }

    private func drawHighlight() {
        let row = bounds.insetBy(dx: 11, dy: 1)
        fill(row, Ink.selection.withAlphaComponent(dark ? 0.32 : 0.40), radius: 14)
        outline(row, .white.withAlphaComponent(dark ? 0.19 : 0.63), radius: 14)
    }

    override var isSelected: Bool {
        didSet { subviews.forEach { $0.needsDisplay = true } }
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        tracking = area
        addTrackingArea(area)
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func prepareForReuse() { super.prepareForReuse(); hovering = false }
}

private final class ClipCell: NSTableCellView {
    var clip: Clip?
    private(set) var picking = false
    private(set) var order: Int?
    var shortcut: Int?
    var match: [String] = []
    var excerpt: SearchExcerpt? { didSet { needsDisplay = true } }
    var thumb: NSImage? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(_ value: Clip?, index: Int, match: [String], positions: [ClipID: Int]) {
        clip = value
        excerpt = nil
        thumb = nil
        shortcut = index < 9 ? index + 1 : nil
        self.match = match
        mark(positions)
    }

    func mark(_ positions: [ClipID: Int]) {
        picking = !positions.isEmpty
        order = clip.flatMap { positions[$0.id] }
        alphaValue = picking && clip?.kind.hasText == false ? 0.45 : 1
        if let value = clip {
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            let summary = tr("history.row", value.kind.name, value.displayTitle, value.source.displayName, value.date.age())
            let name = value.starred ? tr("history.favorite", summary) : summary
            setAccessibilityLabel(order.map { tr("batch.position", $0, name) } ?? name)
        } else {
            setAccessibilityElement(false)
        }
        needsDisplay = true
        superview?.needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let clip else { return }
        let selected = picking ? order != nil : (superview as? NSTableRowView)?.isSelected == true
        let tile = NSRect(x: 21, y: bounds.midY - 17, width: 34, height: 34)
        if let thumb {
            drawImage(thumb, in: tile, radius: 8, crop: true)
            outline(tile, Ink.divider, radius: 8)
        } else if clip.kind == .color, let rgb = RGB(clip.title) {
            fill(tile, rgb.color, radius: 9)
            outline(tile, Ink.divider, radius: 9)
        } else {
            let shade = clip.kind.tint
            fill(tile, shade.withAlphaComponent(selected ? 0.13 : 0.095), radius: 9)
            drawIcon(clip.kind.icon, at: .init(x: tile.midX, y: tile.midY), size: 15, color: shade, weight: .semibold)
        }

        let x: CGFloat = 66
        let detailColor = selected ? Ink.selectedInfo : Ink.quiet
        var right = bounds.width - 22
        if picking {
            if clip.kind.hasText {
                let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
                let number = order.map(String.init) ?? ""
                let width = max(19, textWidth(number, font) + 9)
                let badge = NSRect(x: right-width, y: bounds.midY-9.5, width: width, height: 19)
                if selected {
                    fill(badge, Ink.accent, radius: 9.5)
                    drawLine(number, in: badge, font: font, color: Ink.paper, align: .center,
                             scale: window?.backingScaleFactor ?? 1)
                } else {
                    outline(badge, Ink.quiet.withAlphaComponent(0.32), radius: 9.5, width: 1)
                }
                right -= width + 9
            }
        } else if let shortcut {
            drawLine("⌘\(shortcut)", in: NSRect(x: right-30, y: 0, width: 30, height: bounds.height),
                     font: PanelFont.shortcut, color: detailColor, align: .right)
            right -= 32
        }
        if clip.starred {
            drawIcon("star.fill", at: .init(x: right-7, y: bounds.midY), size: 11, color: Ink.star)
            right -= 21
        }
        let titleFont = clip.kind == .code ? PanelFont.code : PanelFont.title
        let line = NSRect(x: x, y: bounds.midY - 19, width: right - x, height: 20)
        let highlights = excerpt.map { [$0.emphasis] + match } ?? match
        drawLine(excerpt?.line ?? clip.displayTitle, in: line, font: titleFont,
                 color: selected ? Ink.selectedText : Ink.text, match: highlights)
        drawLine(clip.source.displayName + "  ·  " + clip.date.age(), in: line.offsetBy(dx: 0, dy: 19),
                 font: PanelFont.detail, color: detailColor, match: match)
    }
}

final class HistoryList: TopView, NSTableViewDataSource, NSTableViewDelegate {
    private let library: Library
    private let scroll = NSScrollView()
    private let table = ListTable()
    private let column = NSTableColumn(identifier: .init("history"))
    private let thumbnails = NSCache<NSNumber, NSImage>()
    private var loadingImages = Set<ClipID>()
    private var prefetchQueued = false
    private var loading = Set<Int>()
    private var rows: [ClipID: Clip] = [:]
    private var generation = 0
    private var pending = false
    private var reloading = false
    private let page = 48
    private var match: [String] = []
    private var positions: [ClipID: Int] = [:]
    private(set) var ids: [ClipID] = []
    var onChange: (() -> Void)?
    var onActivate: ((Clip, Bool) -> Void)?
    var onMenu: (() -> NSMenu?)?

    var selection: ClipID? { ids.indices.contains(table.selectedRow) ? ids[table.selectedRow] : nil }
    var current: Clip? { selection.flatMap { rows[$0] } }
    var selectedIndex: Int { table.selectedRow }
    var ready: Bool { !pending }

    init(library: Library) {
        self.library = library
        super.init(frame: .zero)
        thumbnails.totalCostLimit = 4 * 1024 * 1024
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.rowHeight = 56
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.allowsEmptySelection = false
        table.allowsMultipleSelection = false
        table.allowsColumnResizing = false
        table.allowsColumnReordering = false
        table.focusRingType = .none
        table.setAccessibilityLabel(tr("history.name"))
        table.delegate = self
        table.dataSource = self
        table.activate = { [weak self] index, command in
            guard let self, !self.pending, self.ids.indices.contains(index),
                  let clip = self.current, clip.id == self.ids[index] else { return }
            self.onActivate?(clip, command)
        }
        table.context = { [weak self] in self?.onMenu?() }
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.horizontalScrollElasticity = .none
        addSubview(scroll)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        column.width = scroll.contentSize.width
        table.setFrameSize(NSSize(width: scroll.contentSize.width, height: table.frame.height))
    }

    func configure(previewOnHover: Bool, canPaste: Bool) {
        table.previewOnHover = previewOnHover
        let help = canPaste ? "history.pasteHelp" : "history.copyHelp"
        table.setAccessibilityHelp(tr(positions.isEmpty ? help : "batch.help"))
    }

    func cancelPointer() { table.cancelPointer() }

    func markBatch(_ ids: [ClipID]) {
        table.cancelPointer()
        positions = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0 + 1) })
        table.enumerateAvailableRowViews { row, _ in
            (row.view(atColumn: 0) as? ClipCell)?.mark(self.positions)
        }
    }

    func presentMenu(_ menu: NSMenu) {
        guard selection != nil else { return }
        table.cancelPointer()
        table.scrollRowToVisible(selectedIndex)
        let row = table.rect(ofRow: selectedIndex)
        menu.popUp(positioning: nil, at: .init(x: row.width * 0.62, y: row.midY), in: table)
    }

    func refresh(_ filter: Filter, keep: ClipID? = nil, fallback: Int = 0, preferredSource: String? = nil) {
        table.cancelPointer()
        generation += 1
        let token = generation
        let size = page
        pending = true
        library.run({ storage -> ([ClipID], [ClipID: Clip], Int) in
            let ids = try storage.ids(filter, preferredSource: preferredSource)
            let index = keep.flatMap { ids.firstIndex(of: $0) } ?? min(fallback, max(0, ids.count-1))
            let start = max(0, index - 10)
            let rows = try storage.rows(ids[start..<min(ids.count, start+size)])
            return (ids, rows, index)
        }, then: { [weak self] result in
            guard let self, self.generation == token else { return }
            self.table.cancelPointer()
            self.match = ClipText.terms(filter.text)
            self.pending = false
            self.reloading = true
            self.loading.removeAll()
            self.loadingImages.removeAll()
            self.ids = result.0
            self.rows = result.1
            self.table.reloadData()
            if !self.ids.isEmpty {
                self.table.selectRowIndexes([result.2], byExtendingSelection: false)
                self.table.scrollRowToVisible(result.2)
            }
            self.reloading = false
            self.onChange?()
        })
    }

    func reset() {
        table.cancelPointer()
        generation += 1
        pending = false
        reloading = true
        ids.removeAll()
        rows.removeAll()
        loading.removeAll()
        loadingImages.removeAll()
        thumbnails.removeAllObjects()
        table.reloadData()
        reloading = false
    }

    func select(_ row: Int) {
        table.cancelPointer()
        guard ids.indices.contains(row), !pending else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        if rows[ids[row]] == nil { load(pageContaining: row) }
    }

    func move(_ step: Int) {
        select(min(max(table.selectedRow + step, 0), ids.count - 1))
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if !reloading { onChange?() }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { ids.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let key = NSUserInterfaceItemIdentifier("ListRow")
        if let row = tableView.makeView(withIdentifier: key, owner: self) as? ListRow { return row }
        let rowView = ListRow()
        rowView.identifier = key
        return rowView
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let key = NSUserInterfaceItemIdentifier("ClipCell")
        let cell = tableView.makeView(withIdentifier: key, owner: self) as? ClipCell ?? ClipCell()
        cell.identifier = key
        let id = ids[row]
        let value = rows[id]
        cell.update(value, index: row, match: match, positions: positions)
        schedulePrefetch()
        if value == nil { load(pageContaining: row) }
        if let value, !match.isEmpty, value.kind != .image {
            let token = generation
            let terms = match
            library.run({ try $0.excerpt(value, matching: terms) }, then: { [weak self, weak cell] excerpt in
                guard self?.generation == token, cell?.clip?.id == id else { return }
                cell?.excerpt = excerpt
            })
        }
        if value?.kind == .image { cell.thumb = thumbnail(at: row) }
        return cell
    }

    // 合并同一轮布局的请求，只在当前视口前后预读少数行，不读原图。
    private func schedulePrefetch() {
        guard !prefetchQueued else { return }
        prefetchQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.prefetchQueued = false
            guard !self.pending, !self.ids.isEmpty, !self.isHiddenOrHasHiddenAncestor,
                  let range = Range(self.table.rows(in: self.table.visibleRect)), !range.isEmpty else { return }
            let margin = min(14, max(8, range.count + 3))
            let start = max(0, range.lowerBound - margin)
            let end = min(self.ids.count, range.upperBound + margin)
            guard start < end else { return }
            for row in start..<end where !range.contains(row) {
                if let clip = self.rows[self.ids[row]] {
                    if clip.kind == .image { _ = self.thumbnail(at: row) }
                } else {
                    self.load(pageContaining: row)
                }
            }
        }
    }

    private func thumbnail(at row: Int) -> NSImage? {
        let id = ids[row]
        if let image = thumbnails.object(forKey: id as NSNumber) { return image }
        guard loadingImages.insert(id).inserted else { return nil }
        let token = generation
        library.run({ db -> CGImage? in
            guard let data = try db.thumbnail(id) else { return nil }
            return Picture.scaled(data, maxPixels: 120)
        }, then: { [weak self] image in
            guard let self, token == self.generation else { return }
            self.loadingImages.remove(id)
            guard let image else { return }
            let thumb = NSImage(cgImage: image, size: .zero)
            self.thumbnails.setObject(thumb, forKey: id as NSNumber, cost: image.bytesPerRow * image.height)
            if let cell = self.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ClipCell,
               cell.clip?.id == id { cell.thumb = thumb }
        })
        return nil
    }

    private func load(pageContaining row: Int) {
        let start = row / page * page
        guard !pending, loading.insert(start).inserted else { return }
        let range = start..<min(start + page, ids.count)
        let slice = ids[range]
        let token = generation
        library.run({ try $0.rows(slice) }, then: { [weak self] loaded in
            guard let self, self.generation == token else { return }
            self.loading.remove(start)
            if self.rows.count > self.page * 4 {
                let visible = max(0, start - self.page)..<min(self.ids.count, start + 2 * self.page)
                let keep = Set(self.ids[visible])
                let selected = self.selection
                self.rows = self.rows.filter { keep.contains($0.key) || $0.key == selected }
            }
            self.rows.merge(loaded) { _, latest in latest }
            if loaded.count == range.count { self.schedulePrefetch() }
            let visible = self.table.rows(in: self.table.visibleRect)
            if let range = Range(visible)?.clamped(to: range), !range.isEmpty {
                self.table.reloadData(forRowIndexes: IndexSet(integersIn: range), columnIndexes: [0])
            }
            if let selected = self.selection, loaded[selected] != nil { self.onChange?() }
        })
    }

    #if CHECKS
    var visibleRowCount: Int { table.rows(in: table.visibleRect).length }
    var missingVisibleRowCount: Int {
        guard let visible = Range(table.rows(in: table.visibleRect)) else { return 0 }
        return visible.filter { index in
            guard ids.indices.contains(index),
                  let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ClipCell else { return true }
            return cell.clip?.id != ids[index] || (cell.clip?.kind == .image && cell.thumb == nil)
        }.count
    }
    var preparedRowCount: Int { rows.count }
    var materializedRowCount: Int { table.subviews.filter { $0 is ListRow }.count }
    #endif
}
