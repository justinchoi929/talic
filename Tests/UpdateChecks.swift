import AppKit
import CryptoKit

// 只在本次 URLSession 内拦截请求，不会访问外网。可停在半包，测试进度和取消。
private final class UpdateProtocol: URLProtocol {
    struct Reply {
        var body: Data
        var status = 200
        var hold = false
        var declared: Int?
    }
    static var reply = Reply(body: Data())
    static var received: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let reply = Self.reply
        Self.received.append(request)
        let length = reply.declared ?? reply.body.count
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Length": String(length)])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        if !reply.hold { client?.urlProtocolDidFinishLoading(self) }
    }
    override func stopLoading() {}
}

private func testArchive(key: Curve25519.Signing.PublicKey, identifier: String) throws -> Data {
    let bundle = scratch.appendingPathComponent("Talic.app")
    let binary = bundle.appendingPathComponent("Contents/MacOS/Talic")
    let files = FileManager.default
    try files.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
    try files.copyItem(at: Bundle.main.executableURL!, to: binary)
    let info: [String: Any] = [
        "CFBundleIdentifier": identifier, "CFBundlePackageType": "APPL", "CFBundleExecutable": "Talic",
        "CFBundleName": "Talic", "CFBundleVersion": "2", "TalicDevelopment": true,
        "TalicUpdatePublicKey": key.rawRepresentation.base64EncodedString()
    ]
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        .write(to: bundle.appendingPathComponent("Contents/Info.plist"))
    let zip = scratch.appendingPathComponent("update.zip")
    for command in [["/usr/bin/codesign", "--force", "--sign", "-", "--options", "runtime", bundle.path],
                    ["/usr/bin/ditto", "-c", "-k", "--keepParent", bundle.path, zip.path]] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: command[0])
        task.arguments = Array(command.dropFirst())
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw UpdateError.invalid }
    }
    return try Data(contentsOf: zip)
}

