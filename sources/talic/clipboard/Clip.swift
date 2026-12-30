import Foundation
import CryptoKit

typealias ClipID = Int64

enum ClipKind: Int, CaseIterable {
    case text, image, link, file, code, color

    var name: String {
        switch self {
        case .text: return tr("kind.text")
        case .image: return tr("kind.image")
        case .link: return tr("kind.link")
        case .file: return tr("kind.file")
        case .code: return tr("kind.code")
        case .color: return tr("kind.color")
        }
    }

    // 类型别名用于搜索已有记录。切换语言时不需要重建索引。
    static let aliases: [String: ClipKind] = [
        "text": .text, "文本": .text, "image": .image, "图片": .image,
        "link": .link, "链接": .link, "file": .file, "文件": .file,
        "code": .code, "代码": .code, "color": .color, "颜色": .color
    ]

    var hasText: Bool { self != .image && self != .file }
}

struct Origin: Equatable {
    let name: String
    let bundle: String
    static let unknown = Origin(name: "剪贴板", bundle: "")
    var displayName: String { self == .unknown ? tr("history.unknown") : name }
    static let talic = Origin(name: "Talic", bundle: "com.lineknit.Talic")
}

struct Clip {
    let id: ClipID
    let kind: ClipKind
    let title: String
    let detail: String
    let format: String
    let source: Origin
    let date: Date
    let size: Int
    let starred: Bool
    let uses: Int64

    // 沿用原有摘要格式，只翻译 Talic 生成的部分，不替换正文、文件名或目录中的文字。
    private var fileCount: Int? {
        guard kind == .file, detail.hasSuffix(" 个项目") else { return nil }
        return Int(detail.dropLast(" 个项目".count))
    }

    var displayTitle: String {
        if kind == .image, let separator = title.range(of: " 图片 · ") {
            return tr("detail.image", String(title[..<separator.lowerBound]), detail)
        }
        if let count = fileCount, count > 1 {
            let suffix = " 等 \(count) 项"
            if title.hasSuffix(suffix) {
                let name = String(title.dropLast(suffix.count))
                return tr("detail.files", name, Localization.isChinese ? count : count-1)
            }
        }
        return title
    }

    var displayDetail: String {
        if let count = fileCount { return tr("detail.items", count) }
        guard kind.hasText, kind != .link, let count = Int(detail.prefix(while: \.isNumber)) else { return detail }
        if kind == .code { return tr(count == 1 ? "detail.line" : "detail.lines", count) }
        return tr(count == 1 ? "detail.character" : "detail.characters", count)
    }

