import SwiftUI

enum PlayerHUDFocusTarget: Hashable {
    case timeline
    case rewind
    case playPause
    case forward
    case audio
    case subtitles
    case videoTone
    case syncMinus
    case syncPlus
}

struct ContentView: View {
    var body: some View {
        TabView {
            CatalogView()
                .tabItem {
                    Label("Keşfet", systemImage: "sparkles.tv")
                }

            WatchedView()
                .tabItem {
                    Label("İzledikleriniz", systemImage: "checkmark.circle")
                }

            SearchView()
                .tabItem {
                    Label("Arama", systemImage: "magnifyingglass")
                }

            RemotePlayerSettingsView()
                .tabItem {
                    Label("Server", systemImage: "server.rack")
                }
        }
    }
}

// MARK: - PlayerView

struct PlayerView: View {
    let url: URL
    var mediaTitle: String = "Video"
    var sourceMetadata: TorrentSource? = nil
    var downloadProgress: Double? = nil
    var sourceFileSizeText: String? = nil
    var downloadRateBytesPerSec: Double? = nil
    var connectedSeeders: Int? = nil
    var activePeers: Int? = nil
    var onFirstFrameReady: (() -> Void)? = nil
    var onPlaybackProgressObserved: (() -> Void)? = nil
    var onPlaybackTick: ((Double, Double) -> Void)? = nil
    var onPlaybackStopped: ((Double, Double) -> Void)? = nil
    var initialSeekSeconds: Double? = nil
    var externalSeekRequestSeconds: Double? = nil
    var isInteractionLocked: Bool = false
    var startupLocked: Bool = false
    @Environment(\.dismiss) private var dismiss

    // Playback state
    @State private var isPlaying: Bool = true
    @State private var currentTime: Float = 0.0
    @State private var totalTime: Float = 0.0
    @State private var seekToTime: Float? = nil

    // Controls visibility
    @State private var showControls: Bool = true
    @State private var hideControlsTimer: Timer?

    // Subtitle state
    @State private var subtitleTracks: [(index: Int, name: String)] = []
    @State private var selectedSubtitleTrack: Int = -1
    @State private var externalSubtitleURL: URL? = nil
    @State private var downloadedSubtitleURLs: [Int: URL] = [:]
    @State private var downloadedSubtitleMetadata: [Int: DownloadedSubtitleMetadata] = [:]
    @State private var selectedDownloadedSubtitleFileID: Int? = nil
    @State private var subtitleDelayMs: Int = 0
    @State private var subtitleStyle: SubtitleStyleSettings = .defaults
    @State private var videoToneMode: VideoToneMode = .standard

    // Audio state
    @State private var audioTracks: [(index: Int, name: String)] = []
    @State private var selectedAudioTrack: Int = Int.min

    // Modals
    @State private var showSubtitleSheet: Bool = false
    @State private var showAudioSheet: Bool = false
    @State private var suppressExitUntil: Date = .distantPast
    @State private var hasReceivedFirstFrame = false
    @State private var appliedSubtitleStyle: SubtitleStyleSettings = .defaults
    @State private var subtitleStyleApplyWorkItem: DispatchWorkItem?
    @State private var didApplyInitialSeek = false
    @State private var lastExternalSeekRequestSeconds: Double?

    @FocusState private var hiddenControlsFocus: Bool
    @FocusState private var focusedHUDControl: PlayerHUDFocusTarget?

    private var isAnyModalOpen: Bool {
        showSubtitleSheet || showAudioSheet
    }

    private struct TonePreset {
        let brightness: Double
        let contrast: Double
        let saturation: Double
        let hueDegrees: Double
    }

    private var tonePreset: TonePreset {
        switch videoToneMode {
        case .standard:
            return TonePreset(brightness: 0.0, contrast: 1.0, saturation: 1.0, hueDegrees: 0.0)
        case .oledBlack:
            return TonePreset(brightness: -0.04, contrast: 1.08, saturation: 1.0, hueDegrees: 0.0)
        case .greenFixLight:
            return TonePreset(brightness: -0.005, contrast: 1.03, saturation: 0.985, hueDegrees: -1.8)
        case .greenFixMedium:
            return TonePreset(brightness: -0.01, contrast: 1.05, saturation: 0.97, hueDegrees: -3.2)
        case .greenFixStrong:
            return TonePreset(brightness: -0.015, contrast: 1.07, saturation: 0.955, hueDegrees: -4.8)
        }
    }

