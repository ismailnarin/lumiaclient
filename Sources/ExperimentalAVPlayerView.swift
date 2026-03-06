import SwiftUI
import AVKit
import Combine

struct ExperimentalPlayerViewHost: View {
    let magnetURI: String
    let mediaTitle: String
    let selectedSource: TorrentSource
    let onFallbackToVLC: () -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var manager = ExperimentalPlaybackManager()
    @State private var loadingStartedAt = Date()
    @State private var displayedSession: ExperimentalPlaybackSession?

    var body: some View {
        ZStack {
            if let displayedSession {
                ExperimentalAVPlayerView(
                    url: displayedSession.hlsServerURL,
                    mediaTitle: mediaTitle,
                    source: selectedSource,
                    downloadProgress: manager.streamProgress,
                    sourceFileSizeText: selectedSource.displaySize,
                    downloadRateBytesPerSec: manager.downloadRateBytesPerSec,
                    connectedSeeders: manager.connectedSeeders,
                    activePeers: manager.activePeers,
                    audioTrackOptions: manager.audioTrackOptions,
                    selectedAudioTrackIndex: manager.selectedAudioTrackIndex,
                    durationHintSeconds: manager.durationHintSeconds,
                    timelineAnchorSeconds: displayedSession.timelineAnchorSeconds,
                    initialSeekSeconds: manager.pendingResumeAfterAudioSwitchSeconds,
                    onInitialSeekApplied: {
                        manager.markAudioSwitchSeekConsumed()
                    },
                    onSelectAudioTrack: { sourceStreamIndex, currentTime in
                        manager.selectAudioTrack(sourceStreamIndex: sourceStreamIndex, resumeTimeSeconds: currentTime)
                    },
                    onSeekAction: { target, current in
                        manager.notifySeekAction(targetSeconds: target, currentPlaybackSeconds: current)
                    },
                    onFirstFrameRendered: {
                        manager.notifyFirstFrameRendered()
                    }
                )
                .id(displayedSession.id)
            }

            if case .failed(let code, let detail) = manager.state {
                failureOverlay(code: code, detail: detail)
            } else if displayedSession == nil {
                loadingOverlay
            } else if shouldShowInlineLoadingOverlay {
                inlineLoadingOverlay
                    .allowsHitTesting(false)
            }
        }
        .onAppear {
            loadingStartedAt = Date()
            displayedSession = nil
            manager.start(magnetURI: magnetURI, hdrHint: selectedSource.hdrHint)
        }
        .onChange(of: manager.state) { newState in
            if case .ready = newState, let session = manager.session {
                displayedSession = session
            } else if case .idle = newState {
                displayedSession = nil
            }
        }
        .onExitCommand {
            dismiss()
        }
        .onDisappear {
            displayedSession = nil
            manager.stop()
        }
    }

    private var loadingOverlay: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        ProgressView()
                            .scaleEffect(0.95)
                            .tint(.white)
                        Text(loadingTitle)
                            .font(.system(size: 24, weight: .heavy))
                            .foregroundColor(.white)
                    }
                    Text(subtitleText)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.white.opacity(0.74))
                }

                Spacer()

                Text("Geçen süre: \(elapsedText)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.10))
                    .clipShape(Capsule())
            }

            progressBar
            stageTimeline
            sourceFacts
            loadingDownloadInfo
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(22)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.black.opacity(0.68), Color.black.opacity(0.28)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .frame(maxWidth: 840, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 28)
        .padding(.vertical, 14)
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(Color.white.opacity(0.24), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.46), radius: 30, y: 16)
    }

    private var loadingTitle: String {
        switch manager.state {
        case .preparingStream:
            return String(format: "Deneysel AV Hazırlanıyor: %%%0.1f", clampedLoadingProgress)
        default:
            return "Deneysel AV Hazırlanıyor"
        }
    }

    private var subtitleText: String {
        switch manager.state {
        case .idle:
            return ""
        case .preparingStream:
            return "Torrent akışı hazırlanıyor..."
        case .startingRemux:
            return manager.isAudioSwitchInProgress ? "Ses hazırlanıyor..." : "FFmpeg remux başlatılıyor..."
        case .switchingAudio:
            return "Ses hazırlanıyor..."
        case .bufferingHLS:
            return "HLS segmentleri bekleniyor..."
        case .ready:
            return ""
        case .failed:
            return ""
        }
    }

    private var shouldShowInlineLoadingOverlay: Bool {
        guard displayedSession != nil else { return false }
        switch manager.state {
        case .startingRemux, .switchingAudio, .bufferingHLS:
            return true
        default:
            return false
        }
    }

    private var inlineLoadingOverlay: some View {
        VStack {
            Spacer()
            HStack(spacing: 10) {
                ProgressView()
                    .scaleEffect(0.85)
                    .tint(.white)
                Text(subtitleText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white.opacity(0.92))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.58))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.22), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.bottom, 44)
        }
    }

    private func failureOverlay(code: ExperimentalPlaybackErrorCode, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Deneysel oynatıcı açılamadı")
                .font(.title3.weight(.bold))
                .foregroundColor(.white)

            Text(code.displayMessage)
                .font(.body)
                .foregroundColor(.white.opacity(0.85))

            Text(detail)
                .font(.caption)
                .foregroundColor(.white.opacity(0.55))
                .lineLimit(4)

            HStack(spacing: 12) {
                Button {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        onFallbackToVLC()
                    }
                } label: {
                    Text("VLC ile Aç")
                        .font(.headline.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.18))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(24)
        .frame(maxWidth: 880, alignment: .leading)
        .background(Color.black.opacity(0.78))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - Detailed UI Components

    private var elapsedText: String {
        let elapsed = Int(Date().timeIntervalSince(loadingStartedAt))
        let minutes = elapsed / 60
        let seconds = elapsed % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private var progressFraction: CGFloat {
        CGFloat(min(max(manager.streamProgress / 100.0, 0.0), 1.0))
    }

    private var clampedLoadingProgress: Double {
        min(max(manager.streamProgress, 0.0), 100.0)
    }

    private var progressBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Deneysel hazırlık")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white.opacity(0.86))
                Spacer()
                Text(String(format: "%%%0.1f", clampedLoadingProgress))
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(.white.opacity(0.9))
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.96), Color.white.opacity(0.72)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(10, proxy.size.width * progressFraction))
                }
            }
            .frame(height: 10)
        }
    }

    private var stageTimeline: some View {
        HStack(spacing: 10) {
            let items: [(state: ExperimentalPlaybackState?, title: String)] = [
                (nil, "Motor"), // Simplified, engine state belongs to stream preparing
                (nil, "Akış"),
                (nil, "Remux"),
                (nil, "HLS Segment")
            ]
            
            ForEach(0..<4) { idx in
                let title = items[idx].title
                let stateConfig = resolveStageState(for: idx)

                HStack(spacing: 8) {
                    Image(systemName: stateConfig.icon)
                        .font(.caption.weight(.bold))
                    Text(title)
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                }
                .foregroundColor(stateConfig.foreground)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(stateConfig.background)
                .clipShape(Capsule())
            }
        }
    }

    private func resolveStageState(for rank: Int) -> (icon: String, foreground: Color, background: Color) {
        var activeRank = 0
        switch manager.state {
        case .idle: activeRank = -1
        case .preparingStream: activeRank = 1 // Motor & Akış
        case .startingRemux: activeRank = 2
        case .switchingAudio: activeRank = 2
        case .bufferingHLS: activeRank = 3
        case .ready: activeRank = 4
        case .failed: activeRank = 0
        }

        if rank < activeRank {
            return ("checkmark", .white.opacity(0.95), Color.white.opacity(0.18))
        } else if rank == activeRank {
            return ("waveform.path.ecg", .white.opacity(0.98), Color.white.opacity(0.24))
        } else {
            return ("circle", .white.opacity(0.62), Color.white.opacity(0.08))
        }
    }

    private var sourceFacts: some View {
        HStack(spacing: 10) {
            factChip("Kalite", selectedSource.displayResolution)
            factChip("HDR", selectedSource.hdrHint.rawValue)
            factChip("Boyut", selectedSource.displaySize)
            factChip("Seed", selectedSource.seeders)
        }
    }

    private func factChip(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.caption2.weight(.bold))
                .foregroundColor(.white.opacity(0.62))
            Text(value)
                .font(.caption.weight(.bold))
                .foregroundColor(.white.opacity(0.92))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var loadingDownloadInfo: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundColor(.white.opacity(0.92))
                Text("İndirme Bilgisi")
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white.opacity(0.92))
            }

            HStack(spacing: 10) {
                Text(loadingDownloadedSummaryText)
                Text("•")
                Text("Hız \(loadingDownloadRateText)")
                Text("•")
                Text("Seed \(loadingSeedersText)")
                Text("•")
                Text("Peer \(loadingPeersText)")
            }
            .font(.caption2.weight(.semibold))
            .foregroundColor(.white.opacity(0.76))
            .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var loadingDownloadedSummaryText: String {
        let percentText = String(format: "%%%0.1f", clampedLoadingProgress)

        if manager.largestFileCompletedBytes > 0 {
            let downloaded = byteCountString(manager.largestFileCompletedBytes)
            if manager.largestFileLengthBytes > 0 {
                let total = byteCountString(manager.largestFileLengthBytes)
                return "\(percentText) • \(downloaded) / \(total)"
            }
            return "\(percentText) • \(downloaded)"
        }

        guard let totalGB = parseTotalGigabytes(from: selectedSource.displaySize) else { return percentText }
        let downloadedGB = totalGB * (clampedLoadingProgress / 100.0)
        return "\(percentText) • \(formatDataSize(gigabytes: downloadedGB)) / \(formatDataSize(gigabytes: totalGB))"
    }

    private var loadingDownloadRateText: String {
        let rate = manager.downloadRateBytesPerSec
        guard rate > 0 else { return "--" }
        if rate >= 1024 * 1024 * 1024 {
            return String(format: "%.2f GB/s", rate / (1024 * 1024 * 1024))
        }
        if rate >= 1024 * 1024 {
            return String(format: "%.2f MB/s", rate / (1024 * 1024))
        }
        if rate >= 1024 {
            return String(format: "%.0f KB/s", rate / 1024)
        }
        return String(format: "%.0f B/s", rate)
    }

    private var loadingSeedersText: String {
        manager.connectedSeeders > 0 ? "\(manager.connectedSeeders)" : selectedSource.seeders
    }

    private var loadingPeersText: String {
        manager.activePeers >= 0 ? "\(manager.activePeers)" : "-"
    }

    private func parseTotalGigabytes(from text: String) -> Double? {
        let pattern = #"([0-9]+(?:\.[0-9]+)?)\s*(GB|MB)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let nsText = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)),
              match.numberOfRanges >= 3 else { return nil }

        let valueRaw = nsText.substring(with: match.range(at: 1))
        let unitRaw = nsText.substring(with: match.range(at: 2)).uppercased()
        guard let value = Double(valueRaw) else { return nil }
        if unitRaw == "GB" { return value }
        if unitRaw == "MB" { return value / 1024.0 }
        return nil
    }

    private func formatDataSize(gigabytes: Double) -> String {
        if gigabytes >= 1.0 {
            return String(format: "%.2f GB", gigabytes)
        }
        let mb = gigabytes * 1024.0
        return String(format: "%.0f MB", mb)
    }

    private func byteCountString(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB, .useKB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: max(0, bytes))
    }
}

