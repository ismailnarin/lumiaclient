import AVKit
import Combine
import Foundation

// MARK: - Experimental AV Player Timeline Observer
final class ExperimentalPlayerObserver: ObservableObject {
    let player: AVPlayer
    @Published var currentTime: Double = 0
    @Published var totalTime: Double = 0
    @Published var isPlaying: Bool = true
    @Published var timeControlStatusRaw: Int = AVPlayer.TimeControlStatus.waitingToPlayAtSpecifiedRate.rawValue
    @Published var reasonForWaiting: String = ""
    @Published var itemStatusRaw: Int = AVPlayerItem.Status.unknown.rawValue

    private var timeObserver: Any?
    private var statusObserver: AnyCancellable?
    private var rateObserver: AnyCancellable?
    private var timeControlObserver: AnyCancellable?
    private var waitingReasonObserver: AnyCancellable?
    private var currentItemObserver: AnyCancellable?
    private var itemStatusObserver: AnyCancellable?

    init(player: AVPlayer) {
        self.player = player

        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            self?.currentTime = time.seconds
            if let duration = self?.player.currentItem?.duration.seconds, !duration.isNaN {
                self?.totalTime = duration
            }
        }

        rateObserver = player.publisher(for: \.rate)
            .receive(on: RunLoop.main)
            .sink { [weak self] rate in
                self?.isPlaying = rate > 0
            }

        timeControlObserver = player.publisher(for: \.timeControlStatus)
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                self?.timeControlStatusRaw = status.rawValue
            }

        waitingReasonObserver = player.publisher(for: \.reasonForWaitingToPlay)
            .receive(on: RunLoop.main)
            .sink { [weak self] reason in
                self?.reasonForWaiting = reason?.rawValue ?? ""
            }

        currentItemObserver = player.publisher(for: \.currentItem)
            .receive(on: RunLoop.main)
            .sink { [weak self] item in
                self?.itemStatusRaw = item?.status.rawValue ?? AVPlayerItem.Status.unknown.rawValue
            }

        itemStatusObserver = player.publisher(for: \.currentItem?.status)
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                self?.itemStatusRaw = status?.rawValue ?? AVPlayerItem.Status.unknown.rawValue
            }
    }

    deinit {
        if let timeObserver = timeObserver {
            player.removeTimeObserver(timeObserver)
        }
    }
}