func testUpdates() throws {
    print("应用更新、下载进度、离线恢复、签名和重启前复核")
    let key = Curve25519.Signing.PrivateKey()
    let identifier = "com.lineknit.Talic.Check." + UUID().uuidString
    let cache = scratch.appendingPathComponent("pending-update")
    let url = URL(string: "https://updates.invalid/talic/latest.json")!
    let config = UpdateConfiguration(identifier: identifier, version: nil, build: 1, key: key.publicKey, feed: url, cache: cache)
    let archive = try testArchive(key: key.publicKey, identifier: identifier)
    let digest = Data(SHA256.hash(data: archive))
    func sign(_ build: Int, version: String? = nil, id: String? = nil, arch: String = UpdateManifest.localArch,
              count: Int? = nil) throws -> SignedUpdate {
        let manifest = UpdateManifest(identifier: id ?? identifier, version: version, build: build, architecture: arch,
                                      size: count ?? archive.count, sha256: digest)
        return try SignedUpdate(manifest: manifest, signature: key.signature(for: manifest.signingData()))
    }
    let signed = try sign(2)
    let json = try JSONEncoder().encode(signed)
    try check(config.verify(signed), "签名和构建号通过")
    let universal = try sign(2, arch: "universal")
    try check(config.verify(universal), "接受适用于两种芯片的通用包")
    check(universal.manifest.fileName == "Talic.zip", "无版本号的通用开发包保留原文件名")
    let release = try sign(2, version: "0.1.0", arch: "universal")
    try check(config.verify(release) && release.manifest.fileName == "Talic-0.1.0.zip", "通用发布包以版本命名")
    for version in ["../Talic", "1..0", "1.2.٣", "1.2.3.4", "1.2.000000000"] {
        let bad = try sign(2, version: version, arch: "universal")
        check((try? config.verify(bad)) == nil && bad.manifest.fileName == "Talic.zip", "无效版本不能进入下载路径")
    }
    check(signed.manifest.fileName == "Talic-2-\(UpdateManifest.localArch).zip", "兼容原来的开发包")
    let single = UpdateConfiguration.Package(signed: universal, archive: archive)
    do {
        let staged = try UpdateInstaller.prepare(single, in: scratch, config: config)
        defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
        check(false, "单架构应用不能当作通用包安装")
    } catch UpdateError.incompatible {
        check(true, "拒绝与通用版清单不符的单架构应用")
    }
    try check(!config.verify(sign(1)), "同构建不会重复更新")
    let stable = UpdateConfiguration(identifier: identifier, version: "3.10", build: 11, key: key.publicKey, feed: url, cache: cache)
    try check(!stable.verify(sign(12, version:"3.9")), "构建号变大也不能降级")
    try check(!stable.verify(sign(13)), "带版本号的应用不接受开发构建")
    try check(stable.verify(sign(12, version:"3.11")), "版本号按数值比较")
    let forged = SignedUpdate(manifest: try sign(3).manifest, signature: signed.signature)
    for bad in try [forged, sign(2,id:"org.other"), sign(2,arch:"unknown"), sign(2,count:0),
                    sign(2,count:UpdateManifest.limit+1), sign(2,version:"../Talic.app")] {
        check((try? config.verify(bad)) == nil, "拒绝错误签名或不适用的内容")
    }
    for address in ["http://updates.invalid/test", "file:///tmp/test", "https://user@updates.invalid/file"] {
        check(!UpdateConfiguration.allowed(URL(string: address)!), "拒绝不合规地址")
    }
    let transport = URLSessionConfiguration.ephemeral
    transport.protocolClasses = [UpdateProtocol.self]
    let model = Updater(config: config, network: transport)
    let defaults = UserDefaults(suiteName: identifier)!
    defer { defaults.removePersistentDomain(forName: identifier); UpdateProtocol.received.removeAll() }
    let library = try Library(file: nil)
    let board = NSPasteboard.withUniqueName()
    defer { library.finish(); board.releaseGlobally() }
    let browser = Browser(library: library, prefs: Preferences(defaults),
                          monitor: ClipboardMonitor(board: board), updater: model)
    let panel = browser.panel
    let view = browser.view
    let button = view.updateButton
    panel.alphaValue = 0
    panel.ignoresMouseEvents = true
    defer { browser.dismiss() }
    let files = FileManager.default
    let now = ProcessInfo.processInfo.systemUptime
    var next = now
    func checkLater(_ data: Data, size: Int? = nil) {
        next += 7 * 3600
        UpdateProtocol.reply = .init(body: data, declared: size)
        model.checkIfNeeded(now: next)
    }
    func tap(_ body: Data, hold: Bool = false, declared: Int? = nil) {
        UpdateProtocol.reply = .init(body: body, hold: hold, declared: declared)
        button.tap?()
    }
    func expect(_ phase: Updater.Phase, _ label: String) {
        check(waitFor({ model.phase == phase }, timeout: 4), label + "，实际 " + model.caption)
        browser.surface.layoutSubtreeIfNeeded()
    }

    browser.show(from: nil, welcomeOnly: true)
    check(UpdateProtocol.received.isEmpty && button.isHidden, "欢迎页不检查更新")
    UpdateProtocol.reply = .init(body: json, status: 503)
    browser.show(from: nil)
    check(button.isHidden, "检查中不占首页空间")
    expect(.failed(.network), "服务不可用时静默处理")
    check(button.isHidden, "没有有效更新时不产生错误图标")
    checkLater(try JSONEncoder().encode(forged))
    expect(.failed(.invalid), "签名无效不能触发下载")
    check(button.isHidden, "伪造清单不能显示图标")
    checkLater(json, size: SignedUpdate.limit + 1)
    expect(.failed(.invalid), "限制更新清单大小")
    checkLater(try JSONEncoder().encode(sign(1)))
    expect(.current, "已是最新版本")
    let calls = UpdateProtocol.received.count
    model.checkIfNeeded(now: next + 600)
    pump(0.03)
    check(UpdateProtocol.received.count == calls && button.isHidden, "反复打开不重复请求，当前版本没有图标")
    let fullWidth = view.search.frame.width
    let gear = view.preferences.frame
    checkLater(json)
    expect(.available, "发现更新后等待手动下载")
    check(!button.isHidden && button.toolTip?.hasPrefix(Localization.isChinese ? "下载更新" : "Download Update") == true &&
          !files.fileExists(atPath: config.pending.path), "空库仅显示下载图标，不提前下载")
    check(view.search.frame.width < fullWidth && view.preferences.frame == gear, "空库齿轮位置固定")
    checkBrowserToolbar(view)
    try snapshot(browser.surface, "update-empty")
    library.run { db in
        for text in ["https://developer.apple.com/design/", "周五下午三点，设计评审", "明天去看展"] {
            try db.save(PreparedClip(.text(text), source: Origin(name: "备忘录", bundle: "com.apple.Notes"))!,
                        retention: Retention())
        }
    }
    browser.reload()
    check(waitFor { browser.list.ids.count == 3 }, "更新图标不影响列表加载")
    browser.surface.layoutSubtreeIfNeeded()
    check(button.frame.maxX <= view.toggle.frame.minX && view.toggle.frame.maxX <= gear.minX, "图标彼此不遮挡")
    check(view.search.frame.maxX < button.frame.minX && button.frame.width >= 30, "搜索框不遮挡更新入口")
    try snapshot(browser.surface, "update-available")
    panel.setContentSize(PanelMode.compact.minimum)
    browser.surface.layoutSubtreeIfNeeded()
    checkBrowserToolbar(view)
    try snapshot(browser.surface, "update-small")
    view.setQuery("sjps")
    check(waitFor { browser.list.ids.count == 1 }, "小窗口带更新图标可以搜索")
    browser.surface.layoutSubtreeIfNeeded()
    check(view.clearSearch.frame.maxX < button.frame.minX && view.search.frame.maxX < view.clearSearch.frame.minX,
          "最窄尺寸的搜索、清除和下载互不重叠")
    browser.toggleZoom()
    check(button.isHidden, "放大预览不显示更新图标")
    browser.toggleZoom()
    check(!button.isHidden && view.search.stringValue == "sjps", "回到首页保留搜索和更新入口")
    view.setQuery("")
    check(waitFor { browser.list.ids.count == 3 }, "清空查询")
    let part = Data(archive.prefix(archive.count / 2))
    tap(part, hold: true, declared: archive.count)
    expect(.downloading(50), "半包进度")
    check(button.progress == 50 && button.toolTip?.contains(Localization.isChinese ? "取消" : "cancel") == true, "原位进度环和取消提示")
    if let pixels = button.bitmapImageRepForCachingDisplay(in: button.bounds) {
        button.cacheDisplay(in: button.bounds, to: pixels)
        func opacity(_ x: Int) -> CGFloat {
            let point = x * pixels.pixelsWide / Int(button.bounds.width)
            return pixels.colorAt(x: point, y: pixels.pixelsHigh / 2)?.alphaComponent ?? 0
        }
        let middle = Int(button.bounds.midX.rounded())
        check(opacity(middle + 8) > 0.7 && opacity(middle - 8) < 0.5, "实际绘制的半圈在右侧")
    } else { check(false, "可检查进度实绘") }
    try snapshot(browser.surface, "update-progress")
    button.tap?()
    expect(.available, "取消后可以重新下载")
    check(button.progress == nil && !files.fileExists(atPath: config.pending.path), "取消不留半包")
    tap(Data(archive.dropLast()))
    expect(.failed(.invalid), "拒绝截断包")
    tap(json)
    expect(.available, "重试后重新检查")
    var broken = archive
    broken[0] ^= 1
    tap(broken)
    expect(.failed(.invalid), "拒绝同大小的错误内容")
    tap(json)
    expect(.available, "可再次获取清单")
    var restarted = false
    model.onRestart = { restarted = true }
    tap(archive)
    browser.dismiss()
    expect(.ready, "收起面板后仍可校验完毕")
    browser.show(from: nil)
    check(waitFor { browser.list.ids.count == 3 }, "重新唤起面板")
    check(!restarted && button.toolTip?.hasPrefix(Localization.isChinese ? "重启并更新" : "Restart and Update") == true, "下载完成不会自动退出")
    try check(config.readPending().archive == archive, "离线包和下载内容一致")
    func verifyRestartIcon() {
        guard let image = button.bitmapImageRepForCachingDisplay(in: button.bounds) else {
            check(false, "能绘制重启图标")
            return
        }
        button.cacheDisplay(in: button.bounds, to: image)
        let middle = image.colorAt(x: image.pixelsWide/2, y: image.pixelsHigh/2)
        check(middle.map { $0.alphaComponent < 0.4 } == true, "重启箭头中心留空，避免显示为实心圆点")
        check(button.glyph.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) } != nil,
              "系统提供重启图标")
    }
    try snapshot(browser.surface, "update-ready")
    verifyRestartIcon()
    panel.appearance = NSAppearance(named: .darkAqua)
    try snapshot(browser.surface, "update-ready-dark")
    verifyRestartIcon()
    let doubleClick = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                         windowNumber: panel.windowNumber, context: nil, eventNumber: 1,
                                         clickCount: 2, pressure: 1)!
    button.mouseDown(with: doubleClick)
    check(model.phase == .ready && !restarted, "误双击下载图标时不会直接重启")
    let count = UpdateProtocol.received.count
    let other = Updater(config: config, network: transport)
    check(waitFor { other.phase == .ready }, "退出再打开可恢复待安装状态")
    check(UpdateProtocol.received.count == count, "离线恢复无需访问网络")
    let requests = UpdateProtocol.received
    check(requests.last?.url?.lastPathComponent == signed.manifest.fileName, "仅下载同目录的指定文件")
    check(requests.allSatisfy { $0.httpMethod == "GET" && $0.httpBody == nil && $0.url?.query == nil &&
          $0.value(forHTTPHeaderField: "Cookie") == nil }, "请求不包含个人数据")
    try broken.write(to: config.pending)
    button.tap?()
    expect(.failed(.invalid), "缓存变化时重新校验且保持运行")
    check(!restarted, "缓存被修改后不会重启")
    let local = UpdateConfiguration(identifier: identifier, version: nil, build: 1, key: key.publicKey,
                                    feed: scratch.appendingPathComponent("no-feed/latest.json"),
                                    cache: scratch.appendingPathComponent("no-cache"))
    let dev = Updater(config: local)
    dev.checkIfNeeded()
    check(waitFor { dev.phase == .current && !dev.hasUpdate }, "未提供本地包时不显示更新入口")
}
