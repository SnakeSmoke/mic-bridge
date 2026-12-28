import Testing
@testable import MicBridgeCore

@Suite struct RetryPolicyTests {
    @Test(arguments: [255, 75] as [Int32]) func aLostConnectionIsWorthRetrying(code: Int32) {
        #expect(RetryPolicy.isTemporary(exitCode: code))
    }

    @Test(arguments: [1, 127] as [Int32]) func aProblemOnTheOtherMacIsNot(code: Int32) {
        #expect(!RetryPolicy.isTemporary(exitCode: code))
    }
}
