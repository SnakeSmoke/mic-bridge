public enum RetryPolicy {
    /// Exit code of a receiver that stopped hearing from the sender.
    public static let streamStalled: Int32 = 75
    /// Exit code of ssh when it can't connect or loses the connection.
    private static let connectionFailed: Int32 = 255

    /// Network trouble passes. An error from the receiver itself (not installed, no virtual microphone) doesn't.
    public static func isTemporary(exitCode: Int32) -> Bool {
        exitCode == streamStalled || exitCode == connectionFailed
    }
}
