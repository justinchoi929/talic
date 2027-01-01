import AppKit

// 一块屏幕对应一张冻结画布。外部只收到最终裁切结果，取消不产生任何输出。
final class ShotCanvas: TopView, NSTextViewDelegate, NSWindowDelegate {
    private let desktop: ShotImage
    private var windowImage: ShotImage?
    var image: ShotImage { windowImage ?? desktop }
    private enum WindowRequest { case select, copy }
    private var windowRequest: WindowRequest?
    let modes = ShotModes()
    let toolbar = ShotTools()
    let hint = ShotHint()
    let guide = ShotGuide()
    let loupe = ShotLoupe()
    let zoom: ShotZoom?
    private var pan: Pan?
    private enum Pan { case image(CGPoint), thumb(CGFloat) }
    private let windows: [ShotWindow]
    private let topInset: CGFloat
    private let canPickScreen: Bool
    private var safeFrame: CGRect {
        CGRect(x: 10, y: topInset, width: bounds.width-20, height: bounds.height-topInset-12)
    }
    private(set) var hover: ShotWindow?
    private(set) var recording: RecordingSetup?
    private var scope: RecordingScope = .area
    private var recordingWindow: ShotWindow?
    private var snapping: Bool { canPickScreen && mode == .capture && area == nil }
    private var sampling: Bool { snapping || toolbar.pickingColor }
    var canFollowPointer: Bool { snapping && drag == nil && !busy }
    private(set) var mode: ShotMode = .capture
    private(set) var area: CGRect?
    private(set) var marks = [ShotMark]()
    private struct Edit {
        let index: Int
        let before: ShotMark?
        let after: ShotMark?

        func apply(to marks: inout [ShotMark], undo: Bool = false) {
            if (undo ? after : before) != nil { marks.remove(at: index) }
            if let mark = undo ? before : after { marks.insert(mark, at: index) }
        }
    }
    private var edits = [Edit]()
    private var undone = [Edit]()
    private var editingIndex: Int?
    private var draft: ShotMark?
    private(set) var field: ShotTextBox?
    private(set) var translation: ImageTranslationView?
    private var cursor: CGPoint?
    private var preferTop = false
    private var modesAtBottom = false
    private var drag: Drag?
    private enum Drag {
        case press(CGPoint), create(CGPoint), move(CGRect, CGPoint), resize(CGRect, ShotHandle), draw
        case text(ShotTextBox.Grip, CGRect, CGPoint)
    }

    var chooseMode: ((ShotMode) -> Void)?
    var onWindow: ((ShotWindow) -> Void)?
    var onScroll: ((CGRect, CGImage) -> Void)?
    var onRecord: ((CGRect, ShotWindow?, RecordingOptions) -> Void)?
    var onDelay: ((Int) -> Void)?
    var onCancel: (() -> Void)?
    var onFinish: ((ShotAction, CGImage, CGRect) -> Void)?
    var onCopyColor: ((String) -> Void)?
    var onEnterDisplay: (() -> Void)?
    var onFocus: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var busy = false {
        didSet {
            if busy { drag = nil; hint.hide(); loupe.isHidden = true }
            needsLayout = true
            needsDisplay = true
        }
    }

