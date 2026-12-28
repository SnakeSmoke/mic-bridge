import Darwin
import MicBridgeDriver
import Testing

/// 16-bit values that are exact as floats.
private let a: Int16 = 16_384, b: Int16 = 8_192, c: Int16 = -16_384

private final class Timeline {
    // Too large for a test thread's stack.
    private let pointer = calloc(1, MemoryLayout<MBTimeline>.size)!.assumingMemoryBound(to: MBTimeline.self)
    init(target: Int64, limit: Int64) {
        MBTimelineReset(pointer, target, limit)
    }
    deinit { free(pointer) }
    var gaps: UInt64 { pointer.pointee.gaps }
    var skippedFrames: UInt64 { pointer.pointee.skippedFrames }
    func write(at now: Int64, _ samples: [Int16]) { MBTimelineWrite(pointer, now, samples, samples.count) }
    func read(_ time: Int64, _ count: Int) -> [Float] {
        var output = [Float](repeating: 9, count: count)
        MBTimelineRead(pointer, time, &output, count)
        return output
    }
}

@Suite struct TimelineTests {
    @Test func audioIsHeardTargetFramesAfterItArrives() {
        let timeline = Timeline(target: 4, limit: 8)
        timeline.write(at: 0, [a, b])
        #expect(timeline.read(0, 7) == [0, 0, 0, 0, 0.5, 0.25, 0])
    }

    @Test func unevenDeliveryStaysContinuous() {
        let timeline = Timeline(target: 4, limit: 8)
        timeline.write(at: 0, [a, b])
        timeline.write(at: 5, [c])
        #expect(timeline.read(4, 3) == [0.5, 0.25, -0.5])
        #expect(timeline.gaps == 0)
    }

    @Test func everyAppHearsTheSameAudio() {
        let timeline = Timeline(target: 2, limit: 8)
        timeline.write(at: 0, [a, b])
        #expect(timeline.read(2, 2) == [0.5, 0.25])
        #expect(timeline.read(2, 2) == [0.5, 0.25])
    }

    @Test func lateAudioLeavesSilenceAndBuffersAgain() {
        let timeline = Timeline(target: 4, limit: 8)
        timeline.write(at: 0, [a])
        timeline.write(at: 7, [b])
        #expect(timeline.read(4, 8) == [0.5, 0, 0, 0, 0, 0, 0, 0.25])
        #expect(timeline.gaps == 1)
    }

    @Test func aBacklogIsSkippedInsteadOfAddingDelay() {
        let timeline = Timeline(target: 4, limit: 8)
        timeline.write(at: 0, [a, a, a, a])
        timeline.write(at: 0, [b])
        #expect(timeline.read(4, 2) == [0.25, 0])
        #expect(timeline.skippedFrames == 4)
    }

    @Test func anOversizedWriteKeepsTheNewestAudio() {
        let timeline = Timeline(target: 4, limit: 8)
        timeline.write(at: 0, [a, a, a, a, b, b, b, c])
        #expect(timeline.read(4, 5) == [0.25, 0.25, 0.25, -0.5, 0])
    }

    @Test func oldAudioNeverComesBackWhenTheBufferWraps() {
        let timeline = Timeline(target: 4, limit: 8)
        let lap = Int64(MB_TIMELINE_CAPACITY)
        timeline.write(at: 0, [a])
        #expect(timeline.read(4 + lap, 1) == [0])
        timeline.write(at: lap + 20, [b])
        #expect(timeline.read(4 + lap, 1) == [0])
    }
}
