import AppKit
import Security

// 用同一个程序的短生命周期子进程更新自己。它只接受自己的父进程，不接收安装路径。
enum UpdateInstaller {
    static let argument = "--talic-apply-update"

    static func start(_ signed: SignedUpdate) throws {
        guard let executable = Bundle.main.executableURL else { throw UpdateError.restart }
        let process = Process()
        process.executableURL = executable
        process.arguments = [argument, String(getpid()), signed.signature.base64EncodedString()]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let file = output.fileHandleForReading
        defer { try? file.close() }
        var event = pollfd(fd: file.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&event, 1, 30000) > 0 else {
            if process.isRunning { process.terminate() }
            throw UpdateError.restart
        }
        let result = String(decoding: file.availableData, as: UTF8.self)
        if result != "ready" { throw UpdateError(rawValue: result) ?? .restart }
    }

    static func runHelper() -> Never {
        let args = CommandLine.arguments
        let app = Bundle.main.bundleURL
        let parent = getppid()
        guard args.count == 4, args[1] == argument, args[2] == String(parent),
              parent > 1, NSRunningApplication(processIdentifier: parent)?.executableURL == Bundle.main.executableURL,
              let config = UpdateConfiguration.load() else { exit(1) }
        do {
            let package = try config.readPending()
            guard package.signed.signature.base64EncodedString() == args[3] else { throw UpdateError.invalid }
            let folder = app.deletingLastPathComponent()
            guard app.pathExtension == "app", app.resolvingSymlinksInPath().path == app.standardizedFileURL.path,
                  let currentID = fileID(app),
                  FileManager.default.isWritableFile(atPath: folder.path),
                  FileManager.default.isWritableFile(atPath: app.path) else { throw UpdateError.location }
            let staged = try prepare(package, in: folder, config: config)
            var removeStage = true
            defer { if removeStage { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) } }

            // 确认校验、解压和权限检查均通过，再允许主程序结束记录并退出。
            try FileHandle.standardOutput.write(contentsOf: Data("ready".utf8))
            try? FileHandle.standardOutput.close()
            if wait(30, until: { getppid() != parent }) {
                removeStage = replace(app, with: staged, config: config, expectedID: currentID) != .uncertain
            }
        } catch {
            let failure = (error as? UpdateError) ?? .restart
            try? FileHandle.standardOutput.write(contentsOf: Data(failure.rawValue.utf8))
            exit(1)
        }
        exit(0)
    }

    static func prepare(_ package: UpdateConfiguration.Package, in folder: URL,
                        config: UpdateConfiguration) throws -> URL {
        guard try config.verify(package.signed) else { throw UpdateError.invalid }
        try package.signed.manifest.validate(package.archive)
        let files = FileManager.default
        let directory = folder.appendingPathComponent(".talic-stage-\(UUID().uuidString)", isDirectory: true)
        let archive = directory.appendingPathComponent("archive.zip")
        let staged = directory.appendingPathComponent("Talic.app", isDirectory: true)
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
        } catch { throw UpdateError.location }
        do {
            try package.archive.write(to: archive, options: .withoutOverwriting)
            guard run("/usr/bin/ditto", ["-x", "-k", archive.path, directory.path]) else { throw UpdateError.invalid }
            try files.removeItem(at: archive)
            try validate(staged, manifest: package.signed.manifest, config: config)
            return staged
        } catch {
            try? files.removeItem(at: directory)
            throw (error as? UpdateError) ?? .storage
        }
    }

    private static func validate(_ app: URL, manifest: UpdateManifest, config: UpdateConfiguration) throws {
        let binary = app.appendingPathComponent("Contents/MacOS/Talic")
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures)
        guard binary.resolvingSymlinksInPath().path == binary.path,
              FileManager.default.isExecutableFile(atPath: binary.path),
              SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess,
              let code, SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess,
              let bundle = Bundle(url: app), bundle.executableURL?.path == binary.path,
              let candidate = UpdateConfiguration.load(from: bundle),
              candidate.identifier == config.identifier, candidate.build == manifest.build,
              candidate.version == manifest.version, candidate.key.rawRepresentation == config.key.rawRepresentation
        else { throw UpdateError.invalid }
        guard UpdateManifest.architecture(of: bundle) == manifest.architecture else {
            throw UpdateError.incompatible
        }
        if let required = bundle.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String {
            let components = required.split(separator: ".").compactMap { Int($0) } + [0, 0, 0]
            let os = OperatingSystemVersion(majorVersion: components[0], minorVersion: components[1],
                                            patchVersion: components[2])
            guard ProcessInfo.processInfo.isOperatingSystemAtLeast(os) else { throw UpdateError.incompatible }
        }
    }

    private static func fileID(_ url: URL) -> NSNumber? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? NSNumber
    }

    // 启动回调能区分启动缓慢和直接退出，避免失败后空等超时。
    private static func open(_ app: URL) -> Bool {
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.createsNewApplicationInstance = true
        options.addsToRecentItems = false
        options.promptsUserIfNeeded = false
        var completed = false
        var process: NSRunningApplication?
        NSWorkspace.shared.openApplication(at: app, configuration: options) { application, _ in
            DispatchQueue.main.async {
                process = application
                completed = true
            }
        }
        guard wait(12, until: { completed }), let process, process.bundleURL?.path == app.path else { return false }
        _ = wait(12) { process.isTerminated || process.isFinishedLaunching }
        return !process.isTerminated && process.isFinishedLaunching
    }

    private enum Outcome { case installed, restored, uncertain }

    private static func replace(_ app: URL, with staged: URL, config: UpdateConfiguration, expectedID: NSNumber) -> Outcome {
        func running() -> NSRunningApplication? {
            NSRunningApplication.runningApplications(withBundleIdentifier: config.identifier).first {
                $0.processIdentifier != getpid() && !$0.isTerminated && $0.bundleURL?.path == app.path
            }
        }
        func swap() -> Bool { renamex_np(app.path, staged.path, UInt32(RENAME_SWAP)) == 0 }
        // 父进程退出后 AppKit 的实例列表可能晚一轮才刷新。换包前仍须确认实例已清空且路径未变。
        guard wait(2, until: { running() == nil }), fileID(app) == expectedID else { return .restored }
        guard let candidateID = fileID(staged), swap() else {
            _ = open(app)
            return .restored
        }
        if open(app) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
            if running()?.isFinishedLaunching == true {
                try? FileManager.default.removeItem(at: config.pending)
                return .installed
            }
        }
        // 尚在启动时保留旧副本。绝不强行终止一个仍在工作的进程。
        guard running() == nil, fileID(app) == candidateID, swap() else { return .uncertain }
        try? FileManager.default.removeItem(at: config.pending)
        try? Data().write(to: config.failure, options: .atomic)
        _ = open(app)
        return .restored
    }

    private static func wait(_ seconds: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while !condition() && ProcessInfo.processInfo.systemUptime < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        return condition()
    }

    private static func run(_ executable: String, _ arguments: [String]) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }
}
