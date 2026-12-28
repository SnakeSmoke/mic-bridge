import AudioToolbox
import Foundation
import MicBridgeCore

/// Records the default microphone, also when it changes, as 48 kHz mono 16-bit samples in 10 ms chunks.
final class Capture {
    private static let bytesPerChunk: UInt32 = 960
    private static let format = AudioStreamBasicDescription(
        mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
        mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)

    private var onAudio: (UnsafeRawBufferPointer) -> Void = { _ in }
    private var queue: AudioQueueRef?

    /// `onError` reports a microphone change that failed.
    init(onError: @escaping (Error) -> Void) throws {
        try AudioDevice.onDefaultInputChange { [weak self] in
            guard let self, queue != nil else { return }
            do { try start(onAudio) } catch { onError(error) }
        }
    }

    /// `onAudio` runs on an audio thread, and not anymore once `stop` returns.
    func start(_ onAudio: @escaping (UnsafeRawBufferPointer) -> Void) throws {
        stop()
        self.onAudio = onAudio
        var format = Self.format
        var created: AudioQueueRef?
        try check(AudioQueueNewInput(&format, { context, queue, buffer, _, _, _ in
            let audio = buffer.pointee
            Unmanaged<Capture>.fromOpaque(context!).takeUnretainedValue()
                .onAudio(UnsafeRawBufferPointer(start: audio.mAudioData, count: Int(audio.mAudioDataByteSize)))
            AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
        }, Unmanaged.passUnretained(self).toOpaque(), nil, nil, 0, &created), "open the microphone")
        queue = created
        for _ in 0..<8 {
            var buffer: AudioQueueBufferRef?
            try check(AudioQueueAllocateBuffer(created!, Self.bytesPerChunk, &buffer), "allocate audio")
            try check(AudioQueueEnqueueBuffer(created!, buffer!, 0, nil), "queue audio")
        }
        try check(AudioQueueStart(created!, nil), "start the microphone")
    }

    func stop() {
        if let queue { AudioQueueDispose(queue, true) }
        queue = nil
    }
}
