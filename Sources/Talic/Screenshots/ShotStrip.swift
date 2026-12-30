import AppKit

// 只保留拼好的结果和上一帧。相邻两屏在重叠区中部接合，去掉重复的页眉和页脚。
struct ShotStrip {
    enum Failure: Error {
        case unchanged, noOverlap, limit
    }

    let image: CGImage
    private let last: CGImage
    let pages: Int

    init(_ first: CGImage) {
        image = first
        last = first
        pages = 1
    }

    private init(image: CGImage, last: CGImage, pages: Int) {
        self.image = image
        self.last = last
        self.pages = pages
    }

    func adding(_ next: CGImage) throws -> ShotStrip {
        let shift = try Self.offset(from: last, to: next)
        let width = image.width, height = image.height + shift
        let rgb = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard width <= 36_000_000 / height, height <= 32_768,
              let output = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: rgb,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure.limit }
        output.setBlendMode(.copy)
        output.draw(image, in: CGRect(x: 0, y: shift, width: width, height: image.height))
        let bottom = next.height - (next.height-shift)/2
        output.clip(to: CGRect(x: 0, y: 0, width: width, height: bottom))
        output.draw(next, in: CGRect(x: 0, y: 0, width: width, height: next.height))
        guard let joined = output.makeImage() else { throw Failure.limit }
        return ShotStrip(image: joined, last: next, pages: pages+1)
    }

    private static func offset(from first: CGImage, to second: CGImage) throws -> Int {
        let w = 64, h = first.height
        guard first.width == second.width, h == second.height, h >= 72 else { throw Failure.noOverlap }
        // 只缩小横向，纵向逐像素搜索，左右避开滚动条。
        func sample(_ image: CGImage) -> [UInt8]? {
            var bytes = [UInt8](repeating: 0, count: w*h)
            let ok = bytes.withUnsafeMutableBytes { data -> Bool in
                guard let context = CGContext(data: data.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                              bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.interpolationQuality = .medium
                context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            return ok ? bytes : nil
        }
        guard let a = sample(first), let b = sample(second) else { throw Failure.limit }
        let limit = h - max(48, h/5)
        func score(_ shift: Int, step: Int) -> Double {
            let overlap = h-shift
            let trim = min(h/10, overlap/5)
            var error = 0, detail = 0, count = 0
            var row = trim
            while row < overlap - trim {
                let lhs = (row+shift)*w, rhs = row*w
                for x in stride(from: 2, to: w-2, by: 2) {
                    let value = Int(b[rhs+x])
                    error += min(48, abs(Int(a[lhs+x])-value))
                    detail += abs(Int(b[rhs+x-1])-value)
                    count += 1
                }
                row += step
            }
            if shift != 0 && detail < count { return .infinity }
            return Double(error) / Double(max(count,1))
        }
        let same = score(0, step: max(1,h/120))
        guard same > 0.12 else { throw Failure.unchanged }
        let scores = (1...limit).map { score($0, step: max(1,(h-$0)/70)) }
        guard let best = scores.indices.min(by: { scores[$0] < scores[$1] }),
              scores[best].isFinite, scores[best] < 3.5 else { throw Failure.noOverlap }
        let offset = best+1
        let exact = score(offset, step: 1)
        guard exact < min(0.4, same*0.55) else { throw Failure.noOverlap }
        // 纯色、重复表格和滚动过远时宁可保留上一步，不凭相似边缘猜位置。
        if let other = scores.indices.filter({ abs($0-best) > 3 }).min(by: { scores[$0] < scores[$1] }),
           scores[other] <= scores[best]+0.45, score(other+1, step: 1) <= exact+0.25 {
            throw Failure.noOverlap
        }
        return offset
    }
}

final class ShotStripBar: ShotBar {
    private let summary = label("", size: 13, weight: .semibold)
    private let hint = label("", size: 11.5, color: Ink.second)
    let append = ActionButton(glyph: "plus", help: tr("shot.append"))
    let close = ActionButton(glyph: "xmark", help: tr("action.cancel"))
    let finish = ActionButton(tr("shot.done"), style: .accent)

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 448, height: 62))
        summary.frame = CGRect(x: 16, y: 9, width: 278, height: 21)
        hint.frame = CGRect(x: 16, y: 31, width: 278, height: 20)
        append.frame = CGRect(x: 292, y: 14, width: 32, height: 34)
        close.frame = CGRect(x: 327, y: 14, width: 32, height: 34)
        finish.frame = CGRect(x: 365, y: 14, width: 71, height: 34)
        add(summary, hint, append, close, finish)
    }

    func show(_ strip: ShotStrip, message: String? = nil, busy: Bool = false) {
        summary.stringValue = tr("shot.pageCount", strip.pages, strip.image.height)
        hint.stringValue = message ?? tr(busy ? "shot.busy" : "shot.scrollHint")
        hint.textColor = message == nil ? Ink.second : Ink.warning
        append.isEnabled = !busy
        finish.isEnabled = !busy
    }
}

