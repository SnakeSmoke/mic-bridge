import CoreAudio
import Foundation
import MicBridgeCore

/// Feeds audio from stdin to the virtual microphone, which is this Mac's default input meanwhile.
/// Writes "1" to stdout while an app here is listening and "0" when none is, at the start and on every change.
final class Receiver {
    private static let stallTimeoutMilliseconds: Int32 = 5_000

    private let microphone: VirtualMicrophone
    private let previousInput: AudioDeviceID
    private var signals: [DispatchSourceSignal] = []
    private var isWanted: Bool?

    init() throws {
        microphone = try VirtualMicrophone()
        previousInput = try AudioDevice.defaultInput()
        try AudioDevice.setDefaultInput(microphone.id)
    }

    func run() -> Never {
        for number in [SIGINT, SIGTERM, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { self.finish(0) }
            source.resume()
            signals.append(source)
        }
        Thread.detachNewThread { [self] in
            let code = readStream()
            DispatchQueue.main.async { self.finish(code) }
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.setEventHandler { self.reportWanted() }
        timer.schedule(deadline: .now(), repeating: .milliseconds(200))
        timer.resume()
        withExtendedLifetime(timer) { dispatchMain() }
    }

    private func reportWanted() {
        guard let wanted = try? AudioDevice.isRunning(microphone.id), wanted != isWanted else { return }
        isWanted = wanted
        FileHandle.standardOutput.write(Data((wanted ? "1" : "0").utf8))
    }

    private func readStream() -> Int32 {
        var decoder = SampleDecoder()
        var bytes = [UInt8](repeating: 0, count: 8_192)
        while true {
            // The sender always sends something, also with its microphone off, so silence means a dead connection.
            var input = pollfd(fd: 0, events: Int16(POLLIN), revents: 0)
            let ready = poll(&input, 1, Self.stallTimeoutMilliseconds)
            if ready == 0 { return RetryPolicy.streamStalled }
            if ready < 0 && errno == EINTR { continue }
            let count = read(0, &bytes, bytes.count)
            guard count > 0 else { return 0 }
            do {
                try microphone.send(decoder.decode(Array(bytes[0..<count])))
            } catch {
                report("\(error)")
                return 1
            }
        }
    }

    private func finish(_ code: Int32) -> Never {
        // Leave the input alone if someone picked another one meanwhile.
        if previousInput != kAudioObjectUnknown, (try? AudioDevice.defaultInput()) == microphone.id {
            do { try AudioDevice.setDefaultInput(previousInput) } catch { report("\(error)") }
        }
        // After an error, that error has to stay the last line: the app shows it.
        if code == 0 {
            let stats = microphone.stats()
            let skipped = stats["skippedFrames", default: 0] * 1_000 / 48_000
            report("Stopped. Gaps: \(stats["gaps", default: 0]), audio skipped to catch up: \(skipped) ms.")
        }
        exit(code)
    }
}
