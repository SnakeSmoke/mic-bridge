import Testing
@testable import MicBridgeCore

@Suite struct SampleDecoderTests {
    @Test func decodesLittleEndianSamples() {
        var decoder = SampleDecoder()
        #expect(decoder.decode([0x01, 0x00, 0xFF, 0xFF, 0x00, 0x80]) == [1, -1, .min])
    }

    @Test func carriesASampleSplitBetweenReads() {
        var decoder = SampleDecoder()
        #expect(decoder.decode([0x01, 0x00, 0x34]) == [1])
        #expect(decoder.decode([0x12, 0x02, 0x00]) == [0x1234, 2])
    }
}
