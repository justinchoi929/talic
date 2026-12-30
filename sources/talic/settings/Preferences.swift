import AppKit

final class Preferences {
    private let defaults: UserDefaults

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            "maxItems": 1000, "days": 30, "preview": false,
            "key": Int(Shortcut.standard.key), "flags": Int(Shortcut.standard.flags)
        ])
    }

    var enabled: Bool {
        get { defaults.bool(forKey: "enabled") }
        set { defaults.set(newValue, forKey: "enabled") }
    }
    // 只记录首次引导是否处理过。实际权限每次都向系统查询。
    var didOfferPasteAccess: Bool {
        get { defaults.bool(forKey: "didOfferPasteAccess") }
        set { defaults.set(newValue, forKey: "didOfferPasteAccess") }
    }
    var paused: Bool {
        get { defaults.bool(forKey: "paused") }
        set { defaults.set(newValue, forKey: "paused") }
    }
    var preview: Bool {
        get { defaults.bool(forKey: "preview") }
        set { defaults.set(newValue, forKey: "preview") }
    }
    func panelSize(_ mode: PanelMode) -> NSSize {
        guard let saved = defaults.string(forKey: "size.\(mode.rawValue)") else { return mode.initialSize }
        let size = NSSizeFromString(saved)
        return NSSize(width: max(mode.minimum.width, size.width), height: max(mode.minimum.height, size.height))
    }
    func rememberSize(_ size: NSSize, for mode: PanelMode) {
        defaults.set(NSStringFromSize(size), forKey: "size.\(mode.rawValue)")
    }
    var excluded: Set<String> {
        get { Set(defaults.stringArray(forKey: "excluded") ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: "excluded") }
    }
    var shortcut: Shortcut {
        get { Shortcut(key: UInt32(defaults.integer(forKey: "key")), flags: UInt32(defaults.integer(forKey: "flags"))) }
        set {
            defaults.set(Int(newValue.key), forKey: "key")
            defaults.set(Int(newValue.flags), forKey: "flags")
        }
    }
    var screenshotShortcut: Shortcut? {
        get {
            guard !defaults.bool(forKey: "screenshot.off") else { return nil }
            guard let key = defaults.object(forKey: "screenshot.key") as? UInt32,
                  let flags = defaults.object(forKey: "screenshot.flags") as? UInt32 else { return .screenshot }
            return Shortcut(key: key, flags: flags)
        }
        set {
            defaults.set(newValue == nil, forKey: "screenshot.off")
            defaults.set(newValue?.key, forKey: "screenshot.key")
            defaults.set(newValue?.flags, forKey: "screenshot.flags")
        }
    }
    var retention: Retention {
        get {
            Retention(count: defaults.integer(forKey: "maxItems"), days: defaults.integer(forKey: "days"),
                      keepRecent: defaults.bool(forKey: "keepRecent"))
        }
        set {
            defaults.set(newValue.count, forKey: "maxItems")
            defaults.set(newValue.days, forKey: "days")
            defaults.set(newValue.keepRecent, forKey: "keepRecent")
        }
    }
}
