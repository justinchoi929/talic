import AppKit

// 真正启动两次应用和安装子进程。测试副本拥有独立标识，不初始化生产数据库或系统粘贴板。
if CommandLine.arguments.dropFirst().first == UpdateInstaller.argument { UpdateInstaller.runHelper() }
let config = UpdateConfiguration.load()!
guard config.identifier.hasPrefix("com.lineknit.Talic.Check.") else { exit(2) }
let folder = Bundle.main.bundleURL.deletingLastPathComponent()
let scenario = folder.lastPathComponent

func record(_ name: String) {
    let url = folder.appendingPathComponent(name)
    try! Data("\(getpid())\n".utf8).write(to: url, options: .atomic)
}

if config.build == 2 && scenario == "rollback" { record("new-started"); exit(1) }

final class Fixture: NSObject, NSApplicationDelegate {
    let updater = Updater(config: config)
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) {
            record("timeout")
            NSApp.terminate(nil)
        }
        if config.build == 2 {
            record("updated")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                record("finished")
                NSApp.terminate(nil)
            }
            return
        }
        if updater.phase == .failed(.rollback) {
            record("restored")
            NSApp.terminate(nil)
            return
        }
        updater.onChange = { [weak self] in
            DispatchQueue.main.async { self?.advance() }
        }
        updater.onRestart = {
            record("quitting")
            NSApp.terminate(nil)
        }
        advance()
    }

    func advance() {
        switch updater.phase {
        case .idle: updater.checkIfNeeded()
        case .available:
            record("offered")
            updater.perform()
        case .ready:
            let saved = folder.appendingPathComponent("downloaded")
            if scenario == "offline" && !FileManager.default.fileExists(atPath: saved.path) {
                record("downloaded")
                NSApp.terminate(nil)
                return
            }
            record("verified")
            if scenario == "changed" { try! Data("broken".utf8).write(to: config.pending) }
            updater.perform()
        case .failed(let error):
            record(error == .invalid ? "invalid" : error == .incompatible ? "incompatible" : "failed")
            try! updater.caption.write(to: folder.appendingPathComponent("error"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        default: break
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Fixture()
app.delegate = delegate
app.run()