    private var toneChipLabel: String? {
        switch videoToneMode {
        case .standard:
            return nil
        case .oledBlack:
            return "OLED"
        case .greenFixLight:
            return "GF-Hafif"
        case .greenFixMedium:
            return "GF-Orta"
        case .greenFixStrong:
            return "GF-Guclu"
        }
    }

    private var toneButtonIcon: String {
        switch videoToneMode {
        case .standard:
            return "drop"
        case .oledBlack:
            return "moon.stars.fill"
        case .greenFixLight:
            return "leaf"
        case .greenFixMedium:
            return "leaf.fill"
        case .greenFixStrong:
            return "camera.filters"
        }
    }

    private func nextToneMode(from mode: VideoToneMode) -> VideoToneMode {
        switch mode {
        case .standard:
            return .oledBlack
        case .oledBlack:
            return .greenFixLight
        case .greenFixLight:
            return .greenFixMedium
        case .greenFixMedium:
            return .greenFixStrong
        case .greenFixStrong:
            return .standard
        }
    }

    var body: some View {
        ZStack {
            VLCVideoPlayer(
                url: url,
                isPlaying: $isPlaying,
                currentTime: $currentTime,
                totalTime: $totalTime,
                seekToTime: $seekToTime,
                subtitleTracks: $subtitleTracks,
                selectedSubtitleTrack: $selectedSubtitleTrack,
                externalSubtitleURL: $externalSubtitleURL,
                subtitleDelayMs: $subtitleDelayMs,
                subtitleStyle: $appliedSubtitleStyle,
                videoToneMode: $videoToneMode,
                audioTracks: $audioTracks,
                selectedAudioTrack: $selectedAudioTrack,
                startupLocked: startupLocked,
                onFirstFrameReady: {
                    guard !hasReceivedFirstFrame else { return }
                    hasReceivedFirstFrame = true
                    onFirstFrameReady?()
                    resetHideTimer()
                },
                onPlaybackProgressObserved: {
                    onPlaybackProgressObserved?()
                }
            )
            .edgesIgnoringSafeArea(.all)
            .brightness(tonePreset.brightness)
            .contrast(tonePreset.contrast)
            .saturation(tonePreset.saturation)
            .hueRotation(.degrees(tonePreset.hueDegrees))
            .animation(.easeInOut(duration: 0.25), value: videoToneMode)
            .allowsHitTesting(!isInteractionLocked)

            if showControls && !isAnyModalOpen && !isInteractionLocked {
                topHUD
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }

            if showControls && !isAnyModalOpen && !isInteractionLocked {
                bottomHUD
                    .transition(.opacity)
                    .edgesIgnoringSafeArea(.bottom)
                    .allowsHitTesting(true)
            }

            subtitleSheetOverlay

            if showAudioSheet {
                Color.black.opacity(0.68)
                    .edgesIgnoringSafeArea(.all)
                    .transition(.opacity)

                AudioTrackSelectionSheet(
                    audioTracks: audioTracks,
                    selectedAudioTrack: $selectedAudioTrack,
                    onClose: {
                        suppressExitForMoment()
                        closeAudioSheet(focus: .audio)
                    }
                )
                .frame(maxWidth: 1040, maxHeight: 820)
                .background(Color.black.opacity(0.9))
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )
                .padding(.vertical, 36)
                .zIndex(10)
                .transition(.opacity)
                .focusSection()
            }

            if !showControls && !isAnyModalOpen && !isInteractionLocked {
                Color.clear
                    .contentShape(Rectangle())
                    .focusable(true)
                    .focused($hiddenControlsFocus)
                    .onMoveCommand { direction in
                        if direction == .down {
                            revealControls()
                            resetHideTimer()
                        }
                    }
                    .onPlayPauseCommand {
                        revealControls()
                        resetHideTimer()
                    }
            }
        }
        .onExitCommand {
            if isInteractionLocked { return }
            if Date() < suppressExitUntil {
                return
            }

            if showSubtitleSheet {
                closeSubtitleSheet(focus: .subtitles)
                return
            }

            if showAudioSheet {
                closeAudioSheet(focus: .audio)
                return
            }

            if showControls {
                dismiss()
            } else {
                revealControls()
            }
        }
        .onPlayPauseCommand {
            if isInteractionLocked { return }
            if isAnyModalOpen { return }
            isPlaying.toggle()
            revealControls()
            resetHideTimer()
        }
        .onMoveCommand { _ in
            if isInteractionLocked { return }
            if isAnyModalOpen { return }
            revealControls()
            resetHideTimer()
        }
        .onAppear {
            subtitleStyle = SubtitleStyleSettings.load()
            appliedSubtitleStyle = subtitleStyle
            videoToneMode = VideoToneMode.load()
            hasReceivedFirstFrame = false
            didApplyInitialSeek = false
            lastExternalSeekRequestSeconds = nil
            ensureHUDFocusTarget()
        }
        .onChange(of: showControls) { isVisible in
            if isVisible {
                hiddenControlsFocus = false
                ensureHUDFocusTarget()
            } else {
                focusedHUDControl = nil
                DispatchQueue.main.async {
                    hiddenControlsFocus = true
                }
            }
        }
        .onChange(of: isInteractionLocked) { locked in
            if locked {
                hideControlsTimer?.invalidate()
                showControls = false
                hiddenControlsFocus = false
                focusedHUDControl = nil
            } else {
                showControls = true
                ensureHUDFocusTarget()
                if hasReceivedFirstFrame {
                    resetHideTimer()
                }
            }
        }
        .onChange(of: showSubtitleSheet) { isPresented in
            handleModalFocusChange(isPresented)
            if !isPresented {
                scheduleSubtitleStyleApply(immediate: true)
            }
        }
        .onChange(of: showAudioSheet) { isPresented in
            handleModalFocusChange(isPresented)
        }
        .onChange(of: subtitleStyle) { newValue in
            newValue.persist()
            scheduleSubtitleStyleApply(immediate: !showSubtitleSheet)
        }
        .onChange(of: videoToneMode) { newValue in
            newValue.persist()
        }
        .onChange(of: currentTime) { newValue in
            if newValue > 0 {
                onPlaybackProgressObserved?()
            }
            onPlaybackTick?(Double(newValue), Double(totalTime))
        }
        .onChange(of: totalTime) { newValue in
            if newValue > 1.0 {
                onPlaybackProgressObserved?()
            }
            guard !didApplyInitialSeek else { return }
            guard let initialSeekSeconds, initialSeekSeconds > 4 else { return }
            let target = min(Float(initialSeekSeconds), max(newValue - 2, 0))
            seekToTime = target
            didApplyInitialSeek = true
        }
        .onChange(of: externalSeekRequestSeconds) { newValue in
            guard let newValue else { return }
            if let last = lastExternalSeekRequestSeconds, abs(last - newValue) < 0.2 {
                return
            }
            lastExternalSeekRequestSeconds = newValue
            seekToTime = Float(max(0, newValue))
        }
        .onDisappear {
            hideControlsTimer?.invalidate()
            subtitleStyleApplyWorkItem?.cancel()
            onPlaybackStopped?(Double(currentTime), Double(totalTime))
        }
    }

    private var topHUD: some View {
        VStack {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(mediaTitle)
                        .font(.title2.weight(.heavy))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        hudChip(icon: "play.rectangle.fill", text: "VLC")
                        if let resolution = sourceMetadata?.displayResolution {
                            hudChip(icon: "display", text: resolution)
                        }
                        if let hdr = sourceMetadata?.hdrHint.rawValue {
                            hudChip(icon: "sparkles.tv", text: hdr)
                        }
                        if let toneChipLabel {
                            hudChip(icon: toneButtonIcon, text: toneChipLabel)
                        }
                        hudChip(icon: "music.note", text: currentAudioLabel)
                    }
                }

                Spacer(minLength: 20)

                if downloadProgress != nil {
                    downloadHUDCard
                }
            }
            .padding(.top, 30)
            .padding(.horizontal, 34)

            Spacer()
        }
    }

    @ViewBuilder
    private var subtitleSheetOverlay: some View {
        if showSubtitleSheet {
            Color.black.opacity(0.68)
                .edgesIgnoringSafeArea(.all)
                .transition(.opacity)

            SubtitleSelectionView(
                embeddedTracks: subtitleTracks,
                selectedSubtitleTrack: $selectedSubtitleTrack,
                externalSubtitleURL: $externalSubtitleURL,
                downloadedSubtitleURLs: $downloadedSubtitleURLs,
                downloadedSubtitleMetadata: $downloadedSubtitleMetadata,
                selectedDownloadedSubtitleFileID: $selectedDownloadedSubtitleFileID,
                subtitleStyle: $subtitleStyle,
                mediaTitle: mediaTitle,
                suggestedSearchQuery: subtitleSuggestedSearchQuery,
                contextLabel: subtitleContextLabel,
                onClose: {
                    suppressExitForMoment()
                    closeSubtitleSheet(focus: .subtitles)
                }
            )
            .frame(maxWidth: 1080, maxHeight: 760)
            .background(Color.black.opacity(0.88))
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
            )
            .padding(.vertical, 30)
            .zIndex(10)
            .transition(.opacity)
            .focusSection()
            .onExitCommand {
                suppressExitForMoment()
                closeSubtitleSheet(focus: .subtitles)
            }
        }
    }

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

    private var bottomHUD: some View {
        VStack {
            Spacer()

            VStack(spacing: 16) {
                ProgressSlider(value: $currentTime, total: totalTime) { newTime in
                    seekToTime = newTime
                    resetHideTimer()
                }

                HStack {
                    Text(formatTime(currentTime))
                    Spacer()
                    Text(formatTime(totalTime))
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(.white.opacity(0.92))

                HStack(spacing: 14) {
                    PlayerControlButton(
                        icon: "gobackward.15",
                        title: nil,
                        style: .secondary,
                        focusTarget: .rewind,
                        focusedControl: $focusedHUDControl,
                        onMoveCommandHandler: { direction in
                            handleMainHUDMove(from: .rewind, direction: direction)
                        }
                    ) {
                        seekToTime = max(0, currentTime - 15)
                        resetHideTimer()
                    }

                    PlayerControlButton(
                        icon: isPlaying ? "pause.fill" : "play.fill",
                        title: nil,
                        style: .primary,
                        focusTarget: .playPause,
                        focusedControl: $focusedHUDControl,
                        onMoveCommandHandler: { direction in
                            handleMainHUDMove(from: .playPause, direction: direction)
                        }
                    ) {
                        isPlaying.toggle()
                        resetHideTimer()
                    }

                    PlayerControlButton(
                        icon: "goforward.15",
                        title: nil,
                        style: .secondary,
                        focusTarget: .forward,
                        focusedControl: $focusedHUDControl,
                        onMoveCommandHandler: { direction in
                            handleMainHUDMove(from: .forward, direction: direction)
                        }
                    ) {
                        seekToTime = min(totalTime, currentTime + 15)
                        resetHideTimer()
                    }

                    PlayerControlButton(
                        icon: "music.note.list",
                        title: nil,
                        style: .accent,
                        focusTarget: .audio,
                        focusedControl: $focusedHUDControl,
                        onMoveCommandHandler: { direction in
                            handleMainHUDMove(from: .audio, direction: direction)
                        }
                    ) {
                        showSubtitleSheet = false
                        showAudioSheet = true
                        hideControlsTimer?.invalidate()
                    }

                    PlayerControlButton(
                        icon: "captions.bubble.fill",
                        title: nil,
                        style: .accent,
                        focusTarget: .subtitles,
                        focusedControl: $focusedHUDControl,
                        onMoveCommandHandler: { direction in
                            handleMainHUDMove(from: .subtitles, direction: direction)
                        }
                    ) {
                        showAudioSheet = false
                        showSubtitleSheet = true
                        hideControlsTimer?.invalidate()
                    }

                    PlayerControlButton(
                        icon: toneButtonIcon,
                        title: nil,
                        style: .secondary,
                        focusTarget: .videoTone,
                        focusedControl: $focusedHUDControl,
                        onMoveCommandHandler: { direction in
                            handleMainHUDMove(from: .videoTone, direction: direction)
                        }
                    ) {
                        videoToneMode = nextToneMode(from: videoToneMode)
                        resetHideTimer()
                    }
                }

                HStack(spacing: 12) {
                    Text("Senkron \(subtitleDelayLabel)")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.white.opacity(0.72))

                    Spacer(minLength: 12)

                    PlayerControlButton(
                        icon: "minus.circle.fill",
                        title: "-250",
                        style: .secondary,
                        compact: true,
                        focusTarget: .syncMinus,
                        focusedControl: $focusedHUDControl,
                        onMoveCommandHandler: { direction in
                            handleSyncHUDMove(from: .syncMinus, direction: direction)
                        }
                    ) {
                        subtitleDelayMs = max(-5000, subtitleDelayMs - 250)
                        resetHideTimer()
                    }

                    PlayerControlButton(
                        icon: "plus.circle.fill",
                        title: "+250",
                        style: .secondary,
                        compact: true,
                        focusTarget: .syncPlus,
                        focusedControl: $focusedHUDControl,
                        onMoveCommandHandler: { direction in
                            handleSyncHUDMove(from: .syncPlus, direction: direction)
                        }
                    ) {
                        subtitleDelayMs = min(5000, subtitleDelayMs + 250)
                        resetHideTimer()
                    }
                }

                HStack(spacing: 10) {
                    Text("Altyazı önce geliyorsa + artır")
                    Text("•")
                    Text("Altyazı geç geliyorsa - azalt")
                }
                .font(.caption2.weight(.medium))
                .foregroundColor(.white.opacity(0.62))
            }
            .padding(.horizontal, 28)
            .padding(.top, 20)
            .padding(.bottom, 24)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.black.opacity(0.62))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(Color.white.opacity(0.2), lineWidth: 1)
                    )
            )
            .padding(.horizontal, 30)
            .padding(.bottom, 28)
        }
        .focusSection()
    }

    private func hudChip(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(text)
                .lineLimit(1)
        }
        .font(.caption.weight(.bold))
        .foregroundColor(.white.opacity(0.9))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.55))
        .clipShape(Capsule())
    }

    private func handleModalFocusChange(_ isPresented: Bool) {
        if isPresented {
            hiddenControlsFocus = false
            focusedHUDControl = nil
        } else if !showControls {
            DispatchQueue.main.async {
                hiddenControlsFocus = true
            }
        } else {
            ensureHUDFocusTarget()
        }
    }

    private func resetHideTimer() {
        hideControlsTimer?.invalidate()
        guard isPlaying && !isAnyModalOpen && hasReceivedFirstFrame else { return }
        hideControlsTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { _ in
            withAnimation {
                self.showControls = false
            }
        }
    }

    private func revealControls() {
        withAnimation(.easeOut(duration: 0.2)) {
            showControls = true
        }
        ensureHUDFocusTarget()
    }

    private func closeSubtitleSheet(focus: PlayerHUDFocusTarget? = nil) {
        showSubtitleSheet = false
        revealControls()
        if let focus {
            focusedHUDControl = focus
        }
        scheduleSubtitleStyleApply(immediate: true)
        resetHideTimer()
    }

    private func closeAudioSheet(focus: PlayerHUDFocusTarget? = nil) {
        showAudioSheet = false
        revealControls()
        if let focus {
            focusedHUDControl = focus
        }
        resetHideTimer()
    }

    private func suppressExitForMoment() {
        suppressExitUntil = Date().addingTimeInterval(0.25)
    }

    private func scheduleSubtitleStyleApply(immediate: Bool) {
        subtitleStyleApplyWorkItem?.cancel()
        let apply = {
            appliedSubtitleStyle = subtitleStyle
        }

        if immediate {
            apply()
            return
        }

        let workItem = DispatchWorkItem(block: apply)
        subtitleStyleApplyWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: workItem)
    }

    private func ensureHUDFocusTarget() {
        guard showControls, !isAnyModalOpen else { return }
        DispatchQueue.main.async {
            if focusedHUDControl == nil {
                focusedHUDControl = .playPause
            }
        }
    }

    private func handleMainHUDMove(from control: PlayerHUDFocusTarget, direction: MoveCommandDirection) {
        guard showControls, !isAnyModalOpen else { return }
        guard direction == .down else { return }

        switch control {
        case .audio, .subtitles, .videoTone:
            focusedHUDControl = .syncPlus
        default:
            focusedHUDControl = .syncMinus
        }
    }

    private func handleSyncHUDMove(from control: PlayerHUDFocusTarget, direction: MoveCommandDirection) {
        guard showControls, !isAnyModalOpen else { return }

        switch direction {
        case .up:
            switch control {
            case .syncMinus:
                focusedHUDControl = .playPause
            case .syncPlus:
                focusedHUDControl = .videoTone
            default:
                break
            }
        case .left:
            if control == .syncPlus {
                focusedHUDControl = .syncMinus
            }
        case .right:
            if control == .syncMinus {
                focusedHUDControl = .syncPlus
            }
        default:
            break
        }
    }

    private func formatTime(_ seconds: Float) -> String {
        if seconds.isNaN || seconds.isInfinite { return "0:00" }
        let totalSeconds = Int(seconds)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        } else {
            return String(format: "%d:%02d", minutes, secs)
        }
    }

    private var subtitleDelayLabel: String {
        let sign = subtitleDelayMs > 0 ? "+" : ""
        let seconds = Double(subtitleDelayMs) / 1000.0
        return "\(sign)\(String(format: "%.2fs", seconds))"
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

    private var currentAudioLabel: String {
        if let selected = audioTracks.first(where: { $0.index == selectedAudioTrack })?.name,
           !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return selected
        }
        return "Varsayılan"
    }

    private var subtitleContextLabel: String? {
        guard let filename = sourceMetadata?.behaviorHints?.filename?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !filename.isEmpty else {
            return nil
        }
        return filename
    }

    private var subtitleSuggestedSearchQuery: String {
        guard let filename = subtitleContextLabel else { return mediaTitle }
        let cleaned = filename
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ")

        if let episodeToken = cleaned.range(of: "(?i)s\\d{1,2}e\\d{1,2}", options: .regularExpression) {
            return "\(mediaTitle) \(cleaned[episodeToken])"
        }

        if let episodeToken = cleaned.range(of: "(?i)\\d{1,2}x\\d{1,2}", options: .regularExpression) {
            return "\(mediaTitle) \(cleaned[episodeToken])"
        }

        return mediaTitle
    }

    private var connectedSeedersLabel: String {
        if let connectedSeeders, connectedSeeders >= 0 {
            return "\(connectedSeeders)"
        }
        if let fallback = sourceMetadata?.seeders, !fallback.isEmpty {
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

    private func parseTotalGigabytes(from text: String) -> Double? {
        let pattern = #"([0-9]+(?:\.[0-9]+)?)\s*(GB|MB)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let nsText = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)),
              match.numberOfRanges >= 3 else { return nil }

        let valueRaw = nsText.substring(with: match.range(at: 1))
        let unitRaw = nsText.substring(with: match.range(at: 2)).uppercased()
        guard let value = Double(valueRaw) else { return nil }

        if unitRaw == "GB" {
            return value
        }
        if unitRaw == "MB" {
            return value / 1024.0
        }
        return nil
    }

    private func formatDataSize(gigabytes: Double) -> String {
        if gigabytes >= 1.0 {
            return String(format: "%.2f GB", gigabytes)
        }
        let mb = gigabytes * 1024.0
        return String(format: "%.0f MB", mb)
    }
}

enum PlayerControlStyle {
    case primary
    case secondary
    case accent
}

struct PlayerControlButton: View {
    let icon: String
    let title: String?
    let style: PlayerControlStyle
    var compact: Bool = false
    var focusTarget: PlayerHUDFocusTarget? = nil
    var focusedControl: FocusState<PlayerHUDFocusTarget?>.Binding? = nil
    var onMoveCommandHandler: ((MoveCommandDirection) -> Void)? = nil
    let action: () -> Void

    var body: some View {
        Group {
            if let focusTarget, let focusedControl {
                TVFocusablePressSurfaceTagged(tag: focusTarget, focused: focusedControl, action: action) { focused in
                    buttonContent(focused: focused)
                }
            } else {
                TVFocusablePressSurface(action: action) { focused in
                    buttonContent(focused: focused)
                }
            }
        }
        .onMoveCommand { direction in
            onMoveCommandHandler?(direction)
        }
    }

    @ViewBuilder
    private func buttonContent(focused: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: compact ? 17 : 22, weight: .bold))
                .foregroundColor(.white)

            if let title {
                Text(title)
                    .font(compact ? .caption2.weight(.bold) : .headline.weight(.semibold))
                    .foregroundColor(.white)
            }
        }
        .padding(.horizontal, compact ? 10 : (title == nil ? 20 : 16))
        .padding(.vertical, compact ? 8 : 13)
        .background(backgroundColor(focused: focused))
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 12 : 16, style: .continuous)
                .stroke(borderColor(focused: focused), lineWidth: focused ? 2 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: compact ? 12 : 16, style: .continuous))
        .tvParallaxMotion(
            focused: focused,
            focusedScale: compact ? 1.01 : 1.02,
            maxTilt: compact ? 4.2 : 5.5,
            maxShift: compact ? 6 : 8
        )
    }

    private func backgroundColor(focused: Bool) -> Color {
        switch style {
        case .primary:
            return focused ? Color.white.opacity(0.30) : Color.white.opacity(0.22)
        case .secondary:
            return focused ? Color.white.opacity(0.18) : Color.white.opacity(0.12)
        case .accent:
            return focused ? Color.white.opacity(0.24) : Color.white.opacity(0.16)
        }
    }

    private func borderColor(focused: Bool) -> Color {
        switch style {
        case .primary:
            return focused ? Color.white.opacity(0.92) : Color.white.opacity(0.36)
        case .secondary:
            return focused ? Color.white.opacity(0.64) : Color.white.opacity(0.24)
        case .accent:
            return focused ? Color.white.opacity(0.84) : Color.white.opacity(0.44)
        }
    }
}

