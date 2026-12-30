import AppKit
import Foundation

setbuf(stdout, nil)
var checks = 0
var failures = [String]()

func check(_ assertion: @autoclosure () throws -> Bool, _ description: String, line: Int = #line, file: String = #fileID) rethrows {
    checks += 1
    guard try !assertion() else { return }
    let failure = "\(file):\(line) \(description)"
    print("✗ \(failure)")
    failures.append(failure)
}

func pump(_ seconds: TimeInterval) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        RunLoop.current.run(until: min(deadline, Date().addingTimeInterval(0.01)))
    }
}

func waitFor(_ condition: () -> Bool, timeout: TimeInterval = 2) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline { pump(0.01) }
    return condition()
}

let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("TalicChecks-\(UUID().uuidString)", isDirectory: true)
try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)


let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let arguments = CommandLine.arguments
let input = Origin(name: "Notes", bundle: "com.apple.Notes")

do {
    if arguments.contains("--idle") { try measureIdle() }
    try testModel()
    try testLocalizations()
    try testHistory()
    try testRetention()
    try testPasteboard()
    testCaptureReliability()
    try testSearchRelevance()
    try testSearchUse()
    try testPointerUse()
    try testBatchPaste()
    try testBrowser()
    try testCompactStability()
    try testResize()
    try testRapidUse()
    testHotKey()
    try testShortcutSettings()
    try testSelectionTranslation()
    try testScreenshots()
    try testRecording()
    if arguments.contains("--live-recording") { try testLiveRecording() }
    try testPasteIntroduction()
    try testUpdates()
    try testTextPages()
    try testRepresentations()
    try testInteractions()
    try testLongSearch()
    try testStaleResults()
    if arguments.contains("--scroll") { try benchmarkScroll(file: scratch.appendingPathComponent("scroll.db")) }
    if arguments.contains("--capacity") { try benchmarkCapacity(file: scratch.appendingPathComponent("capacity.db")) }
    if arguments.contains("--bench") {
        let large = scratch.appendingPathComponent("large.db")
        try benchmarkHistory(file: large)
        try benchmarkPanel(file: large)
    }
} catch {
    failures.append(error.localizedDescription)
    print(error)
}
print("\(checks) 项检查，\(failures.count) 项失败")
try FileManager.default.removeItem(at: scratch)
if !failures.isEmpty { exit(1) }
