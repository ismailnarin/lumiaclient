import SwiftUI

struct ServerPlayerViewHost: View {
    let magnetURI: String
    let mediaTitle: String
    let selectedSource: TorrentSource

    @Environment(\.dismiss) private var dismiss
    @StateObject private var manager = RemotePlaybackManager()
    @State private var config = RemoteServerConfig.load()
    @State private var displayedPlaybackURL: URL?
    @State private var didRenderFirstFrame = false
    @State private var blackScreenRetryCount = 0
    @State private var firstFrameWatchdogTask: Task<Void, Never>?
    @State private var firstFrameWatchdogArmedGeneration: Int?
    private var seekOverlayState: ServerSeekOverlayState {
        ServerSeekOverlayState.fromManager(
            isSeekCommitInFlight: manager.isSeekCommitInFlight,
            seekState: manager.seekState,
            seekOverlayMessage: manager.seekOverlayMessage
        )
    }

    var body: some View {
        ZStack {
            if let playbackURL = displayedPlaybackURL ?? manager.playbackURL {
                ExperimentalAVPlayerView(
                    url: playbackURL,
                    mediaTitle: mediaTitle,
                    source: selectedSource,
                    downloadProgress: manager.streamProgress,
                    sourceFileSizeText: selectedSource.displaySize,
                    downloadRateBytesPerSec: manager.downloadRateBytesPerSec,
                    connectedSeeders: manager.connectedSeeders,
                    activePeers: manager.activePeers,
                    audioTrackOptions: manager.audioTrackOptions,
                    selectedAudioTrackIndex: manager.selectedAudioTrackIndex,
                    subtitleTrackOptions: manager.subtitleTrackOptions,
                    selectedSubtitleTrackIndex: manager.selectedSubtitleTrackIndex,
                    activeRemoteSubtitleURL: manager.activeSubtitleURL,
                    durationHintSeconds: manager.durationHintSeconds > 0 ? manager.durationHintSeconds : nil,
                    timelineAnchorSeconds: manager.timelineAnchorSeconds,
                    serverAuthoritativeSeek: true,
                    isSeekPending: seekOverlayState.isPending,
                    seekStateLabel: seekOverlayState.stateLabel,
                    seekOverlayMessage: seekOverlayState.message,
                    onSelectAudioTrack: { sourceStreamIndex, currentTime in
                        manager.selectAudioTrack(sourceStreamIndex: sourceStreamIndex, resumeSeconds: currentTime)
                    },
                    onSelectSubtitleTrack: { index, currentTime in
                        manager.selectSubtitleTrack(embeddedIndex: index, resumeSeconds: currentTime)
                    },
                    onSubtitleDelayChanged: { delay in
                        manager.setSubtitleDelay(milliseconds: delay)
                    },
                    onExternalSubtitleSelected: { subtitleURL in
                        manager.uploadSubtitle(fileURL: subtitleURL)
                    },
                    onSeekAction: { target, _ in
                        manager.commitSeek(seconds: target)
                    },
                    onFirstFrameRendered: {
                        didRenderFirstFrame = true
                        blackScreenRetryCount = 0
                        firstFrameWatchdogTask?.cancel()
                        firstFrameWatchdogTask = nil
                        manager.sendFirstFrameAck()
                    },
                    onPlayerDebugEvent: { category, event, payload in
                        manager.recordPlayerEvent(category: category, event: event, payload: payload)
                    }
                )
                if manager.state != .ready {
                    loadingView
                        .allowsHitTesting(false)
                }
                if let toast = manager.seekFailureToast {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Color.black.opacity(0.72))
                            .clipShape(Capsule())
                            .padding(.bottom, 40)
                    }
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                            manager.consumeSeekFailureToast()
                        }
                    }
                }
            } else {
                loadingView
            }
        }
        .onAppear {
            config = RemoteServerConfig.load()
            displayedPlaybackURL = nil
            didRenderFirstFrame = false
            blackScreenRetryCount = 0
            firstFrameWatchdogArmedGeneration = nil
            manager.startSession(
                magnetURI: magnetURI,
                sourceTitle: selectedSource.title,
                preferredAudioLang: "en",
                preferredSubtitleLang: "tr",
                serverConfig: config
            )
        }
        .onExitCommand {
            dismiss()
        }
        .onChange(of: manager.playbackURL) { newValue in
            guard let newValue else { return }
            displayedPlaybackURL = newValue
            didRenderFirstFrame = false
            if firstFrameWatchdogArmedGeneration == nil {
                firstFrameWatchdogArmedGeneration = manager.seekGeneration
                scheduleFirstFrameWatchdog()
            }
        }
        .onDisappear {
            firstFrameWatchdogTask?.cancel()
            firstFrameWatchdogTask = nil
            manager.stopSession()
        }
    }

    private func scheduleFirstFrameWatchdog() {
        firstFrameWatchdogTask?.cancel()
        firstFrameWatchdogTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard !Task.isCancelled else { return }
            guard !didRenderFirstFrame, manager.state == .ready else { return }
            guard !manager.isSeekCommitInFlight else { return }
            guard blackScreenRetryCount < 2 else { return }
            blackScreenRetryCount += 1
            if let current = displayedPlaybackURL {
                displayedPlaybackURL = cacheBusted(url: current)
            }
        }
    }

    private func cacheBusted(url: URL) -> URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var items = components?.queryItems ?? []
        items.removeAll { $0.name == "retryts" }
        items.append(URLQueryItem(name: "retryts", value: String(Int(Date().timeIntervalSince1970))))
        components?.queryItems = items
        return components?.url ?? url
    }

    private var loadingView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ProgressView()
                    .tint(.white)
                Text(titleText)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundColor(.white)
            }

            Text(subtitleText)
                .font(.subheadline.weight(.medium))
                .foregroundColor(.white.opacity(0.76))

            ServerLoadingMetricLine(
                progressText: progressText,
                rateText: downloadRateText,
                seeders: manager.connectedSeeders,
                peers: manager.activePeers,
                dynamicRange: manager.dynamicRangeActive
            )

            if shouldShowDiagnostics {
                diagnosticsView
            }
        }
        .padding(24)
        .background(Color.black.opacity(0.74))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.42), radius: 22, y: 12)
    }

    private var titleText: String {
        switch manager.state {
        case .idle:
            return "Server AV"
        case .connecting:
            return "Server'a bağlanılıyor"
        case .starting:
            if manager.probeStage == "deep_probe" {
                return "Ses izleri hazırlanıyor"
            }
            return "Medya analizi yapılıyor"
        case .buffering:
            return "Akış hazırlanıyor"
        case .ready:
            return "Hazır"
        case .failed:
            return "Server Hatası"
        }
    }

    private var subtitleText: String {
        switch manager.state {
        case .failed(let detail):
            return detail
        case .connecting:
            return "\(config.host):\(config.port) üzerinden session açılıyor."
        default:
            return "Torrent ve FFmpeg işlemi Windows sunucuda yürütülüyor."
        }
    }

    private var progressText: String {
        let progress = Int(max(0, min(100, manager.streamProgress)))
        let selectedSize = selectedSource.displaySize.trimmingCharacters(in: .whitespacesAndNewlines)
        let totalText: String
        if !selectedSize.isEmpty && selectedSize.lowercased() != "unknown" {
            totalText = selectedSize
        } else if manager.largestFileLengthBytes > 0 {
            totalText = byteCountString(manager.largestFileLengthBytes)
        } else {
            totalText = "--"
        }
        return "%\(progress) • \(byteCountString(manager.largestFileCompletedBytes)) / \(totalText)"
    }

    private var shouldShowDiagnostics: Bool {
        !manager.probeConfidence.isEmpty ||
        !manager.trackInventorySource.isEmpty ||
        manager.dynamicRangeInput != "unknown" ||
        !manager.dynamicRangeReason.isEmpty ||
        !manager.manifestCodecs.isEmpty ||
        !manager.diagnosticFlags.isEmpty ||
        !manager.warnings.isEmpty
    }

    private var diagnosticsView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Dinamik Aralık")
                .font(.caption.weight(.semibold))
                .foregroundColor(.white.opacity(0.68))

            VStack(alignment: .leading, spacing: 6) {
                if !manager.probeConfidence.isEmpty {
                    diagnosticLine("Probe", [manager.probeConfidence, manager.probeMode].filter { !$0.isEmpty }.joined(separator: " • "))
                }
                if !manager.trackInventorySource.isEmpty {
                    diagnosticLine("Tracks", manager.trackInventorySource)
                }
                diagnosticLine("Input", manager.dynamicRangeInput.uppercased())
                diagnosticLine("Attempt", manager.dynamicRangeDecision)
                diagnosticLine("Output", manager.dynamicRangeOutput.uppercased())
                if !manager.manifestCodecs.isEmpty {
                    diagnosticLine("Codecs", manager.manifestCodecs)
                }
                if !manager.dynamicRangeReason.isEmpty {
                    diagnosticLine("Reason", manager.dynamicRangeReason)
                }
                if let probeExitCode = manager.probeExitCode {
                    diagnosticLine("Probe Exit", "\(probeExitCode)")
                }
                if !manager.inputVideoInfo.profile.isEmpty || !manager.inputVideoInfo.pixelFormat.isEmpty {
                    diagnosticLine("Input Video", [manager.inputVideoInfo.codec, manager.inputVideoInfo.profile, manager.inputVideoInfo.pixelFormat].filter { !$0.isEmpty }.joined(separator: " • "))
                }
                if !manager.diagnosticFlags.isEmpty {
                    diagnosticLine("Flags", manager.diagnosticFlags.prefix(2).joined(separator: ", "))
                }
                if !manager.warnings.isEmpty {
                    diagnosticLine("Warnings", manager.warnings.prefix(2).joined(separator: ", "))
                }
                if !manager.ffmpegCommandSummary.isEmpty {
                    diagnosticLine("FFmpeg", manager.ffmpegCommandSummary)
                }
                if manager.clientLogCount > 0 {
                    diagnosticLine("Client Logs", "\(manager.clientLogCount)")
                }
            }
        }
        .padding(.top, 4)
    }

    private func diagnosticLine(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(.white.opacity(0.62))
                .frame(width: 58, alignment: .leading)
            Text(value)
                .font(.caption.weight(.medium))
                .foregroundColor(.white.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var downloadRateText: String {
        let rate = manager.downloadRateBytesPerSec
        guard rate > 0 else { return "--" }
        if rate >= 1024 * 1024 {
            return String(format: "%.2f MB/s", rate / (1024 * 1024))
        }
        if rate >= 1024 {
            return String(format: "%.0f KB/s", rate / 1024)
        }
        return String(format: "%.0f B/s", rate)
    }

    private func byteCountString(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB, .useKB]
        formatter.countStyle = .file
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: max(0, bytes))
    }
}
