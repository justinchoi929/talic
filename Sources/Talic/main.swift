import AppKit

if CommandLine.arguments.dropFirst().first == UpdateInstaller.argument {
    UpdateInstaller.runHelper()
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
do {
    let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true).appendingPathComponent("Talic", isDirectory: true)
    let library = try Library(file: directory.appendingPathComponent("History.sqlite3"))
    let controller = App(prefs: Preferences(), library: library, board: NSPasteboard.general)
    app.delegate = controller
    withExtendedLifetime(controller) { app.run() }
} catch {
    let alert = NSAlert()
    alert.messageText = tr("error.history")
    alert.informativeText = error.localizedDescription
    alert.runModal()
}
