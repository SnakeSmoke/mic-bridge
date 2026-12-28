/// Turns a byte stream into 16-bit little-endian samples, holding back half a sample when a read splits one.
public struct SampleDecoder {
    private var pending: UInt8?

    public init() {}

    public mutating func decode(_ bytes: [UInt8]) -> [Int16] {
        let all = (pending.map { [$0] } ?? []) + bytes
        pending = all.count.isMultiple(of: 2) ? nil : all.last
        return stride(from: 0, to: all.count - 1, by: 2).map {
            Int16(bitPattern: UInt16(all[$0]) | UInt16(all[$0 + 1]) << 8)
        }
    }
}
