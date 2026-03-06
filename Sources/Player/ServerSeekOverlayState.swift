import Foundation

struct ServerSeekOverlayState: Equatable {
    let isPending: Bool
    let stateLabel: String
    let message: String

    static func fromManager(
        isSeekCommitInFlight: Bool,
        seekState: String,
        seekOverlayMessage: String
    ) -> ServerSeekOverlayState {
        let pendingStates = Set(["queued", "pending", "priming", "commit_sent"])
        return ServerSeekOverlayState(
            isPending: isSeekCommitInFlight || pendingStates.contains(seekState),
            stateLabel: seekState,
            message: seekOverlayMessage
        )
    }
}

