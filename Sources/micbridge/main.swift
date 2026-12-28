import Foundation
import MicBridgeCore

func report(_ message: String) {
    FileHandle.standardError.write(Data("micbridge: \(message)\n".utf8))
}

do {
    guard CommandLine.arguments.dropFirst() == ["receive"] else {
        throw Failure("This is the other half of Mic Bridge.app, which starts it over ssh: micbridge receive")
    }
    try Receiver().run()
} catch {
    report("\(error)")
    exit(1)
}
