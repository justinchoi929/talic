import AppKit

func testTextBoxControls() throws {
    print("文本框的拖动、缩放、字号和重新编辑")
    let size = CGSize(width: 1220, height: 720)
    let panel = Panel(size: size)
    panel.alphaValue = 0
    panel.ignoresMouseEvents = true
    let image = ShotImage(sampleDocument(), frame: CGRect(origin: .zero, size: size))
    let canvas = ShotCanvas(size: size, image: image)
    panel.contentView = canvas
    panel.keyHandler = { [weak canvas] in canvas?.key($0) ?? false }
    panel.makeKeyAndOrderFront(nil)
    defer { panel.orderOut(nil) }
    dragShot(canvas, 41, 105, 1164, 606)
    let selection = canvas.area
    canvas.toolbar.tools[.text]?.tap?()
    canvas.layoutSubtreeIfNeeded()
    func drag(_ from: CGPoint, _ to: CGPoint) {
        panel.sendEvent(shotEvent(canvas, .leftMouseDown, from.x, from.y))
        if from != to { panel.sendEvent(shotEvent(canvas, .leftMouseDragged, to.x, to.y)) }
        panel.sendEvent(shotEvent(canvas, .leftMouseUp, to.x, to.y))
        canvas.layoutSubtreeIfNeeded()
    }
    let sizes = canvas.toolbar.fontSize
    check(!sizes.larger.isHiddenOrHasHiddenAncestor && !sizes.smaller.isHiddenOrHasHiddenAncestor &&
          sizes.number.title == "22", "文字工具显示字号调节")
    func click(_ button: ShotButton) {
        let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: canvas)
        let down = shotEvent(canvas, .leftMouseDown, center.x, center.y)
        check(canvas.hitTest(down.locationInWindow) === button, "字号按钮能收到单击")
        NSApp.postEvent(shotEvent(canvas, .leftMouseUp, center.x, center.y), atStart: true)
        panel.sendEvent(down)
        canvas.layoutSubtreeIfNeeded()
    }
    let box = CGRect(x: 620, y: 199, width: 245, height: 107)
    panel.sendEvent(shotEvent(canvas, .leftMouseDown, box.minX, box.minY))
    panel.sendEvent(shotEvent(canvas, .leftMouseDragged, box.maxX, box.maxY))
    check(canvas.field == nil && canvas.marks.isEmpty && canvas.area == selection, "按住拖动时只预览文字框")
    try snapshot(canvas, "textbox-drag")
    panel.sendEvent(shotEvent(canvas, .leftMouseUp, box.maxX, box.maxY))
    canvas.layoutSubtreeIfNeeded()
    guard let field = canvas.field else { check(false, "生成可编辑文本框"); return }
    check(field.frame == box && panel.firstResponder === field, "选好 T 直接拉框，松手即可输入")
    field.insertText("周五见", replacementRange: field.selectedRange())
    try snapshot(canvas, "textbox-before")
    let corner = ShotHandle.bottomRight.point(in: box)
    drag(corner, CGPoint(x: corner.x+80, y: corner.y+42))
    check(canvas.field === field && panel.firstResponder === field &&
          field.frame == CGRect(x: 620, y: 199, width: 325, height: 149) &&
          canvas.area == selection && canvas.marks.isEmpty, "拖角只改变文字框，不提交或改变截图选区")
    guard canvas.field === field else { return }
    field.setSelectedRange(NSRange(location: 1, length: 1))
    let textRange = field.selectedRange()
    let inner = canvas.convert(CGPoint(x: field.frame.minX+15, y: field.frame.minY+16), to: nil)
    check(canvas.hitTest(inner) === field, "框内仍由原生文本编辑器选字")
    for handle in ShotHandle.allCases {
        let initial = field.frame
        let source = handle.point(in: initial)
        let destination = handle.point(in: initial.insetBy(dx: -13, dy: -9))
        drag(source, destination)
        let resized = field.frame
        check(canvas.field === field && handle.point(in: resized) == destination &&
              canvas.area == selection && field.selectedRange() == textRange, "文字框独立调整 \(handle)")
        drag(destination, source)
        check(field.frame == initial && panel.firstResponder === field, "拉回原位置保持输入焦点 \(handle)")
    }
    let edge = CGPoint(x: field.frame.minX+32, y: field.frame.minY)
    drag(edge, CGPoint(x: edge.x-33, y: edge.y+14))
    check(field.frame.origin == CGPoint(x: 587, y: 213) && field.string == "周五见", "拉边框移动整段文字")
    click(sizes.larger)
    check(sizes.value == 23 && field.font?.pointSize == 23 && canvas.field === field &&
          field.selectedRange() == textRange && panel.firstResponder === field, "点击加号实时调大字号，不提交文字或丢失选字")
    click(sizes.smaller)
    check(sizes.value == 22 && field.font?.pointSize == 22, "点击减号调小字号")
    let menu = sizes.menuOfSizes()
    check(menu.item(withTitle: "22 pt")?.state == .on, "字号菜单标记当前值")
    let preset = menu.indexOfItem(withTitle: "36 pt")
    guard preset >= 0 else { check(false, "字号菜单包含 36 pt"); return }
    menu.performActionForItem(at: preset)
    check(sizes.value == 36 && field.font?.pointSize == 36 && field.selectedRange() == textRange, "选择常用字号")
    panel.sendEvent(shotKey(24, "=", .command))
    check(sizes.value == 37 && sizes.number.title == "37", "输入中按 ⌘+ 放大文字")
    panel.sendEvent(shotKey(27, "-", .command))
    check(sizes.value == 36 && canvas.marks.isEmpty && canvas.area == selection, "⌘− 仅调字号")
    field.setSelectedRange(NSRange(location: field.string.utf16.count, length: 0))
    field.insertText("！", replacementRange: field.selectedRange())
    try snapshot(canvas, "textbox-resized")
    _ = canvas.key(shotKey(36))
    guard let saved = canvas.marks.first else { check(false, "提交一条文字"); return }
    check(saved.fontSize == 36 && saved.rect == field.frame && saved.text == "周五见！", "提交保留文字尺寸和位置")
    let inside = CGPoint(x: saved.rect.minX+20, y: saved.rect.minY+14)
    let blank = CGPoint(x: 310, y: 270)
    drag(blank, blank)
    check(canvas.field == nil && canvas.marks == [saved] && canvas.area == selection, "单击空白处不生成默认文字框")
    drag(blank, CGPoint(x: blank.x+2, y: blank.y+1))
    check(canvas.field == nil && canvas.toolbar.tool == .text, "鼠标轻微抖动不生成文字框，仍可直接拖动")
    drag(inside, CGPoint(x: inside.x+225, y: inside.y+82))
    check(canvas.field?.frame == CGRect(origin: inside, size: CGSize(width: 225, height: 82)) &&
          canvas.field?.string == "" && canvas.marks == [saved], "从原文字上起拖也能拉新框，不会先打开旧框")
    _ = canvas.key(shotKey(53))
    sizes.step(-4)
    drag(inside, inside)
    check(canvas.field?.string == saved.text && sizes.value == 36, "T 下再点原文字恢复它自己的字号")
    click(sizes.larger)
    _ = canvas.key(shotKey(53))
    check(canvas.field == nil && canvas.marks == [saved], "Esc 放弃这次调整，不改原来的文字")
    drag(inside, inside)
    click(sizes.larger)
    let border = CGPoint(x: saved.rect.minX+32, y: saved.rect.minY)
    drag(border, CGPoint(x: border.x+20, y: border.y))
    check(canvas.field?.frame.minX == saved.rect.minX + 20, "再次打开后可拖动边框")
    _ = canvas.key(shotKey(36))
    check(canvas.marks.count == 1 && canvas.marks.first?.fontSize == 37 &&
          canvas.marks.first?.rect == saved.rect.offsetBy(dx: 20, dy: 0), "调整已完成文字后原位替换")
    canvas.perform(.undo)
    check(canvas.marks == [saved], "撤销改动恢复旧文字，保留原标注")
    canvas.perform(.redo)
    check(canvas.marks.count == 1 && canvas.marks.first?.fontSize == 37, "重做恢复新字号")
    let second = CGPoint(x: 627, y: 427)
    sizes.step(-21)
    drag(second, CGPoint(x: second.x+180, y: second.y+64))
    canvas.field?.insertText(saved.text, replacementRange: NSRange(location: 0, length: 0))
    _ = canvas.key(shotKey(36))
    guard canvas.marks.count == 2 else { check(false, "第二段文字独立保存"); return }
    let pair = canvas.marks
    check(pair.map(\.fontSize) == [37, 16], "多段文字各自保留字号")
    func redHeight(_ mark: ShotMark) -> Int {
        guard let output = image.render(mark.rect, marks: [mark]) else { return 0 }
        let bitmap = NSBitmapImageRep(cgImage: output)
        return (0..<output.height).filter { y in
            (0..<output.width).contains { x in
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                return color.redComponent - color.greenComponent > 0.25
            }
        }.count
    }
    let smallHeight = redHeight(pair[1])
    check(smallHeight > 8 && redHeight(pair[0]) > smallHeight * 2, "导出像素中的文字确实随字号变大")
    let firstWord = CGPoint(x: inside.x+20, y: inside.y)
    drag(firstWord, firstWord)
    sizes.step(2)
    _ = canvas.key(shotKey(36))
    check(canvas.marks.count == 2 && canvas.marks[0].fontSize == 39 && canvas.marks[1] == pair[1], "编辑较早的文字不改变顺序或其他文字")
    canvas.perform(.undo)
    check(canvas.marks == pair, "撤销较早标注的修改不影响后面的标注")
    drag(second, second)
    if let active = canvas.field, let selection {
        let right = ShotHandle.right.point(in: active.frame)
        drag(right, CGPoint(x: right.x+2000, y: right.y))
        check(active.frame.maxX == selection.maxX, "文字框放大时停在选区边缘")
        let top = CGPoint(x: active.frame.minX+47, y: active.frame.minY)
        drag(top, CGPoint(x: -100, y: -200))
        check(active.frame.origin == selection.origin, "移动文本框时不会越过选区")
        _ = canvas.key(shotKey(53))
    } else { check(false, "可以重新选中第二个文本框") }
    sizes.show(8)
    sizes.step(-1)
    check(sizes.value == 8 && !sizes.smaller.isEnabled, "最小字号边界")
    sizes.show(144)
    sizes.step(1)
    check(sizes.value == 144 && !sizes.larger.isEnabled, "最大字号边界")
    drag(CGPoint(x: 100, y: 171), CGPoint(x: 523, y: 339))
    guard let large = canvas.field, let selection else { check(false, "最大字号可以拖框"); return }
    large.insertText("中英混排 Sample", replacementRange: large.selectedRange())
    func fits(_ editor: ShotTextBox, size: Int) -> Bool {
        let content = editor.frame.insetBy(dx: ShotMark.textInset.width, dy: ShotMark.textInset.height)
        let drawn = (editor.string as NSString).boundingRect(
            with: CGSize(width: content.width, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: uiFont(CGFloat(size), .semibold)])
        return content.height >= drawn.height && selection.contains(editor.frame)
    }
    check(fits(large, size: 144), "大字号折行到选区底部后仍能显示全部内容")
    sizes.step(-108)
    check(large.frame == CGRect(x: 100, y: 171, width: 423, height: 168), "调回小字号恢复拖出的范围")
    let right = ShotHandle.right.point(in: large.frame)
    drag(right, CGPoint(x: 192, y: right.y))
    large.insertText("测试换行", replacementRange: large.selectedRange())
    check(large.frame.width == 92 && fits(large, size: 36), "窄框换行时中文行高与导出一致，保留手动宽度")
    _ = canvas.key(shotKey(53))
    canvas.toolbar.tools[.pen]?.tap?()
    check(sizes.isHidden && canvas.toolbar.weight == 3.5, "文字字号不影响画笔粗细")

    canvas.select(.display)
    _ = canvas.key(shotKey(7, "x"))
    canvas.layoutSubtreeIfNeeded()
    let bar = canvas.toolbar.frame
    drag(CGPoint(x: bar.minX+50, y: bar.minY-45), CGPoint(x: bar.midX, y: bar.midY))
    guard let bottom = canvas.field else { check(false, "全屏底部可以拉框"); return }
    check(!canvas.toolbar.isHidden && !canvas.toolbar.frame.intersects(bottom.frame), "全屏截图时工具栏让开新拉的文字框")
    bottom.insertText("确认", replacementRange: bottom.selectedRange())
    drag(blank, blank)
    check(canvas.field == nil && canvas.marks.count == 1 && canvas.marks.first?.text == "确认",
          "编辑完点空白只确认，不连续创建空框")
    let savedPoint = CGPoint(x: bottom.frame.minX+20, y: bottom.frame.minY+16)
    drag(savedPoint, savedPoint)
    guard let latest = canvas.field else { check(false, "全屏文字重新编辑"); return }
    latest.string = ""
    _ = canvas.key(shotKey(36))
    check(canvas.marks.isEmpty, "删空文字后确认移除标注")
    canvas.perform(.undo)
    check(canvas.marks.first?.text == "确认", "撤销删除恢复原文字")
    canvas.perform(.redo)
    check(canvas.marks.isEmpty, "重做删除")
}
