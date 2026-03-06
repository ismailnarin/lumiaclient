import Foundation

struct VLCWindowPolicy {
    let baseAheadBytes: Int64
    let baseBehindBytes: Int64
    let boostedAheadBytes: Int64
    let boostedBehindBytes: Int64
    let seekJumpThresholdBytes: Int64
    let seekBurstWindowSeconds: TimeInterval

    static let dynamic = VLCWindowPolicy(
        baseAheadBytes: 256 * 1024 * 1024,
        baseBehindBytes: 96 * 1024 * 1024,
        boostedAheadBytes: 384 * 1024 * 1024,
        boostedBehindBytes: 160 * 1024 * 1024,
        seekJumpThresholdBytes: 64 * 1024 * 1024,
        seekBurstWindowSeconds: 8
    )
}
