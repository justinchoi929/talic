import AppKit
import ScreenCaptureKit

func testShotInteractions() throws {
    print("同一画布选窗口和区域、文字框与取色")
    let size = CGSize(width: 880, height: 560)
    let panel = Panel(size: size)
    panel.alphaValue = 0
    panel.ignoresMouseEvents = true
    panel.orderFrontRegardless()
    let other = Panel(size: size)
    other.alphaValue = 0
    other.ignoresMouseEvents = true
    other.orderBack(nil)
    defer { panel.orderOut(nil); other.orderOut(nil) }
    let target = CGRect(x: 110, y: 90, width: 530, height: 310)
    let back = CGRect(x: 470, y: 165, width: 480, height: 330)
    var windows = [ShotWindow]()
    // 只查测试进程自己的窗口，无需屏幕录制权限，也不读取桌面。
    #if compiler(>=6.0)
    if #available(macOS 14.4, *) {
        let fixtures = [(panel, target), (other, back)]
        var finished = false
        Task { @MainActor in
            defer { finished = true }
            let content = try await SCShareableContent.currentProcess
            for (view, rect) in fixtures {
                if let own = content.windows.first(where: { $0.windowID == CGWindowID(view.windowNumber) }) {
                    windows.append(ShotWindow(window: own, rect: rect))
                }
            }
        }
        check(waitFor { finished } && windows.count == 2, "取得本进程测试窗口")
    }
    #endif
    let image = ShotImage(sampleDocument(), frame: CGRect(origin: .zero, size: size))
    let canvas = ShotCanvas(size: size, image: image, windows: windows)
    NSCursor.arrow.set()
    canvas.layoutSubtreeIfNeeded()
    canvas.updatePointer(at: CGPoint(x: 270, y: 210))
    check(!canvas.loupe.isHidden && NSCursor.current == .arrow, "画布显示前准备好放大镜，不提前缓存十字光标")
    panel.contentView = canvas
    canvas.layoutSubtreeIfNeeded()
    check(waitFor { panel.occlusionState.contains(.visible) }, "截图测试窗口已显示")
    var output = [ShotAction]()
    canvas.onFinish = { action, _, _ in output.append(action) }
    var copied = [String]()
    canvas.onCopyColor = { copied.append($0) }
    func point(_ x: CGFloat, _ y: CGFloat) {
        canvas.mouseMoved(with: shotEvent(canvas, .mouseMoved, x, y))
        canvas.layoutSubtreeIfNeeded()
    }
    func refreshedCursor(_ x: CGFloat, _ y: CGFloat) -> NSCursor {
        let event = NSEvent.enterExitEvent(with: .cursorUpdate, location: canvas.convert(CGPoint(x: x, y: y), to: nil),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
        canvas.cursorUpdate(with: event)
        return NSCursor.current
    }
    // 慢移时，放大镜每次挪动后 AppKit 都可能单独刷新一次光标。
    let stable = (259...270).map { step in
        let x = CGFloat(step)
        point(x, 210)
        return NSCursor.current == .crosshair && refreshedCursor(x, 210) == .crosshair
    }
    check(stable.allSatisfy { $0 }, "逐点移动放大镜后仍是十字光标")
    try snapshot(canvas, "snap")
    let titles = canvas.modes.subviews.compactMap { ($0 as? ShotButton)?.title }
    check(!titles.contains(tr("shot.area")) && !titles.contains(tr("shot.window")), "普通截图不需要区分选区和窗口")
    check(canvas.area == nil && canvas.toolbar.isHidden, "悬停只预览窗口，不直接选中")
    let guide = canvas.guide
    check(!guide.isHidden && canvas.bounds.contains(guide.frame) && guide.hitTest(guide.frame.origin) == nil,
          "角落快捷键提示不会拦截鼠标")
    point(guide.frame.midX, guide.frame.midY)
    check(guide.isHidden, "指针靠近时提示让开")
    point(450, 220)
    check(canvas.loupe.color?.hex == "#FFFFFF", "放大镜读取原图色值")
    _ = canvas.key(shotKey(8, "c"))
    _ = canvas.key(shotKey(8, "c", .shift))
    check(copied == ["#FFFFFF", "rgb(255, 255, 255)"] && output.isEmpty, "选取前可直接复制 HEX 或 RGB")
    point(canvas.modes.frame.midX, canvas.modes.frame.midY)
    check(refreshedCursor(canvas.modes.frame.midX, canvas.modes.frame.midY) == .arrow, "截图工具栏使用箭头")
    check(refreshedCursor(450, 220) == .crosshair, "离开工具栏恢复十字")
    _ = canvas.key(shotKey(8, "c"))
    check(canvas.loupe.isHidden && copied.count == 2, "工具栏上不复制上个像素")
    if !windows.isEmpty {
        point(270, 210)
        check(canvas.hover?.rect == target && !guide.isHidden, "常规截图默认吸附指针下的窗口")
        point(35, 220)
        check(canvas.hover == nil, "移出窗口立即解除吸附")
        point(682, 210)
        check(canvas.hover?.rect == back, "跨过边缘吸附到下层窗口")
        point(510, 210)
        check(canvas.hover?.rect == target, "重叠位置优先最前面的窗口")
        canvas.mouseDown(with: shotEvent(canvas, .leftMouseDown, 270, 210))
        check(canvas.area == nil, "按下时还可以改成拖选")
        canvas.mouseUp(with: shotEvent(canvas, .leftMouseUp, 271, 211))
        canvas.layoutSubtreeIfNeeded()
        check(canvas.area == target && !canvas.toolbar.isHidden && output.isEmpty && guide.isHidden &&
              canvas.loupe.isHidden, "单击允许轻微手抖，选中整个窗口并等待标注")
        canvas.mouseDown(with: shotEvent(canvas, .leftMouseDown, 270, 210, clicks: 2))
        check(output == [.copy], "窗口选好后双击复制")
        canvas.rightMouseDown(with: shotEvent(canvas, .rightMouseDown, 270, 210))
        check(canvas.area == nil, "右键回到自动吸附")
        dragShot(canvas, 270, 210, 212, 157)
        check(canvas.area == CGRect(x: 212, y: 157, width: 58, height: 53), "从窗口内部反向拖动优先框选")
        canvas.rightMouseDown(with: shotEvent(canvas, .rightMouseDown, 215, 160))
        canvas.mouseDown(with: shotEvent(canvas, .leftMouseDown, 260, 205))
        canvas.mouseDragged(with: shotEvent(canvas, .leftMouseDragged, 550, 350))
        canvas.mouseUp(with: shotEvent(canvas, .leftMouseUp, 260, 205))
        check(canvas.area == nil, "拖回起点的空选区不会意外选中窗口")
        canvas.mouseDown(with: shotEvent(canvas, .leftMouseDown, 315, 205))
        canvas.mouseUp(with: shotEvent(canvas, .leftMouseUp, 835, 410))
        check(canvas.area == CGRect(x: 315, y: 205, width: 520, height: 205),
              "快速拖过窗口边界，即使中途没收到移动事件也按实际范围选取")
        canvas.rightMouseDown(with: shotEvent(canvas, .rightMouseDown, 835, 410))
    }
    dragShot(canvas, 62, 85, 720, 440)
    let selection = canvas.area
    check(refreshedCursor(340, 210) == .openHand && refreshedCursor(391, 85) == .resizeUpDown,
          "选区内部和控制点分别保留手形和缩放光标")
    canvas.mouseDown(with: shotEvent(canvas, .leftMouseDown, 340, 210))
    check(refreshedCursor(340, 210) == .closedHand, "拖动选区时刷新不松开手形")
    canvas.mouseUp(with: shotEvent(canvas, .leftMouseUp, 340, 210))
    let text = canvas.toolbar.tools[.text]!
    check(text.title == "T" && text.glyph == nil, "中英文文字按钮都显示 T")
    text.tap?()
    dragShot(canvas, 383, 295, 199, 161)
    check(canvas.area == selection && canvas.field?.frame.width == 184 && canvas.field?.frame.height == 134,
          "反向拖出指定大小的文字框，不改截图范围")
    _ = canvas.key(shotKey(53))
    check(canvas.field == nil && canvas.marks.isEmpty, "取消空文字框不增加标注")
    dragShot(canvas, 422, 154, 608, 308)
    guard let editor = canvas.field else { check(false, "开始编辑文字框"); return }
    check(refreshedCursor(450, 205) == .iBeam, "输入文字时保留文本光标")
    let contents = "会议改到周五下午三点，在二楼会议室。"
    editor.insertText(contents, replacementRange: NSRange(location: 0, length: 0))
    _ = canvas.key(shotKey(36, "\r", .shift))
    editor.insertText("See you there.", replacementRange: editor.selectedRange())
    check(canvas.field === editor && editor.string == contents + "\nSee you there.", "⇧回车在框内换行")
    check(!canvas.key(shotKey(8, "c")) && !canvas.key(shotKey(34, "i")), "文字输入不触发取色、遮挡")
    try snapshot(canvas, "text-edit")
    _ = canvas.key(shotKey(36))
    check(canvas.field == nil && canvas.marks.last?.rect == CGRect(x: 422, y: 154, width: 186, height: 154)
          && canvas.marks.last?.text == editor.string, "回车按拖出的文字框提交")
    try snapshot(canvas, "text-done")
    guard let mark = canvas.marks.last, let marked = image.render(image.frame, marks: canvas.marks) else {
        check(false, "导出多行文字")
        return
    }
    let result = NSBitmapImageRep(cgImage: marked)
    let box = image.pixels(mark.rect)
    var rows = Set<Int>()
    var leaks = 0
    for y in Int(box.minY)-4..<Int(box.maxY)+4 {
        for x in Int(box.minX)-4..<Int(box.maxX)+85 {
            guard let color = result.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                  color.redComponent-color.greenComponent > 0.2 else { continue }
            rows.insert(y)
            if !box.contains(CGPoint(x: x, y: y)) { leaks += 1 }
        }
    }
    check(rows.count > 35 && leaks == 0, "导出文字自动换行并限制在文本框内")
    canvas.perform(.undo)
    check(canvas.marks.isEmpty, "多行文字一次撤销")
    canvas.perform(.redo)
    check(canvas.marks.last?.rect.width == 186, "重做保留文字框尺寸")
    check(canvas.toolbar.picker.glyph == "eyedropper", "标注栏可直接进入取色")
    canvas.toolbar.picker.tap?()
    point(420, 42)
    check(refreshedCursor(420, 42) == .crosshair, "滴管取色时十字光标保持稳定")
    let sampled = canvas.loupe.color
    check(sampled != nil && canvas.toolbar.pickingColor && guide.isHidden, "可吸取选区外的原始颜色")
    try snapshot(canvas, "picker")
    canvas.mouseDown(with: shotEvent(canvas, .leftMouseDown, 420, 42))
    canvas.mouseUp(with: shotEvent(canvas, .leftMouseUp, 420, 42))
    check(!canvas.toolbar.pickingColor && canvas.area == selection && canvas.toolbar.tool == .text &&
          canvas.marks.count == 1 && copied.count == 2, "吸色后回到先前工具，不增加标注或改剪贴板")
    dragShot(canvas, 424, 320, 612, 388)
    canvas.field?.string = "Picked color"
    _ = canvas.key(shotKey(36))
    check(String(format: "#%06X", canvas.marks.last?.ink ?? 0) == sampled?.hex, "后续文字采用所取颜色")
    try snapshot(canvas, "picked")
    _ = canvas.key(shotKey(8, "c"))
    check(canvas.toolbar.tool == .cover && copied.count == 2, "框选后 C 仍用作实色遮挡")
    dragShot(canvas, 420, 130, 605, 275)
    _ = canvas.key(shotKey(34, "i"))
    point(480, 190)
    _ = canvas.key(shotKey(8, "c"))
    check(copied.last == "#18191F", "滴管不会读出遮挡层下面的原始颜色")
    _ = canvas.key(shotKey(53))
    check(!canvas.toolbar.pickingColor && canvas.marks.count == 3, "Esc 退出滴管，保留标注")
    canvas.toolbar.tools[.text]?.tap?()
    dragShot(canvas, 417, 392, 575, 430)
    guard let low = canvas.field else { check(false, "在选区末端添加文字"); return }
    low.insertText("第一行\n第二行\n第三行\n第四行", replacementRange: low.selectedRange())
    pump(0.02)
    let grown = low.frame
    check(grown.height >= 4 * (low.font?.pointSize ?? 20) && grown.width == 158 &&
          grown.minY < 392 && selection?.contains(grown) == true, "文字框向上让出多行空间，不超出选区")
    _ = canvas.key(shotKey(36))
    check(canvas.marks.last?.rect == grown, "底部文字框的导出位置与编辑时一致")
    canvas.select(.scroll)
    point(270, 210)
    check(guide.isHidden && canvas.loupe.isHidden && canvas.hover == nil, "长截图仍然只框选")
    testShotSample()
    for width in [320, 480, 610, 1440] {
        let screen = CGSize(width: width, height: 540)
        let preview = ShotCanvas(size: screen, image: image)
        preview.layoutSubtreeIfNeeded()
        check(preview.bounds.contains(preview.guide.frame) && !preview.modes.frame.intersects(preview.guide.frame),
              "快捷键提示避开模式条 \(width)")
        preview.select(.display)
        preview.toolbar.tool = .text
        preview.layoutSubtreeIfNeeded()
        let bar = preview.toolbar
        let controls = bar.subviews.compactMap { $0 as? ShotButton }
        check(preview.bounds.contains(bar.frame) && controls.allSatisfy { bar.bounds.contains($0.frame) } &&
              controls.allSatisfy { button in !controls.contains { $0 !== button && $0.frame.intersects(button.frame) } },
              "窄屏与宽屏全部标注按钮互不遮挡 \(width)")
        bar.useSample(RGB("#315CAF")!)
        bar.fontSize.show(144)
        bar.layoutSubtreeIfNeeded()
        let options = bar.fontSize.superview?.subviews.filter { !$0.isHidden } ?? []
        check(options.count == 10 && options.allSatisfy { item in
            bar.bounds.contains(item.convert(item.bounds, to: bar)) &&
                !options.contains { $0 !== item && item.frame.intersects($0.frame) }
        }, "取色后九个色块和三位数字号控件互不遮挡 \(width)")
    }
}

private func testShotSample() {
    let ctx = CGContext(data: nil, width: 128, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(NSColor(hex: 0x286FE5).cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: 128, height: 100))
    ctx.setFillColor(NSColor(hex: 0x392E5A).cgColor)
    ctx.fill(CGRect(x: 0, y: 99, width: 1, height: 1))
    ctx.setFillColor(NSColor(hex: 0x2CC3AA).cgColor)
    ctx.fill(CGRect(x: 127, y: 0, width: 1, height: 1))
    let frame = CGRect(x: 25, y: 40, width: 64, height: 50)
    let image = ShotImage(ctx.makeImage()!, frame: frame)
    func hex(_ x: CGFloat, _ y: CGFloat) -> String? {
        ShotSample(image, at: CGPoint(x: x, y: y), marks: [])?.color.hex
    }
    check(hex(25, 40) == "#392E5A" && hex(88.75, 89.75) == "#2CC3AA", "取色精确到 Retina 首尾像素")
    check(hex(25.5, 40) == "#286FE5" && hex(56, 66) == "#286FE5", "sRGB 图片的取色不做二次色彩转换")
    check(hex(89, 90) == nil && hex(24, 40) == nil, "原图外没有色值")
}
