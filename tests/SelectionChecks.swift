import AppKit

func testSelectionTranslation() throws {
    print("划词翻译、定位与取消")
    let area = CGRect(x: 170, y: 46, width: 110, height: 27)
    check(SelectedText(" \n  clipboard \t", bounds: area)?.text == "clipboard", "选中文字去掉首尾空白")
    check(SelectedText("你好", bounds: nil)?.text == "你好", "没有坐标也能翻译")
    check(["", " \n", "••••", "12345", String(repeating: "a", count: 65537)].allSatisfy {
        SelectedText($0, bounds: nil) == nil
    }, "空白、掩码、纯数字和超长内容回到剪贴板")
    check(!SelectedText.canRead(bundle: Origin.talic.bundle, excluded: []) &&
          !SelectedText.canRead(bundle: "com.apple.Passwords", excluded: []) &&
          !SelectedText.canRead(bundle: input.bundle, excluded: [input.bundle]) &&
          SelectedText.canRead(bundle: input.bundle, excluded: []), "不尝试读取自身、密码管理器或忽略的应用")
    check(TranslationPair.detect("interface").from == "en" && TranslationPair.detect("clipboard").from == "en",
          "英文短词避免误选其他语种")
    check(TranslationPair.detect("你好") == TranslationPair(from: "zh-Hans", to: "en"), "简繁共用字优先简体语言包")

    let size = CGSize(width: 304, height: 108)
    for frame in [CGRect(x: 0, y: 0, width: 1280, height: 760), CGRect(x: -1220, y: 250, width: 1220, height: 640)] {
        for p in [CGPoint(x: frame.minX, y: frame.maxY-20), CGPoint(x: frame.maxX-45, y: frame.minY+2),
                  CGPoint(x: frame.midX, y: frame.midY)] {
            let anchor = TranslationAnchor(selection: CGRect(origin: p, size: CGSize(width: 45, height: 18)), screen: frame)
            let popup = anchor.place(size)
            check(frame.contains(popup) && !popup.intersects(anchor.selection), "译文靠近选区，避开屏幕边缘")
        }
    }
    if let first = NSScreen.screens.first {
        let visible = first.visibleFrame
        let mouse = CGPoint(x: visible.midX, y: visible.midY)
        let quartz = CGRect(x: mouse.x, y: first.frame.maxY - mouse.y - area.height, width: area.width, height: area.height)
        check(TranslationAnchor.resolve(quartz, mouse: mouse)?.selection.minY == mouse.y, "选区坐标纵向正确转换")
        check(TranslationAnchor.resolve(nil, mouse: mouse)?.selection.origin == mouse, "缺少坐标时跟随鼠标")
    }

    let lookup = SelectionLookup()
    var results = [String]()
    let waiting = DispatchSemaphore(value: 0)
    lookup.read = { _, _ in
        _ = waiting.wait(timeout: .now() + 1)
        return SelectedText("delayed", bounds: nil)
    }
    lookup.start(0, point: .zero) { results.append($0?.text ?? "history") }
    check(waitFor({!lookup.pending}, timeout: 0.75) && results == ["history"], "无响应的应用不会一直挡住剪贴板")
    waiting.signal()
    lookup.read = { _, _ in SelectedText("current", bounds: nil) }
    lookup.start(0, point: .zero) { results.append($0?.text ?? "-") }
    lookup.cancel()
    lookup.start(0, point: .zero) { results.append($0?.text ?? "-") }
    check(waitFor { !lookup.pending } && results == ["history", "current"], "过期回复和已取消的请求不会覆盖下一次选区")

    let paper = "We measure the computational over-\nhead of in-context learning across\nseveral tasks. We also test agen-\ntic systems."
    let paragraph = "We measure the computational overhead of in-context learning across several tasks. We also test agentic systems."
    let reflow = TranslationText.reflow
    check(reflow(paper.replacingOccurrences(of: "\n", with: "\r\n\r\n")) == paragraph,
          "文稿每行都夹着空行时仍能识别连续正文")
    check(reflow("An in-\ncontext example of real-\nworld trans\u{ad}\nlation.") ==
          "An in-context example of real-world translation.", "复合词保留连字符，软连字符接回原词")
    check(reflow("The first line\r\ncontinues here.\n\nA second\u{2028}paragraph.") ==
          "The first line continues here.\n\nA second paragraph.", "保留真正的段落分隔")
    let items = "Checklist:\n1. Choose a file\n2. Save a copy\n• Keep the original\n• Close the window"
    check(reflow(items) == items, "编号和项目符号不与上一行连在一起")
    check(reflow("第一段的后半\n部分。\n\n接下来是\n第二段。") == "第一段的后半部分。\n\n接下来是第二段。",
          "中文换行接回原句，不多加空格")
    check(reflow("Abstract\nThe estimate rose by\n3.14 percent.\u{2029}We repeat the test.") ==
          "Abstract\nThe estimate rose by 3.14 percent.\n\nWe repeat the test.",
          "标题与正文分开，行首小数不误当编号，保留段落分隔符")
    let notes = "The first point is complete.\n\nanother example follows.\n\none last observation."
    check(reflow(notes) == notes, "小写开头的完整段落不按双倍行距合并")
    check(reflow("We support PDF-\nbased reports at https://example.org/read-\nme") ==
          "We support PDF-based reports at https://example.org/read-me", "缩写和链接的连字符不丢失")
    let code = "let sizes = [\n    12,\n    14\n]"
    let links = "https://example.org/one\nhttps://example.org/two"
    check(reflow(code) == code && reflow(links) == links, "保留代码缩进和单独成行的链接")
    let changed = "已合并内容。\n\n另一个段落。"
    check(TranslationText.restoreBreaks(in: changed, from: items) == changed, "译文段数发生变化时不截断或重排")

    var replies = [TranslationEngine.Completion]()
    var sent = [String]()
    let engine = TranslationEngine { _, lines, done in
        check(lines.count == 1 && !lines[0].isEmpty, "只把选区交给翻译引擎")
        sent = lines
        replies.append(done)
        return NSView()
    }
    let anchor = TranslationAnchor(selection: area, screen: CGRect(x: 0, y: 0, width: 1100, height: 650))
    let card = SelectionTranslation("clipboard", anchor: anchor, engine: engine)
    defer { card.dismiss() }
    card.panel.alphaValue = 0
    card.panel.ignoresMouseEvents = true
    var copied: String?, opened = 0
    card.onCopy = { copied = $0 }
    card.onClipboard = { opened += 1 }
    card.show()
    check(card.copy.isHidden && !card.panel.isKeyWindow, "翻译时不抢焦点")
    guard let done = replies.first else { check(false, "翻译已发起"); return }
    done(.success(["剪贴板"]))
    check(waitFor { card.translation == "剪贴板" } && !card.copy.isHidden && copied == nil, "显示译文不自动复制")
    try snapshot(card.panel.contentView!, "selection-translation")
    check(anchor.screen.contains(card.panel.frame) && card.panel.frame.minY >= area.maxY, "下方空间不足时放在选区上方")
    card.copy.tap?()
    check(copied == "剪贴板", "可以只复制译文")
    card.clipboard.tap?()
    check(opened == 1, "选中原文时仍可打开历史")
    // 外部按键与全局热键回调的先后顺序不固定，两种情况下都要保留译文。
    var dismissed = 0
    card.onDismiss = { dismissed += 1 }
    func key(_ code: UInt16, _ text: String, _ modifiers: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                         context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
    }
    let quote = key(39, "‘", .command)
    card.captureShortcut = .screenshot
    card.outsideInteraction(quote)
    check(dismissed == 0, "先收到中文输入法下的截图键时保留译文")
    card.isCapturing = { true }
    card.outsideInteraction(key(53, "", []))
    check(dismissed == 0, "截图时的 Esc 只关闭截图")
    card.isCapturing = { false }
    let custom = key(15, "r", [.command, .shift])
    card.captureShortcut = Shortcut.from(custom)
    card.outsideInteraction(custom)
    check(dismissed == 0, "更改截图键后保留同一译文")
    card.outsideInteraction(quote)
    card.captureShortcut = nil
    card.outsideInteraction(custom)
    card.outsideInteraction(key(53, "", []))
    check(dismissed == 3, "未注册的按键与普通 Esc 仍收起译文")
    card.dismiss()
    let checklist = SelectionTranslation("To do:\n1. Save\n2. Close\n\nDone.", anchor: anchor, engine: engine)
    checklist.panel.alphaValue = 0
    checklist.panel.ignoresMouseEvents = true
    checklist.onCopy = { copied = $0 }
    checklist.show()
    replies.last?(.success(["待办：\n\n1. 保存\n\n2. 关闭\n\n完成。"]))
    check(waitFor { checklist.translation != nil }, "收到清单译文")
    checklist.copy.tap?()
    check(copied == "待办：\n1. 保存\n2. 关闭\n\n完成。" && copied == checklist.translation,
          "展示和复制的译文都去掉系统在列表中多加的空行，保留段落")
    checklist.dismiss()
    let other = SelectionTranslation(paper, anchor: anchor, engine: engine)
    other.panel.alphaValue = 0
    other.panel.ignoresMouseEvents = true
    other.show()
    check(sent == [paragraph], "论文选区接回行尾断词，整段翻译")
    other.dismiss()
    replies.last?(.success(["迟到的译文"]))
    pump(0.02)
    check(other.translation == nil && !other.panel.isVisible, "关闭后不展示过期结果")
}
