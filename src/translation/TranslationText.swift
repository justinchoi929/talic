import AppKit

// 文稿选区常把排版换行也带进来。只整理交给翻译的副本，不改原选区或剪贴板。
struct TranslationText {
    private var words = [String: Bool]()

    static func reflow(_ text: String) -> String {
        var selection = TranslationText()
        return text.components(separatedBy: "\u{2029}").map { selection.joinLines($0) }
            .joined(separator: "\n\n").replacingOccurrences(of: "\u{ad}", with: "")
    }

    // 系统可能把每个换行都翻成空段。只有内容逐段对应时才沿用原文间距。
    static func restoreBreaks(in translation: String, from source: String) -> String {
        guard source.contains("\n"), translation.contains("\n\n") else { return translation }
        var lines = source.components(separatedBy: "\n")
        let positions = lines.indices.filter { !lines[$0].isEmpty }
        let translated = translation.split(whereSeparator: \.isNewline)
        guard positions.count == translated.count else { return translation }
        for (index, value) in zip(positions, translated) { lines[index] = String(value) }
        return lines.joined(separator: "\n")
    }

    private mutating func joinLines(_ text: String) -> String {
        guard text.contains(where: \.isNewline) else { return text }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if let first = lines.first, ClipText.looksLikeCode(first) { return text }
        let width = lines.map(\.count).max() ?? 0
        // 部分 PDF 阅读器在每一行后都多放一个换行。
        let spaced = lines.count >= 5 && stride(from: 1, to: lines.count, by: 2).allSatisfy { lines[$0].isEmpty }
        var result = ""
        var previous: Int?
        for (index, line) in lines.enumerated() where !line.isEmpty {
            if let previous, let last = lines[previous].last, let first = line.first {
                let before = lines[previous]
                let fullLine = before.count*4 >= width*3
                let end = "。！？.!?".contains(last)
                let wrapped = spaced && index - previous == 2 && fullLine && !end && first.isLowercase
                let heading = before.first?.isUppercase == true && first.isUppercase && before.count*2 < width
                if index - previous > 1 && !wrapped {
                    result += "\n\n"
                } else if heading || startsItem(line, first) || "：:".contains(last)
                    || (end && (width < 30 || !fullLine))
                    || ClipText.webHost(before) != nil || ClipText.webHost(line) != nil {
                    result += "\n"
                } else if last == "\u{ad}" || ("-‐".contains(last) && joinsWord(before, line)) {
                    result.removeLast()
                } else if needsSpace(last, first) {
                    result += " "
                }
            }
            result += line
            previous = index
        }
        return result
    }

    private func startsItem(_ line: String, _ first: Character) -> Bool {
        if "•●▪◦‣".contains(first) || line.hasPrefix("- ") || line.hasPrefix("* ") { return true }
        guard first.isNumber else { return false }
        let rest = line.drop(while: \.isNumber)
        return rest.hasPrefix(". ") || rest.hasPrefix(") ") || rest.hasPrefix("、")
    }

    // 系统拼写检查只看断开的英文单词，同一个词在本次选区内只查一次。
    private mutating func word(_ value: String) -> Bool {
        if let known = words[value] { return known }
        let error = NSSpellChecker.shared.checkSpelling(of: value, startingAt: 0, language: "en_US", wrap: false,
                                                       inSpellDocumentWithTag: 0, wordCount: nil)
        let known = error.location == NSNotFound
        words[value] = known
        return known
    }

    // 排版断词与复合词都可能以 - 收尾。能拼成单词，或其中一半不能独立成词时，才去掉连字符。
    private mutating func joinsWord(_ before: String, _ after: String) -> Bool {
        guard after.first?.isLowercase == true, before.dropLast().last?.isLowercase == true,
              let token = before.dropLast().split(whereSeparator: \.isWhitespace).last else { return false }
        let left = String(token.drop(while: \.isPunctuation))
        let right = String(after.prefix(while: \.isLetter))
        guard left.count >= 2, right.count >= 2,
              left.allSatisfy({ $0.isASCII && $0.isLetter }), right.allSatisfy(\.isASCII) else { return false }
        return word(left + right) || !word(left) || !word(right)
    }

    private func needsSpace(_ last: Character, _ first: Character) -> Bool {
        if "-‐‑([{“‘".contains(last) || ".,;:!?)]}”’".contains(first) { return false }
        func unspaced(_ character: Character) -> Bool {
            character.unicodeScalars.contains { $0.properties.isIdeographic || (0x3000...0x30ff).contains($0.value) }
                || "，。：；！？、（）「」".contains(character)
        }
        return !unspaced(last) || !unspaced(first)
    }
}
