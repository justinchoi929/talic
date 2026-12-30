import Foundation
import ImageIO

enum Picture {
    struct Info {
        let width: Int
        let height: Int
        let format: String
        let thumbnail: Data
        let preview: Data?
    }

    static func scaled(_ data: Data, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return scaled(source, maxPixels: maxPixels)
    }

    static func fullImage(_ data: Data) -> CGImage? {
        guard let (source, width, height) = open(data) else { return nil }
        return scaled(source, maxPixels: max(width, height))
    }

    // 历史图片和新复制的图片在解码前按相同的字节与像素上限检查。
    private static func open(_ data: Data) -> (CGImageSource, Int, Int)? {
        guard data.count <= ClipBody.maxItemBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 100_000_000 / h else { return nil }
        let swapped = (props[kCGImagePropertyOrientation] as? Int ?? 1) > 4
        return swapped ? (source, h, w) : (source, w, h)
    }

    private static func scaled(_ source: CGImageSource, maxPixels: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func prepare(_ data: Data) -> Info? {
        guard let (source, width, height) = open(data) else { return nil }
        // 大图只缩放一次。日常预览读中等尺寸的图，放大和复制仍然用原件。
        let large = data.count > 2 * 1024 * 1024 && max(width, height) > 940
        guard let image = scaled(source, maxPixels: large ? 940 : 120) else { return nil }
        let medium = large ? encode(image, jpeg: isOpaque(image)) : nil
        guard let icon = large ? resize(image, maxSide: 120) : image, let thumb = encodePNG(icon) else { return nil }
        let type = CGImageSourceGetType(source) as String? ?? ""
        let format = type.split(separator: ".").last?.uppercased() ?? ""
        return Info(width: width, height: height, format: format, thumbnail: thumb, preview: medium)
    }

    private static func resize(_ image: CGImage, maxSide: Int) -> CGImage? {
        let scale = Double(maxSide) / Double(max(image.width, image.height))
        let w = max(1, Int(Double(image.width) * scale))
        let h = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()
    }

    // 一些截图带有全不透明的 Alpha 通道。只在确实不透明时使用较小的 JPEG 预览。
    private static func isOpaque(_ image: CGImage) -> Bool {
        let first: Bool
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return true
        case .first, .premultipliedFirst: first = true
        case .last, .premultipliedLast: first = false
        default: return false
        }
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32,
              let bytes = image.dataProvider?.data, let buffer = CFDataGetBytePtr(bytes),
              CFDataGetLength(bytes) >= image.bytesPerRow * image.height else { return false }
        let offset = first == image.bitmapInfo.contains(.byteOrder32Little) ? 3 : 0
        for row in 0..<image.height {
            let alpha = buffer + row * image.bytesPerRow + offset
            for x in 0..<image.width where alpha[x*4] != 255 { return false }
        }
        return true
    }

    static func encodePNG(_ image: CGImage) -> Data? { encode(image, jpeg: false) }

    private static func encode(_ image: CGImage, jpeg: Bool) -> Data? {
        let bytes = NSMutableData()
        let type = jpeg ? "public.jpeg" : "public.png"
        guard let destination = CGImageDestinationCreateWithData(bytes, type as CFString, 1, nil) else { return nil }
        let options = jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary : nil
        CGImageDestinationAddImage(destination, image, options)
        return CGImageDestinationFinalize(destination) ? bytes as Data : nil
    }
}
