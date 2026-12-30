import AppKit
import Carbon.HIToolbox

struct Shortcut: Equatable {
    let key: UInt32
    let flags: UInt32
    static let standard = Shortcut(key: UInt32(kVK_ANSI_Semicolon), flags: UInt32(cmdKey))
    static let screenshot = Shortcut(key: UInt32(kVK_ANSI_Quote), flags: UInt32(cmdKey))

    private static let names: [UInt32: String] = [
        0:"A", 1:"S", 2:"D", 3:"F", 4:"H", 5:"G", 6:"Z", 7:"X", 8:"C", 9:"V", 11:"B",
        12:"Q", 13:"W", 14:"E", 15:"R", 16:"Y", 17:"T", 18:"1", 19:"2", 20:"3", 21:"4",
        22:"6", 23:"5", 24:"=", 25:"9", 26:"7", 27:"-", 28:"8", 29:"0", 30:"]", 31:"O",
        32:"U", 33:"[", 34:"I", 35:"P", 37:"L", 38:"J", 39:"'", 40:"K", 41:";", 42:"\\",
        43:",", 44:"/", 45:"N", 46:"M", 47:".", 49:tr("shortcut.space"), 50:"`"
    ]

    var parts: [String] {
        var parts: [String] = []
        if flags & UInt32(controlKey) != 0 { parts.append("⌃") }
        if flags & UInt32(optionKey) != 0 { parts.append("⌥") }
        if flags & UInt32(shiftKey) != 0 { parts.append("⇧") }
        if flags & UInt32(cmdKey) != 0 { parts.append("⌘") }
        parts.append(Self.names[key] ?? "?")
        return parts
    }

    var title: String { parts.joined() }

    static func from(_ event: NSEvent) -> Shortcut? {
        let key = UInt32(event.keyCode)
        let f = event.modifierFlags
        guard names[key] != nil, !f.intersection([.control, .command, .option]).isEmpty else { return nil }
        var flags: UInt32 = 0
        if f.contains(.command) { flags |= UInt32(cmdKey) }
        if f.contains(.control) { flags |= UInt32(controlKey) }
        if f.contains(.option) { flags |= UInt32(optionKey) }
        if f.contains(.shift) { flags |= UInt32(shiftKey) }
        let shortcut = Shortcut(key: key, flags: flags)
        // 只放行两个默认组合，避免覆盖 ⌘C、⌘V 等编辑快捷键。
        if flags == UInt32(cmdKey) && shortcut != .standard && shortcut != .screenshot { return nil }
        return shortcut
    }
}

enum OpenMethod: Equatable {
    case keys(Shortcut)
    case menu

    var emptyHint: String {
        switch self {
        case .keys(let shortcut): return tr("panel.emptyKeys", shortcut.title)
        case .menu: return tr("panel.emptyMenu")
        }
    }

    var title: String {
        switch self {
        case .keys(let shortcut): return tr("shortcut.press", shortcut.title)
        case .menu: return tr("shortcut.menu")
        }
    }
}

final class GlobalShortcut {
    var onFire: (() -> Void)?
    private let identifier: UInt32
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var menuObserver: CFRunLoopObserver?
    private(set) var current: Shortcut?

    private static func eventID(_ event: EventRef) -> UInt32? {
        var key = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
        return status == noErr && key.signature == 0x544C4943 ? key.id : nil
    }

    init(identifier: UInt32 = 1) {
        self.identifier = identifier
        var specification = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let shortcut = Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue()
            guard GlobalShortcut.eventID(event) == shortcut.identifier, shortcut.current != nil else {
                return OSStatus(eventNotHandledErr)
            }
            shortcut.onFire?()
            return noErr
        }, 1, &specification, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    // NSMenu 跟踪期间会推迟投递热键。只取本应用已经注册的这一个事件，避免关菜单后重复触发。
    func trackMenu(_ enabled: Bool) {
        if let menuObserver { CFRunLoopObserverInvalidate(menuObserver) }
        menuObserver = nil
        guard enabled, current != nil else { return }
        menuObserver = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { [weak self] _, _ in
            guard let self, self.current != nil else { return }
            var id = self.identifier
            let queue = GetMainEventQueue()
            guard let event = FindSpecificEventInQueue(queue, { event, context in
                guard let event, let context, GetEventClass(event) == kEventClassKeyboard,
                      GetEventKind(event) == kEventHotKeyPressed,
                      GlobalShortcut.eventID(event) == context.load(as: UInt32.self) else { return false }
                return true
            }, &id), RemoveEventFromQueue(queue, event) == noErr else { return }
            self.onFire?()
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), menuObserver, CFRunLoopMode(RunLoop.Mode.eventTracking.rawValue as CFString))
    }

    // 先申请新的组合，失败时保留原有的快捷键。
    func set(_ shortcut: Shortcut) -> Bool {
        if current == shortcut { return true }
        var new: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x544C4943, id: identifier)
        guard handler != nil, RegisterEventHotKey(shortcut.key, shortcut.flags, id, GetApplicationEventTarget(),
                                                  UInt32(kEventHotKeyExclusive), &new) == noErr else { return false }
        if let registration { UnregisterEventHotKey(registration) }
        registration = new
        current = shortcut
        return true
    }

    func clear() {
        trackMenu(false)
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
        current = nil
    }

    deinit {
        clear()
        if let handler { RemoveEventHandler(handler) }
    }
}
