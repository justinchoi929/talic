import Foundation

// 一次只让 TextKit 排版一小段。按 UTF-8 字节定位，优先在换行处断开。
struct TextPreview {
    private let data: Data
    private let bounds: [Int]
    let firstPage: Int
    let matchedText: String?
    var count: Int { bounds.count - 1 }
    private static let size = 8192

    init(_ data: Data, search: String, firstPageOnly: Bool = false, start offset: Int = 0) {
        self.data = data
        let hit = search.isEmpty ? nil : Self.match(ClipText.terms(search), in: firstPageOnly ? data.prefix(Self.size) : data,
                                                   start: offset)
        matchedText = hit.map { String(decoding: data[$0], as: UTF8.self) }
        guard data.count > Self.size else {
            bounds = [0, data.count]
            firstPage = 0
            return
        }
        var cuts = [0]
        var start = 0
        var focus = 0
        while start < data.count {
            var end = min(start + Self.size, data.count)
            if end < data.count {
                if let newline = data[(end-512)..<end].lastIndex(of: 10) { end = newline + 1 }
                while (data[end] & 0xC0) == 0x80 { end -= 1 }
                if let hit, hit.lowerBound > start, hit.lowerBound < end && hit.upperBound > end {
                    end = hit.lowerBound
                }
            }
            if let hit, (start..<end).contains(hit.lowerBound) { focus = cuts.count-1 }
            cuts.append(end)
            start = end
        }
        bounds = cuts
        firstPage = focus
    }

    subscript(index: Int) -> String {
        String(decoding: data[bounds[index]..<bounds[index + 1]], as: UTF8.self)
    }

    static func match(_ words: [String], in data: Data, start: Int = 0) -> Range<Int>? {
        let terms = words.sorted { $0.utf8.count > $1.utf8.count }
        guard !terms.isEmpty else { return nil }
        for term in terms {
            if let hit = data.range(of: Data(term.utf8)) { return hit }
        }
        // 再按小段做大小写和重音匹配，避免对几百万个字符逐个执行区域比较。
        let overlap = min(4096, (terms.first?.utf8.count ?? 0) * 3 + 32)
        var pinyin = Pinyin()
        for cursor in stride(from: max(0, start), to: data.count, by: size) {
            var start = cursor
            while start > 0 && (data[start] & 0xC0) == 0x80 { start -= 1 }
            var end = min(data.count, cursor + size + overlap)
            // 数据库片段可能从半个字符开始或结束，避免人为补出的 � 改变字节偏移。
            while start < end && (data[start] & 0xC0) == 0x80 { start += 1 }
            while end < data.count && end > start && (data[end] & 0xC0) == 0x80 { end -= 1 }
            var text: String?
            for _ in 0...3 where end > start {
                text = String(data: data[start..<end], encoding: .utf8)
                if text != nil { break }
                end -= 1
            }
            guard let text else { continue }
            let folded = ClipText.fold(text)
            for term in terms where folded.contains(term) {
                if let range = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) {
                    let offset = start + text.utf8.distance(from: text.startIndex, to: range.lowerBound)
                    return offset..<(offset + text[range].utf8.count)
                }
            }
            if let range = pinyin.match(terms, in: text) {
                let offset = start + text.utf8.distance(from: text.startIndex, to: range.lowerBound)
                return offset..<(offset + text[range].utf8.count)
            }
        }
        return nil
    }
}

// 搜索行显示命中的原文。只改变列表文案，复制和预览仍使用完整记录。
struct SearchExcerpt {
    let line: String
    let emphasis: String

    init?(_ data: Data, matching words: [String]) {
        guard let hit = TextPreview.match(words, in: data) else { return nil }
        let head = String(decoding: data[..<hit.lowerBound], as: UTF8.self)
        let start = head.lastIndex(where: \.isNewline).map { head.index(after: $0) } ?? head.startIndex
        let before = head[start...]
        let leading = before.suffix(8)
        emphasis = String(decoding: data[hit], as: UTF8.self)
        let after = String(decoding: data[hit.upperBound...].prefix(512), as: UTF8.self)
        let rest = after.prefix { !$0.isNewline }
        line = (leading.startIndex > before.startIndex ? "…" : "") + String(leading) + emphasis + String(rest)
    }
}
