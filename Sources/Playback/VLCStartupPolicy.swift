import Foundation

struct VLCStartupPolicy {
    let probeWarmupSeconds: TimeInterval
    let firstFrameSoftTimeout: TimeInterval
    let firstFrameHardTimeout: TimeInterval
    let maxAutoRestarts: Int
    let minimumDownloadRateForOptimisticStartBps: Double
    let minimumUsefulBytesForOptimisticStart: Int64
    let minimumProgressSignalsBeforeReady: Int
    let minimumProgressReadyDelaySeconds: TimeInterval
    let extendedWaitingGraceTimeout: TimeInterval
    let maxSuppressedRecoveries: Int
    let startupRecreateUnlockDelaySeconds: TimeInterval

    static let fastStart = VLCStartupPolicy(
        probeWarmupSeconds: 2.0,
        firstFrameSoftTimeout: 12.0,
        firstFrameHardTimeout: 28.0,
        maxAutoRestarts: 1,
        minimumDownloadRateForOptimisticStartBps: 256 * 1024,
        minimumUsefulBytesForOptimisticStart: 64 * 1024 * 1024,
        minimumProgressSignalsBeforeReady: 2,
        minimumProgressReadyDelaySeconds: 1.2,
        extendedWaitingGraceTimeout: 20.0,
        maxSuppressedRecoveries: 1,
        startupRecreateUnlockDelaySeconds: 2.0
    )
}