private extension FourCharCode {
    var fourCharCodeString: String {
        let bytes: [CChar] = [
            CChar((self >> 24) & 0xff),
            CChar((self >> 16) & 0xff),
            CChar((self >> 8) & 0xff),
            CChar(self & 0xff),
            0
        ]
        return String(cString: bytes)
    }
}

private extension ExperimentalAVPlayerView {
    static func resolveHUDAutoHideSeconds() -> Double {
        let raw = ProcessInfo.processInfo.environment["REMOTE_AV_HUD_AUTO_HIDE_SEC"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let value = Double(raw), value >= 2, value <= 30 {
            return value
        }
        return 6
    }
}

// MARK: - Native AVPlayer Wrapper Without Controls
struct AVPlayerControllerRepresentable: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = false
        controller.allowsPictureInPicturePlayback = false
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        uiViewController.player = player
    }
}

// MARK: - Experimental Custom HUD Player View
struct ExperimentalAVPlayerView: View {
    let url: URL
    let mediaTitle: String
    let source: TorrentSource
    
    var downloadProgress: Double? = nil
    var sourceFileSizeText: String? = nil
    var downloadRateBytesPerSec: Double? = nil
    var connectedSeeders: Int? = nil
    var activePeers: Int? = nil
    var audioTrackOptions: [AudioTrackOption] = []
    var selectedAudioTrackIndex: Int? = nil
    var subtitleTrackOptions: [(index: Int, name: String)] = []
    var selectedSubtitleTrackIndex: Int = -1
    var activeRemoteSubtitleURL: URL? = nil
    var durationHintSeconds: Double? = nil
    var timelineAnchorSeconds: Double = 0
    var serverAuthoritativeSeek: Bool = false
    var isSeekPending: Bool = false
    var seekStateLabel: String? = nil
    var seekOverlayMessage: String? = nil
    var initialSeekSeconds: Double? = nil
    var onInitialSeekApplied: (() -> Void)? = nil
    var onSelectAudioTrack: ((Int, Double) -> Void)? = nil
    var onSelectSubtitleTrack: ((Int, Double) -> Void)? = nil
    var onSubtitleDelayChanged: ((Int) -> Void)? = nil
    var onExternalSubtitleSelected: ((URL) -> Void)? = nil
    var onSeekAction: ((Double, Double) -> Void)? = nil
    var onFirstFrameRendered: (() -> Void)? = nil
    var onPlayerDebugEvent: ((String, String, [String: String]) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    @State private var player: AVPlayer = AVPlayer()
    @StateObject private var observer: ExperimentalPlayerObserver
    
    // HUD State
    @State private var showControls: Bool = true
    @State private var hideControlsTimer: Timer?
    @FocusState private var hiddenControlsFocus: Bool
    @FocusState private var focusedHUDControl: PlayerHUDFocusTarget?
    
    // Modals
    @State private var showSubtitleSheet: Bool = false
    @State private var showAudioSheet: Bool = false
    @State private var suppressExitUntil: Date = .distantPast

    // Audio/Subtitle State
    @State private var selectedAudioTrack: Int = -1
    @State private var subtitleStyle: SubtitleStyleSettings = .defaults
    @State private var appliedSubtitleStyle: SubtitleStyleSettings = .defaults
    @State private var subtitleTracks: [(index: Int, name: String)] = []
    @State private var selectedSubtitleTrack: Int = Int.min
    @State private var externalSubtitleURL: URL?
    @State private var downloadedSubtitleURLs: [Int: URL] = [:]
    @State private var downloadedSubtitleMetadata: [Int: DownloadedSubtitleMetadata] = [:]
    @State private var selectedDownloadedSubtitleFileID: Int?
    @State private var currentSubtitleText: String = ""
    @State private var subtitleDelayMs: Int = 0
    @State private var didApplyInitialSeek = false
    @State private var didNotifyFirstFrameRendered = false
    @State private var timelinePreviewSeconds: Double?
    @State private var initialSeekRetryTask: Task<Void, Never>?
    @State private var pendingNativeSubtitleApply = false
    @State private var lastPlayerHeartbeatSecond: Int = -1
    @State private var lastMonotonicGlobalSeconds: Double = 0
    @State private var seekStabilizationUntil: Date = .distantPast
    @State private var showWaitingChip = false
    @State private var waitingIndicatorTask: Task<Void, Never>?
    @State private var lastLocalSeekCommitTarget: Double?
    @State private var lastLocalSeekCommitAt: Date?
    @State private var currentStreamIdentity: String?
    @State private var playbackStalledObserver: NSObjectProtocol?
    @State private var playbackFailedObserver: NSObjectProtocol?
    private let hudAutoHideSeconds = ExperimentalAVPlayerView.resolveHUDAutoHideSeconds()

    init(
        url: URL,
        mediaTitle: String,
        source: TorrentSource,
        downloadProgress: Double? = nil,
        sourceFileSizeText: String? = nil,
        downloadRateBytesPerSec: Double? = nil,
        connectedSeeders: Int? = nil,
        activePeers: Int? = nil,
        audioTrackOptions: [AudioTrackOption] = [],
        selectedAudioTrackIndex: Int? = nil,
        subtitleTrackOptions: [(index: Int, name: String)] = [],
        selectedSubtitleTrackIndex: Int = -1,
        activeRemoteSubtitleURL: URL? = nil,
        durationHintSeconds: Double? = nil,
        timelineAnchorSeconds: Double = 0,
        serverAuthoritativeSeek: Bool = false,
        isSeekPending: Bool = false,
        seekStateLabel: String? = nil,
        seekOverlayMessage: String? = nil,
        initialSeekSeconds: Double? = nil,
        onInitialSeekApplied: (() -> Void)? = nil,
        onSelectAudioTrack: ((Int, Double) -> Void)? = nil,
        onSelectSubtitleTrack: ((Int, Double) -> Void)? = nil,
        onSubtitleDelayChanged: ((Int) -> Void)? = nil,
        onExternalSubtitleSelected: ((URL) -> Void)? = nil,
        onSeekAction: ((Double, Double) -> Void)? = nil,
        onFirstFrameRendered: (() -> Void)? = nil,
        onPlayerDebugEvent: ((String, String, [String: String]) -> Void)? = nil
    ) {
        self.url = url
        self.mediaTitle = mediaTitle
        self.source = source
        self.downloadProgress = downloadProgress
        self.sourceFileSizeText = sourceFileSizeText
        self.downloadRateBytesPerSec = downloadRateBytesPerSec
        self.connectedSeeders = connectedSeeders
        self.activePeers = activePeers
        self.audioTrackOptions = audioTrackOptions
        self.selectedAudioTrackIndex = selectedAudioTrackIndex
        self.subtitleTrackOptions = subtitleTrackOptions
        self.selectedSubtitleTrackIndex = selectedSubtitleTrackIndex
        self.activeRemoteSubtitleURL = activeRemoteSubtitleURL
        self.durationHintSeconds = durationHintSeconds
        self.timelineAnchorSeconds = max(0, timelineAnchorSeconds)
        self.serverAuthoritativeSeek = serverAuthoritativeSeek
        self.isSeekPending = isSeekPending
        self.seekStateLabel = seekStateLabel
        self.seekOverlayMessage = seekOverlayMessage
        self.initialSeekSeconds = initialSeekSeconds
        self.onInitialSeekApplied = onInitialSeekApplied
        self.onSelectAudioTrack = onSelectAudioTrack
        self.onSelectSubtitleTrack = onSelectSubtitleTrack
        self.onSubtitleDelayChanged = onSubtitleDelayChanged
        self.onExternalSubtitleSelected = onExternalSubtitleSelected
        self.onSeekAction = onSeekAction
        self.onFirstFrameRendered = onFirstFrameRendered
        self.onPlayerDebugEvent = onPlayerDebugEvent

        let p = AVPlayer(url: url)
        self._player = State(initialValue: p)
        self._observer = StateObject(wrappedValue: ExperimentalPlayerObserver(player: p))
        self._selectedAudioTrack = State(initialValue: selectedAudioTrackIndex ?? audioTrackOptions.first?.sourceStreamIndex ?? -1)
        self._subtitleTracks = State(initialValue: subtitleTrackOptions)
        self._selectedSubtitleTrack = State(initialValue: selectedSubtitleTrackIndex)
    }

    var body: some View {
        GeometryReader { proxy in
            let hudCanRender = proxy.size.width > 480 && proxy.size.height > 240

            ZStack {
                AVPlayerControllerRepresentable(player: player)
                    .ignoresSafeArea()

                // Subtitle Display Layer
                if !usesNativeSubtitleRendering && !currentSubtitleText.isEmpty {
                    VStack {
                        Spacer()
                        Text(currentSubtitleText)
                            .font(.system(size: appliedSubtitleStyle.clampedFontSize, weight: subtitleFontWeight))
                            .foregroundColor(textColor)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                            .padding(.vertical, 20)
                            .background(
                                backgroundColor
                                    .cornerRadius(12)
                                    .opacity(appliedSubtitleStyle.clampedBackgroundOpacity)
                            )
                            .shadow(color: .black.opacity(appliedSubtitleStyle.clampedFontWeight == .bold ? 0.8 : 0.4), radius: 4, x: 0, y: 2)
                            .padding(.bottom, showControls ? 220 : 60)
                    }
                }

                if hudCanRender && showControls && !isAnyModalOpen {
                    topHUD
                        .transition(.opacity)
                        .allowsHitTesting(false)

                    bottomHUD
                        .transition(.opacity)
                        .edgesIgnoringSafeArea(.bottom)
                }

                if isBlockingSeekOverlayActive {
                    seekBlockingOverlay
                        .transition(.opacity)
                }

                if showSubtitleSheet {
                    Color.black.opacity(0.68).edgesIgnoringSafeArea(.all).transition(.opacity)
                    SubtitleSelectionView(
                        embeddedTracks: subtitleTracks,
                        selectedSubtitleTrack: $selectedSubtitleTrack,
                        externalSubtitleURL: $externalSubtitleURL,
                        downloadedSubtitleURLs: $downloadedSubtitleURLs,
                        downloadedSubtitleMetadata: $downloadedSubtitleMetadata,
                        selectedDownloadedSubtitleFileID: $selectedDownloadedSubtitleFileID,
                        subtitleStyle: $subtitleStyle,
                        mediaTitle: mediaTitle,
                        suggestedSearchQuery: mediaTitle,
                        contextLabel: source.behaviorHints?.filename,
                        onClose: {
                            suppressExitForMoment()
                            closeSubtitleSheet(focus: .subtitles)
                        }
                    )
                    .frame(maxWidth: 1080, maxHeight: 760)
                    .background(Color.black.opacity(0.88))
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 1))
                    .padding(.vertical, 30)
                    .zIndex(10)
                    .transition(.opacity)
                    .focusSection()
                }

                if showAudioSheet {
                    Color.black.opacity(0.68).edgesIgnoringSafeArea(.all).transition(.opacity)
                    AudioTrackSelectionSheet(
                        audioTracks: availableAudioTracks,
                        selectedAudioTrack: $selectedAudioTrack,
                        onTrackSelected: { selected in
                            requestAudioSwitch(to: selected)
                        },
                        onClose: {
                            suppressExitForMoment()
                            closeAudioSheet(focus: .audio)
                        }
                    )
                    .frame(maxWidth: 1040, maxHeight: 820)
                    .background(Color.black.opacity(0.9))
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 1))
                    .padding(.vertical, 36)
                    .zIndex(10)
                    .transition(.opacity)
                    .focusSection()
                }

