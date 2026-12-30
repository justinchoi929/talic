import AppKit
import ApplicationServices

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let untrusted = Bundle.main.bundleURL.pathExtension == "app"
let folder = untrusted ? Bundle.main.bundleURL.deletingLastPathComponent()
                       : URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).standardizedFileURL
let destination = folder.appendingPathComponent("Receiver.app", isDirectory: true)
let output = folder.appendingPathComponent("events")
func events() -> String? { try? String(contentsOf: output, encoding: .utf8) }
func waitFor(_ condition: () -> Bool) -> Bool {
    let deadline = Date(timeIntervalSinceNow: 2)
    while !condition() && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005)) }
    return condition()
}

func checkPaste() throws -> String {
    if !untrusted && !PasteTarget.authorized { return "跳过跨应用粘贴。当前测试宿主没有辅助功能权限。" }
    if untrusted && PasteTarget.authorized { return "临时应用应当没有辅助功能权限" }
    let board = NSPasteboard.withUniqueName()
    guard board.name != .general else { return "测试必须使用独立粘贴板" }
    let domain = "com.lineknit.Talic.PasteTest.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    defer {
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: domain)
    }
    defaults.set(false, forKey: "automatic") // 旧版偏好不能改变单击行为。
    let library = try Library(file: nil)
    var prompts = 0
    let access = PasteAccess(prompt: { prompts += 1 }, openSettings: { prompts += 1; return true })
    let shots = ShotAccess(allowed: { true }, request: { false }, settings: {})
    let controller = App(prefs: Preferences(defaults), library: library, board: board, pasteAccess: access, shotAccess: shots)
    let browser = controller.prepareBrowser()
    defer { withExtendedLifetime(controller) {} }
    browser.panel.alphaValue = 0
    browser.panel.ignoresMouseEvents = true
    var quiet: Bool { prompts == 0 && !app.windows.contains { $0 is Panel && $0.isVisible } }
    let text = NSAttributedString(string: "示例文本", attributes: [.font: NSFont.boldSystemFont(ofSize: 16)])
    let rich = text.rtf(from: .init(location: 0, length: text.length), documentAttributes: [:])!
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let png = bitmap.representation(using: .png, properties: [:])!
    library.run { db in
        let first = PreparedClip(.text("第一行"), source: .unknown, date: Date(timeIntervalSinceNow: -20))!
        try db.save(first, retention: Retention())
        let image = PreparedClip(.image(png, type: "public.png"), source: .unknown, date: Date(timeIntervalSinceNow: -10))!
        try db.save(image, retention: Retention())
        try db.save(PreparedClip(.text(text.string, rtf: rich), source: .unknown)!, retention: Retention())
    }
    library.finish()
    try? FileManager.default.removeItem(at: output)
    try board.name.rawValue.write(to: folder.appendingPathComponent("board"), atomically: true, encoding: .utf8)
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    var launched: NSRunningApplication?
    NSWorkspace.shared.openApplication(at: destination, configuration: configuration) { application, _ in
        launched = application
    }
    guard waitFor({ launched != nil }), let receiver = launched,
          receiver.bundleIdentifier == Bundle(url: destination)?.bundleIdentifier,
          receiver.bundleURL?.standardizedFileURL == destination else { return "接收应用启动失败" }
    defer {
        browser.dismiss()
        receiver.terminate()
        _ = waitFor { receiver.isTerminated }
    }
    guard waitFor({ receiver.isActive && events() == "" }) else { return "接收输入框未就绪" }

    if !untrusted {
        // 只操作这次启动的接收窗口。用真实的跨进程选区和固定译文，不下载语言包。
        let pid = receiver.processIdentifier
        let target = AXUIElementCreateApplication(pid)
        var element: CFTypeRef?
        guard AXUIElementCopyAttributeValue(target, kAXFocusedUIElementAttribute as CFString, &element) == .success,
              let element, CFGetTypeID(element) == AXUIElementGetTypeID() else { return "找不到测试输入框" }
        let field = element as! AXUIElement
        func select(_ range: CFRange) -> Bool {
            var value = range
            guard let wrapped = AXValueCreate(.cfRange, &value) else { return false }
            return AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, wrapped) == .success
        }
        controller.selectionLookup.read = { requested, point in
            requested == pid ? SelectedText.read(pid, at: point) : nil
        }
        controller.screenshots.translationEngine = TranslationEngine { _, lines, deliver in
            deliver(lines == ["前"] ? .success(["before"]) : .failure(ShotError.recognition))
            return NSView()
        }
        defaults.set(true, forKey: "enabled")
        let change = board.changeCount
        guard select(CFRange(location: 0, length: 1)), receiver.isActive else { return "选中测试文本失败" }
        controller.useShortcut()
        guard waitFor({ controller.selectionTranslation?.translation == "before" }), receiver.isActive,
              SelectedText.read(pid, at: .zero)?.text == "前", board.changeCount == change,
              !browser.panel.isVisible else { return "划词翻译未保留选区、焦点或剪贴板" }
        controller.useShortcut()
        guard quiet, select(CFRange(location: 1, length: 0)) else { return "不能收起划词翻译或还原光标" }
        controller.useShortcut()
        guard waitFor({ browser.panel.isVisible }), controller.selectionTranslation == nil,
              board.changeCount == change else { return "无选区时未打开剪贴板" }
        controller.useShortcut()
        guard quiet else { return "重复快捷键未收起历史" }
        print("✓ 同一快捷键根据选区翻译或打开历史，原文、光标、焦点与剪贴板不变")

        // 仅用合成帧，检查截取面板后不会误粘贴到原输入框。
        guard select(CFRange(location: 0, length: 1)), let picture = Picture.fullImage(png) else {
            return "无法准备截图测试"
        }
        controller.screenshots.makePanel = { size in
            let panel = Panel(size: size)
            panel.alphaValue = 0
            panel.ignoresMouseEvents = true
            return panel
        }
        var included = Set<CGWindowID>()
        controller.screenshots.capture = { screens, _, windows in
            guard let screen = screens.first else { throw ShotError.capture }
            included = windows
            return [ShotScene(display: screen, image: picture, windows: [])]
        }
        browser.show(from: receiver)
        guard waitFor({ browser.canActOnRow }) else { return "截图前面板未就绪" }
        for copy in [false, true] {
            controller.takeScreenshot(fromShortcut: true)
            guard waitFor({ !controller.screenshots.panels.isEmpty }),
                  let canvas = controller.screenshots.panels.first?.contentView as? ShotCanvas else { return "无法截取面板" }
            canvas.select(.display)
            if copy { canvas.perform(.copy) } else { canvas.onCancel?() }
            guard waitFor({ !controller.screenshots.isActive && browser.panel.isKeyWindow }),
                  browser.target == receiver, receiver.isActive, events() == "",
                  SelectedText.read(pid, at: .zero)?.text == "前",
                  copy ? board.data(forType: .png) != nil : board.changeCount == change else {
                return "截取面板后未保留目标应用、选区或面板焦点"
            }
        }
        browser.dismiss()
        print("✓ 截图取消与确认均保留面板、原应用和选区，确认只写入测试剪贴板")

        controller.useShortcut()
        guard waitFor({ controller.selectionTranslation?.translation == "before" }),
              let card = controller.selectionTranslation else { return "截图前无法显示划词译文" }
        let frame = card.panel.frame
        for copy in [false, true] {
            let previous = board.changeCount
            controller.takeScreenshot(fromShortcut: true)
            guard waitFor({ !controller.screenshots.panels.isEmpty }),
                  let canvas = controller.screenshots.panels.first?.contentView as? ShotCanvas,
                  included == [CGWindowID(card.panel.windowNumber)], card.panel.isVisible else {
                return "截图未包含划词翻译浮窗"
            }
            canvas.select(.display)
            canvas.perform(copy ? .copy : .cancel)
            guard waitFor({ !controller.screenshots.isActive }), controller.selectionTranslation === card,
                  card.panel.isVisible, card.panel.frame == frame, card.translation == "before",
                  receiver.isActive, events() == "", SelectedText.read(pid, at: .zero)?.text == "前",
                  copy ? (board.changeCount != previous && board.data(forType: .png) != nil) : board.changeCount == previous
            else { return "截图后未保留同一译文、原选区或原应用焦点" }
        }
        controller.useShortcut()
        guard quiet, select(CFRange(location: 1, length: 0)) else { return "截图后无法收起译文或还原测试光标" }
        print("✓ 划词后截图仅带入译文浮窗，取消和复制后保留原翻译与选区")
    }

    func perform(hasTarget: Bool = true, _ body: () -> Void) -> Bool {
        // 捕获实际前台应用，只允许给本轮创建的接收程序发送按键。
        guard let front = NSWorkspace.shared.frontmostApplication, front == receiver,
              front.bundleURL?.standardizedFileURL == destination, !front.isTerminated else { return false }
        browser.show(from: hasTarget ? front : nil)
        guard waitFor({ browser.canActOnRow && browser.list.ids.count == 3 }) else { return false }
        browser.surface.layoutSubtreeIfNeeded()
        let version = board.changeCount
        body()
        return waitFor { !browser.panel.isVisible && board.changeCount != version }
    }
    func clickRow(_ row: Int, flags: NSEvent.ModifierFlags = []) {
        let scroll = browser.list.subviews.compactMap { $0 as? NSScrollView }.first!
        let table = scroll.documentView as! NSTableView
        let rect = table.rect(ofRow: row)
        let point = table.convert(.init(x: rect.midX, y: rect.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: browser.panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            browser.panel.sendEvent(event)
        }
    }
    func click(_ row: Int) -> Bool { perform { clickRow(row) } }
    func batch() -> Bool {
        perform {
            clickRow(2, flags: .command)
            clickRow(0)
            guard browser.batch.ids.count == 2 else { return }
            browser.useSelection()
        } && board.string(forType: .string) == "第一行\n示例文本" && board.data(forType: .rtf) == nil
    }
    func press(_ key: String, code: UInt16, flags: NSEvent.ModifierFlags = []) -> Bool {
        perform {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: browser.panel.windowNumber,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
            browser.panel.sendEvent(event)
        }
    }
    guard perform(hasTarget: false, { browser.useSelection() }), board.data(forType: .rtf) == rich,
          quiet && events() == "" else { return "没有目标应用时未静默复制" }
    guard click(0), board.string(forType: .string) == text.string, board.data(forType: .rtf) == rich
        else { return "单击没有写回完整文本" }
    if untrusted {
        guard batch() else { return "无权限时未复制合并的纯文本" }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
        guard events() == "" else { return "未授权时发出了粘贴按键" }
        return quiet ? "✓ 未授权时静默复制" : "未授权时出现了额外提示"
    }
    guard waitFor({ events() == "文" }), quiet else { return "单击富文本未静默插到光标处" }
    guard click(1), waitFor({ events() == "文图" }), board.data(forType: .png) == png else { return "单击图片失败" }
    guard press("\r", code: 36), waitFor({ events() == "文图文" }) else { return "回车粘贴失败" }
    guard press("2", code: 19, flags: .command), waitFor({ events() == "文图文图" }) else { return "⌘2 粘贴失败" }
    guard press("c", code: 8, flags: .command), board.data(forType: .rtf) == rich else { return "仅复制失败" }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
    guard events() == "文图文图", quiet, click(0) else { return "仅复制触发提示、粘贴或无法再次单击" }
    board.clearContents()
    board.setString("新内容", forType: .string)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
    guard events() == "文图文图", quiet, board.string(forType: .string) == "新内容" else { return "没有静默取消旧粘贴" }
    guard batch(), waitFor({ events() == "文图文图合" }) else { return "合并后没有在原光标处插入两行文本" }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
    guard events() == "文图文图合", quiet else { return "多选触发多次粘贴或额外提示" }
    print("✓ 跨应用按点选顺序合并，一次插入原输入框")
    return "✓ 单击富文本和图片、回车、⌘2、仅复制、重新复制取消粘贴"
}

let result: String
do { result = try checkPaste() } catch { result = error.localizedDescription }
if untrusted {
    try (result + "\n").write(to: folder.appendingPathComponent("result"), atomically: true, encoding: .utf8)
} else {
    print(result)
}
if !result.hasPrefix("✓") && !result.hasPrefix("跳过") { exit(1) }
