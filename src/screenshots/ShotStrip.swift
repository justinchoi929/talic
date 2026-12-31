import AppKit

// 只保留拼好的结果和上一帧的灰度采样。相邻两屏在重叠区中部接合，去掉重复的页眉和页脚。
struct ShotStrip {
    enum Failure: Error {
        case unchanged, noOverlap, limit
    }

    let image: CGImage
    private static let sampleWidth = 112
    private let last: [UInt8]?
    let pages: Int

    init(_ first: CGImage) {
        image = first
        last = Self.sample(first)
        pages = 1
    }

    private init(image: CGImage, last: [UInt8], pages: Int) {
        self.image = image
        self.last = last
        self.pages = pages
    }

    func adding(_ next: CGImage) throws -> ShotStrip {
        guard image.width == next.width, next.height >= 72 else { throw Failure.noOverlap }
        guard let last, let sample = Self.sample(next) else { throw Failure.limit }
        guard last.count == sample.count else { throw Failure.noOverlap }
        let (shift, seam) = try Self.align(last, sample, height: next.height)
        let width = image.width, height = image.height + shift
        let rgb = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard width <= 36_000_000 / height, height <= 32_768,
              let output = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: rgb,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure.limit }
        output.setBlendMode(.copy)
        output.draw(image, in: CGRect(x: 0, y: shift, width: width, height: image.height))
        let bottom = next.height - seam
        output.clip(to: CGRect(x: 0, y: 0, width: width, height: bottom))
        output.draw(next, in: CGRect(x: 0, y: 0, width: width, height: next.height))
        guard let joined = output.makeImage() else { throw Failure.limit }
        return ShotStrip(image: joined, last: sample, pages: pages + 1)
    }

    // 横向缩小，纵向保留原图每一行。上一帧不用反复解码，也不占用截屏缓冲区。
    private static func sample(_ image: CGImage) -> [UInt8]? {
        let w = sampleWidth, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h)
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

    private static func align(_ a: [UInt8], _ b: [UInt8], height h: Int) throws -> (shift: Int, seam: Int) {
        let w = sampleWidth
        // 固定栏在同一位置几乎不变。只保留两帧中都出现过移动边缘的列，
        // 再从每行的变化强度找出正文范围，避免把页眉、页脚带进接缝。
        var previous = [UInt8](repeating: 0, count: w * h), current = previous
        var rows = [Int](repeating: 0, count: h)
        var columns = [Int](), moving = [Int]()
        for x in 3..<(w - 3) {
            var before = 0, after = 0, fixed = 0
            for y in 2..<(h - 2) {
                let i = y * w + x
                let firstEdge = min(96, abs(Int(a[i - 2 * w]) - Int(a[i + 2 * w])))
                let secondEdge = min(96, abs(Int(b[i - 2 * w]) - Int(b[i + 2 * w])))
                if abs(Int(a[i]) - Int(b[i])) <= 6 {
                    if firstEdge > 12 && firstEdge == secondEdge && a[i] == b[i] { fixed += 1 }
                    continue
                }
                if firstEdge > 12 { previous[i] = UInt8(firstEdge); before += 1 }
                if secondEdge > 12 { current[i] = UInt8(secondEdge); after += 1 }
            }
            guard min(before, after) >= 3 else { continue }
            if fixed < h / 24 { moving.append(x) }
            columns.append(x)
            for y in 2..<(h - 2) {
                let i = y * w + x
                rows[y] += min(abs(Int(a[i]) - Int(b[i])), Int(max(previous[i], current[i])))
            }
        }
        // 短句可能只占少数几列，只有大部分列都在滚动时才剔除局部固定的列。
        if moving.count > columns.count / 2 { columns = moving }
        let minimum = max(28, rows.max()! / 4)
        guard let upper = rows.firstIndex(where: { $0 >= minimum }),
              let lower = rows.lastIndex(where: { $0 >= minimum }) else { throw Failure.unchanged }
        let top = upper + 2, bottom = lower - 2
        let span = bottom - top + 1
        let limit = min(h - max(48, h / 6), span - max(14, span / 8))
        guard limit > 0 else { throw Failure.noOverlap }

        // 用边缘强度而非选区面积衡量误差，短句和大段留白也能参与匹配。
        func score(_ shift: Int, step: Int, using xs: [Int]) -> Double {
            let delta = shift * w
            var error = 0, signal = 0, y = top
            while y <= bottom - shift {
                let row = y * w
                for x in xs {
                    let i = row + x, j = i + delta
                    let weight = Int(max(previous[j], current[i]))
                    if weight == 0 { continue }
                    error += min(weight, abs(Int(a[j]) - Int(b[i])))
                    signal += weight
                }
                y += step
            }
            guard signal >= (step == 1 ? 440 : 50) else { return .infinity }
            return Double(error) / Double(signal)
        }

        // 先稀疏采样找候选，再逐行复核。多处同样吻合时不猜测重复内容的行数。
        let xs = stride(from: 0, to: columns.count, by: max(1, columns.count / 24)).map { columns[$0] }
        let candidates = (1...limit).map { shift in
            (shift: shift, error: score(shift, step: max(1, (span - shift) / 100), using: xs))
        }
        let matches = candidates.sorted { $0.error < $1.error }.prefix(10).map {
            (shift: $0.shift, error: score($0.shift, step: 1, using: columns))
        }
        guard let best = matches.min(by: { $0.error < $1.error }), best.error < 0.12,
              !matches.contains(where: { abs($0.shift - best.shift) > 3 && $0.error <= max(0.005, best.error * 2.25) })
        else { throw Failure.noOverlap }
        // 反复出现的版式可能对齐外框却对不齐行内文字。允许相邻像素的渲染差和少量动态行。
        var mismatched = 0
        for y in top...(bottom - best.shift) {
            for x in columns {
                let i = y * w + x, j = i + best.shift * w
                if previous[i] == 0 && current[i] == 0 && previous[j] == 0 && current[j] == 0 { continue }
                let value = Int(b[i])
                if abs(value - Int(a[j])) <= 12 { continue }
                let low = Int(min(a[j], a[j - w], a[j + w]))
                let high = Int(max(a[j], a[j - w], a[j + w]))
                if value < low - 12 || value > high + 12 {
                    mismatched += 1
                    break
                }
            }
        }
        guard mismatched * 6 < span - best.shift else { throw Failure.noOverlap }
        return (best.shift, top + (span - best.shift) / 2)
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
        let center = bounds.midY
        summary.frame = CGRect(x: 16, y: center - 19, width: 272, height: 19)
        hint.frame = CGRect(x: 16, y: center + 3.5, width: 272, height: 18)
        for button in [append, close, finish] { button.controlSize = .small }
        append.frame = CGRect(x: 292, y: center - 17, width: 32, height: 34)
        close.frame = CGRect(x: 327, y: center - 17, width: 32, height: 34)
        finish.frame = CGRect(x: 365, y: center - 17, width: 71, height: 34)
        add(summary, hint, append, close, finish)
    }

    func show(_ strip: ShotStrip, message: String? = nil, busy: Bool = false) {
        summary.stringValue = tr("shot.scrollSize", strip.image.width, strip.image.height)
        hint.stringValue = message ?? tr(busy ? "shot.busy" : "shot.scrollHint")
        hint.textColor = message == nil ? Ink.second : Ink.warning
        append.isEnabled = !busy
        finish.isEnabled = true
    }
}