// MARK: - ProgressSlider

struct ProgressSlider: View {
    @Binding var value: Float
    let total: Float
    var focusTarget: PlayerHUDFocusTarget? = nil
    var focusedControl: FocusState<PlayerHUDFocusTarget?>.Binding? = nil
    var requiresExplicitCommit: Bool = false
    var onMoveCommandHandler: ((MoveCommandDirection) -> Void)? = nil
    var onPreviewChange: ((Float) -> Void)? = nil
    var onCommit: ((Float) -> Void)? = nil
    var onSeek: ((Float) -> Void)

    @FocusState private var isFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            if let focusTarget, let focusedControl {
                Button {
                    guard focusedControl.wrappedValue == focusTarget else { return }
                    commitCurrentValue()
                } label: {
                    sliderBody(width: geometry.size.width, isFocused: focusedControl.wrappedValue == focusTarget)
                }
                    .buttonStyle(.plain)
                    .focusable(true)
                    .focused(focusedControl, equals: focusTarget)
                    .onMoveCommand { direction in
                        onMoveCommandHandler?(direction)
                        guard focusedControl.wrappedValue == focusTarget else { return }
                        handleDirectionalSeek(direction)
                    }
            } else {
                Button {
                    guard isFocused else { return }
                    commitCurrentValue()
                } label: {
                    sliderBody(width: geometry.size.width, isFocused: isFocused)
                }
                    .buttonStyle(.plain)
                    .focusable(true)
                    .focused($isFocused)
                    .onMoveCommand { direction in
                        onMoveCommandHandler?(direction)
                        guard isFocused else { return }
                        handleDirectionalSeek(direction)
                    }
            }
        }
        .frame(height: 20)
    }

    private func sliderBody(width: CGFloat, isFocused: Bool) -> some View {
        let clampedTotal = total.isFinite ? max(0, total) : 0
        let clampedValue = value.isFinite ? min(max(0, value), max(0, clampedTotal)) : 0
        let progress = clampedTotal > 0 ? min(1, max(0, clampedValue / clampedTotal)) : 0

        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.gray.opacity(0.45))
                .frame(height: 8)

            Capsule()
                .fill(Color.white)
                .frame(
                    width: max(0, min(width, CGFloat(progress) * width)),
                    height: 8
                )
        }
        .overlay(
            Capsule()
                .stroke(isFocused ? Color.blue.opacity(0.95) : Color.clear, lineWidth: isFocused ? 3 : 0)
        )
        .animation(.easeOut(duration: 0.08), value: progress)
        .animation(.easeOut(duration: 0.12), value: isFocused)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.001))
                .frame(height: 20)
        )
    }

    private var seekStepSeconds: Float {
        // Scrub step scales with content duration and stays usable across short/long videos.
        min(120, max(8, total * 0.012))
    }

    private func handleDirectionalSeek(_ direction: MoveCommandDirection) {
        guard total > 0 else { return }
        switch direction {
        case .left:
            applySeek(value - seekStepSeconds)
        case .right:
            applySeek(value + seekStepSeconds)
        default:
            break
        }
    }

    private func applySeek(_ target: Float) {
        let clamped = min(max(0, target), max(0, total))
        guard abs(clamped - value) > 0.001 else { return }
        value = clamped
        if requiresExplicitCommit {
            onPreviewChange?(clamped)
            return
        }
        onSeek(clamped)
    }

    private func commitCurrentValue() {
        if requiresExplicitCommit {
            (onCommit ?? onSeek)(value)
            return
        }
        onSeek(value)
    }
}

