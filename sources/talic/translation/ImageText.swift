import CoreGraphics
import Vision

// Vision 的原点在左下角。这里只记录已经裁切、标注过的图像中的像素坐标。
struct ImageLine {
    let value: String
    let rect: CGRect

    static func read(_ image: CGImage) throws -> [ImageLine] {
        let request = ShotReader.request()
        request.automaticallyDetectsLanguage = true
        let available = try request.supportedRecognitionLanguages()
        request.recognitionLanguages += available.filter { !request.recognitionLanguages.contains($0) }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        // 长图分段识别，重叠部分按行中心归属，避免一行被切开或出现两次。
        let step = image.height > 4096 ? 3072 : image.height
        var lines = [ImageLine]()
        for start in stride(from: 0, to: image.height, by: step) {
            try Task.checkCancellation()
            let top = max(0, start - 160), bottom = min(start + step + 160, image.height)
            let region = CGRect(x: 0, y: top, width: image.width, height: bottom-top)
            guard let tile = image.cropping(to: region) else { throw ShotError.recognition }
            try VNImageRequestHandler(cgImage: tile, options: [:]).perform([request])
            for result in request.results ?? [] {
                guard let candidate = result.topCandidates(1).first else { continue }
                let box = result.boundingBox
                let frame = CGRect(x: box.minX * width, y: region.minY + (1-box.maxY) * region.height,
                                   width: box.width * width, height: box.height * region.height)
                    .integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
                guard frame.height >= 4, frame.width >= 3,
                      frame.midY >= CGFloat(start), frame.midY < CGFloat(start+step) else { continue }
                let value = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty else { continue }
                lines.append(ImageLine(value: value, rect: frame))
            }
        }
        return lines
    }

    var translatable: Bool {
        guard value.rangeOfCharacter(from: .letters) != nil else { return false }
        // 保留链接、邮件地址、文件路径和颜色值，避免把地址当作自然语言翻译。
        if value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil {
            if value.contains("://") || value.hasPrefix("www.") || value.hasPrefix("/") || value.hasPrefix("~/")
                || (value.contains("@") && value.contains(".")) { return false }
            if value.first == "#", value.dropFirst().allSatisfy(\.isHexDigit) { return false }
        }
        return true
    }
}

struct ImageParagraph {
    var lines: [ImageLine]

    var value: String {
        var result = ""
        for line in lines {
            if !result.isEmpty, let last = result.last, let first = line.value.first, last.isASCII || first.isASCII {
                result += " "
            }
            result += line.value
        }
        return result
    }

    static func group(_ lines: [ImageLine]) -> [ImageParagraph] {
        var blocks = [ImageParagraph]()
        for line in lines where line.translatable {
            // 只合并左侧对齐、字号相近的连续正文，标题、菜单和并排两列保持各自位置。
            if let index = blocks.indices.last, let last = blocks[index].lines.last,
               blocks[index].lines.count < 8, flows(last, into: line) {
                blocks[index].lines.append(line)
            } else {
                blocks.append(ImageParagraph(lines: [line]))
            }
        }
        return blocks
    }

    private static func flows(_ first: ImageLine, into second: ImageLine) -> Bool {
        let a = first.rect, b = second.rect
        let h = min(a.height,b.height), gap = b.minY - a.maxY
        guard max(a.height,b.height) < h*1.32, gap >= -h*0.12, gap < h*0.65,
              abs(a.minX-b.minX) < h*0.7, a.width > h*10, a.width > b.width*0.76,
              let end = first.value.last, !"。！？：；.!?:;".contains(end) else { return false }
        return true
    }
}
