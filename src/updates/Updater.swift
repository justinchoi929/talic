import Foundation

// 面板关闭后下载可继续。只在打开历史时检查，后台不轮询更新。
final class Updater {
    enum Phase: Equatable {
        case idle, checking, current, available, downloading(Int), verifying, ready, installing
        case failed(UpdateError)
    }

    private let config: UpdateConfiguration?
    private let network: URLSessionConfiguration?
    private var transfer: UpdateTransfer?
    private var offer: SignedUpdate?
    private var nextCheck: TimeInterval = 0
    var hasUpdate: Bool { offer != nil }
    private(set) var phase: Phase = .idle { didSet { onChange?() } }
    var onChange: (() -> Void)?
    var onRestart: (() -> Void)?

    init(config: UpdateConfiguration? = .load(), network: URLSessionConfiguration? = nil) {
        self.config = config
        self.network = network
        guard let config else { return }
        if FileManager.default.fileExists(atPath: config.failure.path) {
            try? FileManager.default.removeItem(at: config.failure)
            phase = .failed(.rollback)
        } else if FileManager.default.fileExists(atPath: config.pending.path) {
            phase = .verifying
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let saved = try? config.readPending().signed
                if saved == nil { try? FileManager.default.removeItem(at: config.pending) }
                DispatchQueue.main.async { [weak self] in
                    self?.offer = saved
                    self?.phase = saved == nil ? .idle : .ready
                }
            }
        }
    }

    deinit { transfer?.cancel() }

    var caption: String {
        let name = offer?.manifest.version.map { "Talic " + $0 } ?? tr("update.dev")
        switch phase {
        case .checking: return tr("update.checking")
        case .available:
            let size = ByteCountFormatter.string(fromByteCount: Int64(offer?.manifest.size ?? 0), countStyle: .file)
            return tr("update.download", name, size)
        case .downloading(let percent): return tr("update.progress", percent)
        case .verifying: return tr("update.verifying")
        case .ready: return tr("update.restart", name)
        case .installing: return tr("update.installing")
        case .failed(let error): return hasUpdate ? tr("update.retry", error.localizedDescription) : error.localizedDescription
        default: return ""
        }
    }

    func checkIfNeeded(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let config, now >= nextCheck else { return }
        switch phase {
        case .idle, .current, .available: break
        case .failed where !hasUpdate: break
        default: return
        }
        // 快速开关不重复查目录。在线清单每六小时至多自动请求一次。
        nextCheck = now + (config.feed.isFileURL ? 60 : 6 * 3600)
        check()
    }

    func perform() {
        switch phase {
        case .available: download()
        case .downloading:
            transfer?.cancel()
            transfer = nil
            phase = .available
        case .ready: install()
        case .failed(.network) where hasUpdate: download()
        case .failed(.restart), .failed(.location): install()
        case .failed: check()
        case .idle, .current, .checking, .verifying, .installing: break
        }
    }

    private func check() {
        guard let config else { phase = .failed(.configuration); return }
        phase = .checking
        let request = UpdateTransfer(limit: SignedUpdate.limit, progress: { _ in }) { [weak self] result in
            guard let self else { return }
            self.transfer = nil
            do {
                let data = try result.get()
                guard let signed = try? JSONDecoder().decode(SignedUpdate.self, from: data) else { throw UpdateError.invalid }
                guard try config.verify(signed) else { self.offer = nil; self.phase = .current; return }
                self.offer = signed
                self.phase = .available
            } catch let error as CocoaError where config.feed.isFileURL && error.code == .fileReadNoSuchFile {
                self.offer = nil
                self.phase = .current
            } catch {
                self.phase = .failed(error as? UpdateError ?? .network)
            }
        }
        transfer = request
        request.start(config.feed, configuration: network)
    }

    private func download() {
        guard let config, let offer else { return }
        let url = config.feed.deletingLastPathComponent().appendingPathComponent(offer.manifest.fileName)
        phase = .downloading(0)
        let request = UpdateTransfer(limit: offer.manifest.size, progress: { [weak self] percent in
            self?.phase = .downloading(percent)
        }) { [weak self] result in
            guard let self else { return }
            self.transfer = nil
            switch result {
            case .failure(let error): self.phase = .failed(error as? UpdateError ?? .network)
            case .success(let bytes):
                self.phase = .verifying
                self.work({
                    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
                    let package = UpdateConfiguration.Package(signed: offer, archive: bytes)
                    let app = try UpdateInstaller.prepare(package, in: folder, config: config)
                    defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
                    try config.save(offer, archive: bytes)
                }, then: { [weak self] in self?.phase = .ready })
            }
        }
        transfer = request
        request.start(url, configuration: network)
    }

    private func install() {
        guard let config, let offer, let onRestart else { return }
        phase = .installing
        work({
            guard try config.readPending().signed == offer else { throw UpdateError.invalid }
            try UpdateInstaller.start(offer)
        }, then: onRestart)
    }

    private func work(_ action: @escaping () throws -> Void, then: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try action()
                DispatchQueue.main.async { then() }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.phase = .failed(error as? UpdateError ?? .invalid)
                }
            }
        }
    }
}
