import Testing
@testable import MicBridgeCore

@Suite struct SSHCommandTests {
    @Test func startsTheReceiverOnTheHost() {
        #expect(SSHCommand.arguments(host: "me@mini").suffix(3) == ["--", "me@mini", ".local/bin/micbridge receive"])
    }

    @Test func aHostThatLooksLikeAnOptionIsNotReadAsOne() {
        let args = SSHCommand.arguments(host: "-oProxyCommand=x")
        #expect(args.dropLast().suffix(2) == ["--", "-oProxyCommand=x"])
    }

    @Test func noticesADeadConnection() {
        let args = SSHCommand.arguments(host: "mini")
        #expect(args.contains("ServerAliveInterval=5"))
        #expect(args.contains("ServerAliveCountMax=3"))
    }

    @Test func neverWaitsForAPasswordNobodyCanType() {
        #expect(SSHCommand.arguments(host: "mini").contains("BatchMode=yes"))
    }
}