    var sizeLabel: String {
        ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

enum ClipBody: Equatable {
    case text(String, rtf: Data? = nil, html: Data? = nil)
    case image(Data, type: String)
    case files([String])

    static let maxTextBytes = 4 * 1024 * 1024
    static let maxItemBytes = 64 * 1024 * 1024

    var plain: String? {
        switch self {
        case let .text(text, _, _): return text
        case let .files(paths): return paths.joined(separator: "\n")
        case .image: return nil
        }
    }

    var richText: (rtf: Data?, html: Data?) {
        if case let .text(_, rtf, html) = self { return (rtf, html) }
        return (nil, nil)
    }
}

struct PreparedClip {
    let kind: ClipKind
    let title: String
    let detail: String
    let format: String
    let source: Origin
    let date: Date
    let data: Data
    let rtf: Data?
    let html: Data?
    let thumbnail: Data?
    let preview: Data?
    let fingerprint: Data
    let search: SearchText

    var size: Int { data.count + (rtf?.count ?? 0) + (html?.count ?? 0) }

    init?(_ body: ClipBody, source: Origin, date: Date = Date()) {
        self.date = date
        self.source = source
        (rtf, html) = body.richText
        let searchable: String

        switch body {
        case let .text(text, _, _):
            guard text.utf8.count <= ClipBody.maxTextBytes,
                  text.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted) != nil else { return nil }
            data = Data(text.utf8)
            let head = text.prefix(640)
            let sample = String(head).trimmingCharacters(in: .whitespacesAndNewlines)
            let complete = head.endIndex == text.endIndex
            format = rtf != nil ? "RTF" : (html != nil ? "HTML" : "")
            let firstLine = sample.split(whereSeparator: { $0.isNewline }).first
            title = String(firstLine?.prefix(180) ?? text.drop(while: \.isWhitespace).prefix(180))
            if complete, let domain = ClipText.webHost(sample) {
                kind = .link
                detail = domain
            } else if ClipText.looksLikeCode(sample) {
                kind = .code
                detail = "\(text.utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 }) 行"
            } else {
                kind = complete && RGB(sample) != nil ? .color : .text
                detail = "\(text.count) 个字符"
            }
            thumbnail = nil
            preview = nil
            searchable = text
        case let .files(paths):
            guard let first = paths.first, paths.allSatisfy({ $0.hasPrefix("/") && !$0.utf8.contains(0) }) else { return nil }
            kind = .file
            let name = (first as NSString).lastPathComponent
            title = paths.count == 1 ? name : "\(name) 等 \(paths.count) 项"
            detail = paths.count == 1 ? (first as NSString).deletingLastPathComponent : "\(paths.count) 个项目"
            format = ""
            data = Data(paths.joined(separator: "\0").utf8)
            thumbnail = nil
            preview = nil
            searchable = paths.joined(separator: "\n")
        case let .image(bytes, type):
            guard let info = Picture.prepare(bytes) else { return nil }
            kind = .image
            format = type
            detail = "\(info.width) × \(info.height)"
            title = "\(info.format) 图片 · \(detail)"
            data = bytes
            thumbnail = info.thumbnail
            preview = info.preview
            searchable = info.format
        }

        guard data.count + (rtf?.count ?? 0) + (html?.count ?? 0) <= ClipBody.maxItemBytes else { return nil }
        // 各表示之间加入长度，保留同一段文字的不同富文本版本。
        var hash = SHA256()
        hash.update(data: [UInt8(kind.rawValue)])
        for bytes in [data, rtf, html] {
            var length = UInt64(bytes?.count ?? 0).bigEndian
            withUnsafeBytes(of: &length) { hash.update(bufferPointer: $0) }
            if let bytes { hash.update(data: bytes) }
        }
        fingerprint = Data(hash.finalize())
        search = SearchText(title: title, source: source.name, kind: kind, detail: detail, content: searchable)
    }
}

struct RGB: Equatable {
    let r: Int
    let g: Int
    let b: Int
    let a: Int

    init?(_ value: String) {
        var code = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.first == "#" else { return nil }
        code.removeFirst()
        guard [3, 4, 6, 8].contains(code.utf8.count), code.allSatisfy({ $0.isHexDigit }) else { return nil }
        if code.count < 5 { code = code.map { "\($0)\($0)" }.joined() }
        if code.count == 6 { code += "FF" }
        guard let number = Int(code, radix: 16) else { return nil }
        r = number >> 24
        g = (number >> 16) & 255
        b = (number >> 8) & 255
        a = number & 255
    }

    var hex: String {
        String(format: "#%02X%02X%02X", r, g, b) + (a == 255 ? "" : String(format: "%02X", a))
    }

    var css: String {
        if a == 255 { return "rgb(\(r), \(g), \(b))" }
        return String(format: "rgba(%d, %d, %d, %.2f)", r, g, b, Double(a) / 255)
    }
}

enum ClipText {
    static func webHost(_ text: String) -> String? {
        guard text.hasPrefix("https://") || text.hasPrefix("http://"),
              text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let host = URL(string: text)?.host, !host.isEmpty else { return nil }
        return host
    }

    static func looksLikeCode(_ sample: String) -> Bool {
        let starts = ["func ", "class ", "import ", "let ", "var ", "const ", "def ", "function ", "struct ",
                      "enum ", "export ", "package ", "#include ", "#!/", "async ", "SELECT ", "git ", "npm ", "curl "]
        return starts.contains(where: sample.hasPrefix)
            || (sample.contains("\n") && ["=>", "{", "}", "</", "    ", " = ", "();", "\t"].contains(where: sample.contains))
            || (sample.hasPrefix("{") && sample.hasSuffix("}") && sample.contains("\":"))
    }

    static func fold(_ input: String) -> String {
        input.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func terms(_ query: String) -> [String] {
        fold(String(query.prefix(1024))).split(maxSplits: 15, whereSeparator: { $0.isWhitespace }).map(String.init)
    }
}
