import CryptoKit
import Foundation

enum UpdateError: String, LocalizedError {
    case configuration = "update.configuration"
    case network = "update.network"
    case invalid = "update.invalid"
    case incompatible = "update.incompatible"
    case storage = "update.storage"
    case location = "update.location"
    case restart = "update.startFailed"
    case rollback = "update.rollback"

    var errorDescription: String? { tr(rawValue) }
}

// 下载文件名由本地规则决定，清单不提供可执行路径或命令。
struct UpdateManifest: Codable, Equatable {
    let identifier: String
    let version: String?
    let build: Int
    let architecture: String
    let size: Int
    let sha256: Data

    static let limit = 32 * 1024 * 1024
    #if arch(arm64)
    static let localArch = "arm64"
    #else
    static let localArch = "x86_64"
    #endif

    static func architecture(of bundle: Bundle) -> String? {
        guard let slices = bundle.executableArchitectures else { return nil }
        let arm = slices.contains(NSNumber(value: NSBundleExecutableArchitectureARM64))
        let intel = slices.contains(NSNumber(value: NSBundleExecutableArchitectureX86_64))
        if arm && intel { return "universal" }
        if arm { return "arm64" }
        if intel { return "x86_64" }
        return nil
    }

    static func validVersion(_ value: String) -> Bool {
        let parts = value.components(separatedBy: ".")
        return (1...3).contains(parts.count) && parts.allSatisfy {
            (1...8).contains($0.utf8.count) && $0.utf8.allSatisfy { (48...57).contains($0) }
        }
    }

    var fileName: String {
        guard architecture == "universal" else { return "Talic-\(build)-\(architecture).zip" }
        guard let version, Self.validVersion(version) else { return "Talic.zip" }
        return "Talic-\(version).zip"
    }

    func signingData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    func validate(_ bytes: Data) throws {
        guard bytes.count == size, Data(SHA256.hash(data: bytes)) == sha256 else { throw UpdateError.invalid }
    }
}

struct SignedUpdate: Codable, Equatable {
    let manifest: UpdateManifest
    let signature: Data
    static let limit = 16 * 1024
}

struct UpdateConfiguration {
    let identifier: String
    let version: String?
    let build: Int
    let key: Curve25519.Signing.PublicKey
    let feed: URL
    let cache: URL

    static func load(from bundle: Bundle = .main) -> UpdateConfiguration? {
        guard let info = bundle.infoDictionary, let id = bundle.bundleIdentifier,
              let number = info["CFBundleVersion"] as? String, let build = Int(number), build > 0,
              let encoded = info["TalicUpdatePublicKey"] as? String, let bytes = Data(base64Encoded: encoded),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes) else { return nil }
        let development = info["TalicDevelopment"] as? Bool == true
        let directory = bundle.bundleURL.deletingLastPathComponent()
        let feed: URL
        if let address = info["TalicUpdateFeed"] as? String {
            guard let url = URL(string: address), allowed(url), url.query == nil, url.fragment == nil else { return nil }
            feed = url
        } else if development {
            feed = directory.appendingPathComponent("Updates/latest.json")
        } else {
            return nil
        }
        let cache: URL
        if development {
            cache = directory.appendingPathComponent(".talic-cache", isDirectory: true)
        } else {
            guard let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
            cache = root.appendingPathComponent(id).appendingPathComponent("Updates", isDirectory: true)
        }
        return UpdateConfiguration(identifier: id, version: info["CFBundleShortVersionString"] as? String,
                                   build: build, key: key, feed: feed, cache: cache)
    }

    static func allowed(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    func verify(_ signed: SignedUpdate) throws -> Bool {
        let m = signed.manifest
        guard try key.isValidSignature(signed.signature, for: m.signingData()),
              m.build > 0, (1...UpdateManifest.limit).contains(m.size), m.sha256.count == 32 else {
            throw UpdateError.invalid
        }
        guard m.identifier == identifier,
              m.architecture == UpdateManifest.localArch || m.architecture == "universal" else {
            throw UpdateError.incompatible
        }
        if let next = m.version, !UpdateManifest.validVersion(next) { throw UpdateError.invalid }
        if let version {
            guard let next = m.version, next.compare(version, options: .numeric) != .orderedAscending else { return false }
        }
        return m.build > build
    }

    var pending: URL { cache.appendingPathComponent("pending.plist") }
    var failure: URL { cache.appendingPathComponent("failed") }

    // 把清单和完整压缩包作为一个文件原子写入。未完成的下载无法变成待安装更新。
    struct Package: Codable {
        let signed: SignedUpdate
        let archive: Data
    }

    func save(_ signed: SignedUpdate, archive: Data) throws {
        guard try verify(signed) else { throw UpdateError.invalid }
        try signed.manifest.validate(archive)
        do {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let data = try encoder.encode(Package(signed: signed, archive: archive))
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try data.write(to: pending, options: .atomic)
        } catch { throw UpdateError.storage }
    }

    func readPending() throws -> Package {
        let bytes = try Self.read(pending, limit: UpdateManifest.limit + 65536)
        guard let package = try? PropertyListDecoder().decode(Package.self, from: bytes),
              try verify(package.signed) else { throw UpdateError.invalid }
        try package.signed.manifest.validate(package.archive)
        return package
    }

    static func read(_ url: URL, limit: Int) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false,
              let size = values.fileSize, (1...limit).contains(size) else { throw UpdateError.invalid }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: limit + 1), data.count == size else { throw UpdateError.invalid }
        return data
    }
}
