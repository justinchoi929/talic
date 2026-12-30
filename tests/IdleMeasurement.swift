import AppKit
import Carbon.HIToolbox

private func cpuSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec)/1_000_000 }
    return seconds(usage.ru_utime) + seconds(usage.ru_stime)
}

private func memoryMiB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

// 使用真实的菜单栏入口、计时器与空库。数据只在临时目录和独立命名的粘贴板中流转。
func measureIdle() throws {
    let suite = "com.lineknit.Talic.MeasureIdle.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    let prefs = Preferences(defaults)
    prefs.enabled = true
    prefs.didOfferPasteAccess = true
    prefs.shortcut = Shortcut(key: 31, flags: UInt32(cmdKey | optionKey | controlKey | shiftKey))
    let board = NSPasteboard.withUniqueName()
    let database = try Library(file: scratch.appendingPathComponent("idle.sqlite3"))
    let controller = App(prefs: prefs, library: database, board: board)
    app.delegate = controller
    var start = 0.0
    var cpu = 0.0
    func begin() {
        start = ProcessInfo.processInfo.systemUptime
        cpu = cpuSeconds()
    }
    func finish(_ title: String) {
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        let work = cpuSeconds() - cpu
        print(title, String(format: "%.1f s, CPU %.3f s (%.3f%%), physical footprint %.2f MiB",
                            elapsed, work, work/elapsed*100, memoryMiB()))
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { begin() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 23) { finish("活跃轮询") }
    DispatchQueue.main.asyncAfter(deadline: .now() + 33) { begin() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 53) {
        finish("空闲轮询")
        database.finish()
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: scratch)
        app.terminate(nil)
    }
    withExtendedLifetime(controller) { app.run() }
}
