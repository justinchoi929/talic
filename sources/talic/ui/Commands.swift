import AppKit

private final class CommandItem: NSMenuItem {
    var invoke: (() -> Void)?
    @objc func fire() { invoke?() }
}

extension NSMenu {
    @discardableResult
    func command(_ title: String, icon: String? = nil, key: String = "", modifiers: NSEvent.ModifierFlags = .command,
                 checked: Bool = false, perform: @escaping () -> Void) -> NSMenuItem {
        let item = CommandItem(title: title, action: #selector(CommandItem.fire), keyEquivalent: key)
        item.target = item
        item.invoke = perform
        item.keyEquivalentModifierMask = modifiers
        if let icon { item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) }
        item.state = checked ? .on : .off
        addItem(item)
        return item
    }

    func divider() { addItem(.separator()) }
    func present(at button: NSView) {
        popUp(positioning: nil, at: .init(x: 0, y: button.bounds.height + 5), in: button)
    }
}
