import AppKit
import NaturalLanguage
#if canImport(Translation) && compiler(>=6.0)
import SwiftUI
import Translation
#endif

struct TranslationPair: Equatable {
    var from: String
    var to: String
    static let choices = ["zh-Hans","en","zh-Hant","ja","ko","fr","de","es","it","pt","ru","ar","th","vi","uk"]

    static func detect(_ blocks: [ImageParagraph], chinese: Bool = Localization.isChinese) -> TranslationPair {
        detect(blocks.prefix(60).map(\.value).joined(separator: "\n"), chinese: chinese)
    }

    static func detect(_ text: String, chinese: Bool = Localization.isChinese) -> TranslationPair {
        let sample = String(text.prefix(3000))
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = choices.map { NLLanguage(rawValue: $0) }
        recognizer.processString(sample)
        let probable = recognizer.languageHypotheses(withMaximum: 1).first
        let source: String
        // 短词很容易误判为其他拉丁语种。简繁共用字也优先使用已有的简体模型。
        let threshold = sample.count <= 18 ? 0.85 : 0.48
        if probable?.key == .traditionalChinese, sample.applyingTransform(.init("Traditional-Simplified"), reverse: false) == sample {
            source = "zh-Hans"
        } else if let probable, probable.value > threshold || !sample.allSatisfy(\.isASCII) {
            source = probable.key.rawValue
        } else {
            source = "en"
        }
        let target = source.hasPrefix("zh") ? "en" : (source == "en" || chinese ? "zh-Hans" : "en")
        return TranslationPair(from: source, to: target)
    }

    var title: String { Self.name(from) + " → " + Self.name(to) }

    func menu(_ change: @escaping (TranslationPair) -> Void) -> NSMenu {
        let menu = NSMenu()
        let source = NSMenuItem(title: tr("image.from", TranslationPair.name(from)), action: nil, keyEquivalent: "")
        let sources = NSMenu()
        for code in TranslationPair.choices {
            sources.command(TranslationPair.name(code), checked: code == from) {
                change(TranslationPair(from: code, to: code == self.to ? self.from : self.to))
            }
        }
        source.submenu = sources
        menu.addItem(source)
        menu.divider()
        for code in TranslationPair.choices where code != from {
            menu.command(TranslationPair.name(code), checked: code == to) {
                change(TranslationPair(from: self.from, to: code))
            }
        }
        return menu
    }

    private static func name(_ code: String) -> String {
        let locale = Locale(identifier: Localization.isChinese ? "zh-Hans" : "en")
        return locale.localizedString(forIdentifier: code) ?? code
    }
}

// 翻译视图只属于当前一次选区，不保存识别文本或翻译会话。
struct TranslationEngine {
    typealias Completion = (Result<[String], Error>) -> Void
    let makeView: (TranslationPair, [String], @escaping Completion) -> NSView

    static var system: TranslationEngine? {
        #if canImport(Translation) && compiler(>=6.0)
        if #available(macOS 15.0, *) {
            return TranslationEngine { pair, strings, done in
                NSHostingView(rootView: SystemTranslationTask(pair: pair, strings: strings, done: done))
            }
        }
        #endif
        return nil
    }
}

#if canImport(Translation) && compiler(>=6.0)
@available(macOS 15.0, *)
private struct SystemTranslationTask: View {
    let pair: TranslationPair
    let strings: [String]
    let done: TranslationEngine.Completion

    var body: some View {
        Color.clear.translationTask(source: Locale.Language(identifier: pair.from),
                                    target: Locale.Language(identifier: pair.to)) { session in
            do {
                var output = [String](repeating: "", count: strings.count)
                // 长截图分批提交。用段落编号定位，避免乱序或重复文案落到别处。
                for start in stride(from: 0, to: strings.count, by: 48) {
                    try Task.checkCancellation()
                    let requests = (start..<min(start+48,strings.count)).map { index in
                        TranslationSession.Request(sourceText: strings[index], clientIdentifier: String(index))
                    }
                    for response in try await session.translations(from: requests) {
                        guard let id = response.clientIdentifier, let i = Int(id), output.indices.contains(i)
                        else { throw ShotError.recognition }
                        output[i] = response.targetText
                    }
                }
                guard !output.contains(where: { $0.isEmpty }) else { throw ShotError.recognition }
                if !Task.isCancelled { done(.success(output)) }
            } catch {
                if !Task.isCancelled { done(.failure(error)) }
            }
        }
    }
}
#endif
