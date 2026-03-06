import Foundation

enum VLCStartupState: Equatable {
    case idle
    case engineStarting
    case startupBuffering
    case streamAttachReady
    case waitingFirstFrame
    case extendedWaiting
    case firstFrameReady
    case recoveringRestart
    case failed
}

enum VLCStartupEvent: String {
    case beginSession
    case stageUpdate
    case streamURLAvailable
    case firstFrameReady
    case playbackProgressObserved
    case softTimeout
    case hardTimeout
    case restartRequested
    case restartConsumed
    case failed
}

@MainActor
final class VLCStartupCoordinator: ObservableObject {
    @Published private(set) var state: VLCStartupState = .idle
    @Published private(set) var shouldShowLoadingOverlay: Bool = true
    @Published private(set) var loadingTitle: String = "Video hazirlaniyor..."
    @Published private(set) var loadingSubtitle: String = "Motor baslatiliyor..."
    @Published private(set) var pendingRestartToken: UUID?
    @Published private(set) var restartCount: Int = 0
    @Published private(set) var interactionLocked: Bool = true
    @Published private(set) var isStartupPlayerRecreationLocked: Bool = true

    let policy: VLCStartupPolicy

    private var waitingStartedAt: Date?
    private var firstProgressObservedAt: Date?
    private var progressSignalCount: Int = 0
    private var suppressedRecoveryCount: Int = 0
    private var hasUnlockedStartupInteractions = false
    private var softTimeoutWorkItem: DispatchWorkItem?
    private var hardTimeoutWorkItem: DispatchWorkItem?
    private var graceTimeoutWorkItem: DispatchWorkItem?

    init(policy: VLCStartupPolicy) {
        self.policy = policy
    }

    func beginSession() {
        cancelTimers()
        state = .engineStarting
        shouldShowLoadingOverlay = true
        interactionLocked = true
        isStartupPlayerRecreationLocked = true
        hasUnlockedStartupInteractions = false
        loadingTitle = "Video hazirlaniyor..."
        loadingSubtitle = "Motor baslatiliyor..."
        waitingStartedAt = nil
        firstProgressObservedAt = nil
        progressSignalCount = 0
        suppressedRecoveryCount = 0
        pendingRestartToken = nil
        log(.beginSession, details: "restartCount=\(restartCount)")
    }

    func resetForNewSession() {
        restartCount = 0
        beginSession()
    }

    func handleStage(_ stage: PlaybackPreparationStage) {
        switch stage {
        case .engineStarting:
            transition(to: .engineStarting, subtitle: "Motor baslatiliyor...")
        case .probing:
            transition(to: .startupBuffering, subtitle: "Oynatma verisi hazirlaniyor...")
        case .streamReady:
            transition(to: .streamAttachReady, subtitle: "Akis oynaticiya baglaniyor...")
            enterWaitingFirstFrameIfNeeded()
        case .waitingFirstFrame:
            enterWaitingFirstFrameIfNeeded()
        case .readyForPlayback:
            markFirstFrameReady(event: .firstFrameReady)
        }
    }

    func handleStreamURLAvailable(_ available: Bool) {
        if available {
            transition(to: .streamAttachReady, subtitle: "Akis oynaticiya baglaniyor...")
            enterWaitingFirstFrameIfNeeded()
        } else if state != .recoveringRestart && state != .extendedWaiting && state != .failed {
            transition(to: .startupBuffering, subtitle: "Oynatma verisi tekrar hazirlaniyor...")
        }
        log(.streamURLAvailable, details: "available=\(available) state=\(state)")
    }

    func handlePlaybackProgressObserved() {
        guard state == .waitingFirstFrame || state == .extendedWaiting else { return }
        if progressSignalCount == 0 {
            firstProgressObservedAt = Date()
        }
        progressSignalCount += 1
        log(.playbackProgressObserved, details: "state=\(state)")
        let elapsed = firstProgressObservedAt.map { Date().timeIntervalSince($0) } ?? 0
        if progressSignalCount >= policy.minimumProgressSignalsBeforeReady,
           elapsed >= policy.minimumProgressReadyDelaySeconds {
            markFirstFrameReady(event: .playbackProgressObserved)
        }
    }

    func handleFirstFrameReady() {
        markFirstFrameReady(event: .firstFrameReady)
    }

    func consumeRestartToken(_ token: UUID) {
        guard pendingRestartToken == token else { return }
        pendingRestartToken = nil
        restartCount += 1
        suppressedRecoveryCount = 0
        transition(to: .engineStarting, subtitle: "Motor yeniden baslatiliyor...")
        log(.restartConsumed, details: "restartCount=\(restartCount)")
    }

    func suppressRestartAndContinueWaiting(reason: String) {
        guard state == .recoveringRestart else { return }
        pendingRestartToken = nil
        suppressedRecoveryCount += 1
        transition(to: .extendedWaiting, subtitle: "Indirme devam ediyor, ilk kare hala bekleniyor...")
        loadingTitle = "Akis bekleniyor..."
        log(.stageUpdate, details: "restart-suppressed reason=\(reason) suppressedRecoveryCount=\(suppressedRecoveryCount)")
        armGraceTimeout()
    }

