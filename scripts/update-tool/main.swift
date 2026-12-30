import CryptoKit
import Foundation

// 只在本地生成或校验更新包，不上传文件或创建 Git 标签。
func fail(_ message: String) -> Never {
    fputs(message + "\n", stderr)
    exit(1)
}

let args = CommandLine.arguments
guard args.count >= 3 else { fail("用法: UpdateTool create-key|public-key <文件> | check <应用> | sign <私钥> <应用> <目录>") }
if args[1] == "check" {
    guard let bundle = Bundle(path: args[2]), UpdateConfiguration.load(from: bundle) != nil else {
        fail("更新配置无效，请核对地址、公钥和构建号")
    }
    exit(0)
}
let path = URL(fileURLWithPath: args[2])
let files = FileManager.default
do {
    umask(0o077)
    if args[1] == "create-key" || (args[1] == "dev-key" && !files.fileExists(atPath: path.path)) {
        let key = Curve25519.Signing.PrivateKey()
        try key.rawRepresentation.write(to: path, options: .withoutOverwriting)
    }
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: UpdateConfiguration.read(path, limit: 32))
    let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
    if ["dev-key", "create-key", "public-key"].contains(args[1]) { print(publicKey); exit(0) }
    guard args[1] == "sign", args.count == 5 else { fail("缺少签名参数") }
    let url = URL(fileURLWithPath: args[3], isDirectory: true)
    let root = URL(fileURLWithPath: args[4], isDirectory: true)
    guard url.lastPathComponent == "Talic.app", let bundle = Bundle(url: url),
          let architecture = UpdateManifest.architecture(of: bundle),
          let config = UpdateConfiguration.load(from: bundle),
          config.key.rawRepresentation == key.publicKey.rawRepresentation else {
        fail("应用和签名密钥不匹配")
    }

    try files.createDirectory(at: root, withIntermediateDirectories: true)
    let temporary = root.appendingPathComponent(UUID().uuidString + ".zip")
    defer { try? files.removeItem(at: temporary) }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    task.arguments = ["-c", "-k", "--norsrc", "--noextattr", "--keepParent", url.path, temporary.path]
    try task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw UpdateError.invalid }
    let bytes = try UpdateConfiguration.read(temporary, limit: UpdateManifest.limit)
    let manifest = UpdateManifest(identifier: config.identifier, version: config.version, build: config.build,
                                  architecture: architecture, size: bytes.count,
                                  sha256: Data(SHA256.hash(data: bytes)))
    let signed = SignedUpdate(manifest: manifest, signature: try key.signature(for: manifest.signingData()))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let json = try encoder.encode(signed)
    try bytes.write(to: root.appendingPathComponent(manifest.fileName), options: .withoutOverwriting)
    try json.write(to: root.appendingPathComponent("latest.json"), options: .atomic)
} catch { fail("本地更新工具失败：" + error.localizedDescription) }
