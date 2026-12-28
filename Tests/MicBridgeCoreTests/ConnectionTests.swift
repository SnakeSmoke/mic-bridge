import Foundation
import Testing
@testable import MicBridgeCore

/// Connects to a shell script that plays the part of ssh and the receiver.
private final class Session: @unchecked Sendable {
    private let lock = NSLock()
    private var wantedChanges: [Bool] = []
    private var ending: (code: Int32, message: String)?
    private(set) var connection: Connection!

    init(_ script: String, heartbeat: TimeInterval = 60) throws {
        connection = try Connection(
            executable: "/bin/sh", arguments: ["-c", script], heartbeat: heartbeat,
            onWanted: { wanted in self.lock.withLock { self.wantedChanges.append(wanted) } },
            onEnd: { code, message in self.lock.withLock { self.ending = (code, message) } })
    }

    var wanted: [Bool] { lock.withLock { wantedChanges } }

    func send(_ bytes: [UInt8]) { bytes.withUnsafeBytes { connection.send($0) } }

    func end() async throws -> (code: Int32, message: String) {
        for _ in 0..<300 {
            if let ending = lock.withLock({ ending }) { return ending }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw Failure("The connection never ended.")
    }
}

@Suite struct ConnectionTests {
    @Test func reportsWhenTheOtherMacStartsAndStopsListening() async throws {
        let session = try Session("printf 1; sleep 0.2; printf 0")
        _ = try await session.end()
        #expect(session.wanted == [true, false])
    }

    @Test func deliversAudioInOrder() async throws {
        let session = try Session("head -c 6 >&2")
        session.send(Array("abc".utf8))
        session.send(Array("def".utf8))
        #expect(try await session.end().message == "abcdef")
    }

    @Test func closingEndsTheReceiver() async throws {
        let session = try Session("cat >/dev/null; exit 0")
        session.connection.close()
        #expect(try await session.end().code == 0)
    }

    @Test func explainsAFailureWithTheLastLine() async throws {
        let session = try Session("echo warning >&2; echo 'micbridge: No mic here.' >&2; exit 1")
        let end = try await session.end()
        #expect(end.code == 1)
        #expect(end.message == "No mic here.")
    }

    @Test func staysAliveWhileTheMicrophoneIsOff() async throws {
        let session = try Session("head -c 4 | wc -c >&2", heartbeat: 0.05)
        #expect(try await session.end().message.trimmingCharacters(in: .whitespaces) == "4")
    }

    @Test func aStalledNetworkDropsAudioInsteadOfBlocking() async throws {
        let session = try Session("sleep 1")
        let start = ContinuousClock.now
        for _ in 0..<1_000 { session.send([UInt8](repeating: 1, count: 960)) }
        #expect(ContinuousClock.now - start < .milliseconds(500))
        _ = try await session.end()
    }

    @Test func droppedAudioNeverSplitsASample() async throws {
        // Reads nothing until far more than a pipe holds was sent.
        let session = try Session("sleep 0.3; wc -c >&2")
        for _ in 0..<300 { session.send([UInt8](repeating: 1, count: 961)) }
        try await Task.sleep(for: .milliseconds(600))
        session.send([UInt8](repeating: 1, count: 961))
        session.connection.close()
        let received = try #require(Int(try await session.end().message.trimmingCharacters(in: .whitespaces)))
        #expect(received > 961)
        #expect(received < 300 * 961)
        #expect(received % 961 == 0)
    }
}