    private func enterWaitingFirstFrameIfNeeded() {
        guard state != .firstFrameReady else { return }
        transition(to: .waitingFirstFrame, subtitle: "Ilk kare bekleniyor...")
        waitingStartedAt = waitingStartedAt ?? Date()
        firstProgressObservedAt = nil
        progressSignalCount = 0
        armTimeouts()
    }

    private func armTimeouts() {
        cancelTimers()

        let softTask = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                guard self.state == .waitingFirstFrame else { return }
                self.loadingTitle = "Ilk kare hazırlanıyor..."
                self.loadingSubtitle = "Akis oynaticiya verildi, decode bekleniyor."
                self.log(.softTimeout, details: "elapsed=\(self.elapsedSeconds)")
            }
        }
        softTimeoutWorkItem = softTask
        DispatchQueue.main.asyncAfter(deadline: .now() + policy.firstFrameSoftTimeout, execute: softTask)

        let hardTask = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                guard self.state == .waitingFirstFrame else { return }
                self.log(.hardTimeout, details: "elapsed=\(self.elapsedSeconds) restartCount=\(self.restartCount)")
                if self.restartCount < self.policy.maxAutoRestarts {
                    self.transition(to: .recoveringRestart, subtitle: "Oynatici yumusak restart ile toparlaniyor...")
                    self.loadingTitle = "Akis toparlaniyor..."
                    self.pendingRestartToken = UUID()
                    self.log(.restartRequested, details: "plannedRestartCount=\(self.restartCount + 1)")
                } else {
                    self.transition(
                        to: .failed,
                        subtitle: "Akis baslatilamadi. Geri tusu ile cikis yapip yeniden deneyin."
                    )
                    self.loadingTitle = "Oynatim baslatilamadi"
                    self.log(.failed, details: "hard-timeout reached")
                }
            }
        }
        hardTimeoutWorkItem = hardTask
        DispatchQueue.main.asyncAfter(deadline: .now() + policy.firstFrameHardTimeout, execute: hardTask)
    }

    private func armGraceTimeout() {
        graceTimeoutWorkItem?.cancel()

        let graceTask = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                guard self.state == .extendedWaiting else { return }
                if self.suppressedRecoveryCount <= self.policy.maxSuppressedRecoveries {
                    self.transition(
                        to: .failed,
                        subtitle: "Akis basladi ama ilk kare alinamadi. Geri tusu ile cikis yapip yeniden deneyin."
                    )
                    self.loadingTitle = "Oynatim baslatilamadi"
                    self.log(.failed, details: "extended-waiting timeout elapsed=\(self.elapsedSeconds)")
                }
            }
        }

        graceTimeoutWorkItem = graceTask
        DispatchQueue.main.asyncAfter(deadline: .now() + policy.extendedWaitingGraceTimeout, execute: graceTask)
    }

    private func markFirstFrameReady(event: VLCStartupEvent) {
        guard state != .firstFrameReady else { return }
        cancelTimers()
        transition(to: .firstFrameReady, subtitle: "Oynatma hazir.")
        shouldShowLoadingOverlay = false
        interactionLocked = false
        if !hasUnlockedStartupInteractions {
            hasUnlockedStartupInteractions = true
            DispatchQueue.main.asyncAfter(deadline: .now() + policy.startupRecreateUnlockDelaySeconds) {
                self.isStartupPlayerRecreationLocked = false
            }
        }
        log(event, details: "elapsed=\(elapsedSeconds)")
    }

    private func transition(to newState: VLCStartupState, subtitle: String) {
        if state != newState {
            state = newState
        }
        shouldShowLoadingOverlay = newState != .firstFrameReady
        interactionLocked = newState != .firstFrameReady && newState != .failed
        loadingSubtitle = subtitle
        if newState == .engineStarting || newState == .startupBuffering {
            loadingTitle = "Video hazirlaniyor..."
        } else if newState == .streamAttachReady {
            loadingTitle = "Oynatıcı bağlanıyor..."
        } else if newState == .waitingFirstFrame {
            loadingTitle = "Ilk kare bekleniyor..."
        } else if newState == .extendedWaiting {
            loadingTitle = "Akis bekleniyor..."
        } else if newState == .failed {
            isStartupPlayerRecreationLocked = false
        }
        log(.stageUpdate, details: "state=\(newState)")
    }

    private func cancelTimers() {
        softTimeoutWorkItem?.cancel()
        hardTimeoutWorkItem?.cancel()
        graceTimeoutWorkItem?.cancel()
        softTimeoutWorkItem = nil
        hardTimeoutWorkItem = nil
        graceTimeoutWorkItem = nil
    }

    private var elapsedSeconds: Int {
        guard let waitingStartedAt else { return 0 }
        return Int(Date().timeIntervalSince(waitingStartedAt))
    }

    private func log(_ event: VLCStartupEvent, details: String) {
        AppLogger.debug("[vlc.startup.state] event=\(event.rawValue) \(details)")
    }
}