// 只有手动选择长截图且指针位于选区内才响应滚动，不读取按键，也不向目标应用发送事件。
final class ShotScrollSession {
    private enum Capture { case moving, settled, manual }

    let screen: ShotDisplay
    let area: CGRect
    private var strip: ShotStrip
    private var outlinePanel: Panel?
    private var controls: Panel?
    private let bar = ShotStripBar()
    private var observer: Any?
    private var pending: DispatchWorkItem?
    private var task: Task<Void, Never>?
    private var nextSample: TimeInterval = 0
    private var queued: Capture?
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
        bar.append.tap = { [weak self] in self?.capture(.manual) }
        bar.close.tap = { [weak self] in self?.onCancel?() }
        bar.finish.tap = { [weak self] in self?.finish() }
        panel.keyHandler = { [weak self] event in
            if event.keyCode == 53 { self?.onCancel?(); return true }
            if event.keyCode == 36 { self?.finish(); return true }
            return false
        }
        controls = panel
        panel.makeKeyAndOrderFront(nil)
        observer = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard rect.contains(NSEvent.mouseLocation) else { return }
            self?.scrolled(at: event.timestamp)
        }
    }

    func scrolled(at time: TimeInterval) {
        guard !ended, !finishing else { return }
        // 连续滚动时也要留住中间帧。短滚动只在停稳后取一次，不在空闲时轮询。
        let interval = 0.09
        if pending == nil { nextSample = time + interval }
        pending?.cancel()
        let next = DispatchWorkItem { [weak self] in self?.capture(.settled) }
        pending = next
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: next)
        if time >= nextSample, task == nil {
            nextSample = time + interval
            capture(.moving)
        }
    }

    private func capture(_ reason: Capture) {
        guard !ended, let nextImage else { return }
        if reason != .moving {
            pending?.cancel()
            pending = nil
            if task != nil { queued = reason; return }
            if !finishing { bar.show(strip, busy: true) }
        }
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
            if case .success(let joined) = result { self.strip = joined }
            if let queued = self.queued {
                self.queued = nil
                if self.pending == nil { self.capture(queued); return }
            }
            // 滚动过程中暂时没有匹配上，等停稳后的最后一帧再提示。
            if self.pending != nil {
                if !self.finishing { self.bar.show(self.strip) }
                return
            }
            let finish = self.finishing
            self.finishing = false
            switch result {
            case .success, .failure(ShotStrip.Failure.unchanged):
                if finish { self.finish(); return }
                let unchanged = reason == .manual && self.strip.pages == original.pages
                self.bar.show(self.strip, message: unchanged ? tr("shot.same") : nil)
            case .failure(ShotStrip.Failure.noOverlap): self.bar.show(self.strip, message: tr("shot.overlap"))
            case .failure(ShotStrip.Failure.limit): self.bar.show(self.strip, message: tr("shot.limit"))
            default: self.bar.show(self.strip, message: tr("shot.captureError"))
            }
        }
    }

    private func finish() {
        guard !ended else { return }
        if pending != nil || task != nil {
            finishing = true
            bar.show(strip, busy: true)
            bar.finish.isEnabled = false
            return
        }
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