// 只有手动选择长截图且指针位于选区内才响应滚动，不读取按键，也不向目标应用发送事件。
final class ShotScrollSession {
    let screen: ShotDisplay
    let area: CGRect
    private var strip: ShotStrip
    private var outlinePanel: Panel?
    private var controls: Panel?
    private let bar = ShotStripBar()
    private var observer: Any?
    private var pending: DispatchWorkItem?
    private var task: Task<Void, Never>?
    private var retry = false
    private var finishing = false
    private var ended = false
    var onFinish: ((CGImage) -> Void)?
    var onCancel: (() -> Void)?
    var nextImage: (() async throws -> CGImage)?

    init(screen: ShotDisplay, area: CGRect, image: CGImage) {
        self.screen = screen
        self.area = area
        self.strip = ShotStrip(image)
    }

    func show(makePanel: (CGSize) -> Panel) {
        let rect = CGRect(x: screen.frame.minX + area.minX, y: screen.frame.maxY - area.maxY,
                          width: area.width, height: area.height)
        let rim = makePanel(rect.size)
        rim.level = .statusBar
        rim.hasShadow = false
        rim.ignoresMouseEvents = true
        rim.setFrame(rect, display: false)
        let border = TopView(frame: CGRect(origin: .zero, size: rect.size))
        border.wantsLayer = true
        border.layer?.borderColor = NSColor.systemBlue.cgColor
        border.layer?.borderWidth = 2
        rim.contentView = border
        outlinePanel = rim
        rim.orderFrontRegardless()

        let panel = makePanel(bar.frame.size)
        let size = bar.frame.size
        let x = rect.midX - size.width/2
        var y = rect.minY - size.height - 12
        if y < screen.frame.minY + 38 { y = rect.maxY + 12 }
        let safe = screen.frame.insetBy(dx: 12, dy: max(42,screen.inset))
        panel.setFrame(CGRect(origin: CGPoint(x:x,y:y), size:size).moved(by:.zero,within:safe),display:false)
        panel.level = .popUpMenu
        panel.contentView = bar
        panel.isMovableByWindowBackground = true
        bar.show(strip)
        bar.append.tap = { [weak self] in self?.capture() }
        bar.close.tap = { [weak self] in self?.onCancel?() }
        bar.finish.tap = { [weak self] in self?.finish() }
        panel.keyHandler = { [weak self] event in
            if event.keyCode == 53 { self?.onCancel?(); return true }
            if event.keyCode == 36 { self?.finish(); return true }
            return false
        }
        controls = panel
        panel.makeKeyAndOrderFront(nil)
        observer = NSEvent.addGlobalMonitorForEvents(matching:.scrollWheel) { [weak self] _ in
            guard let self, !self.ended, rect.contains(NSEvent.mouseLocation) else { return }
            self.pending?.cancel()
            let next = DispatchWorkItem { [weak self] in self?.capture() }
            self.pending = next
            DispatchQueue.main.asyncAfter(deadline: .now()+0.24, execute: next)
        }
    }

    private func capture() {
        guard !ended, let nextImage else { return }
        pending?.cancel()
        pending = nil
        if task != nil { retry = true; return }
        bar.show(strip, busy: true)
        let original = strip
        task = Task { @MainActor [weak self] in
            let result: Result<ShotStrip,Error>
            do {
                let image = try await nextImage()
                try Task.checkCancellation()
                let joined = try await Task.detached(priority: .userInitiated) { try original.adding(image) }.value
                result = .success(joined)
            } catch { result = .failure(error) }
            guard let self, !self.ended else { return }
            self.task = nil
            switch result {
            case .success(let strip):
                self.strip = strip
                self.bar.show(strip)
            case .failure(ShotStrip.Failure.unchanged): self.bar.show(self.strip, message: tr("shot.same"))
            case .failure(ShotStrip.Failure.noOverlap): self.bar.show(self.strip, message: tr("shot.overlap"))
            case .failure(ShotStrip.Failure.limit): self.bar.show(self.strip, message: tr("shot.limit"))
            default: self.bar.show(self.strip, message: tr("shot.captureError"))
            }
            if self.finishing {
                self.finishing = false
                if case .success = result { self.finish() }
                else if case .failure(ShotStrip.Failure.unchanged) = result { self.finish() }
            } else if self.retry { self.retry = false; self.capture() }
        }
    }

    private func finish() {
        guard !ended, task == nil else { return }
        if pending != nil { finishing = true; capture(); return }
        end()
        onFinish?(strip.image)
    }

    func end() {
        ended = true
        if let observer { NSEvent.removeMonitor(observer) }
        observer = nil
        task?.cancel()
        pending?.cancel()
        outlinePanel?.orderOut(nil)
        controls?.orderOut(nil)
    }
    deinit { end() }
}
