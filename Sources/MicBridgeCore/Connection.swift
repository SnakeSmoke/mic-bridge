import Foundation

/// A running receiver on the other Mac: audio goes in, and it tells when an app there wants the microphone.
public final class Connection: @unchecked Sendable {
    private let process = Process()
    private let heartbeat: DispatchSourceTimer
    private let lock = NSLock()
    private var input: Int32?
    /// The rest of a chunk that didn't fit in the pipe. Chunks are sent whole or not at all.
    private var unsent: ArraySlice<UInt8> = []
    private var sentSinceHeartbeat = false

    /// Callbacks arrive on background threads. `onEnd` gets the exit code and the last line of error output.
    public init(executable: String, arguments: [String], heartbeat interval: TimeInterval = 1,
                onWanted: @escaping @Sendable (Bool) -> Void,
                onEnd: @escaping @Sendable (Int32, String) -> Void) throws {
        let audio = Pipe(), signals = Pipe(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = audio
        process.standardOutput = signals
        process.standardError = errors
        heartbeat = DispatchSource.makeTimerSource(queue: .global())

        let input = dup(audio.fileHandleForWriting.fileDescriptor)
        _ = fcntl(input, F_SETFD, FD_CLOEXEC)
        _ = fcntl(input, F_SETNOSIGPIPE, 1)
        _ = fcntl(input, F_SETFL, O_NONBLOCK)
        self.input = input
        do { try process.run() } catch {
            Darwin.close(input)
            heartbeat.resume()
            heartbeat.cancel()
            throw error
        }
        try? audio.fileHandleForWriting.close()

        heartbeat.setEventHandler { [weak self] in self?.beat() }
        heartbeat.schedule(deadline: .now() + interval, repeating: interval)
        heartbeat.resume()

        Thread.detachNewThread {
            while let chunk = try? signals.fileHandleForReading.read(upToCount: 1), let byte = chunk.first {
                onWanted(byte == UInt8(ascii: "1"))
            }
        }
        Thread.detachNewThread { [self] in
            let output = (try? errors.fileHandleForReading.readToEnd()) ?? Data()
            process.waitUntilExit()
            close()
            let signalled = process.terminationReason == .uncaughtSignal
            onEnd(process.terminationStatus + (signalled ? 128 : 0), Self.lastLine(of: output))
        }
    }

    /// Never blocks: audio that doesn't fit because the network stalls is dropped.
    public func send(_ bytes: UnsafeRawBufferPointer) {
        lock.withLock {
            sentSinceHeartbeat = true
            enqueue(ArraySlice(bytes))
        }
    }

    /// Ends the receiver, by force if it doesn't stop on its own.
    public func close() {
        lock.withLock {
            guard let input else { return }
            Darwin.close(input)
            self.input = nil
            heartbeat.cancel()
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { [process] in
                if process.isRunning { process.terminate() }
            }
        }
    }

    private func enqueue(_ chunk: ArraySlice<UInt8>) {
        flush()
        guard unsent.isEmpty else { return }
        unsent = chunk
        flush()
    }

    private func flush() {
        guard let input else { return unsent = [] }
        while !unsent.isEmpty {
            let count = unsent.withUnsafeBytes { write(input, $0.baseAddress, $0.count) }
            if count > 0 {
                unsent = unsent.dropFirst(count)
            } else if errno == EAGAIN {
                return
            } else if errno != EINTR {
                unsent = []
            }
        }
    }

    /// One silent sample when nothing else was sent, so the receiver can tell quiet from disconnected.
    private func beat() {
        lock.withLock {
            if !sentSinceHeartbeat { enqueue([0, 0]) }
            sentSinceHeartbeat = false
        }
    }

    private static func lastLine(of output: Data) -> String {
        let line = String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline).last ?? ""
        return String(line.trimmingPrefix("micbridge: "))
    }
}
