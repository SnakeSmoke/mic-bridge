import CoreAudio

public func check(_ status: OSStatus, _ action: String) throws {
    guard status == noErr else { throw Failure("Could not \(action) (Core Audio error \(status)).") }
}

public enum AudioDevice {
    /// The device with this UID, or nil when there is none.
    public static func find(uid: String) throws -> AudioDeviceID? {
        var address = globalAddress(kAudioHardwarePropertyTranslateUIDToDevice)
        var uid = Unmanaged.passRetained(uid as CFString)
        defer { uid.release() }
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        try check(AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout.size(ofValue: uid)), &uid,
                                             &size, &id), "look up an audio device")
        return id == kAudioObjectUnknown ? nil : id
    }

    /// Whether any app is using the device.
    public static func isRunning(_ id: AudioDeviceID) throws -> Bool {
        var address = globalAddress(kAudioDevicePropertyDeviceIsRunningSomewhere)
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        try check(AudioObjectGetPropertyData(id, &address, 0, nil, &size, &running), "check if the microphone is used")
        return running != 0
    }

    public static func defaultInput() throws -> AudioDeviceID {
        var address = globalAddress(kAudioHardwarePropertyDefaultInputDevice)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        try check(AudioObjectGetPropertyData(system, &address, 0, nil, &size, &id), "read the default input")
        return id
    }

    public static func setDefaultInput(_ id: AudioDeviceID) throws {
        var address = globalAddress(kAudioHardwarePropertyDefaultInputDevice)
        var id = id
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        try check(AudioObjectSetPropertyData(system, &address, 0, nil, size, &id), "change the default input")
    }

    public static func onDefaultInputChange(_ handler: @escaping () -> Void) throws {
        var address = globalAddress(kAudioHardwarePropertyDefaultInputDevice)
        try check(AudioObjectAddPropertyListenerBlock(system, &address, .main) { _, _ in handler() },
                  "watch the default input")
    }

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func globalAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
}
