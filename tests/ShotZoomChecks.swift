import AppKit

private final class ZoomGesture: NSEvent {
    var point = CGPoint.zero
    var dy: CGFloat = 0
    var pinch: CGFloat = 0
    var flags: NSEvent.ModifierFlags = []
    override var modifierFlags: NSEvent.ModifierFlags { flags }
    override var scrollingDeltaX: CGFloat { 0 }
    override var scrollingDeltaY: CGFloat { dy }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var locationInWindow: NSPoint { point }
    override var magnification: CGFloat { pinch }
}

func testShotZoom() throws {
    let size = CGSize(width: 800, height: 500)
    let panel = Panel(size: size)
    panel.alphaValue = 0
    panel.ignoresMouseEvents = true
    defer { panel.orderOut(nil) }
    let context = CGContext(data: nil, width: 1200, height: 4301, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 1200, height: 4301))
    context.setFillColor(NSColor.systemBlue.cgColor)
    context.fill(CGRect(x: 0, y: 4181, width: 1200, height: 120))
    context.setFillColor(NSColor.systemOrange.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: 1200, height: 120))
    let picture = context.makeImage()!
    let original = CGRect(x: 0, y: 0, width: 600, height: 2150.5)
    let canvas = ShotCanvas(size: size, image: ShotImage(picture, frame: original), canPickScreen: false, zoomable: true)
    canvas.select(.display)
    panel.contentView = canvas
    canvas.layoutSubtreeIfNeeded()
    guard let zoom = canvas.zoom else { check(false, "长图可缩放"); return }
    let window = zoom.viewport
    let tools = canvas.toolbar.frame
    check(zoom.factor == 1 && zoom.page.minY == window.minY && zoom.page.midX == window.midX, "长图从顶部以原始比例打开")
    check(canvas.area == original && zoom.thumb != nil, "屏幕只显示一部分时仍选中整图")
    check(!tools.intersects(window) && !zoom.frame.intersects(tools) && !zoom.frame.intersects(window),
          "缩放和标注工具并排放在图片外")
    for width in [520, 640, 780] {
        let screen = CGRect(x: 0, y: 0, width: width, height: 540)
        let safe = screen.insetBy(dx: 10, dy: 12)
        let bar = ShotZoom(size: original.size, screen: screen.size, topInset: 12)
        let actions = ShotTools()
        actions.tool = .rectangle
        actions.place(near: original, inside: safe, above: false)
        bar.place(beside: actions, inside: safe, above: false)
        check(safe.contains(bar.frame) && safe.contains(actions.frame) && !bar.frame.intersects(actions.frame) &&
              !bar.viewport.intersects(actions.frame) && !bar.viewport.intersects(bar.frame), "窄屏标注工具和缩放控件不遮挡图片 \(width)")
    }
    let focus = CGPoint(x: window.midX, y: window.midY)
    let gesture = ZoomGesture()
    gesture.point = canvas.convert(focus, to: nil)
    gesture.dy = -242
    canvas.scrollWheel(with: gesture)
    check(zoom.page.minY == window.minY - 242, "滚轮向下浏览")
    dragShot(canvas, 400, 200, 400, 155)
    check(zoom.page.minY == window.minY - 287 && canvas.area == original, "拖动整图浏览不裁切")
    let target = zoom.point(inImage: focus)
    gesture.pinch = 1
    canvas.magnify(with: gesture)
    check(zoom.factor == 2 && zoom.point(inImage: focus) == target, "双指放大时指针下的位置不变")
    let reading = zoom.page
    _ = canvas.key(shotKey(29, "0", .command))
    check(window.contains(zoom.page) && zoom.thumb == nil && !zoom.smaller.isEnabled, "⌘0 显示整张长图")
    zoom.fit.tap?()
    check(zoom.page == reading, "全图切回阅读时保持位置和缩放")
    _ = canvas.key(shotKey(24, "=", .command))
    check(zoom.factor > 2, "⌘+ 放大")
    _ = canvas.key(shotKey(27, "-", .command))
    check(zoom.page == reading, "⌘− 缩小")
    gesture.flags = .command
    gesture.dy = 4000
    canvas.scrollWheel(with: gesture)
    check(zoom.factor == 4 && !zoom.larger.isEnabled, "⌘ 滚轮缩放有上限")
    zoom.smaller.tap?()
    check(zoom.factor < 4, "按钮缩小")
    zoom.setFactor(2)
    check(zoom.page == reading, "多次缩放后中心不漂移")

    canvas.toolbar.tools[.text]?.tap?()
    canvas.mouseDown(with: shotEvent(canvas, .leftMouseDown, focus.x, focus.y))
    canvas.mouseUp(with: shotEvent(canvas, .leftMouseUp, focus.x, focus.y))
    check(canvas.field == nil, "放大后单击空白处也不新建文字框")
    dragShot(canvas, focus.x, focus.y, focus.x+220, focus.y+96)
    check(canvas.field?.frame == CGRect(origin: focus, size: CGSize(width: 220, height: 96)),
          "放大后文字框跟随拖出的范围")
    canvas.field?.string = "Review"
    _ = canvas.key(shotKey(36))
    check(canvas.marks.last?.start == target, "文本标注回写到原图位置")
    canvas.perform(.undo)
    dragShot(canvas, focus.x + 180, focus.y + 104, focus.x, focus.y)
    canvas.field?.string = "Zoom"
    _ = canvas.key(shotKey(36))
    check(canvas.marks.last?.rect == CGRect(origin: target, size: CGSize(width: 90, height: 52)),
          "放大两倍后反拖文字框，宽高与落点按原图保存")
    canvas.perform(.undo)
    canvas.toolbar.picker.tap?()
    canvas.mouseMoved(with: shotEvent(canvas, .mouseMoved, focus.x, focus.y))
    check(canvas.loupe.color == ShotSample(canvas.image, at: target, marks: [])?.color && canvas.loupe.color != nil,
          "放大取色使用图片上的对应像素")
    _ = canvas.key(shotKey(53))
    canvas.toolbar.tools[.cover]?.tap?()
    dragShot(canvas, focus.x, focus.y, focus.x + 60, focus.y + 42)
    check(canvas.marks.first?.rect == CGRect(origin: target, size: CGSize(width: 30, height: 21)),
          "放大后的遮挡按原图坐标落笔")
    _ = canvas.key(shotKey(18, "1", .command))
    _ = canvas.key(shotKey(119))
    check(zoom.factor == 1 && zoom.page.maxY == window.maxY && canvas.toolbar.frame == tools, "⌘1 还原大小，End 阅读到底部，工具栏固定")
    var output: CGImage?
    canvas.onFinish = { _, image, _ in output = image }
    canvas.perform(.copy)
    guard let result = output else { check(false, "长图完成复制"); return }
    check(result.width == picture.width && result.height == picture.height, "缩放后复制整张原图，保留奇数像素高度")
    let pixels = NSBitmapImageRep(cgImage: result)
    let covered = pixels.colorAt(x: Int(target.x * 2) + 12, y: Int(target.y * 2) + 12)!.usingColorSpace(.sRGB)!
    check(covered.redComponent < 0.2 && covered.blueComponent < 0.2, "滚到图底导出时遮挡仍盖住原位置")
    check(pixels.colorAt(x: 10, y: 5)!.blueComponent > 0.7 && pixels.colorAt(x: 10, y: 4299)!.redComponent > 0.7,
          "上下两端没有裁掉或翻转")
    canvas.perform(.undo)
    if let thumb = zoom.thumb {
        dragShot(canvas, thumb.midX, thumb.midY, thumb.midX, window.minY + thumb.height / 2)
        check(zoom.page.minY == window.minY, "可以拖动右侧滚动条回到顶部")
    }
    let engine = TranslationEngine { _, _, _ in NSView() }
    guard let translation = canvas.translate(picture, with: engine) else { check(false, "长图翻译可用"); return }
    canvas.layoutSubtreeIfNeeded()
    check(!translation.bar.frame.intersects(zoom.frame) && !zoom.isHidden, "长图翻译仍可缩放")
    gesture.flags = []
    gesture.dy = -210
    translation.scrollWheel(with: gesture)
    check(zoom.page.minY == window.minY - 210, "翻译时可以继续向下阅读")
    translation.mouseDown(with: shotEvent(canvas, .leftMouseDown, 400, 166))
    translation.mouseDragged(with: shotEvent(canvas, .leftMouseDragged, 400, 146))
    translation.mouseUp(with: shotEvent(canvas, .leftMouseUp, 400, 146))
    check(zoom.page.minY == window.minY - 230, "可直接拖动长译图")
    canvas.endTranslation()
    check(zoom.page.minY == window.minY - 230 && canvas.area == original, "从翻译返回时保留阅读位置")
    _ = canvas.key(shotKey(115))
    canvas.toolbar.tools[.cover]?.tap?()
    let corner = zoom.origin
    dragShot(canvas, corner.x, corner.y, corner.x + 30, corner.y + 20)
    let crop = canvas.area
    canvas.smartMagnify(with: gesture)
    canvas.perform(.save)
    check(crop == canvas.area && output?.width == 1140 && output?.height == 4261, "选区缩放后保存仍只裁去手动调整的部分")

    canvas.select(.display)
    zoom.setFactor(1)
    zoom.move(to: CGPoint(x: 0, y: -500))
    canvas.toolbar.tools[.text]?.tap?()
    dragShot(canvas, 290, 150, 600, 280)
    canvas.field?.insertText("重新调整文本框", replacementRange: NSRange(location: 0, length: 0))
    _ = canvas.key(shotKey(36))
    guard let mark = canvas.marks.first else { check(false, "长图文字已确认"); return }
    for scale: CGFloat in [1.25, 2, 4] {
        zoom.setFactor(1)
        zoom.move(to: CGPoint(x: 0, y: -500))
        zoom.setFactor(scale, at: CGPoint(x: 300, y: 167))
        let box = zoom.project(mark.rect)
        let x = box.minX+9, y = box.minY+9
        canvas.mouseDown(with: shotEvent(canvas, .leftMouseDown, x, y))
        canvas.mouseUp(with: shotEvent(canvas, .leftMouseUp, x, y))
        canvas.layoutSubtreeIfNeeded()
        check(canvas.field?.string == mark.text && zoom.viewport.contains(zoom.project(mark.rect)),
              "重开文字框时预览自动让整框可见 \(scale)")
        _ = canvas.key(shotKey(36))
        check(canvas.marks == [mark], "未修改时保持原图上的精确位置和尺寸 \(scale)")
    }
    canvas.perform(.undo)
    check(canvas.marks.isEmpty, "只查看文本框不产生额外撤销步骤")
}
