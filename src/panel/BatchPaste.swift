import AppKit

struct PasteBatch {
    enum Separator: String, CaseIterable {
        case newline, space, comma

        var title: String { tr("batch." + rawValue) }
        var text: String {
            switch self {
            case .newline: return "\n"
            case .space: return " "
            case .comma: return Localization.isChinese ? "，" : ", "
            }
        }
    }

    // 只保存点选顺序。搜索、翻页或悬停改变的是当前行，不改变待粘贴的内容。
    private(set) var ids: [ClipID] = []
    var separator = Separator.newline
    var isEmpty: Bool { ids.isEmpty }

    mutating func toggle(_ id: ClipID) {
        if let index = ids.firstIndex(of: id) {
            ids.remove(at: index)
            if isEmpty { separator = .newline }
        } else {
            ids.append(id)
        }
    }
}

// 多选时借用筛选栏的位置，列表不随选中条数上下移动。
final class BatchBar: TopView {
    let cancel = ActionButton(tr("action.cancel"), style: .link)
    let count = label("", size: 12.5, weight: .medium, color: Ink.second)
    let separator = ActionButton(glyph: "chevron.down")
    let paste = ActionButton(style: .accent)
    private var pasteTitle = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        for button in [cancel, separator, paste] {
            button.controlSize = .small
            button.pointSize = PanelFont.filter.pointSize
            button.radius = PanelLayout.filterHeight / 2
        }
        separator.symbolSize = 9
        separator.imagePosition = .imageTrailing
        cancel.setAccessibilityLabel(tr("action.cancel"))
        add(cancel, count, separator, paste)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(_ batch: PasteBatch) {
        count.stringValue = tr("batch.count", batch.ids.count)
        separator.title = batch.separator.title
        separator.setAccessibilityLabel(tr("batch.separator", separator.title))
        separator.isEnabled = batch.ids.count > 1
        pasteTitle = batch.ids.count > 1 ? tr("batch.paste") : tr("menu.paste")
        paste.setAccessibilityLabel(pasteTitle)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let gap: CGFloat = bounds.width < 300 ? 4 : 9
        let menuWidth = separator.labelWidth + 14
        let cancelWidth = textWidth(tr("action.cancel"), PanelFont.filter) + 14
        let pasteWidth = textWidth(pasteTitle, uiFont(PanelFont.filter.pointSize, .semibold)) + 48
        let wide = cancelWidth + count.intrinsicContentSize.width + menuWidth + pasteWidth + 3*gap <= bounds.width
        // 窄双栏先缩短按钮文案，已选数量始终可见。
        cancel.title = wide ? tr("action.cancel") : ""
        cancel.glyph = wide ? nil : "xmark"
        paste.title = wide ? pasteTitle : tr("menu.paste")
        paste.shortcut = wide ? "↩" : ""
        let width = wide ? pasteWidth : paste.labelWidth + 24
        paste.frame = NSRect(x: bounds.width-width, y: 0, width: width, height: h)
        separator.frame = NSRect(x: paste.frame.minX-gap-menuWidth, y: 0, width: menuWidth, height: h)
        cancel.frame = NSRect(x: 0, y: 0, width: wide ? cancelWidth : h, height: h)
        let left = cancel.frame.maxX + gap
        let available = separator.frame.minX - left - gap
        count.frame = NSRect(x: left, y: round((h-count.intrinsicContentSize.height)/2),
                             width: max(0, available), height: count.intrinsicContentSize.height)
    }
}