    init(size: CGSize, image: ShotImage, windows: [ShotWindow] = [], topInset: CGFloat = 12,
         canPickScreen: Bool = true, zoomable: Bool = false) {
        desktop = image
        self.windows = windows
        self.topInset = topInset
        self.canPickScreen = canPickScreen
        zoom = zoomable ? ShotZoom(size: image.frame.size, screen: size, topInset: topInset) : nil
        super.init(frame: NSRect(origin: .zero, size: size))
        add(guide, modes, toolbar, loupe, hint)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited,
                                        .inVisibleRect, .enabledDuringMouseDrag], owner: self))
        // 跨屏移动需要 activeAlways，但它不接收 cursorUpdate。
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .cursorUpdate, .inVisibleRect], owner: self))
        if let zoom {
            addSubview(zoom, positioned: .below, relativeTo: hint)
            zoom.changed = { [weak self] in
                self?.hint.hide()
                self?.loupe.isHidden = true
                self?.commitText()
                self?.needsDisplay = true
                self?.translation?.needsDisplay = true
            }
        }
        modes.choose = { [weak self] mode in self?.requestMode(mode) }
        modes.later = { [weak self] delay in self?.onDelay?(delay) }
        modes.cancel = { [weak self] in self?.onCancel?() }
        toolbar.action = { [weak self] in self?.perform($0) }
        toolbar.toolChanged = { [weak self] in
            guard let self else { return }
            self.commitText()
            self.redraw()
            if let cursor = self.cursor { self.updatePointer(at: cursor) }
        }
        toolbar.textStyleChanged = { [weak self] in
            guard let self else { return }
            self.loupe.isHidden = true
            guard let field = self.field, var mark = self.draft else { return }
            mark.fontSize = self.toolbar.fontSize.value
            mark.ink = self.toolbar.color
            self.draft = mark
            field.applyStyle(mark)
        }
        setAccessibilityLabel(tr("shot.start"))
        modes.select(mode)
        redraw()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    // AppKit 会在 mouseDown 之前转移焦点。拖文字框时由编辑器继续接收输入。
    override var acceptsFirstResponder: Bool { field == nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func showHint(for button: ShotButton) {
        guard !busy, drag == nil else { return }
        let bar: ShotBar
        if let zoom, button.isDescendant(of: zoom) { bar = zoom }
        else { bar = translation?.bar ?? recording ?? (area == nil ? modes : toolbar) }
        hint.show(for: button, in: bar, within: safeFrame)
    }

    private func requestMode(_ target: ShotMode) {
        window?.makeKey()
        onFocus?()
        if let chooseMode { chooseMode(target) } else { select(target) }
    }

    func select(_ target: ShotMode) {
        endTranslation()
        loupe.isHidden = true
        windowImage = nil
        windowRequest = nil
        mode = target
        modes.select(target)
        recording?.removeFromSuperview()
        recording = nil
        recordingWindow = nil
        if target == .record {
            let setup = RecordingSetup()
            setup.choose = { [weak self] in self?.selectScope($0) }
            setup.back.tap = { [weak self] in self?.requestMode(.capture) }
            setup.cancel.tap = { [weak self] in self?.onCancel?() }
            setup.start.tap = { [weak self] in self?.startRecording() }
            recording = setup
            scope = .area
            addSubview(setup, positioned: .below, relativeTo: hint)
        }
        hover = nil
        cursor = nil
        drag = nil
        area = target == .display ? image.frame : nil
        toolbar.tool = nil
        clearMarks()
        redraw()
    }

    func resetOtherScreen() {
        if area != nil || hover != nil { select(mode == .record ? .record : .capture) }
    }

    private func selectScope(_ target: RecordingScope) {
        window?.makeKey()
        onFocus?()
        scope = target
        recording?.show(target)
        recordingWindow = nil
        hover = nil
        area = target == .display ? image.frame : nil
        redraw()
    }

    private func startRecording() {
        guard let recording, let area, RecordingTarget.isUsable(area), !busy, drag == nil else { return }
        onRecord?(area, recordingWindow, recording.options)
    }

    func translate(_ image: CGImage, with translator: TranslationEngine) -> ImageTranslationView? {
        guard let area, translation == nil else { return nil }
        if toolbar.pickingColor { toolbar.picker.tap?() }
        let view = ImageTranslationView(image: image, area: area, bounds: bounds, safeFrame: safeFrame, translator: translator)
        translation = view
        addSubview(view, positioned: .below, relativeTo: zoom ?? hint)
        window?.makeFirstResponder(view)
        NSCursor.arrow.set()
        redraw()
        return view
    }

    func endTranslation() {
        guard let translation else { return }
        translation.stop()
        translation.removeFromSuperview()
        self.translation = nil
        window?.makeFirstResponder(self)
        redraw()
    }

    private func redraw() {
        hint.hide()
        loupe.isHidden = true
        toolbar.canUndo(!edits.isEmpty, redo: !undone.isEmpty)
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        modes.isHidden = !canPickScreen || recording != nil || area != nil || drag != nil || busy
        toolbar.isHidden = recording != nil || area == nil || drag != nil || busy || translation != nil
        zoom?.isHidden = busy || drag != nil
        if !modes.isHidden { modes.place(in: safeFrame, atBottom: modesAtBottom) }
        placeGuide()
        if let recording {
            recording.isHidden = drag != nil || busy
            recording.start.isEnabled = area.map(RecordingTarget.isUsable) == true
            recording.place(near: area, in: safeFrame, above: preferTop)
        } else if let area {
            toolbar.place(near: area, inside: safeFrame, above: preferTop)
            if zoom == nil, let box = field?.frame.insetBy(dx: -6, dy: -6), toolbar.frame.intersects(box) {
                let original = toolbar.frame
                toolbar.place(near: area, inside: safeFrame, above: !preferTop)
                if toolbar.frame.intersects(box) { toolbar.frame = original }
                else { preferTop.toggle() }
            }
            if translation == nil { zoom?.place(beside: toolbar, inside: safeFrame, above: preferTop) }
        }
    }

    private func placeGuide() {
        guard snapping, !modes.isHidden else { guide.isHidden = true; return }
        guide.place(in: safeFrame, avoiding: modes.frame, pointer: cursor, loupe: loupe.isHidden ? .null : loupe.frame)
    }

    private func handle(at point: CGPoint) -> ShotHandle? {
        guard let area, mode != .record || scope == .area else { return nil }
        return ShotHandle.hit(point, in: zoom?.project(area) ?? area)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window, drag == nil, pan == nil else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if bounds.contains(point) { moveCursor(point) }
    }

    private func moveCursor(_ point: CGPoint) {
        // 窗口可见前设置光标只会更新 AppKit 缓存，鼠标静止时屏幕上仍是箭头。
        guard window?.occlusionState.contains(.visible) == true else { return }
        let onControls = (!toolbar.isHidden && toolbar.frame.contains(point)) ||
                         (!modes.isHidden && modes.frame.contains(point))
        if onControls || busy || translation != nil || zoom?.frame.contains(point) == true || zoom?.hitsThumb(point) == true ||
            recording?.frame.contains(point) == true ||
            (mode == .record && scope != .area) { NSCursor.arrow.set(); return }
        if let zoom, !zoom.viewport.insetBy(dx: -6, dy: -6).contains(point) { NSCursor.arrow.set(); return }
        if toolbar.pickingColor { NSCursor.crosshair.set(); return }
        if let grip = field?.grip(at: point) { grip.cursor.set(); return }
        if field?.frame.contains(point) == true { NSCursor.iBeam.set(); return }
        if let handle = handle(at: point) {
            handle.cursor.set()
        } else if let area, area.contains(zoom?.point(inImage: point) ?? point) {
            if toolbar.tool != nil { NSCursor.crosshair.set() }
            else { NSCursor.openHand.set() }
        } else { NSCursor.crosshair.set() }
    }

    // 放大镜移动后 AppKit 还会刷新光标。拖动时沿用按下时的手形或调整光标。
    override func cursorUpdate(with event: NSEvent) {
        guard drag == nil, pan == nil else { return }
        moveCursor(convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        if window?.isKeyWindow == false && canFollowPointer { onEnterDisplay?() }
        mouseMoved(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        loupe.rgb = event.modifierFlags.contains(.shift)
        updatePointer(at: convert(event.locationInWindow, from: nil))
    }

    override func flagsChanged(with event: NSEvent) {
        loupe.rgb = event.modifierFlags.contains(.shift)
    }

    func updatePointer(at p: CGPoint) {
        guard translation == nil, drag == nil else { return }
        moveCursor(p)
        guard !busy else { return }
        let bar: ShotBar = recording ?? (area == nil ? modes : toolbar)
        cursor = bounds.contains(p) ? p : nil
        let overControls = (!bar.isHidden && bar.frame.contains(p)) || zoom?.frame.contains(p) == true ||
                           zoom?.hitsThumb(p) == true
        if snapping || (recording != nil && scope == .window && area == nil) {
            let next = cursor == nil || overControls ? nil : windowChoice(at: p)
            if next?.window.windowID != hover?.window.windowID {
                hover = next
                needsDisplay = true
            }
        }
        if let cursor, sampling, !overControls, let sample = colorSample(at: cursor) {
            loupe.show(sample, near: cursor, within: safeFrame, avoiding: bar.frame)
        } else { loupe.isHidden = true }
        if area == nil { placeGuide() }
    }

    private func colorSample(at point: CGPoint) -> ShotSample? {
        if let zoom, !zoom.viewport.contains(point) { return nil }
        return ShotSample(image, at: zoom?.point(inImage: point) ?? point, marks: marks)
    }

    private func windowChoice(at point: CGPoint) -> ShotWindow? {
        windows.first {
            $0.rect.contains(point) && (mode != .record || $0.window.owningApplication?.processID != getpid())
        }
    }

    override func mouseExited(with event: NSEvent) {
        hint.hide()
        cursor = nil
        hover = nil
        loupe.isHidden = true
        placeGuide()
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        guard let zoom, !busy, drag == nil, field == nil else { return }
        zoom.setFactor(zoom.factor * (1 + event.magnification), at: convert(event.locationInWindow, from: nil))
    }

    override func smartMagnify(with event: NSEvent) {
        guard !busy, drag == nil, field == nil else { return }
        zoom?.toggleFit(at: convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        guard let zoom, !busy, drag == nil, field == nil else { return }
        let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 32
        let dy = event.scrollingDeltaY * step
        if event.modifierFlags.contains(.command) {
            zoom.setFactor(zoom.factor * exp(dy / 320), at: convert(event.locationInWindow, from: nil))
        } else {
            zoom.scroll(x: event.scrollingDeltaX * step, y: dy)
        }
    }

    func beginPan(at point: CGPoint) {
        guard let zoom else { return }
        if let thumb = zoom.thumb, zoom.hitsThumb(point) {
            pan = .thumb(point.y - thumb.minY)
        } else {
            pan = .image(point)
            NSCursor.closedHand.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        hint.hide()
        let location = convert(event.locationInWindow, from: nil)
        if windowRequest != nil, event.clickCount == 2, area?.contains(location) == true {
            windowRequest = .copy
            return
        }
        guard !busy, translation == nil else { return }
        window?.makeKey()
        onFocus?()
        if let field, let grip = field.grip(at: location) {
            drag = .text(grip, field.frame, location)
            needsLayout = true
            if case .move = grip { NSCursor.closedHand.set() }
            return
        }
        commitText()
        window?.makeFirstResponder(self)
        if zoom?.hitsThumb(location) == true { beginPan(at: location); return }
        if toolbar.pickingColor {
            if let sample = colorSample(at: location) { toolbar.useSample(sample.color) }
            return
        }
        loupe.isHidden = true
        cursor = nil
        if let zoom, !zoom.viewport.insetBy(dx: -6, dy: -6).contains(location) { return }
        let point = zoom?.point(inImage: location) ?? location
        if mode == .record && scope == .display { return }
        if mode == .record && scope == .window {
            recordingWindow = windowChoice(at: point)
            area = recordingWindow?.rect.intersection(image.frame)
            hover = nil
            redraw()
            return
        }
        if let area, event.clickCount == 2, area.contains(point) {
            if recording == nil { perform(.copy) }
            return
        }
        guard event.clickCount == 1 else { return }
        if let area, let edge = handle(at: location) {
            drag = .resize(area, edge)
        } else if let area, area.contains(point) {
            if let tool = toolbar.tool {
                var mark = ShotMark(tool, from: point, color: toolbar.color, width: toolbar.weight)
                if tool == .text { mark.fontSize = toolbar.fontSize.value }
                draft = mark
                if tool == .number {
                    draft?.text = String(marks.filter { $0.tool == .number }.count + 1)
                    commitMark()
                } else { drag = .draw }
            } else if zoom != nil && area == image.frame {
                beginPan(at: location)
                return
            } else {
                drag = .move(area, point)
                NSCursor.closedHand.set()
            }
        } else if desktop.frame.contains(point) {
            if windowImage != nil && !image.frame.contains(point) { select(.capture) }
            if snapping { hover = windowChoice(at: point) }
            drag = .press(point)
        }
        redraw()
    }

    override func mouseDragged(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        if let pan, let zoom {
            switch pan {
            case .thumb(let offset): zoom.dragThumb(to: location.y - offset)
            case .image(let start):
                zoom.scroll(x: location.x - start.x, y: location.y - start.y)
                self.pan = .image(location)
            }
            return
        }
        guard let drag, !busy else { return }
        let p = image.frame.clamp(zoom.map { $0.point(inImage: $0.viewport.clamp(location)) } ?? location)
        switch drag {
        case let .text(grip, original, start):
            field?.adjust(grip, from: original, by: CGPoint(x: location.x-start.x, y: location.y-start.y))
            return
        case .press(let start), .create(let start):
            var width = p.x - start.x, height = p.y - start.y
            // 越过阈值就只认拖选。即便随后又回到起点，也不选中整窗。
            if case .press = drag {
                let distance = max(abs(width), abs(height)) * (zoom?.factor ?? 1)
                guard distance >= 3 else { return }
                self.drag = .create(start)
                hover = nil
                toolbar.tool = nil
                clearMarks()
            }
            if event.modifierFlags.contains(.shift) {
                let side = min(abs(width), abs(height))
                width = width < 0 ? -side : side
                height = height < 0 ? -side : side
            }
            area = CGRect(x: start.x, y: start.y, width: width, height: height).standardized
        case let .resize(original, edge):
            area = edge.resizing(original, to: p, within: image.frame)
        case let .move(original, start):
            area = original.moved(by: CGPoint(x: p.x-start.x, y: p.y-start.y), within: image.frame)
        case .draw:
            guard let area, let previous = draft?.end else { return }
            let next = area.clamp(p)
            draft?.extend(to: next, constrained: event.modifierFlags.contains(.shift))
            if let draft, draft.tool.freehand {
                // 只更新画笔末端，保留线帽和抗锯齿所需的余量。
                let pad = ceil(draft.width * 2.5) + 3
                let segment = CGRect(x: min(previous.x, next.x), y: min(previous.y, next.y),
                                     width: abs(previous.x-next.x), height: abs(previous.y-next.y))
                let stroke = segment.insetBy(dx: -pad, dy: -pad)
                setNeedsDisplay(zoom?.project(stroke) ?? stroke)
                return
            }
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if pan != nil {
            mouseDragged(with: event)
            pan = nil
            if translation == nil { moveCursor(convert(event.locationInWindow, from: nil)) }
            else { NSCursor.arrow.set() }
            return
        }
        mouseDragged(with: event)
        guard let drag else { return }
        self.drag = nil
        if case .press(let start) = drag, snapping {
            pickWindow(at: start)
            return
        }
        if case .draw = drag {
            if let draft, draft.tool == .text, let area { finishTextDrag(draft, in: area) }
            else { commitMark() }
        }
        if let area, area.width < 3 || area.height < 3 { self.area = nil }
        let location = convert(event.locationInWindow, from: nil)
        cursor = location
        moveCursor(location)
        redraw()
        if mode == .scroll, let area, case .create = drag {
            guard area.height >= 72, area.width >= 64 else {
                self.area = nil
                redraw()
                return
            }
            if let first = image.render(area, marks: [], detach: true) {
                onScroll?(area, first)
            }
        }
    }

    private func pickWindow(at point: CGPoint) {
        hover = nil
        guard let choice = windowChoice(at: point) else {
            redraw()
            return
        }
        area = choice.rect.intersection(desktop.frame)
        redraw()
        // Talic 的菜单可能已收起，直接用冻结帧。其他应用仍取独立窗口，保留被遮住的部分。
        if choice.window.owningApplication?.processID != getpid(), let onWindow {
            windowRequest = .select
            onWindow(choice)
        }
    }

    func showWindow(_ shot: ShotImage) {
        let copy = windowRequest == .copy
        windowRequest = nil
        windowImage = shot
        area = shot.frame
        redraw()
        if copy { perform(.copy) }
    }

    override func rightMouseDown(with event: NSEvent) {
        if busy { onCancel?(); return }
        if toolbar.pickingColor { toolbar.picker.tap?(); return }
        if recording != nil {
            if area != nil { selectScope(.area) } else { requestMode(.capture) }
            return
        }
        if field != nil { discardText(); return }
        if toolbar.tool != nil { toolbar.tool = nil; redraw() }
        else if area != nil {
            select(canPickScreen ? .capture : .display)
            layoutSubtreeIfNeeded()
            updatePointer(at: convert(event.locationInWindow, from: nil))
        }
        else { onCancel?() }
    }

    private func clearMarks() {
        discardText()
        marks.removeAll()
        edits.removeAll()
        undone.removeAll()
    }

    private func commitMark() {
        let before = editingIndex.map { marks[$0] }
        let after = draft.flatMap { $0.isVisible ? $0 : nil }
        if before != after {
            let edit = Edit(index: editingIndex ?? marks.count, before: before, after: after)
            edit.apply(to: &marks)
            edits.append(edit)
            undone.removeAll()
        }
        editingIndex = nil
        draft = nil
        redraw()
    }

    // 松手后再区分拖框和点选，起笔在已有文字上也能直接拉出新框。
    private func finishTextDrag(_ mark: ShotMark, in area: CGRect) {
        var mark = mark
        let box = zoom?.project(mark.rect) ?? mark.rect
        if max(box.width, box.height) < 3 {
            guard let index = marks.lastIndex(where: { $0.tool == .text && $0.rect.contains(mark.start) }) else {
                draft = nil
                return
            }
            mark = marks[index]
            zoom?.reveal(mark.rect)
            editingIndex = index
            toolbar.showTextStyle(mark)
            draft = mark
        }
        let editor = ShotTextBox(mark: mark, area: area, zoom: zoom)
        editor.delegate = self
        field = editor
        addSubview(editor, positioned: .below, relativeTo: toolbar)
        window?.makeFirstResponder(editor)
    }

    private func discardText() {
        field?.delegate = nil
        field?.removeFromSuperview()
        field = nil
        draft = nil
        editingIndex = nil
        needsDisplay = true
    }

    private func commitText() {
        guard let field else { return }
        let box = field.imageRect
        draft?.points = [box.origin, CGPoint(x: box.maxX, y: box.maxY)]
        draft?.text = field.string
        field.delegate = nil
        self.field = nil
        field.removeFromSuperview()
        commitMark()
        window?.makeFirstResponder(self)
    }

    func textDidEndEditing(_ notification: Notification) {
        if notification.object as? ShotTextBox === field { commitText() }
    }

    func perform(_ action: ShotAction) {
        hint.hide()
        if action == .cancel { onCancel?(); return }
        guard !busy, let area, !area.isEmpty, drag == nil else { return }
        commitText()
        switch action {
        case .undo:
            if let edit = edits.popLast() {
                edit.apply(to: &marks, undo: true)
                undone.append(edit)
            }
            redraw()
        case .redo:
            if let edit = undone.popLast() {
                edit.apply(to: &marks)
                edits.append(edit)
            }
            redraw()
        default:
            guard let rendered = image.render(area, marks: marks, detach: action == .pin) else {
                onFailure?(tr("shot.imageError"))
                return
            }
            onFinish?(action, rendered, area)
        }
    }

    func key(_ event: NSEvent) -> Bool {
        hint.hide()
        if !busy, drag == nil, field == nil, zoom?.key(event) == true { return true }
        if let translation { return translation.key(event) }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if let field {
            if field.hasMarkedText() { return false }
            if flags == .command || flags == [.command, .shift] {
                switch event.charactersIgnoringModifiers {
                case "=", "+": toolbar.fontSize.step(1); return true
                case "-", "_": toolbar.fontSize.step(-1); return true
                default: break
                }
            }
            switch event.keyCode {
            case 53: discardText(); window?.makeFirstResponder(self); return true
            case 36, 76:
                if flags.contains(.shift) { field.insertNewline(nil) }
                else { commitText() }
                return true
            default: return false
            }
        }
        if event.keyCode == 53 {
            if toolbar.pickingColor { toolbar.picker.tap?() } else { onCancel?() }
            return true
        }
        if windowRequest != nil && (event.keyCode == 36 || event.keyCode == 76 ||
            (flags == .command && event.charactersIgnoringModifiers?.lowercased() == "c")) {
            windowRequest = .copy
            return true
        }
        guard !busy, drag == nil else { return true }
        let key = event.charactersIgnoringModifiers?.lowercased()
        if key == "c", flags.isEmpty || flags == .shift, sampling {
            if let color = loupe.color, !event.isARepeat { onCopyColor?(flags == .shift ? color.css : color.hex) }
            return true
        }
        if flags.isEmpty, key == "i", area != nil, recording == nil {
            if !event.isARepeat { toolbar.picker.tap?() }
            return true
        }
        if flags.isEmpty, key == "v", canPickScreen, marks.isEmpty, !event.isARepeat {
            let previous = area
            requestMode(mode == .record ? .capture : .record)
            area = previous
            redraw()
            return true
        }
        if recording != nil {
            if flags == .command && key == "a" { selectScope(.display); return true }
            guard flags.isEmpty || flags == .shift else { return false }
            switch event.keyCode {
            case 36, 76:
                if flags.isEmpty && !event.isARepeat { startRecording() }
                return true
            case 49: preferTop.toggle(); redraw(); return true
            case 123...126 where scope == .area: break
            default: return false
            }
        }
        if flags == .command || flags == [.command, .shift] {
            switch key {
            case "c": perform(.copy)
            case "s": perform(.save)
            case "z": perform(flags.contains(.shift) ? .redo : .undo)
            case "a":
                area = image.frame
                cursor = nil
                hover = nil
                loupe.isHidden = true
                redraw()
            case "w": onCancel?()
            default: return false
            }
            return true
        }
        guard flags.isEmpty || flags == .shift else { return false }
        switch event.keyCode {
        case 36, 76: perform(.copy)
        case 49:
            if !event.isARepeat {
                if area == nil && canPickScreen { modesAtBottom.toggle() }
                else { preferTop.toggle() }
                redraw()
                layoutSubtreeIfNeeded()
                if let cursor { updatePointer(at: cursor) }
            }
        case 51: perform(.undo)
        case 123...126:
            guard let area else { return true }
            let step: CGFloat = flags.contains(.shift) ? 10 : 1
            let dx: CGFloat = event.keyCode == 123 ? -step : (event.keyCode == 124 ? step : 0)
            let dy: CGFloat = event.keyCode == 126 ? -step : (event.keyCode == 125 ? step : 0)
            if let zoom, area == image.frame {
                zoom.scroll(x: -dx * 40, y: -dy * 40)
                return true
            }
            self.area = area.moved(by: .init(x: dx/image.scaleX, y: dy/image.scaleY), within: image.frame)
            redraw()
        default:
            switch key {
            case "p": perform(.pin)
            case "t": perform(.read)
            case "g": perform(.translate)
            default:
                guard area != nil, flags.isEmpty, let letter = key?.uppercased(),
                      let tool = ShotTool.allCases.first(where: { $0.shortcut == letter }) else { return false }
                if !event.isARepeat { toolbar.tools[tool]?.tap?() }
            }
        }
        return true
    }
}

extension ShotCanvas {
    override func draw(_ dirtyRect: NSRect) {
        fill(bounds, NSColor(hex: 0x171B24))
        if let zoom { zoom.drawImage(image.original, in: image.frame) }
        else {
            desktop.display.draw(in: desktop.frame, from: .zero, operation: .sourceOver, fraction: 1,
                                 respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
            if let windowImage {
                windowImage.display.draw(in: windowImage.frame, from: .zero, operation: .sourceOver, fraction: 1,
                                         respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
            }
        }
        let visible = area ?? hover?.rect.intersection(bounds)
        let selection = visible.map { zoom?.project($0) ?? $0 }
        let shade = NSBezierPath(rect: bounds)
        shade.windingRule = .evenOdd
        if let opening = selection?.intersection(zoom?.viewport ?? bounds), !opening.isEmpty { shade.appendRect(opening) }
        NSColor.black.withAlphaComponent(0.42).setFill()
        shade.fill()
        if let thumb = zoom?.thumb { fill(thumb, NSColor.white.withAlphaComponent(0.42), radius: 2) }
        if translation != nil { return }
        if let visible, let selection, !visible.isEmpty {
            NSGraphicsContext.saveGraphicsState()
            if let zoom, let context = NSGraphicsContext.current?.cgContext {
                context.clip(to: zoom.viewport)
                context.translateBy(x: zoom.origin.x, y: zoom.origin.y)
                context.scaleBy(x: zoom.factor, y: zoom.factor)
            }
            NSBezierPath(rect: visible).addClip()
            image.draw(marks, draft: field == nil ? draft : nil, dirty: zoom == nil ? dirtyRect : nil, editing: editingIndex)
            NSGraphicsContext.restoreGraphicsState()
            if let draft, draft.tool == .text, field == nil {
                let box = zoom?.project(draft.rect) ?? draft.rect
                fill(box, NSColor.systemBlue.withAlphaComponent(0.09))
                outline(box, .white, radius: 2, width: 2)
                outline(box, .systemBlue, radius: 2, width: 1)
            }
            NSGraphicsContext.saveGraphicsState()
            if let zoom {
                var clip = zoom.viewport
                if selection.minY >= clip.minY { clip.origin.y -= 5; clip.size.height += 5 }
                if selection.maxY <= clip.maxY { clip.size.height += 5 }
                NSBezierPath(rect: clip.insetBy(dx: -5, dy: 0)).addClip()
            }
            outline(selection, .white.withAlphaComponent(0.95), radius: 2, width: 1.5)
            let edge = hover == nil ? selection.insetBy(dx: -1, dy: -1) : selection.insetBy(dx: 1, dy: 1)
            outline(edge, NSColor(hex: 0x287BFF), radius: 3, width: hover == nil ? 1.2 : 1.6)
            if area != nil, drag == nil, !busy, mode != .record || scope == .area {
                ShotHandle.draw(in: selection)
            }
            NSGraphicsContext.restoreGraphicsState()
            if let field {
                fill(field.frame, NSColor.black.withAlphaComponent(0.07), radius: 4)
                outline(field.frame, .white.withAlphaComponent(0.85), radius: 4, width: 2)
                outline(field.frame, NSColor(hex: 0x287BFF), radius: 4, width: 1)
                ShotHandle.draw(in: field.frame)
            }
            if hover != nil || zoom != nil || visible.minY > 32 || visible.minX > 10 || visible.width < bounds.width-10 {
                let pixels = image.pixels(visible)
                let small = (mode == .scroll && (visible.width < 64 || visible.height < 72)) ||
                            (mode == .record && !RecordingTarget.isUsable(visible))
                let text = small ? tr("shot.enlarge") : "\(Int(pixels.width)) × \(Int(pixels.height))"
                let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                let width = textWidth(text, font)+18
                let left = max(selection.minX, zoom?.viewport.minX ?? 7)
                let top = zoom.map { $0.viewport.minY - 31 } ?? (visible.minY >= 33 ? visible.minY-31 : visible.minY+7)
                let box = CGRect(x: min(left, bounds.width-width-6), y: top, width: width, height: 24)
                if (modes.isHidden || !box.intersects(modes.frame)), (toolbar.isHidden || !box.intersects(toolbar.frame)),
                   recording?.frame.intersects(box) != true,
                   zoom?.frame.intersects(box) != true {
                    fill(box, NSColor.black.withAlphaComponent(0.72), radius: 8)
                    drawLine(text, in: box, font: font, color: .white, align: .center)
                }
            }
        }
        if recording != nil && area == nil && hover == nil && drag == nil && !busy {
            let text = tr(scope == .window ? "record.chooseWindow" : "record.chooseArea")
            let font = uiFont(13, .medium)
            let width = textWidth(text, font) + 32
            let box = CGRect(x: bounds.midX-width/2, y: safeFrame.maxY-68, width: width, height: 35)
            fill(box, NSColor.black.withAlphaComponent(0.70), radius: 17.5)
            drawLine(text, in: box, font: font, color: .white, align: .center)
        }
        if busy && mode != .scroll {
            let box = CGRect(x: bounds.midX-73, y: bounds.midY-18, width: 146, height: 36)
            fill(box, NSColor.black.withAlphaComponent(0.8), radius: 14)
            drawLine(tr("shot.busy"), in: box, font: uiFont(13,.medium), color: .white, align: .center)
        }
    }
}
