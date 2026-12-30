import Foundation

// 长文的常见命中（标题、来源和开头）直接走短索引。余下的查询先做廉价的排除，
// 位图只能判定「一定不存在」。所有通过的候选都要再用原始检索条件精确匹配。
enum LargeTextIndex {
    static let threshold = 64 * 1024
    private static let byteCount = 16 * 1024

    // 为连续 1、2、3 个 UTF-8 字节生成相同的位号。乘法散列将相近的字节组分散。
    @inline(__always) private static func bit(_ bytes: UInt32) -> Int {
        Int((bytes &* 2_654_435_761) >> 15)
    }

    static func make(_ text: String) -> Data {
        // Foundation 折叠大小写后可能返回 UTF-16 字符串。一次性转换，避免逐字节桥接。
        let contiguous = Data(text.utf8)
        var result = Data(count: byteCount)
        result.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            let bits = raw.bindMemory(to: UInt8.self)
            contiguous.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                var sequence: UInt32 = 0
                for byte in bytes {
                    sequence = ((sequence << 8) | UInt32(byte)) & 0xFFFFFF
                    let a = bit(UInt32(byte))
                    let b = bit(sequence & 0xFFFF)
                    let c = bit(sequence)
                    bits[a >> 3] |= 1 << (a & 7)
                    bits[b >> 3] |= 1 << (b & 7)
                    bits[c >> 3] |= 1 << (c & 7)
                }
            }
        }
        return result
    }

    static func requiredBits(_ terms: [String]) -> [Int] {
        terms.flatMap { term in
            var sequence: UInt32 = 0
            return term.utf8.map {
                sequence = ((sequence << 8) | UInt32($0)) & 0xFFFFFF
                return bit(sequence)
            }
        }
    }

    static func allows(_ bits: Data, required: [Int]) -> Bool {
        guard bits.count == byteCount else { return true }
        return required.allSatisfy { (bits[$0 >> 3] & (1 << ($0 & 7))) != 0 }
    }
}
