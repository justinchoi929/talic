import AppKit

enum SettingsSection: Int, CaseIterable {
    case general, shortcuts, screenshots, storage, privacy

    var title: String {
        switch self {
        case .general: return tr("settings.general")
        case .shortcuts: return tr("settings.shortcuts")
        case .screenshots: return tr("record.section")
        case .storage: return tr("settings.storage")
        case .privacy: return tr("settings.privacy")
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .shortcuts: return "command"
        case .screenshots: return "camera"
        case .storage: return "internaldrive"
        case .privacy: return "hand.raised"
        }
    }
}

private final class SidebarButton: ActionButton {
    var selected = false {
        didSet { setAccessibilitySelected(selected); needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        if selected {
            fill(bounds, Ink.selection.withAlphaComponent(dark ? 0.42 : 0.62), radius: 9)
        } else if isHighlighted || hovering {
            fill(bounds, Ink.hover, radius: 9)
        }
        let color = selected ? Ink.accent : Ink.second
        drawIcon(glyph ?? "", at: NSPoint(x: 22, y: bounds.midY), size: 15, color: color)
        drawLine(title, in: NSRect(x: 43, y: 0, width: bounds.width-49, height: bounds.height),
                 font: uiFont(13.5, selected ? .semibold : .medium), color: selected ? color : Ink.text)
    }
}

final class SettingsPane: TopView {
    private let section: SettingsSection
    private var groups: [NSRect] = []
    private var separators: [CGFloat] = []

    init(_ section: SettingsSection) {
        self.section = section
        super.init(frame: NSRect(x: 176, y: 0, width: 528, height: 512))
        let heading = label(section.title, size: 22, weight: .bold)
        heading.frame = .init(x: 27, y: 34, width: 474, height: 32)
        addSubview(heading)
        setAccessibilityLabel(section.title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func group(_ start: CGFloat, _ height: CGFloat, lines: [CGFloat] = []) {
        groups.append(.init(x: 26, y: start, width: bounds.width-52, height: height))
        separators += lines
    }

    @discardableResult
    func line(_ text: String, _ y: CGFloat, width: CGFloat = 350, detail: Bool = false) -> NSTextField {
        let field = label(text, size: detail ? 12 : 13.5, weight: detail ? .regular : .medium,
                          color: detail ? .secondaryLabelColor : Ink.text)
        field.frame = .init(x: 44, y: y, width: width, height: 20)
        addSubview(field)
        return field
    }

    override func draw(_ dirtyRect: NSRect) {
        fill(bounds, Ink.surface)
        for box in groups {
            fill(box, Ink.paper, radius: 14)
            outline(box, Ink.divider, radius: 14)
        }
        for y in separators {
            fill(.init(x: 44, y: y, width: bounds.width-88, height: 0.5), Ink.divider)
        }
        if section == .storage {
            for x: CGFloat in [185, 343] {
                fill(.init(x: x, y: 304, width: 0.5, height: 48), Ink.divider)
            }
        }
    }
}

final class SettingsPage: TopView {
    static let size = NSSize(width: 704, height: 512)
    private let panes = SettingsSection.allCases.map(SettingsPane.init)
    private var navigation = [SidebarButton]()
    private(set) var current = SettingsSection.general
    var onChoose: ((SettingsSection) -> Void)?

    subscript(_ section: SettingsSection) -> SettingsPane { panes[section.rawValue] }

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        let material = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 176, height: bounds.height))
        material.material = .sidebar
        material.blendingMode = .behindWindow
        material.state = .active
        addSubview(material)
        let icon = NSImageView(frame: .init(x: 19, y: 33, width: 38, height: 38))
        #if CHECKS
        icon.image = NSImage(contentsOfFile: ".build/Talic.icns")
        #else
        icon.image = Bundle.main.image(forResource: "Talic") ?? NSApp.applicationIconImage
        #endif
        icon.imageScaling = .scaleProportionallyUpOrDown
        let name = label("Talic", size: 17, weight: .semibold)
        name.frame = .init(x: 64, y: 40, width: 100, height: 24)
        add(icon, name)
        for section in SettingsSection.allCases {
            let button = SidebarButton(section.title, glyph: section.symbolName)
            button.frame = .init(x: 11, y: 90 + CGFloat(section.rawValue)*43, width: 154, height: 38)
            button.setAccessibilityRole(.radioButton)
            button.tap = { [weak self] in self?.onChoose?(section) }
            navigation.append(button)
            add(button, self[section])
        }
        select(.general)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func select(_ section: SettingsSection) {
        current = section
        for item in SettingsSection.allCases {
            self[item].isHidden = item != section
            navigation[item.rawValue].selected = item == section
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        fill(bounds, Ink.adaptive(0xECEEF3, 0x24262B))
        fill(.init(x: 175.5, y: 0, width: 0.5, height: bounds.height), Ink.divider)
    }
}
