import Foundation
import CryptoKit

// 从上一构建的角度运行实际更新器。只解压和校验，不启动应用或写入用户缓存。
func verify(_ directory: URL, version: String, build: Int, feed: URL) throws {
    let publicKey = try String(contentsOfFile: "resources/UpdatePublicKey.txt", encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard let raw = Data(base64Encoded: publicKey) else { throw UpdateError.configuration }
    let key = try Curve25519.Signing.PublicKey(rawRepresentation: raw)
    let data = try UpdateConfiguration.read(directory.appendingPathComponent("latest.json"), limit: SignedUpdate.limit)
    let signed = try JSONDecoder().decode(SignedUpdate.self, from: data)
    let manifest = signed.manifest
    guard build > 0, manifest.build == build, manifest.version == version,
          manifest.architecture == "universal", manifest.fileName == "Talic-\(version).zip" else {
        throw UpdateError.incompatible
    }
    let archive = try UpdateConfiguration.read(directory.appendingPathComponent(manifest.fileName), limit: UpdateManifest.limit)
    let files = FileManager.default
    let root = files.temporaryDirectory.resolvingSymlinksInPath()
    let prior = UpdateConfiguration(identifier: "com.lineknit.Talic", version: nil, build: build - 1,
                                    key: key, feed: feed, cache: root)
    let app = try UpdateInstaller.prepare(.init(signed: signed, archive: archive), in: root, config: prior)
    defer { try? files.removeItem(at: app.deletingLastPathComponent()) }
    guard let bundle = Bundle(url: app), let config = UpdateConfiguration.load(from: bundle),
          config.feed == feed, bundle.infoDictionary?["TalicDevelopment"] == nil,
          bundle.infoDictionary?["LSMinimumSystemVersion"] as? String == "13.0",
          Set(bundle.localizations).isSuperset(of: ["en", "zh-Hans"]),
          try !config.verify(signed) else { throw UpdateError.invalid }
}

let arguments = CommandLine.arguments
guard arguments.count == 5, let build = Int(arguments[3]), let url = URL(string: arguments[4]) else {
    fputs("用法: VerifyRelease <目录> <版本号> <构建号> <更新地址>\n", stderr)
    exit(2)
}
do {
    try verify(URL(fileURLWithPath: arguments[1], isDirectory: true), version: arguments[2], build: build, feed: url)
    print("✓ macOS 通用包、应用签名、中英文资源、更新源、清单签名和完整性检查通过")
} catch {
    fputs("发布包验证失败：\(error.localizedDescription)\n", stderr)
    exit(1)
}
