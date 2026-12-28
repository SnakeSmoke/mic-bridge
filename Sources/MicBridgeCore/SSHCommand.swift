public enum SSHCommand {
    /// Arguments for `ssh` that start the receiver on `host`, reading audio from ssh's stdin.
    public static func arguments(host: String) -> [String] {
        [
            "-T",
            "-o", "BatchMode=yes",
            "-o", "ServerAliveInterval=5",
            "-o", "ServerAliveCountMax=3",
            "-o", "ConnectTimeout=10",
            "--", host,
            ".local/bin/micbridge receive",
        ]
    }
}
