import AppKit
import UniformTypeIdentifiers

@MainActor
enum RecordingSave {
    static func present(_ file: RecordingFile, interrupted: Bool, completion: @escaping () -> Void) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.canCreateDirectories = true
        panel.title = tr("record.save")
        if interrupted { panel.message = tr("record.interrupted") }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        panel.nameFieldStringValue = tr("record.name") + " " + stamp.string(from: Date()) + ".mp4"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, let destination = panel.url else {
                let alert = NSAlert()
                alert.messageText = tr("record.confirm")
                alert.addButton(withTitle: tr("record.keep"))
                alert.addButton(withTitle: tr("record.discard")).hasDestructiveAction = true
                if alert.runModal() == .alertSecondButtonReturn { completion() }
                else { present(file, interrupted: interrupted, completion: completion) }
                return
            }
            Task { @MainActor in
                do {
                    try await Task.detached(priority: .userInitiated) { try file.save(to: destination) }.value
                    completion()
                } catch {
                    let alert = NSAlert()
                    alert.messageText = tr("record.saveFailed")
                    alert.informativeText = error.localizedDescription
                    alert.addButton(withTitle: tr("record.retry"))
                    alert.runModal()
                    present(file, interrupted: interrupted, completion: completion)
                }
            }
        }
    }
}
