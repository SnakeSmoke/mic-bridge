import AppKit
import AVFoundation
import MicBridgeCore
import os

/// Keeps the other Mac connected while Screen Sharing is open, and records only while an app there listens.
/// Everything here runs on the main queue.
final class Bridge: @unchecked Sendable {
    enum State: Equatable {
        case off, waiting, connecting, ready, live
        case problem(String)
    }

    private static let screenSharing = "com.apple.ScreenSharing"
    private static let enabledKey = "enabled"

    private(set) var state = State.off {
        didSet {
            guard state != oldValue else { return }
            log.notice("\(String(describing: self.state), privacy: .public)")
            onChange()
        }
    }

    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            update()
        }
    }

    private let log = Logger(subsystem: "local.mic-bridge", category: "bridge")
    private let onChange: () -> Void
    private var connection: Connection?
    private var attempt: UUID?
    private var capture: Capture?
    private var retry: DispatchWorkItem?

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == Self.screenSharing { self?.update() }
            }
        }
        AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.update() } }
    }

    func stop() {
        retry?.cancel()
        retry = nil
        capture?.stop()
        connection?.close()
        connection = nil
        attempt = nil
    }

    private func update() {
        stop()
        guard isEnabled else { return state = .off }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            return state = .problem("Allow the microphone in System Settings > Privacy & Security")
        }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: Self.screenSharing).isEmpty else {
            return state = .waiting
        }
        guard let host = UserDefaults.standard.string(forKey: "host") else {
            return state = .problem("No other Mac chosen. Run mic-bridge setup")
        }
        connect(to: host)
    }

    private func connect(to host: String) {
        state = .connecting
        // Callbacks from a connection that was replaced meanwhile are ignored.
        let attempt = UUID()
        self.attempt = attempt
        do {
            connection = try Connection(
                executable: "/usr/bin/ssh", arguments: SSHCommand.arguments(host: host),
                onWanted: { wanted in
                    DispatchQueue.main.async { if self.attempt == attempt { self.listen(wanted) } }
                },
                onEnd: { code, message in
                    DispatchQueue.main.async { if self.attempt == attempt { self.ended(code, message) } }
                })
        } catch {
            state = .problem("\(error)")
        }
    }

    private func listen(_ wanted: Bool) {
        guard let connection else { return }
        guard wanted else {
            capture?.stop()
            return state = .ready
        }
        do {
            let capture = try capture ?? Capture { [weak self] in self?.state = .problem("\($0)") }
            self.capture = capture
            try capture.start { connection.send($0) }
            state = .live
        } catch {
            state = .problem("\(error)")
        }
    }

    private func ended(_ code: Int32, _ message: String) {
        let wasConnected = state == .ready || state == .live
        stop()
        log.error("ended with \(code): \(message, privacy: .public)")
        guard RetryPolicy.isTemporary(exitCode: code) else { return state = .problem(message) }
        state = wasConnected ? .connecting : .problem("Can't reach the other Mac. Trying again")
        // Slower after a failed attempt: sshd blocks addresses that keep failing.
        let retry = DispatchWorkItem { [weak self] in self?.update() }
        self.retry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + (wasConnected ? 2 : 10), execute: retry)
    }
}
