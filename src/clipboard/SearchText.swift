import Foundation

// 原文、标题和来源共用一份检索文本。排序只需要几个短字段，不必加载长文。
struct SearchText {
    let title: String
    let source: String
    let full: String
    let initials: String
    let words: String
    let bits: Data?
    let positions: Data?

    init(title: String, source: String, kind: ClipKind, detail: String, content: String) {
        self.title = ClipText.fold(title)
        self.source = ClipText.fold(source)
        (full, initials) = Pinyin.label(title)
        let app = Pinyin.label(source)
        let labels = [self.source, app.full, app.initials, kind.name, ClipText.fold(detail), self.title, full, initials]
        var index = ClipText.fold(labels.joined(separator: "\n") + "\n" + content)
        var positions: Data?
        if kind != .image && content != title {
            var reading = Pinyin()
            let aliases = reading.keywords(content, base: index.utf8.count)
            positions = reading.positions
            index += aliases
        }
        self.positions = positions
        words = index
        bits = index.utf8.count > LargeTextIndex.threshold ? LargeTextIndex.make(index) : nil
    }
}

struct Pinyin {
    // 长文每约 8 KiB 留一个原文与拼音的对应点，预览时从命中处附近开始转写。
    private struct Location: Codable {
        let byte: Int
        var full: Int
        var initials: Int
    }
    private var marks: [Location] = []
    private(set) var positions: Data?

    static func start(for index: Int, in data: Data) -> Int? {
        guard let marks = try? JSONDecoder().decode([Location].self, from: data),
              let first = marks.first, index >= first.full else { return nil }
        if index >= first.initials { return marks.last { $0.initials <= index }?.byte }
        return marks.last { $0.full <= index }?.byte
    }

    // 短标题整体转写，保留系统对词组的读音处理。
    static func label(_ text: String) -> (full: String, initials: String) {
        guard text.unicodeScalars.contains(where: isChinese),
              let latin = text.applyingTransform(.mandarinToLatin, reverse: false) else { return ("", "") }
        let parts = ClipText.fold(latin).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return (parts.joined(), String(parts.compactMap(\.first)))
    }

    private static func isChinese(_ scalar: Unicode.Scalar) -> Bool {
        (0x3400...0x9FFF).contains(scalar.value)
    }

    // 长文按字复用系统读音。缓存只属于当前这次操作，不保留用户文本。
    private var syllables: [Unicode.Scalar: String] = [:]
    private mutating func syllable(_ scalar: Unicode.Scalar) -> String {
        if let value = syllables[scalar] { return value }
        let latin = String(scalar).applyingTransform(.mandarinToLatin, reverse: false) ?? ""
        let value = ClipText.fold(latin)
        syllables[scalar] = value
        return value
    }

    mutating func keywords(_ text: String, base: Int = 0) -> String {
        let reading = transcribe(text, track: text.utf8.count > LargeTextIndex.threshold)
        if !marks.isEmpty {
            let start = base + reading.full.utf8.count
            for i in marks.indices {
                marks[i].full += base
                marks[i].initials += start
            }
            positions = try? JSONEncoder().encode(marks)
        }
        return reading.full + reading.initials
    }

    // 索引只留稀疏位置，预览定位才记录这一小段内的逐字位置。
    private mutating func transcribe(_ text: String, track: Bool = false, position: ((String.Index, Int) -> Void)? = nil)
        -> (full: String, initials: String) {
        guard text.utf8.contains(where: { (0xE3...0xE9).contains($0) }) else { return ("", "") }
        var full = "", initials = ""
        var boundary = true
        var next = 0
        let scalars = text.unicodeScalars
        for i in scalars.indices {
            let scalar = scalars[i]
            guard Self.isChinese(scalar) else { boundary = true; continue }
            let value = syllable(scalar)
            guard let first = value.first else { continue }
            if boundary {
                full.append("\n")
                initials.append("\n")
                position?(i, 1)
                boundary = false
            }
            if track {
                let byte = text.utf8.distance(from: text.startIndex, to: i)
                if byte >= next {
                    marks.append(Location(byte: byte, full: full.utf8.count, initials: initials.utf8.count))
                    next = byte + 8192
                }
            }
            full.append(value)
            initials.append(first)
            position?(i, value.utf16.count)
        }
        return (full, initials)
    }

    mutating func match(_ terms: [String], in text: String) -> Range<String.Index>? {
        let eligible = terms.filter { $0.utf8.allSatisfy { (97...122).contains($0) } }
        guard !eligible.isEmpty else { return nil }
        var full: [String.Index] = [], initials: [String.Index] = []
        let reading = transcribe(text) { index, length in
            initials.append(index)
            for _ in 0..<length { full.append(index) }
        }
        for term in eligible {
            for (value, positions) in [(reading.initials, initials), (reading.full, full)] {
                let range = (value as NSString).range(of: term, options: .literal)
                if range.location != NSNotFound {
                    let end = text.unicodeScalars.index(after: positions[NSMaxRange(range)-1])
                    return positions[range.location]..<end
                }
            }
        }
        return nil
    }
}
