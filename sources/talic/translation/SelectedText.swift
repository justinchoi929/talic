import ApplicationServices
import Foundation

struct SelectedText {
    let text: String
    // 辅助功能坐标以主屏幕左上角为原点。
    let bounds: CGRect?

    init?(_ string: String, bounds: CGRect?) {
        let value = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count <= 64 * 1024, value.rangeOfCharacter(from: .letters) != nil else {
            return nil
        }
        text = value
        self.bounds = bounds
    }

    static func canRead(bundle: String, excluded: Set<String>) -> Bool {
        !bundle.isEmpty && bundle != Origin.talic.bundle && !excluded.contains(bundle) &&
            !PasteboardIO.passwordApps.contains(bundle)
    }

    // 只查当前应用的选区，绝不读取整个控件的值，也不发送复制按键。
    static func read(_ pid: pid_t, at point: CGPoint) -> SelectedText? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.055)
        var focus = element(application, kAXFocusedUIElementAttribute)
        if focus == nil {
            // Chromium 首次收到应用角色查询后才建立网页选区，留一帧给渲染进程。
            guard attribute(application, kAXRoleAttribute) != nil else { return nil }
            Thread.sleep(forTimeInterval: 0.025)
            focus = element(application, kAXFocusedUIElementAttribute)
        }
        if let focus {
            switch inspect(focus) {
            case .selected(let value): return value
            case .empty: return nil
            case .unsupported: break
            }
        }
        // 网页和只读文稿的焦点可能在容器上，鼠标下的文本由其父级提供选区。
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(application, Float(point.x), Float(point.y), &hit) == .success else {
            return nil
        }
        for _ in 0..<4 {
            guard let current = hit else { break }
            if let focus, CFEqual(focus, current) { break }
            switch inspect(current) {
            case .selected(let value): return value
            case .empty: return nil
            case .unsupported: hit = element(current, kAXParentAttribute)
            }
        }
        return nil
    }

    private enum Reading {
        case empty, unsupported, selected(SelectedText)
    }

    private static func inspect(_ item: AXUIElement) -> Reading {
        AXUIElementSetMessagingTimeout(item, 0.045)
        guard let role = attribute(item, kAXRoleAttribute) as? String,
              role != kAXSecureTextFieldSubrole,
              attribute(item, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              attribute(item, "AXProtectedContent") as? Bool != true else { return .empty }

        let range = attribute(item, kAXSelectedTextRangeAttribute)
        var position = CFRange()
        let hasRange = get(range, type: .cfRange, into: &position)
        if hasRange && position.length > 65536 { return .empty }
        var text = string(attribute(item, kAXSelectedTextAttribute))
        if text?.isEmpty != false, hasRange, position.length > 0, let range {
            text = string(parameter(item, kAXStringForRangeParameterizedAttribute, range))
                ?? string(parameter(item, kAXAttributedStringForRangeParameterizedAttribute, range))
        }
        var marker: CFTypeRef?
        if text?.isEmpty != false && !hasRange {
            marker = attribute(item, "AXSelectedTextMarkerRange")
            if let marker { text = string(parameter(item, "AXStringForTextMarkerRange", marker)) }
        }
        guard let text else {
            return hasRange || role == kAXTextFieldRole || role == kAXTextAreaRole ? .empty : .unsupported
        }
        guard !text.isEmpty else { return .empty }
        var box = CGRect.zero
        if let range, hasRange, position.length > 0 {
            _ = get(parameter(item, kAXBoundsForRangeParameterizedAttribute, range), type: .cgRect, into: &box)
        }
        if box.isEmpty, let selected = marker ?? attribute(item, "AXSelectedTextMarkerRange") {
            _ = get(parameter(item, "AXBoundsForTextMarkerRange", selected), type: .cgRect, into: &box)
        }
        let usable = !box.isEmpty && !box.isInfinite && box.minX.isFinite && box.minY.isFinite
        guard let value = SelectedText(text, bounds: usable ? box : nil) else { return .empty }
        return .selected(value)
    }

    private static func string(_ value: CFTypeRef?) -> String? {
        (value as? String) ?? (value as? NSAttributedString)?.string
    }

    private static func element(_ item: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(item, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func attribute(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, name as CFString, &result) == .success else { return nil }
        return result
    }

    private static func parameter(_ item: AXUIElement, _ name: String, _ arg: CFTypeRef) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(item, name as CFString, arg, &result) == .success else { return nil }
        return result
    }

    private static func get<T>(_ value: CFTypeRef?, type: AXValueType, into out: inout T) -> Bool {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        let wrapped = value as! AXValue
        return AXValueGetType(wrapped) == type &&
            withUnsafeMutablePointer(to: &out) { AXValueGetValue(wrapped, type, $0) }
    }
}

// 将跨进程查询放在独立队列。遇到无响应的应用，快捷键仍能及时打开剪贴板。
final class SelectionLookup {
    private let queue = DispatchQueue(label: "com.lineknit.Talic.selection", qos: .userInitiated)
    private var deadline: DispatchWorkItem?
    private var ticket = 0
    var read: (pid_t, CGPoint) -> SelectedText? = SelectedText.read
    var pending: Bool { deadline != nil }

    func cancel() {
        ticket += 1
        deadline?.cancel()
        deadline = nil
    }

    func start(_ pid: pid_t, point: CGPoint, completion: @escaping (SelectedText?) -> Void) {
        cancel()
        let current = ticket
        let finish: (SelectedText?) -> Void = { [weak self] result in
            guard let self, self.ticket == current else { return }
            self.cancel()
            completion(result)
        }
        let timeout = DispatchWorkItem { finish(nil) }
        deadline = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: timeout)
        queue.async { [read] in
            guard !timeout.isCancelled else { return }
            let value = read(pid, point)
            DispatchQueue.main.async { finish(value) }
        }
    }
}
