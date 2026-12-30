import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let folder = Bundle.main.bundleURL.deletingLastPathComponent()
let name = try String(contentsOf: folder.appendingPathComponent("board"), encoding: .utf8)
guard !name.isEmpty, name != NSPasteboard.Name.general.rawValue else { exit(1) }
let board = NSPasteboard(name: .init(name))
let field = NSTextView(frame: .init(x: 0, y: 0, width: 320, height: 220))
field.isRichText = true
field.importsGraphics = true
field.string = "前后"
field.setSelectedRange(.init(location: 1, length: 0))
let window = NSWindow(contentRect: field.frame, styleMask: .titled, backing: .buffered, defer: false)
window.contentView = field
window.alphaValue = 0
window.ignoresMouseEvents = true
var events = ""
func report() {
    try! events.write(to: folder.appendingPathComponent("events"), atomically: true, encoding: .utf8)
}

// 只让原生文本框读取测试粘贴板。屏蔽默认 ⌘V，避免读取日常剪贴板。
let listener = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
    guard event.type == .keyDown, event.keyCode == 9, event.modifierFlags.contains(.command) else { return nil }
    let start = field.selectedRange().location
    guard window.firstResponder === field, field.readSelection(from: board) else {
        events += "?"
        report()
        return nil
    }
    let attributes = field.textStorage?.attributes(at: start, effectiveRange: nil)
    if attributes?[.attachment] != nil {
        events += "图"
    } else if board.string(forType: .string) == "第一行\n示例文本" {
        events += "合"
    } else if let font = attributes?[.font] as? NSFont, font.fontDescriptor.symbolicTraits.contains(.bold) {
        events += "文"
    } else {
        events += "?"
    }
    let expected = "前" + events.map { mark -> String in
        switch mark {
        case "图": return "\u{fffc}"
        case "合": return "第一行\n示例文本"
        default: return "示例文本"
        }
    }.joined() + "后"
    if field.string != expected { events += "!" }
    report()
    return nil
}
DispatchQueue.main.async {
    app.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(field)
    report()
}
DispatchQueue.main.asyncAfter(deadline: .now() + 8) { app.terminate(nil) }
app.run()
