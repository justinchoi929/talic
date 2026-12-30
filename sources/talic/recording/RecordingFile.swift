import Foundation

// 保存面板关闭前只写入本次录制独占的临时目录。另存失败仍可重试。
final class RecordingFile {
    let url: URL
    private let folder: URL

    init(root: URL = FileManager.default.temporaryDirectory) throws {
        folder = root.appendingPathComponent("Talic-recording-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        url = folder.appendingPathComponent("Recording.mp4")
    }

    func save(to destination: URL) throws {
        let files = FileManager.default
        let directory = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                      appropriateFor: destination, create: true)
        defer { try? files.removeItem(at: directory) }
        let staged = directory.appendingPathComponent(destination.lastPathComponent)
        // 同一卷只需创建硬链接，跨卷才复制。完成后再替换用户确认过的目标。
        do { try files.linkItem(at: url, to: staged) }
        catch { try files.copyItem(at: url, to: staged) }
        if files.fileExists(atPath: destination.path) {
            _ = try files.replaceItemAt(destination, withItemAt: staged)
        } else {
            try files.moveItem(at: staged, to: destination)
        }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }
}
