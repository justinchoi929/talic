import AppKit
import ScreenCaptureKit

// 以首帧顶部为原点记录滚动位置。保留长图两端和最近两帧的灰度采样。
struct ShotStrip {
    enum Failure: Error {
        case unchanged, noOverlap, limit
    }

    private static let sampleWidth = 112
    private(set) var image: CGImage
    private(set) var pages = 1
    private var samples = [Int: [UInt8]]()
    private var previousFrame: [UInt8]?
    private var top = 0
    private var position = 0

    init(_ first: CGImage) {
        image = first
        samples[0] = Self.sample(first)
    }

    func adding(_ next: CGImage) throws -> ShotStrip {
        guard image.width == next.width, next.height >= 72 else { throw Failure.noOverlap }
        guard let last = samples[position], let sample = Self.sample(next) else { throw Failure.limit }
        guard last.count == sample.count else { throw Failure.noOverlap }
        if last == sample { throw Failure.unchanged }

        let bottom = top + image.height - next.height
        let (origin, seam) = try locate(sample, from: last, height: next.height, bottom: bottom)
        let start = min(top, origin), end = max(bottom, origin)
        var updated = self
        updated.previousFrame = last
        updated.position = origin
        updated.top = start
        updated.samples = samples.filter { $0.key == start || $0.key == end }
        updated.samples[origin] = sample

        // 回看已经截过的内容时只移动参照点，不重复绘制长图。
        guard start < top || end > bottom else { return updated }
        let width = image.width, height = end - start + next.height
        guard width <= 36_000_000 / height, height <= 32_768,
              let output = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: Self.rgbSpace(image),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure.limit }
        output.setBlendMode(.copy)
        output.draw(image, in: CGRect(x: 0, y: end - bottom, width: width, height: image.height))
        // 接缝从新帧顶部量起，绘制原点在左下角。
        if start < top {
            output.clip(to: CGRect(x: 0, y: height - seam, width: width, height: seam))
        } else {
            output.clip(to: CGRect(x: 0, y: 0, width: width, height: next.height - seam))
        }
        output.draw(next, in: CGRect(x: 0, y: end - origin, width: width, height: next.height))
        guard let joined = output.makeImage() else { throw Failure.limit }
        updated.image = joined
        updated.pages += 1
        return updated
    }

    private func locate(_ sample: [UInt8], from last: [UInt8], height: Int, bottom: Int) throws -> (origin: Int, seam: Int) {
        // 跨过几屏已截内容时，仍可从任一端继续。优先认出原来的画面，避免累积误差。
        for edge in [top, bottom] where samples[edge] == sample { return (edge, 0) }
        do {
            let match = try Self.align(last, sample, height: height, prior: previousFrame)
            return (position + match.shift, match.seam)
        } catch Failure.noOverlap {
            for edge in [top, bottom] where edge != position {
                // 跳到另一端时需要更大的重叠，避免把相似的几行代码接到错误的一端。
                if let reference = samples[edge], let match = try? Self.align(reference, sample, height: height),
                   abs(match.shift) <= height / 3 {
                    return (edge + match.shift, match.seam)
                }
            }
            throw Failure.noOverlap
        }
    }

    private static func rgbSpace(_ image: CGImage) -> CGColorSpace {
        image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
    }

    // 在原色彩空间横向缩小后再取亮度，保留每一行，避免整屏转换成灰度。
    private static func sample(_ image: CGImage) -> [UInt8]? {
        let w = sampleWidth, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: rgbSpace(image),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard rendered else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h)
        for i in bytes.indices {
            let j = 4 * i
            let r = Int(pixels[j]), g = Int(pixels[j + 1]), b = Int(pixels[j + 2])
            let luminance = 77 * r + 150 * g + 29 * b
            bytes[i] = UInt8(luminance >> 8)
        }
        return bytes
    }

    // 部分窗口分两次重绘。若刚移动过的多行文字还原封不动地留在另一端，
    // 等下一帧再接，避免把同一次滚动算两遍。纯色留白和阴影不作依据。
    private static func partiallyUpdated(_ prior: [UInt8], _ last: [UInt8], _ next: [UInt8],
                                         outside body: ClosedRange<Int>) -> Bool {
        let w = sampleWidth, h = last.count / sampleWidth
        var stale = 0
        for y in 2..<(h - 2) where !body.contains(y) {
            let row = (y * w + 3)..<(y * w + w - 3)
            guard last[row].elementsEqual(next[row]) else { continue }
            var detail = 0
            for i in row where abs(Int(prior[i]) - Int(last[i])) > 12 {
                let edge = abs(Int(last[i - 2 * w]) - Int(last[i + 2 * w]))
                if edge > 12 { detail += edge }
            }
            if detail >= 60 { stale += 1 }
            if stale >= 10 { return true }
        }
        return false
    }

    private static func align(_ a: [UInt8], _ b: [UInt8], height h: Int,
                              prior: [UInt8]? = nil) throws -> (shift: Int, seam: Int) {
        let w = sampleWidth
        // 固定栏在同一位置几乎不变。只保留两帧中都出现过移动边缘的列，
        // 再从每行的变化强度找出正文范围，避免把页眉、页脚带进接缝。
        var previous = [UInt8](repeating: 0, count: w * h), current = previous
        var rows = [Int](repeating: 0, count: h)
        var columns = [Int](), moving = [Int](), fixedEdges = 0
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
            fixedEdges += fixed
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
        func bounds(_ threshold: Int) -> ClosedRange<Int>? {
            guard let start = rows.firstIndex(where: { $0 >= threshold }),
                  let end = rows.lastIndex(where: { $0 >= threshold }) else { return nil }
            return start...end
        }
        let peak = rows.max()!
        guard var body = bounds(max(28, peak / 4)) else { throw Failure.unchanged }
        // 只有一段宽标题时，较短的正文也要算入滚动范围。
        if body.count < h / 3, let wider = bounds(max(28, peak / 12)) { body = wider }
        // 正文停稳后，计时器或加载指示仍可能在一小块区域内变化。
        if fixedEdges > w, body.count <= max(24, h / 16), columns.count < w / 8 { throw Failure.unchanged }
        if let prior, partiallyUpdated(prior, a, b, outside: body) { throw Failure.unchanged }
        let top = body.lowerBound + 2, bottom = body.upperBound - 2
        let span = bottom - top + 1
        let limit = min(h - max(48, h / 6), span - max(14, span / 8))
        guard limit > 0 else { throw Failure.noOverlap }

        // 同时检查正负位移。只搜一个方向会把反向滚动的相似文字错当成新内容。
        func overlap(_ shift: Int) -> ClosedRange<Int> {
            (top + max(0, -shift))...(bottom - max(0, shift))
        }

        // 用边缘强度而非选区面积衡量误差，短句和大段留白也能参与匹配。
        func score(_ shift: Int, step: Int, using xs: [Int], inset: Int = 0) -> Double {
            let delta = shift * w
            let range = overlap(shift)
            var error = 0, signal = 0, y = range.lowerBound + inset
            while y <= range.upperBound - inset {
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
        let xs = stride(from: 0, to: columns.count, by: (columns.count + 15) / 16).map { columns[$0] }
        let candidates = (-limit...limit).filter { $0 != 0 }.map { shift in
            (shift: shift, error: score(shift, step: max(1, (span - abs(shift)) / 66), using: xs))
        }
        let matches = candidates.sorted { $0.error < $1.error }.prefix(10).map {
            (shift: $0.shift, error: score($0.shift, step: 1, using: columns))
        }
        guard let best = matches.min(by: {
            $0.error == $1.error ? abs($0.shift) < abs($1.shift) : $0.error < $1.error
        }), best.error < 0.32 else { throw Failure.noOverlap }
        let shared = overlap(best.shift)
        var error = best.error
        // 重叠足够时，单独复核正文，减轻浮动输入框和渐变边缘的干扰。
        if error > 0 && abs(best.shift) <= span / 2 {
            error = min(error, score(best.shift, step: 1, using: columns, inset: min(24, shared.count / 10)))
        }
        // 少量重叠更容易和别处的相似文字混淆。相同误差下，优先用覆盖范围更大的匹配。
        let tolerance = 0.12 * min(1, Double(shared.count * 2) / Double(span))
        guard error < tolerance, !matches.contains(where: {
            abs($0.shift - best.shift) > 3 && overlap($0.shift).count * 2 >= shared.count &&
                $0.error <= max(0.005, error * 2.25)
        }) else { throw Failure.noOverlap }
        // 反复出现的版式可能对齐外框却对不齐行内文字。允许相邻像素的渲染差和少量动态行。
        var mismatched = 0, detailed = 0
        for y in shared {
            var detail = 0
            for x in columns {
                let i = y * w + x, j = i + best.shift * w
                if previous[i] == 0 && current[i] == 0 && previous[j] == 0 && current[j] == 0 { continue }
                detail += Int(min(previous[j], current[i]))
                let value = Int(b[i])
                if abs(value - Int(a[j])) <= 12 { continue }
                let low = Int(min(a[j], a[j - w], a[j + w]))
                let high = Int(max(a[j], a[j - w], a[j + w]))
                if value < low - 12 || value > high + 12 {
                    mismatched += 1
                    break
                }
            }
            if detail > 48 { detailed += 1 }
        }
        guard detailed >= 12, mismatched * 8 < shared.count else { throw Failure.noOverlap }
        return (best.shift, shared.lowerBound + shared.count / 2)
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
    private let frames = ShotScrollFrames()
    private var buffered = [CGImage]()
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

    func follow(_ rect: CGRect, filter: @escaping () async throws -> SCContentFilter, ready: @escaping () -> Void) {
        frames.onStop = { [weak self] in self?.onCancel?() }
        frames.onFrame = { [weak self] sample in
            guard let self, self.pending != nil, let raw = try? ShotSource.screenImage(sample) else { return }
            let frame = self.screen.tagged(raw)
            if self.task == nil { self.capture(.moving, frame: frame); return }
            // 拼接大图时保留最早的过渡帧和最新一帧，不积压整段画面。
            if self.buffered.count == 2 { self.buffered.removeLast() }
            self.buffered.append(frame)
        }
        frames.start(in: rect, scale: screen.scale, filter: filter) { [weak self] in
            if self?.ended == false { ready() }
        }
    }

    func stopFollowing() {
        frames.stop()
        buffered.removeAll()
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
        observer = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel, .leftMouseDragged]) { [weak self] event in
            guard rect.contains(NSEvent.mouseLocation) else { return }
            self?.scrolled(at: event.timestamp)
        }
    }

    func scrolled(at time: TimeInterval) {
        guard !ended, !finishing else { return }
        // 屏幕流不可用时，按间隔补取单帧。
        if pending == nil { nextSample = time }
        pending?.cancel()
        let next = DispatchWorkItem { [weak self] in self?.capture(.settled) }
        pending = next
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: next)
        if !frames.active, time >= nextSample, task == nil {
            nextSample = time + 0.09
            capture(.moving)
        }
    }

    private func capture(_ reason: Capture, frame: CGImage? = nil) {
        guard !ended, let nextImage else { return }
        if reason != .moving {
            pending?.cancel()
            pending = nil
            if task != nil { queued = reason; return }
            if !finishing { bar.show(strip, busy: true) }
        }
        let original = strip
        task = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            let result: Result<ShotStrip,Error>
            do {
                let image: CGImage
                if let frame { image = frame }
                else { image = try await nextImage() }
                try Task.checkCancellation()
                let joined = try await Task.detached(priority: .userInitiated) { try original.adding(image) }.value
                result = .success(joined)
            } catch { result = .failure(error) }
            guard let self, !self.ended else { return }
            self.task = nil
            if case .success(let joined) = result {
                self.strip = joined
                if self.pending != nil && !self.finishing { self.bar.show(joined) }
            }
            if !self.buffered.isEmpty {
                self.capture(.moving, frame: self.buffered.removeFirst())
                return
            }
            if let queued = self.queued {
                self.queued = nil
                if self.pending == nil { self.capture(queued); return }
            }
            // 滚动过程中暂时没有匹配上，等停稳后的最后一帧再提示。
            if self.pending != nil { return }
            let finish = self.finishing
            self.finishing = false
            switch result {
            case .success, .failure(ShotStrip.Failure.unchanged):
                if finish { self.finish(); return }
                if reason == .manual, case .failure(ShotStrip.Failure.unchanged) = result {
                    self.bar.show(self.strip, message: tr("shot.same"))
                } else { self.bar.show(self.strip) }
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
        stopFollowing()
        if let observer { NSEvent.removeMonitor(observer) }
        observer = nil
        task?.cancel()
        pending?.cancel()
        outlinePanel?.orderOut(nil)
        controls?.orderOut(nil)
    }
    deinit { end() }
}