struct AudioTrackSelectionSheet: View {
    let audioTracks: [(index: Int, name: String)]
    @Binding var selectedAudioTrack: Int
    var onTrackSelected: ((Int) -> Void)? = nil
    let onClose: () -> Void

    @FocusState private var focusedAudioTrack: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Ses Dili")
                    .font(.system(size: 42, weight: .heavy))
                    .foregroundColor(.white)

                Spacer()
            }

            Text("Çok dilli içeriklerde kullanılacak ses parçasını buradan seçebilirsin.")
                .font(.headline)
                .foregroundColor(.white.opacity(0.7))

            if audioTracks.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Ses parçası bulunamadı")
                        .font(.headline.weight(.bold))
                        .foregroundColor(.white)
                    Text("Bu içerikte tek ses parçası olabilir veya metadata henüz yüklenmemiş olabilir.")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.68))
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PlayerDesignTokens.sectionBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(PlayerDesignTokens.sectionStroke, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(audioTracks, id: \.index) { track in
                            TVFocusablePressSurface(action: {
                                selectedAudioTrack = track.index
                                onTrackSelected?(track.index)
                                onClose()
                            }) { pressedFocused in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(cleanTrackName(track.name))
                                            .font(.headline.weight(.semibold))
                                            .foregroundColor(.white)
                                            .lineLimit(1)
                                        Text("Parça #\(track.index)")
                                            .font(.caption)
                                            .foregroundColor(.white.opacity(0.6))
                                    }

                                    Spacer()

                                    if selectedAudioTrack == track.index {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.title3)
                                            .foregroundColor(.green)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .tvGlassCard(
                                    selected: selectedAudioTrack == track.index,
                                    focused: focusedAudioTrack == track.index,
                                    pressed: pressedFocused
                                )
                            }
                            .focused($focusedAudioTrack, equals: track.index)
                        }
                    }
                }
            }

            Spacer()
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 34)
        .onAppear {
            focusedAudioTrack = selectedAudioTrack
            if focusedAudioTrack == nil {
                focusedAudioTrack = audioTracks.first?.index
            }
        }
        .focusSection()
    }

    private func cleanTrackName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Bilinmeyen Ses" }
        return trimmed
    }
}