                if !showControls && !isAnyModalOpen {
                    Color.clear
                        .contentShape(Rectangle())
                        .focusable(true)
                        .focused($hiddenControlsFocus)
                        .onMoveCommand { direction in
                            if direction == .down {
                                noteHUDInteraction()
                            }
                        }
                        .onPlayPauseCommand {
                            noteHUDInteraction()
                        }
                }
            }
        }
        .onAppear {
            loadPlayerItem(for: url, forceReplace: player.currentItem == nil)
            player.play()
            selectedAudioTrack = selectedAudioTrackIndex ?? audioTrackOptions.first?.sourceStreamIndex ?? -1
            if !subtitleTrackOptions.isEmpty {
                subtitleTracks = subtitleTrackOptions
                selectedSubtitleTrack = selectedSubtitleTrackIndex
            }
            didApplyInitialSeek = false
            didNotifyFirstFrameRendered = false
            timelinePreviewSeconds = nil
            lastMonotonicGlobalSeconds = 0
            seekStabilizationUntil = .distantPast
            showWaitingChip = false
            lastLocalSeekCommitTarget = nil
            lastLocalSeekCommitAt = nil
            currentStreamIdentity = streamIdentity(for: url)
            resetHideTimer()
            ensureHUDFocusTarget()
            logPlayerEvent("player", "view_appear", [:])
            attachPlaybackObservers()
            if subtitleTrackOptions.isEmpty, let item = player.currentItem {
                extractSubtitleTracks(from: item)
            }
            if !usesNativeSubtitleRendering, let activeRemoteSubtitleURL {
                loadSubtitleDocument(from: activeRemoteSubtitleURL)
            }
            if usesNativeSubtitleRendering, selectedSubtitleTrack >= 0 {
                pendingNativeSubtitleApply = true
            }
            applyInitialSeekIfNeeded()
        }
        .onChange(of: url) { newURL in
            let newIdentity = streamIdentity(for: newURL)
            let isNewStream = currentStreamIdentity != newIdentity
            currentStreamIdentity = newIdentity
            loadPlayerItem(for: newURL, forceReplace: true)
            didApplyInitialSeek = false
            didNotifyFirstFrameRendered = false
            timelinePreviewSeconds = nil
            if isNewStream {
                lastMonotonicGlobalSeconds = 0
            }
            seekStabilizationUntil = Date().addingTimeInterval(2)
            showWaitingChip = false
            pendingNativeSubtitleApply = usesNativeSubtitleRendering && selectedSubtitleTrack >= 0
            applyInitialSeekIfNeeded()
            player.play()
        }
        .onDisappear {
            initialSeekRetryTask?.cancel()
            initialSeekRetryTask = nil
            waitingIndicatorTask?.cancel()
            waitingIndicatorTask = nil
            detachPlaybackObservers()
            logPlayerEvent("player", "view_disappear", [:])
            player.pause()
            hideControlsTimer?.invalidate()
        }
        .onChange(of: observer.currentTime) { time in
            if !didNotifyFirstFrameRendered && time > 0.01 {
                didNotifyFirstFrameRendered = true
                logPlayerEvent("player", "first_frame_rendered", [
                    "currentTime": String(format: "%.3f", time),
                    "timeControlStatus": "\(observer.timeControlStatusRaw)"
                ])
                onFirstFrameRendered?()
            }
            let actualPlaybackSeconds = resolvedGlobalPlaybackSeconds()
            if Date() < seekStabilizationUntil, abs(actualPlaybackSeconds - lastMonotonicGlobalSeconds) > 20 {
                let clamped = max(lastMonotonicGlobalSeconds, min(actualPlaybackSeconds, lastMonotonicGlobalSeconds + 20))
                logPlayerEvent("timeline", "drift_guard_applied", [
                    "last": String(format: "%.3f", lastMonotonicGlobalSeconds),
                    "incoming": String(format: "%.3f", actualPlaybackSeconds),
                    "clamped": String(format: "%.3f", clamped)
                ])
                logPlayerEvent("timeline", "drift_clamped", [
                    "reason": "seek_stabilization_window",
                    "anchor_before": String(format: "%.3f", lastMonotonicGlobalSeconds),
                    "anchor_after": String(format: "%.3f", clamped)
                ])
                lastMonotonicGlobalSeconds = clamped
            } else {
                lastMonotonicGlobalSeconds = max(lastMonotonicGlobalSeconds, actualPlaybackSeconds)
            }
            let heartbeatSecond = Int(actualPlaybackSeconds.rounded(.down))
            if heartbeatSecond != lastPlayerHeartbeatSecond {
                lastPlayerHeartbeatSecond = heartbeatSecond
                logPlayerEvent("player", "heartbeat", [
                    "globalSeconds": String(format: "%.3f", actualPlaybackSeconds),
                    "itemSeconds": String(format: "%.3f", max(0, effectiveObservedItemSeconds)),
                    "isPlaying": observer.isPlaying ? "1" : "0",
                    "timeControlStatus": "\(observer.timeControlStatusRaw)",
                    "waitingReason": observer.reasonForWaiting
                ])
            }
            if let preview = timelinePreviewSeconds, abs(preview - actualPlaybackSeconds) <= 1.0 {
                timelinePreviewSeconds = nil
            }
            applyInitialSeekIfNeeded()
            if usesNativeSubtitleRendering {
                if pendingNativeSubtitleApply && observer.currentTime > 0.05 {
                    applyNativeSubtitleSelectionIfNeeded()
                }
            } else {
                updateSubtitles(for: effectiveCurrentSeconds)
            }
        }
        .onChange(of: selectedSubtitleTrack) { trackId in
            if trackId == Int.max {
                onSelectSubtitleTrack?(-1, effectiveCurrentSeconds)
                if usesNativeSubtitleRendering {
                    deselectNativeSubtitle()
                } else {
                    selectSubtitleTrack(id: -1)
                }
                return
            }
            onSelectSubtitleTrack?(trackId, effectiveCurrentSeconds)
            if usesNativeSubtitleRendering {
                pendingNativeSubtitleApply = trackId >= 0
                applyNativeSubtitleSelectionIfNeeded()
            } else {
                selectSubtitleTrack(id: trackId)
            }
            if trackId >= 0 {
                externalSubtitleURL = nil
                currentSubtitleText = ""
            }
        }
        .onChange(of: externalSubtitleURL) { url in
            if url != nil {
                if selectedSubtitleTrack != Int.max {
                    selectedSubtitleTrack = Int.max
                }
                if !usesNativeSubtitleRendering {
                    loadExternalSubtitles()
                }
                if let url {
                    onExternalSubtitleSelected?(url)
                }
            } else {
                currentSubtitleText = ""
                parsedSubtitles = []
            }
        }
        .onChange(of: subtitleDelayMs) { newDelay in
            onSubtitleDelayChanged?(newDelay)
        }
        .onChange(of: selectedAudioTrackIndex) { newValue in
            guard let newValue else { return }
            if selectedAudioTrack != newValue {
                selectedAudioTrack = newValue
            }
        }
        .onChange(of: subtitleTrackOptions.count) { newCount in
            guard newCount > 0 else { return }
            subtitleTracks = subtitleTrackOptions
        }
        .onChange(of: selectedSubtitleTrackIndex) { newValue in
            selectedSubtitleTrack = newValue
        }
        .onChange(of: activeRemoteSubtitleURL?.absoluteString) { _ in
            if usesNativeSubtitleRendering {
                pendingNativeSubtitleApply = selectedSubtitleTrack >= 0
                applyNativeSubtitleSelectionIfNeeded()
                return
            }
            guard let activeRemoteSubtitleURL else {
                parsedSubtitles = []
                currentSubtitleText = ""
                return
            }
            loadSubtitleDocument(from: activeRemoteSubtitleURL)
        }
        .onChange(of: observer.totalTime) { _ in
            applyInitialSeekIfNeeded()
        }
        .onChange(of: timelineAnchorSeconds) { _ in
            seekStabilizationUntil = Date().addingTimeInterval(2)
            lastMonotonicGlobalSeconds = max(lastMonotonicGlobalSeconds, timelineAnchorSeconds)
        }
        .onExitCommand {
            if Date() < suppressExitUntil { return }
            if focusedHUDControl == .timeline, timelinePreviewSeconds != nil {
                timelinePreviewSeconds = nil
                return
            }
            if showSubtitleSheet { closeSubtitleSheet(focus: .subtitles); return }
            if showAudioSheet { closeAudioSheet(focus: .audio); return }
            if showControls { dismiss() } else { revealControls() }
        }
        .onPlayPauseCommand {
            if isAnyModalOpen || isBlockingSeekOverlayActive { return }
            togglePlayback()
            noteHUDInteraction()
        }
        .onMoveCommand { _ in
            if isAnyModalOpen || isBlockingSeekOverlayActive { return }
            noteHUDInteraction()
        }
        .onChange(of: observer.timeControlStatusRaw) { newValue in
            waitingIndicatorTask?.cancel()
            waitingIndicatorTask = nil
            if newValue == AVPlayer.TimeControlStatus.waitingToPlayAtSpecifiedRate.rawValue {
                waitingIndicatorTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled else { return }
                    guard observer.timeControlStatusRaw == AVPlayer.TimeControlStatus.waitingToPlayAtSpecifiedRate.rawValue else { return }
                    showWaitingChip = true
                }
            } else {
                showWaitingChip = false
            }
            logPlayerEvent("player", "time_control_status", [
                "value": "\(newValue)",
                "reason": observer.reasonForWaiting
            ])
        }
        .onChange(of: observer.itemStatusRaw) { newValue in
            logPlayerEvent("player", "item_status", [
                "value": "\(newValue)"
            ])
            if newValue == AVPlayerItem.Status.readyToPlay.rawValue {
                logCurrentItemVideoDiagnostics()
            }
        }
    }

    // MARK: - Playback Controls
    private func togglePlayback() {
        if isBlockingSeekOverlayActive { return }
        if observer.isPlaying {
            player.pause()
        } else {
            player.play()
        }
    }

    private func seekTo(_ target: Double, notifyManager: Bool = true) {
        if isBlockingSeekOverlayActive { return }
        let currentGlobal = effectiveCurrentSeconds
        let clampedGlobal = clampSeekTarget(target)
        if notifyManager,
           let lastTarget = lastLocalSeekCommitTarget,
           let lastAt = lastLocalSeekCommitAt,
           abs(lastTarget - clampedGlobal) <= 0.5,
           Date().timeIntervalSince(lastAt) <= 0.5 {
            logPlayerEvent("seek", "local_commit_dropped_duplicate", [
                "target": String(format: "%.3f", clampedGlobal)
            ])
            return
        }
        logPlayerEvent("seek", "seek_request", [
            "target": String(format: "%.3f", clampedGlobal),
            "notifyManager": notifyManager ? "1" : "0"
        ])
        if !(serverAuthoritativeSeek && notifyManager) {
            let localTarget = max(0, clampedGlobal - timelineAnchorSeconds)
            let cmTime = CMTime(seconds: localTarget, preferredTimescale: 600)
            player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if notifyManager {
            lastLocalSeekCommitTarget = clampedGlobal
            lastLocalSeekCommitAt = Date()
            onSeekAction?(clampedGlobal, currentGlobal)
        }
    }

    private func loadPlayerItem(for sourceURL: URL, forceReplace: Bool) {
        if !forceReplace, player.currentItem != nil { return }
        let item = AVPlayerItem(url: sourceURL)
        let titleMetadata = AVMutableMetadataItem()
        titleMetadata.identifier = .commonIdentifierTitle
        titleMetadata.value = mediaTitle as NSString
        titleMetadata.extendedLanguageTag = "und"
        item.externalMetadata = [titleMetadata]
        player.replaceCurrentItem(with: item)
        logPlayerEvent("player", "item_attached", [
            "url": sourceURL.absoluteString
        ])
        if subtitleTrackOptions.isEmpty {
            extractSubtitleTracks(from: item)
        }
    }

    // MARK: - HUD & Modals
    private var isAnyModalOpen: Bool { showSubtitleSheet || showAudioSheet }
    private var isBlockingSeekOverlayActive: Bool {
        serverAuthoritativeSeek && isSeekPending
    }
    private var availableAudioTracks: [(index: Int, name: String)] {
        audioTrackOptions.map { option in
            (index: option.sourceStreamIndex, name: option.displayName)
        }
    }

    private func revealControls() {
        withAnimation(.easeOut(duration: 0.2)) { showControls = true }
        ensureHUDFocusTarget()
    }

    private func noteHUDInteraction() {
        revealControls()
        resetHideTimer()
    }

    private func ensureHUDFocusTarget() {
        guard showControls, !isAnyModalOpen else { return }
        DispatchQueue.main.async {
            if focusedHUDControl == nil {
                focusedHUDControl = .playPause
            }
        }
    }

    private func resetHideTimer() {
        hideControlsTimer?.invalidate()
        guard observer.isPlaying && !isAnyModalOpen else { return }
        hideControlsTimer = Timer.scheduledTimer(withTimeInterval: hudAutoHideSeconds, repeats: false) { _ in
            withAnimation { self.showControls = false }
        }
    }

    private func suppressExitForMoment() {
        suppressExitUntil = Date().addingTimeInterval(0.25)
    }

    private func closeSubtitleSheet(focus: PlayerHUDFocusTarget?) {
        showSubtitleSheet = false
        noteHUDInteraction()
        if let focus { focusedHUDControl = focus }
        appliedSubtitleStyle = subtitleStyle
    }

    private func closeAudioSheet(focus: PlayerHUDFocusTarget?) {
        showAudioSheet = false
        noteHUDInteraction()
        if let focus { focusedHUDControl = focus }
    }

    private func requestAudioSwitch(to sourceStreamIndex: Int) {
        if isBlockingSeekOverlayActive { return }
        guard sourceStreamIndex >= 0 else { return }
        logPlayerEvent("audio", "switch_request", ["track": "\(sourceStreamIndex)"])
        onSelectAudioTrack?(sourceStreamIndex, effectiveCurrentSeconds)
    }

    private func applyInitialSeekIfNeeded() {
        guard !didApplyInitialSeek else { return }
        guard let initialSeekSeconds, initialSeekSeconds > 0.5 else { return }
        guard let item = player.currentItem else { return }
        guard item.status == .readyToPlay else {
            scheduleInitialSeekRetry()
            return
        }

        let targetSeconds = clampSeekTarget(initialSeekSeconds)
        seekTo(targetSeconds, notifyManager: false)
        didApplyInitialSeek = true
        initialSeekRetryTask?.cancel()
        initialSeekRetryTask = nil
        onInitialSeekApplied?()
    }

    private func scheduleInitialSeekRetry() {
        guard initialSeekRetryTask == nil else { return }
        initialSeekRetryTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            initialSeekRetryTask = nil
            applyInitialSeekIfNeeded()
        }
    }

    private func clampSeekTarget(_ target: Double) -> Double {
        let normalizedTarget = max(0, target.isFinite ? target : 0)
        let upperBound = effectiveSeekUpperBound
        guard upperBound > 0 else { return normalizedTarget }
        return min(normalizedTarget, upperBound)
    }

    private func handleMainHUDMove(from target: PlayerHUDFocusTarget, direction: MoveCommandDirection) {
        if isBlockingSeekOverlayActive { return }
        noteHUDInteraction()
        switch direction {
        case .up:
            focusedHUDControl = .timeline
        case .down:
            focusedHUDControl = .syncMinus
        default:
            break
        }
    }

    private func handleTimelineMove(_ direction: MoveCommandDirection) {
        if isBlockingSeekOverlayActive { return }
        noteHUDInteraction()
        if direction == .down {
            focusedHUDControl = .playPause
        }
    }

    private func handleSyncHUDMove(from target: PlayerHUDFocusTarget, direction: MoveCommandDirection) {
        if isBlockingSeekOverlayActive { return }
        noteHUDInteraction()
        if direction == .up {
            focusedHUDControl = (target == .syncMinus) ? .playPause : .subtitles
        }
    }

    // MARK: - HUD Views
    private var playerDurationSeconds: Double {
        let duration = observer.totalTime
        guard duration.isFinite, duration > 0 else { return 0 }
        return duration
    }

    private var seekableRangeEndSeconds: Double {
        guard let seekableRange = player.currentItem?.seekableTimeRanges.last?.timeRangeValue else {
            return 0
        }
        let end = timelineAnchorSeconds + seekableRange.start.seconds + seekableRange.duration.seconds
        guard end.isFinite else { return 0 }
        return max(0, end)
    }

    private var effectiveTotalSeconds: Double {
        if let durationHintSeconds, durationHintSeconds.isFinite, durationHintSeconds > 0.5 {
            return durationHintSeconds
        }
        if playerDurationSeconds > 0.5 {
            return playerDurationSeconds
        }
        if seekableRangeEndSeconds > 0.5 {
            return seekableRangeEndSeconds
        }
        return max(0, timelinePreviewSeconds ?? observer.currentTime)
    }

    private var effectiveObservedItemSeconds: Double {
        if observer.itemStatusRaw != AVPlayerItem.Status.readyToPlay.rawValue || isBlockingSeekOverlayActive {
            return 0
        }
        let value = max(0, observer.currentTime)
        return value.isFinite ? value : 0
    }

    private func resolvedGlobalPlaybackSeconds() -> Double {
        let value = max(0, timelineAnchorSeconds + effectiveObservedItemSeconds)
        return value.isFinite ? value : max(0, timelineAnchorSeconds)
    }

    private var effectiveCurrentSeconds: Double {
        let base = timelinePreviewSeconds ?? resolvedGlobalPlaybackSeconds()
        let safeBase = max(0, base.isFinite ? base : 0)
        let total = effectiveTotalSeconds
        guard total > 0.5 else { return safeBase }
        return min(safeBase, total)
    }

    private var effectiveSeekUpperBound: Double {
        let total = effectiveTotalSeconds
        guard total > 0.5 else { return 0 }
        return max(0, total - 0.001)
    }

    private var topHUD: some View {
        VStack {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(mediaTitle).font(.title2.weight(.heavy)).foregroundColor(.white).lineLimit(1)
                    HStack(spacing: 8) {
                        hudChip(icon: "play.rectangle.fill", text: "Native AVPlayer")
                        hudChip(icon: "display", text: source.displayResolution)
                    }
                }

                Spacer(minLength: 20)

                if downloadProgress != nil {
                    downloadHUDCard
                }

                if serverAuthoritativeSeek && isSeekPending {
                    hudChip(icon: "arrow.triangle.2.circlepath", text: "Seek uygulanıyor")
                }
                if showWaitingChip {
                    hudChip(icon: "hourglass", text: "Buffering")
                }
            }
            .padding(.top, 30).padding(.horizontal, 34)
            Spacer()
        }
    }

    private var bottomHUD: some View {
        VStack {
            Spacer()
            VStack(spacing: 16) {
                ProgressSlider(
                    value: Binding(
                        get: { Float(effectiveCurrentSeconds) },
                        set: { newValue in
                            timelinePreviewSeconds = Double(newValue)
                        }
                    ),
                    total: Float(effectiveTotalSeconds),
                    focusTarget: .timeline,
                    focusedControl: $focusedHUDControl,
                    requiresExplicitCommit: serverAuthoritativeSeek,
                    onMoveCommandHandler: { direction in
                        guard !isBlockingSeekOverlayActive else { return }
                        noteHUDInteraction()
                        handleTimelineMove(direction)
                    },
                    onPreviewChange: { val in
                        guard !isBlockingSeekOverlayActive else { return }
                        timelinePreviewSeconds = Double(val)
                        logPlayerEvent("seek", "preview_update", ["target": String(format: "%.3f", Double(val))])
                        noteHUDInteraction()
                    },
                    onCommit: { val in
                        guard !isBlockingSeekOverlayActive else { return }
                        let target = Double(val)
                        timelinePreviewSeconds = target
                        logPlayerEvent("seek", "preview_commit", ["target": String(format: "%.3f", target)])
                        seekTo(target)
                        noteHUDInteraction()
                    },
                    onSeek: { val in
                        guard !isBlockingSeekOverlayActive else { return }
                        let target = Double(val)
                        timelinePreviewSeconds = target
                        logPlayerEvent("seek", "preview_seek", ["target": String(format: "%.3f", target)])
                        noteHUDInteraction()
                    }
                )

                HStack {
                    Text(formatTime(Float(effectiveCurrentSeconds)))
                    Spacer()
                    Text(formatTime(Float(effectiveTotalSeconds)))
                }
                .font(.caption.weight(.semibold)).foregroundColor(.white.opacity(0.92))

                HStack(spacing: 14) {
                    PlayerControlButton(icon: "gobackward.15", title: nil, style: .secondary, focusTarget: .rewind, focusedControl: $focusedHUDControl, onMoveCommandHandler: { d in handleMainHUDMove(from: .rewind, direction: d) }) {
                        guard !isBlockingSeekOverlayActive else { return }
                        seekTo(effectiveCurrentSeconds - 15)
                        noteHUDInteraction()
                    }
                    PlayerControlButton(icon: observer.isPlaying ? "pause.fill" : "play.fill", title: nil, style: .primary, focusTarget: .playPause, focusedControl: $focusedHUDControl, onMoveCommandHandler: { d in handleMainHUDMove(from: .playPause, direction: d) }) {
                        guard !isBlockingSeekOverlayActive else { return }
                        togglePlayback()
                        noteHUDInteraction()
                    }
                    PlayerControlButton(icon: "goforward.15", title: nil, style: .secondary, focusTarget: .forward, focusedControl: $focusedHUDControl, onMoveCommandHandler: { d in handleMainHUDMove(from: .forward, direction: d) }) {
                        guard !isBlockingSeekOverlayActive else { return }
                        seekTo(effectiveCurrentSeconds + 15)
                        noteHUDInteraction()
                    }
                    PlayerControlButton(icon: "music.note.list", title: nil, style: .accent, focusTarget: .audio, focusedControl: $focusedHUDControl, onMoveCommandHandler: { d in handleMainHUDMove(from: .audio, direction: d) }) {
                        guard !isBlockingSeekOverlayActive else { return }
                        noteHUDInteraction()
                        showAudioSheet = true
                    }
                    PlayerControlButton(icon: "captions.bubble.fill", title: nil, style: .accent, focusTarget: .subtitles, focusedControl: $focusedHUDControl, onMoveCommandHandler: { d in handleMainHUDMove(from: .subtitles, direction: d) }) {
                        guard !isBlockingSeekOverlayActive else { return }
                        noteHUDInteraction()
                        showSubtitleSheet = true
                    }
                }

                HStack(spacing: 12) {
                    Text("Altyazı Senkronu: \(subtitleDelayMs > 0 ? "+" : "")\(Double(subtitleDelayMs)/1000.0, specifier: "%.2f")s")
                        .font(.caption2.weight(.semibold)).foregroundColor(.white.opacity(0.72))
                    Spacer()
                    PlayerControlButton(icon: "minus.circle.fill", title: "-250", style: .secondary, compact: true, focusTarget: .syncMinus, focusedControl: $focusedHUDControl, onMoveCommandHandler: { d in handleSyncHUDMove(from: .syncMinus, direction: d) }) {
                        guard !isBlockingSeekOverlayActive else { return }
                        subtitleDelayMs -= 250
                        noteHUDInteraction()
                    }
                    PlayerControlButton(icon: "plus.circle.fill", title: "+250", style: .secondary, compact: true, focusTarget: .syncPlus, focusedControl: $focusedHUDControl, onMoveCommandHandler: { d in handleSyncHUDMove(from: .syncPlus, direction: d) }) {
                        guard !isBlockingSeekOverlayActive else { return }
                        subtitleDelayMs += 250
                        noteHUDInteraction()
                    }
                }
            }
            .padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 24)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.62)).overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.2), lineWidth: 1)))
            .padding(.horizontal, 30).padding(.bottom, 28)
        }
        .focusSection()
    }

    private var seekBlockingOverlay: some View {
        VStack(spacing: 10) {
            ProgressView()
                .tint(.white)
            Text(seekOverlayMessage ?? "Hedef hazırlanıyor")
                .font(.headline.weight(.semibold))
                .foregroundColor(.white)
            if let seekStateLabel, !seekStateLabel.isEmpty {
                Text(seekStateLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white.opacity(0.75))
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(Color.black.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.2), lineWidth: 1)
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .allowsHitTesting(true)
    }

    private func attachPlaybackObservers() {
        detachPlaybackObservers()
        playbackStalledObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: player.currentItem,
            queue: .main
        ) { _ in
            logPlayerEvent("player", "playback_stalled", [:])
        }
        playbackFailedObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { notification in
            let error = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError)?.localizedDescription ?? ""
            logPlayerEvent("player", "failed_to_end", ["error": error])
        }
    }

    private func detachPlaybackObservers() {
        if let observer = playbackStalledObserver {
            NotificationCenter.default.removeObserver(observer)
            playbackStalledObserver = nil
        }
        if let observer = playbackFailedObserver {
            NotificationCenter.default.removeObserver(observer)
            playbackFailedObserver = nil
        }
    }

    private func logPlayerEvent(_ category: String, _ event: String, _ payload: [String: String]) {
        onPlayerDebugEvent?(category, event, payload)
    }

    private func logCurrentItemVideoDiagnostics() {
        guard let item = player.currentItem else { return }
        let asset = item.asset
        let videoTracks = asset.tracks(withMediaType: .video)
        guard let track = videoTracks.first else {
            logPlayerEvent("player", "video_diagnostics", ["status": "no_video_track"])
            return
        }
        let description = track.formatDescriptions.first.map { unsafeBitCast($0, to: CMFormatDescription.self) }
        let codec = description.map { CMFormatDescriptionGetMediaSubType($0).fourCharCodeString } ?? ""
        let bitrate = track.estimatedDataRate > 0 ? String(format: "%.0f", track.estimatedDataRate) : ""
        let payload: [String: String] = [
            "codec": codec,
            "bitrate": bitrate,
            "nominalFrameRate": String(format: "%.3f", track.nominalFrameRate),
            "mediaType": track.mediaType.rawValue,
            "extendedLanguageTag": track.extendedLanguageTag ?? "",
            "playbackLikelyToKeepUp": item.isPlaybackLikelyToKeepUp ? "1" : "0",
            "playbackBufferFull": item.isPlaybackBufferFull ? "1" : "0",
            "presentationSize": "\(Int(track.naturalSize.width))x\(Int(track.naturalSize.height))"
        ].filter { !$0.value.isEmpty }
        logPlayerEvent("player", "video_diagnostics", payload)
    }

    private func streamIdentity(for url: URL) -> String {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.query = nil
        components?.fragment = nil
        return components?.string ?? url.absoluteString
    }

    private func hudChip(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(text).lineLimit(1)
        }
        .font(.caption.weight(.bold)).foregroundColor(.white.opacity(0.9))
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color.black.opacity(0.55)).clipShape(Capsule())
    }

    private func formatTime(_ seconds: Float) -> String {
        if seconds.isNaN || seconds.isInfinite { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    // MARK: - Download Info UI Helpers
    private var downloadHUDCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundColor(.white)
                Text("İndirilen Veri")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(.white.opacity(0.92))
            }

            Text(downloadSummaryText)
                .font(.caption.weight(.semibold))
                .foregroundColor(.white.opacity(0.78))

            HStack(spacing: 10) {
                Text("Hız \(formattedDownloadRate)")
                Text("•")
                Text("Bağlı seed \(connectedSeedersLabel)")
                Text("•")
                Text("Peer \(activePeersLabel)")
            }
            .font(.caption2.weight(.semibold))
            .foregroundColor(.white.opacity(0.72))

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.16))
                    Capsule()
                        .fill(Color.white.opacity(0.92))
                        .frame(width: max(10, proxy.size.width * CGFloat(clampedDownloadProgress / 100.0)))
                }
            }
            .frame(width: 220, height: 8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.56))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.24), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var clampedDownloadProgress: Double {
        min(max(downloadProgress ?? 0.0, 0.0), 100.0)
    }

    private var downloadSummaryText: String {
        let percentText = "%\(Int(clampedDownloadProgress))"
        if let estimated = estimatedDownloadedSizeText {
            return "\(percentText) • \(estimated)"
        }
        return percentText
    }

    private var estimatedDownloadedSizeText: String? {
        guard let totalText = sourceFileSizeText,
              let totalGB = parseTotalGigabytes(from: totalText) else {
            return nil
        }

        let downloadedGB = totalGB * (clampedDownloadProgress / 100.0)
        return "\(formatDataSize(gigabytes: downloadedGB)) / \(formatDataSize(gigabytes: totalGB))"
    }

    private func parseTotalGigabytes(from text: String) -> Double? {
        let cleaned = text.uppercased().trimmingCharacters(in: .whitespaces)
        guard let numStr = cleaned.components(separatedBy: " ").first?.replacingOccurrences(of: ",", with: "."),
              let number = Double(numStr) else { return nil }
        
        if cleaned.contains("MB") { return number / 1024.0 }
        if cleaned.contains("GB") { return number }
        return nil
    }

    private func formatDataSize(gigabytes: Double) -> String {
        if gigabytes >= 1.0 {
            return String(format: "%.2f GB", gigabytes)
        }
        let mb = gigabytes * 1024.0
        return String(format: "%.0f MB", mb)
    }

    private var connectedSeedersLabel: String {
        if let connectedSeeders, connectedSeeders >= 0 {
            return "\(connectedSeeders)"
        }
        if let fallback = source.seeders as String?, !fallback.isEmpty {
            return fallback
        }
        return "-"
    }

    private var activePeersLabel: String {
        guard let activePeers, activePeers >= 0 else { return "-" }
        return "\(activePeers)"
    }

    private var formattedDownloadRate: String {
        guard let rate = downloadRateBytesPerSec, rate > 0 else {
            return "--"
        }
        if rate >= 1024 * 1024 * 1024 {
            return String(format: "%.2f GB/s", rate / (1024 * 1024 * 1024))
        }
        if rate >= 1024 * 1024 {
            return String(format: "%.2f MB/s", rate / (1024 * 1024))
        }
        if rate >= 1024 {
            return String(format: "%.0f KB/s", rate / 1024)
        }
        return String(format: "%.0f B/s", rate)
    }

    // MARK: - AVPlayer Track Extraction
    private func extractSubtitleTracks(from item: AVPlayerItem) {
        Task {
            var extractedSubtitles: [(index: Int, name: String)] = []
            if let subtitleGroup = try? await item.asset.loadMediaSelectionGroup(for: .legible) {
                for (index, option) in subtitleGroup.options.enumerated() {
                    if !option.hasMediaCharacteristic(.containsOnlyForcedSubtitles) {
                        extractedSubtitles.append((index: index, name: option.displayName.uppercased()))
                    }
                }
            }
            
            DispatchQueue.main.async {
                self.subtitleTracks = extractedSubtitles
            }
        }
    }

    private func selectSubtitleTrack(id: Int) {
        guard let item = player.currentItem else { return }
        guard let group = item.asset.mediaSelectionGroup(forMediaCharacteristic: .legible) else { return }
        if id >= 0 && id < group.options.count {
            item.select(group.options[id], in: group)
        } else if id == -1 {
            item.select(nil, in: group)
        }
    }

    private var usesNativeSubtitleRendering: Bool {
        if !serverAuthoritativeSeek { return false }
        let legacy = ProcessInfo.processInfo.environment["REMOTE_SUBTITLE_RENDER"]?.lowercased()
        return legacy != "legacy_overlay"
    }

    private func applyNativeSubtitleSelectionIfNeeded() {
        guard usesNativeSubtitleRendering else { return }
        guard let item = player.currentItem,
              let group = item.asset.mediaSelectionGroup(forMediaCharacteristic: .legible) else {
            return
        }
        guard selectedSubtitleTrack >= 0 else {
            item.select(nil, in: group)
            pendingNativeSubtitleApply = false
            return
        }
        if let currentlySelected = item.currentMediaSelection.selectedMediaOption(in: group),
           group.options.contains(currentlySelected) {
            pendingNativeSubtitleApply = false
            return
        }
        if let preferred = group.options.first(where: { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }) ?? group.options.first {
            item.select(preferred, in: group)
            pendingNativeSubtitleApply = false
        }
    }

    private func deselectNativeSubtitle() {
        guard let item = player.currentItem,
              let group = item.asset.mediaSelectionGroup(forMediaCharacteristic: .legible) else {
            return
        }
        item.select(nil, in: group)
        pendingNativeSubtitleApply = false
    }

    // MARK: - Subtitle Style Helpers
    private var subtitleFontWeight: Font.Weight {
        switch appliedSubtitleStyle.clampedFontWeight {
        case .regular: return .regular
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }

    private var textColor: Color {
        colorFromHex(appliedSubtitleStyle.textColorHex, fallback: .white)
    }

    private var backgroundColor: Color {
        colorFromHex(appliedSubtitleStyle.backgroundColorHex, fallback: .black)
    }

    private func colorFromHex(_ hex: String, fallback: Color) -> Color {
        var h = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        if h.count == 6 { h += "FF" }
        guard h.count == 8, let intVal = UInt64(h, radix: 16) else { return fallback }
        let r = Double((intVal >> 24) & 0xFF) / 255.0
        let g = Double((intVal >> 16) & 0xFF) / 255.0
        let b = Double((intVal >> 8) & 0xFF) / 255.0
        let a = Double(intVal & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b, opacity: a)
    }

    // MARK: - External Subtitle Parsing
    @State private var parsedSubtitles: [(start: Double, end: Double, text: String)] = []

    private func loadExternalSubtitles() {
        guard let url = externalSubtitleURL else { return }
        loadSubtitleDocument(from: url)
    }

    private func loadSubtitleDocument(from url: URL) {
        Task {
            do {
                let content = try String(contentsOf: url, encoding: .utf8)
                let parsed: [(Double, Double, String)]
                if content.localizedCaseInsensitiveContains("WEBVTT") {
                    parsed = parseVTT(content)
                } else {
                    parsed = parseSRT(content)
                }
                DispatchQueue.main.async {
                    self.parsedSubtitles = parsed
                }
            } catch {
                AppLogger.error("Failed to load SRT: \(error)")
            }
        }
    }

    private func parseSRT(_ content: String) -> [(Double, Double, String)] {
        var results: [(Double, Double, String)] = []
        let blocks = content.components(separatedBy: "\n\n")
        
        let timeRegex = try! NSRegularExpression(pattern: #"(\d{2}):(\d{2}):(\d{2}),(\d{3})\s*-->\s*(\d{2}):(\d{2}):(\d{2}),(\d{3})"#)
        
        for block in blocks {
            let lines = block.components(separatedBy: "\n")
            guard lines.count >= 3 else { continue }
            
            let timeLine = lines[1]
            let nsString = timeLine as NSString
            let match = timeRegex.matches(in: timeLine, range: NSRange(location: 0, length: nsString.length))
            if let firstMatch = match.first {
                let startH = Double(nsString.substring(with: firstMatch.range(at: 1)))!
                let startM = Double(nsString.substring(with: firstMatch.range(at: 2)))!
                let startS = Double(nsString.substring(with: firstMatch.range(at: 3)))!
                let startMs = Double(nsString.substring(with: firstMatch.range(at: 4)))!
                let startSec = (startH * 3600) + (startM * 60) + startS + (startMs / 1000.0)
                
                let endH = Double(nsString.substring(with: firstMatch.range(at: 5)))!
                let endM = Double(nsString.substring(with: firstMatch.range(at: 6)))!
                let endS = Double(nsString.substring(with: firstMatch.range(at: 7)))!
                let endMs = Double(nsString.substring(with: firstMatch.range(at: 8)))!
                let endSec = (endH * 3600) + (endM * 60) + endS + (endMs / 1000.0)
                
                let text = lines[2...].joined(separator: "\n").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                results.append((startSec, endSec, text))
            }
        }
        return results
    }

    private func parseVTT(_ content: String) -> [(Double, Double, String)] {
        var results: [(Double, Double, String)] = []
        let blocks = content.components(separatedBy: "\n\n")
        let timeRegex = try! NSRegularExpression(pattern: #"(\d{2}):(\d{2}):(\d{2})\.(\d{3})\s*-->\s*(\d{2}):(\d{2}):(\d{2})\.(\d{3})"#)

        for block in blocks {
            let lines = block.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            guard let timeLine = lines.first(where: { $0.contains("-->") }) else { continue }
            let nsString = timeLine as NSString
            guard let firstMatch = timeRegex.matches(in: timeLine, range: NSRange(location: 0, length: nsString.length)).first else { continue }

            let startH = Double(nsString.substring(with: firstMatch.range(at: 1))) ?? 0
            let startM = Double(nsString.substring(with: firstMatch.range(at: 2))) ?? 0
            let startS = Double(nsString.substring(with: firstMatch.range(at: 3))) ?? 0
            let startMs = Double(nsString.substring(with: firstMatch.range(at: 4))) ?? 0
            let startSec = (startH * 3600) + (startM * 60) + startS + (startMs / 1000.0)

            let endH = Double(nsString.substring(with: firstMatch.range(at: 5))) ?? 0
            let endM = Double(nsString.substring(with: firstMatch.range(at: 6))) ?? 0
            let endS = Double(nsString.substring(with: firstMatch.range(at: 7))) ?? 0
            let endMs = Double(nsString.substring(with: firstMatch.range(at: 8))) ?? 0
            let endSec = (endH * 3600) + (endM * 60) + endS + (endMs / 1000.0)

            guard let timeLineIndex = lines.firstIndex(of: timeLine), lines.count > timeLineIndex + 1 else { continue }
            let textLines = lines[(timeLineIndex + 1)...]
            let text = textLines.joined(separator: "\n").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            results.append((startSec, endSec, text))
        }
        return results
    }

    private func updateSubtitles(for currentTime: Double) {
        if parsedSubtitles.isEmpty { return }
        let delayInSeconds = Double(subtitleDelayMs) / 1000.0
        let effectiveTime = currentTime - delayInSeconds
        
        if let current = parsedSubtitles.first(where: { effectiveTime >= $0.start && effectiveTime <= $0.end }) {
            if currentSubtitleText != current.text {
                currentSubtitleText = current.text
            }
        } else {
            if !currentSubtitleText.isEmpty {
                currentSubtitleText = ""
            }
        }
    }
}
