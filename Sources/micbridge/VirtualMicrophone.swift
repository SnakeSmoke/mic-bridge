import CoreAudio
import Foundation
import MicBridgeCore
import MicBridgeDriver

/// The microphone that MicBridge.driver adds to this Mac.
struct VirtualMicrophone {
    let id: AudioDeviceID

    init() throws {
        guard let id = try AudioDevice.find(uid: kMicBridgeDeviceUID) else {
            throw Failure("The virtual microphone isn't installed on the other Mac. Run mic-bridge setup again.")
        }
        self.id = id
    }

    func send(_ samples: [Int16]) throws {
        var address = Self.address(kMicBridgePropertyAudio)
        var data = Unmanaged.passRetained(samples.withUnsafeBytes { Data($0) } as CFData)
        defer { data.release() }
        try check(AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout.size(ofValue: data)),
                                             &data), "hand audio to the virtual microphone")
    }

    /// Gaps and skipped frames since an app started recording.
    func stats() -> [String: Int] {
        var address = Self.address(kMicBridgePropertyStats)
        var value: Unmanaged<CFPropertyList>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return [:] }
        return value?.takeRetainedValue() as? [String: Int] ?? [:]
    }

    private static func address(_ selector: some BinaryInteger) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: AudioObjectPropertySelector(selector),
                                   mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
}
