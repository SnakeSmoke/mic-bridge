import CoreAudio.AudioServerPlugIn
import Foundation
import MicBridgeDriver
import Testing

private let device = AudioObjectID(2), stream = AudioObjectID(3)

/// Calls the driver through the same interface as the audio system does.
private struct Host {
    let driver: AudioServerPlugInDriverRef
    var interface: AudioServerPlugInDriverInterface { driver.pointee!.pointee }

    init() throws {
        let type = CFUUIDCreateFromString(nil, "443ABAB8-E7B3-491A-B985-BEB9187030DB" as CFString)!
        let created = try #require(MicBridge_Create(nil, type))
        driver = created.assumingMemoryBound(to: UnsafeMutablePointer<AudioServerPlugInDriverInterface>?.self)
    }

    func size(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
              _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: 0)
        var size: UInt32 = 0
        guard interface.HasProperty(driver, object, 0, &address).boolValue,
              interface.GetPropertyDataSize(driver, object, 0, &address, 0, nil, &size) == noErr else { return nil }
        return size
    }

    func word(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
              _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: 0)
        var result = UInt32(0)
        var used: UInt32 = 0
        let status = interface.GetPropertyData(
            driver, object, 0, &address, 0, nil, 4, &used, &result)
        return status == noErr && used == 4 ? result : nil
    }

    func send(_ samples: [Int16]) -> OSStatus {
        var address = AudioObjectPropertyAddress(
            mSelector: AudioObjectPropertySelector(kMicBridgePropertyAudio),
            mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var data = Unmanaged.passRetained(samples.withUnsafeBytes { Data($0) } as CFData)
        defer { data.release() }
        return interface.SetPropertyData(
            driver, device, 0, &address, 0, nil, UInt32(MemoryLayout.size(ofValue: data)), &data)
    }

    func record(from time: Double, _ count: Int) -> [Float] {
        var cycle = AudioServerPlugInIOCycleInfo()
        cycle.mInputTime.mSampleTime = time
        var output = [Float](repeating: 9, count: count)
        _ = interface.DoIOOperation(driver, device, stream, 1, AudioServerPlugInIOOperation.readInput.rawValue,
                                    UInt32(count), &cycle, &output, nil)
        return output
    }
}

@Suite(.serialized) struct DriverTests {
    @Test func aRecordingAppHearsWhatTheBridgeSends() throws {
        let host = try Host()
        #expect(host.interface.StartIO(host.driver, device, 1) == noErr)
        defer { _ = host.interface.StopIO(host.driver, device, 1) }
        #expect(host.send([Int16](repeating: 16_384, count: 480)) == noErr)
        let heard = host.record(from: 0, 24_000)
        let first = try #require(heard.firstIndex(of: 0.5))
        #expect(first >= 4_800)
        #expect(heard[first..<first + 480].allSatisfy { $0 == 0.5 })
        #expect(heard.filter { $0 != 0 }.count == 480)
    }

    @Test func audioSentWhileNobodyRecordsIsNotHeardLater() throws {
        let host = try Host()
        #expect(host.send([Int16](repeating: 16_384, count: 480)) == noErr)
        #expect(host.interface.StartIO(host.driver, device, 1) == noErr)
        defer { _ = host.interface.StopIO(host.driver, device, 1) }
        #expect(host.record(from: 0, 24_000).allSatisfy { $0 == 0 })
    }

    @Test func aSecondAppStoppingDoesNotSilenceTheFirst() throws {
        let host = try Host()
        _ = host.interface.StartIO(host.driver, device, 1)
        _ = host.interface.StartIO(host.driver, device, 2)
        _ = host.interface.StopIO(host.driver, device, 2)
        defer { _ = host.interface.StopIO(host.driver, device, 1) }
        #expect(host.word(device, kAudioDevicePropertyDeviceIsRunning) == 1)
        #expect(host.send([16_384]) == noErr)
        #expect(host.record(from: 0, 24_000).contains(0.5))
    }

    @Test func offersAMicrophoneButNoOutput() throws {
        let host = try Host()
        let input = kAudioObjectPropertyScopeInput, output = kAudioObjectPropertyScopeOutput
        #expect(host.size(device, kAudioDevicePropertyStreams, input) == 4)
        #expect(host.size(device, kAudioDevicePropertyStreams, output) == 0)
        #expect(host.word(device, kAudioDevicePropertyDeviceCanBeDefaultDevice, input) == 1)
        #expect(host.word(device, kAudioDevicePropertyDeviceCanBeDefaultDevice, output) == 0)
    }

    @Test func theClockTicksInWholePeriodsAndNeverRunsAhead() throws {
        let host = try Host()
        _ = host.interface.StartIO(host.driver, device, 1)
        defer { _ = host.interface.StopIO(host.driver, device, 1) }
        let period = try #require(host.word(device, kAudioDevicePropertyZeroTimeStampPeriod))
        usleep(400_000)
        var sample = 0.0, hostTime: UInt64 = 0, seed: UInt64 = 0
        #expect(host.interface.GetZeroTimeStamp(host.driver, device, 1, &sample, &hostTime, &seed) == noErr)
        #expect(sample == Double(period))
        #expect(hostTime <= mach_absolute_time())
    }

    @Test func answersEveryPropertyTheAudioSystemRequires() throws {
        let host = try Host()
        let plugIn = AudioObjectID(kAudioObjectPlugInObject)
        let common = [kAudioObjectPropertyBaseClass, kAudioObjectPropertyClass, kAudioObjectPropertyOwner,
                      kAudioObjectPropertyOwnedObjects]
        let required: [(AudioObjectID, [AudioObjectPropertySelector])] = [
            (plugIn, common + [kAudioObjectPropertyManufacturer, kAudioPlugInPropertyDeviceList,
                               kAudioPlugInPropertyResourceBundle]),
            (device, common + [
                kAudioObjectPropertyName, kAudioObjectPropertyManufacturer, kAudioDevicePropertyDeviceUID,
                kAudioDevicePropertyModelUID, kAudioDevicePropertyTransportType, kAudioDevicePropertyRelatedDevices,
                kAudioDevicePropertyClockDomain, kAudioDevicePropertyDeviceIsAlive,
                kAudioDevicePropertyDeviceIsRunning, kAudioDevicePropertyDeviceCanBeDefaultDevice,
                kAudioDevicePropertyDeviceCanBeDefaultSystemDevice, kAudioDevicePropertyLatency,
                kAudioDevicePropertyStreams, kAudioObjectPropertyControlList, kAudioDevicePropertySafetyOffset,
                kAudioDevicePropertyNominalSampleRate, kAudioDevicePropertyAvailableNominalSampleRates,
                kAudioDevicePropertyIsHidden, kAudioDevicePropertyZeroTimeStampPeriod,
                kAudioObjectPropertyCustomPropertyInfoList]),
            (stream, common + [
                kAudioStreamPropertyIsActive, kAudioStreamPropertyDirection, kAudioStreamPropertyTerminalType,
                kAudioStreamPropertyStartingChannel, kAudioStreamPropertyLatency, kAudioStreamPropertyVirtualFormat,
                kAudioStreamPropertyPhysicalFormat, kAudioStreamPropertyAvailableVirtualFormats,
                kAudioStreamPropertyAvailablePhysicalFormats]),
        ]
        for (object, selectors) in required {
            for selector in selectors {
                #expect(host.size(object, selector) != nil, "object \(object), selector \(selector)")
            }
        }
        #expect(host.size(device, 0x6e6f_7065) == nil)
    }
}
