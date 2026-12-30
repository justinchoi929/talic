import AppKit
import AVFoundation
import ScreenCaptureKit

final class ScreenRecorder {
    enum Phase: Equatable {
        case idle, countdown(Int), starting, recording, pausing, paused, finishing, saving

        var canPause: Bool { self == .recording || self == .paused }
        var canCancel: Bool {
            if case .countdown = self { return true }
            return self == .starting
        }
    }

    private final class Session {
        let target: RecordingTarget
        let file: RecordingFile
        let writer: RecordingWriter
        var input: RecordingInput?

        init(_ target: RecordingTarget) throws {
            self.target = target
            file = try RecordingFile()
            writer = try RecordingWriter(url: file.url, width: target.width, height: target.height,
                                         sound: target.options.systemAudio || target.options.microphone)
        }

        func endSegment(at time: CMTime) async throws {
            let previous = input
            input = nil
            try await previous?.stop(at: time)
        }
    }

    var onChange: (() -> Void)?
    var onError: ((String) -> Void)?
    var excluded: Set<String> = [] {
        didSet { if !excluded.isSubset(of: oldValue) { privacyChanged() } }
    }
    var makePanel: (CGSize) -> Panel = Panel.init(size:)
    var filter: (RecordingTarget, Set<String>) async throws -> SCContentFilter = { try await $0.filter(excluding: $1) }
    var save: @MainActor (RecordingFile, Bool, @escaping () -> Void) -> Void = {
        RecordingSave.present($0, interrupted: $1, completion: $2)
    }
    private var session: Session?
    private var controls: RecordingControls?
    private var transition: Task<Void, Never>?
    private(set) var phase: Phase = .idle {
        didSet {
            controls?.update(phase, elapsed: elapsed)
            onChange?()
        }
    }
    private var elapsed: TimeInterval = 0
    var isActive: Bool { phase != .idle }

    func start(_ target: RecordingTarget, shortcut: Shortcut?, countdown: Int = 3) {
        guard !isActive else { return }
        do {
            let session = try Session(target)
            self.session = session
            let controls = RecordingControls(target: target, shortcut: shortcut.map { "  " + $0.title } ?? "",
                                             makePanel: makePanel)
            self.controls = controls
            controls.pause.tap = { [weak self] in self?.togglePause() }
            controls.stop.tap = { [weak self] in self?.stop() }
            begin(session, countdown: countdown)
        } catch { onError?(tr("record.storage")) }
    }

    private func begin(_ session: Session, countdown: Int) {
        phase = .starting
        transition = Task { @MainActor in
            do {
                try Task.checkCancellation()
                let target = session.target
                if target.options.microphone {
                    let allowed = await AVCaptureDevice.requestAccess(for: .audio)
                    try Task.checkCancellation()
                    guard allowed else {
                        if elapsed == 0 { reset() } else { phase = .paused }
                        microphoneHelp()
                        return
                    }
                }
                if countdown > 0 {
                    for seconds in (1...countdown).reversed() {
                        phase = .countdown(seconds)
                        try await Task.sleep(nanoseconds: 1_000_000_000)
                    }
                    phase = .starting
                }
                let content = try await filter(target, excluded)
                try Task.checkCancellation()
                let input = RecordingInput(writer: session.writer)
                input.onInterruption = { [weak self, weak input] reason in
                    guard let self, let input, self.session?.input === input else { return }
                    self.finish(interruption: reason)
                }
                session.input = input
                try await input.start(filter: content, configuration: target.configuration(),
                                      microphone: target.options.microphone)
                if !Task.isCancelled { phase = .recording }
            } catch {
                if !Task.isCancelled { finish(interruption: error) }
            }
        }
    }

    func togglePause() {
        guard let session else { return }
        if phase == .paused { begin(session, countdown: 0); return }
        guard phase == .recording else { return }
        let time = CMClockGetTime(CMClockGetHostTimeClock())
        phase = .pausing
        transition = Task { @MainActor in
            do {
                try await session.endSegment(at: time)
                if phase == .pausing {
                    elapsed = session.writer.duration.seconds
                    phase = .paused
                }
            } catch {
                if !Task.isCancelled { finish(interruption: error) }
            }
        }
    }

    func stop() { finish(interruption: nil) }

    // 屏幕过滤器使用启动时的进程列表。新启动的敏感应用需要在继续时重新过滤。
    func applicationLaunching(_ bundle: String) {
        if excluded.contains(bundle) || PasteboardIO.passwordApps.contains(bundle) {
            privacyChanged()
        }
    }

    private func privacyChanged() {
        if phase == .recording { togglePause() }
        else if phase == .starting { stop() }
    }

    func screensChanged() {
        guard let screen = session?.target.display else { return }
        let displays = NSScreen.screens.compactMap(ShotDisplay.init)
        if !displays.contains(where: { $0.id == screen.id && $0.frame == screen.frame && $0.scale == screen.scale }) {
            finish(interruption: RecordingError.screen)
        }
    }

    private func finish(interruption: Error?) {
        guard let session, phase != .finishing, phase != .saving else { return }
        let cancel = phase.canCancel && elapsed == 0 && interruption == nil
        let time = CMClockGetTime(CMClockGetHostTimeClock())
        let previous = transition
        if phase.canCancel { previous?.cancel() }
        phase = .finishing
        // 开始或暂停尚未返回时收到停止，等前一次切换完成后只封装一次文件。
        transition = Task { @MainActor in
            await previous?.value
            do {
                try await session.endSegment(at: time)
                if cancel { reset(); return }
                try await session.writer.finish()
                phase = .saving
                save(session.file, interruption != nil) { [weak self] in self?.reset() }
            } catch {
                let failure = (interruption as? RecordingError) ?? (error as? RecordingError) ?? .encoding
                reset()
                onError?(failure.message)
            }
        }
    }

    private func reset() {
        session?.writer.discard()
        session = nil
        controls = nil
        transition = nil
        elapsed = 0
        phase = .idle
    }

    private func microphoneHelp() {
        let alert = NSAlert()
        alert.messageText = tr("record.micPermission")
        alert.informativeText = tr("record.micHelp")
        alert.addButton(withTitle: tr("shot.openSettings"))
        alert.addButton(withTitle: tr("action.cancel"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
        }
    }
}
