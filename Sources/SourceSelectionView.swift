import SwiftUI
import Combine

struct SourcePreviewInfo {
    let title: String
    let subtitle: String
    let overview: String
}

struct SourceSelectionView: View {
    let sources: [TorrentSource]
    let mediaTitle: String
    let backdropURL: URL?
    let previewInfo: SourcePreviewInfo?
    let playbackContext: PlaybackContext?

    @State private var playingMagnetWrapper: MagnetWrapper? = nil
    @State private var serverMagnetWrapper: MagnetWrapper? = nil
    @State private var lastSelectedSourceIdentity: SourceListIdentity?
    @State private var quickFilter: SourceQuickFilter = .fourK
    @State private var sortMode: SourceSortMode = .peer
    @State private var languagePriority: SourceLanguagePriority = .english
    @State private var isFilterPanelExpanded = false
    @FocusState private var focusedSourceID: String?
    @FocusState private var focusedQuickFilter: SourceQuickFilter?
    @FocusState private var focusedSortMode: SourceSortMode?
    @FocusState private var focusedLanguagePriority: SourceLanguagePriority?
    private var sourceEngine: SourceSortFilterEngine {
        SourceSortFilterEngine(
            quickFilter: quickFilter,
            sortMode: sortMode,
            languagePriority: languagePriority
        )
    }

    private var filteredSources: [TorrentSource] {
        sources.filter(sourceEngine.matchesQuickFilter)
    }

    private var sortedSources: [TorrentSource] {
        sourceEngine.render(sources)
    }

    private var shouldShowResetFilters: Bool {
        quickFilter != .fourK || sortMode != .peer || languagePriority != .english
    }

    private var resultCountText: String {
        "\(sortedSources.count) / \(sources.count) sonuç"
    }

    private var sortedSourceIdentities: [SourceListIdentity] {
        sortedSources.enumerated().map { sourceIdentity(for: $0.offset, source: $0.element) }
    }

    private var sortedSourceFocusIDs: [String] {
        sortedSourceIdentities.map(\.focusKey)
    }

    private func sourceIdentity(for index: Int, source: TorrentSource) -> SourceListIdentity {
        SourceListIdentity(source: source, index: index)
    }
    
    var body: some View {
        ZStack {
            AsyncImage(url: backdropURL) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .edgesIgnoringSafeArea(.all)
                        .overlay(
                            LinearGradient(
                                colors: [Color.black.opacity(0.88), Color.black.opacity(0.55)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                } else {
                    Color.black.edgesIgnoringSafeArea(.all)
                }
            }

            VStack(alignment: .leading, spacing: 20) {
                headerSection
                    .padding(.top, 56)

                if let previewInfo {
                    previewCard(previewInfo)
                }

                filterDisclosureBar
                if isFilterPanelExpanded {
                    filterToolbar
                }
                routePolicyHintBar

                if sortedSources.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Filtreye uygun kaynak bulunamadı")
                            .font(.system(size: 30, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                        Text("Filtreleri değiştirip tekrar deneyebilirsin.")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.65))

                        if shouldShowResetFilters {
                            TVFocusablePressSurface(action: resetFilters) { focused in
                                Text("Filtreleri Sıfırla")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .tvGlassCard(selected: false, focused: focused, pressed: false)
                            }
                            .padding(.top, 6)
                        }
                    }
                    .padding(.top, 60)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 16) {
                            ForEach(Array(sortedSources.enumerated()), id: \.offset) { index, source in
                                let identity = sourceIdentity(for: index, source: source)
                                SourceButton(
                                    source: source,
                                    selected: lastSelectedSourceIdentity == identity,
                                    focused: focusedSourceID == identity.focusKey
                                ) {
                                    if let magnet = source.magnetURI {
                                        lastSelectedSourceIdentity = identity
                                        playingMagnetWrapper = MagnetWrapper(uri: magnet, source: source, selectionIdentity: identity)
                                    }
                                } onServerAction: {
                                    if let magnet = source.magnetURI {
                                        lastSelectedSourceIdentity = identity
                                        serverMagnetWrapper = MagnetWrapper(uri: magnet, source: source, selectionIdentity: identity)
                                    }
                                }
                                .focused($focusedSourceID, equals: identity.focusKey)
                            }
                        }
                        .padding(.bottom, 80)
                    }
                }
            }
            .padding(.horizontal, 88)
        }
        .onAppear {
            focusedSourceID = sortedSourceFocusIDs.first
            if lastSelectedSourceIdentity == nil {
                lastSelectedSourceIdentity = sortedSourceIdentities.first
            }
        }
        .onChange(of: sortedSourceFocusIDs) { focusIDs in
            guard !focusIDs.isEmpty else {
                focusedSourceID = nil
                return
            }

            if let focusedSourceID {
                if !focusIDs.contains(focusedSourceID) {
                    self.focusedSourceID = focusIDs.first
                }
            } else {
                focusedSourceID = focusIDs.first
            }

            let identities = sortedSourceIdentities
            if let lastSelectedSourceIdentity {
                if !identities.contains(lastSelectedSourceIdentity) {
                    self.lastSelectedSourceIdentity = identities.first
                }
            } else {
                lastSelectedSourceIdentity = identities.first
            }
        }
        .fullScreenCover(item: $playingMagnetWrapper) { wrapper in
            LocalPlayerScreen(
                magnetURI: wrapper.uri,
                mediaTitle: mediaTitle,
                selectedSource: wrapper.source,
                playbackContext: playbackContext
            )
                .edgesIgnoringSafeArea(.all)
        }
        .fullScreenCover(item: $serverMagnetWrapper) { wrapper in
            ServerPlayerScreen(
                magnetURI: wrapper.uri,
                mediaTitle: mediaTitle,
                selectedSource: wrapper.source
            )
            .edgesIgnoringSafeArea(.all)
        }
    }

    private var routePolicyHintBar: some View {
        let server = RoutePresentationPolicy.message(for: .server)
        let vlc = RoutePresentationPolicy.message(for: .vlc)
        return HStack(spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles.tv.fill")
                Text(server.title)
                    .font(.caption.weight(.bold))
            }
            .foregroundColor(.white.opacity(0.92))

            Text("•")
                .foregroundColor(.white.opacity(0.48))

            HStack(spacing: 6) {
                Image(systemName: "play.rectangle.fill")
                Text(vlc.title)
                    .font(.caption.weight(.bold))
            }
            .foregroundColor(.white.opacity(0.92))

            if let warning = vlc.warning {
                Text("•")
                    .foregroundColor(.white.opacity(0.48))
                Text(warning)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.white.opacity(0.7))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(mediaTitle)
                .font(.system(size: 38, weight: .semibold, design: .rounded))
                .foregroundColor(.white)
                .lineLimit(2)

            HStack(spacing: 12) {
                Text("Kaynak Seçimi")
                    .font(.headline.weight(.semibold))
                    .foregroundColor(.white.opacity(0.9))

                Text(resultCountText)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.12))
                    .clipShape(Capsule())
                    .foregroundColor(.white.opacity(0.85))
            }
        }
    }

    private var filterToolbar: some View {
        SourceToolbarContainer {
            SourceToolbarSection(
                title: "Filtre",
                options: SourceQuickFilter.allCases,
                selected: $quickFilter,
                focused: $focusedQuickFilter
            )
            SourceToolbarSection(
                title: "Sıralama",
                options: SourceSortMode.allCases,
                selected: $sortMode,
                focused: $focusedSortMode
            )
            SourceToolbarSection(
                title: "Dil",
                options: SourceLanguagePriority.allCases,
                selected: $languagePriority,
                focused: $focusedLanguagePriority
            )
        }
    }

    private var filterDisclosureBar: some View {
        TVFocusablePressSurface(action: toggleFilterPanel) { focused in
            HStack(spacing: 10) {
                Image(systemName: isFilterPanelExpanded ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .font(.subheadline.weight(.semibold))
                Text(isFilterPanelExpanded ? "Filtreleri Kapat" : "Filtreleri Ac")
                    .font(.subheadline.weight(.semibold))
                Text("•")
                    .foregroundColor(.white.opacity(0.45))
                Text(sourceFilterSummary)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.white.opacity(0.78))
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .rotationEffect(.degrees(isFilterPanelExpanded ? 180 : 0))
                    .foregroundColor(.white.opacity(0.82))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .tvGlassCard(selected: isFilterPanelExpanded, focused: focused, pressed: false)
        }
    }

    private var sourceFilterSummary: String {
        "Filtre: \(quickFilter.rawValue) | Sira: \(sortMode.rawValue) | Dil: \(languagePriority.rawValue)"
    }

    private func toggleFilterPanel() {
        isFilterPanelExpanded.toggle()
        if isFilterPanelExpanded {
            focusedQuickFilter = quickFilter
            focusedSortMode = sortMode
            focusedLanguagePriority = languagePriority
        } else {
            focusedQuickFilter = nil
            focusedSortMode = nil
            focusedLanguagePriority = nil
            focusedSourceID = sortedSourceFocusIDs.first
        }
    }

    private func previewCard(_ info: SourcePreviewInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(info.title)
                .font(.title3.weight(.semibold))
                .foregroundColor(.white)
                .lineLimit(1)
            Text(info.subtitle)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(PlayerDesignTokens.accent.opacity(0.92))
                .lineLimit(1)
            Text(info.overview)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.78))
                .lineLimit(3)
        }
        .padding(18)
        .background(PlayerDesignTokens.sectionBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(PlayerDesignTokens.sectionStroke, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func resetFilters() {
        quickFilter = .fourK
        sortMode = .peer
        languagePriority = .english
    }
}

struct SourceListIdentity: Hashable {
    let baseID: String
    let index: Int
    let magnetHashPrefix: String

    init(source: TorrentSource, index: Int) {
        self.baseID = source.id
        self.index = index
        self.magnetHashPrefix = String((source.magnetURI ?? "no-magnet").prefix(18))
    }

    var focusKey: String {
        "\(baseID)#\(index)#\(magnetHashPrefix)"
    }
}

struct MagnetWrapper: Identifiable {
    let uri: String
    let source: TorrentSource
    let selectionIdentity: SourceListIdentity
    var id: String { "\(uri)#\(selectionIdentity.focusKey)" }
}

private enum ResumePromptFocusTarget: Hashable {
    case resume
    case restart
}

private enum LocalPlaybackModalState: Equatable {
    case none
    case resumePrompt
    case preparing
}

private enum PreparingOverlayFocusTarget: Hashable {
    case capture
}

// PlayerViewHost: PlayerView açılmadan önce Magnet linkini Engine'e veren ara katman
struct PlayerViewHost: View {
    let magnetURI: String
    let mediaTitle: String
    let selectedSource: TorrentSource
    let playbackContext: PlaybackContext?
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = StreamingViewModel()
    @StateObject private var startupCoordinator: VLCStartupCoordinator
    @State private var loadingStartedAt = Date()
    @State private var lastPersistAt: Date = .distantPast
    @State private var resumeTimeSeconds: Double = 0
    @State private var initialSeekAtMount: Double? = nil
    @State private var modalState: LocalPlaybackModalState = .none
    @State private var hasStartedStreaming = false
    @State private var restartInFlightToken: UUID?
    @FocusState private var resumePromptFocus: ResumePromptFocusTarget?
    @FocusState private var preparingOverlayFocus: PreparingOverlayFocusTarget?

    private let resumePromptThresholdSeconds: Double = 30

    init(
        magnetURI: String,
        mediaTitle: String,
        selectedSource: TorrentSource,
        playbackContext: PlaybackContext?
    ) {
        self.magnetURI = magnetURI
        self.mediaTitle = mediaTitle
        self.selectedSource = selectedSource
        self.playbackContext = playbackContext
        _startupCoordinator = StateObject(wrappedValue: VLCStartupCoordinator(policy: .fastStart))
    }

    var body: some View {
        ZStack {
            if hasStartedStreaming {
                if let url = viewModel.streamURL {
                    PlayerView(
                        url: url,
                        mediaTitle: mediaTitle,
                        sourceMetadata: selectedSource,
                        downloadProgress: viewModel.progress,
                        sourceFileSizeText: selectedSource.displaySize,
                        downloadRateBytesPerSec: viewModel.downloadRateBytesPerSec,
                        connectedSeeders: viewModel.connectedSeeders,
                        activePeers: viewModel.activePeers,
                        onFirstFrameReady: {
                            startupCoordinator.handleFirstFrameReady()
                            viewModel.markFirstFrameReady()
                        },
                        onPlaybackProgressObserved: {
                            startupCoordinator.handlePlaybackProgressObserved()
                        },
                        onPlaybackTick: { current, duration in
                            if current > 0 {
                                startupCoordinator.handlePlaybackProgressObserved()
                            }
                            persistProgress(current: current, duration: duration, force: false)
                        },
                        onPlaybackStopped: { current, duration in
                            persistProgress(current: current, duration: duration, force: true)
                        },
                        initialSeekSeconds: initialSeekAtMount,
                        isInteractionLocked: startupCoordinator.interactionLocked,
                        startupLocked: startupCoordinator.isStartupPlayerRecreationLocked
                    )

                    if startupCoordinator.shouldShowLoadingOverlay {
                        loadingOverlay(
                            title: startupCoordinator.loadingTitle,
                            subtitle: startupCoordinator.loadingSubtitle
                        )
                        .transition(.opacity)
                        .zIndex(20)
                    }
                } else {
                    loadingOverlay(
                        title: startupCoordinator.state == .recoveringRestart || startupCoordinator.state == .failed
                            ? startupCoordinator.loadingTitle
                            : "Torrent Hazırlanıyor: %\(Int(viewModel.progress))",
                        subtitle: startupCoordinator.loadingSubtitle
                    )
                    .transition(.opacity)
                    .zIndex(20)
                }
            } else {
                Color.black.ignoresSafeArea()
            }

            if modalState == .resumePrompt {
                resumeChoiceOverlay
                    .zIndex(30)
                    .transition(.opacity)
                    .onAppear {
                        DispatchQueue.main.async {
                            resumePromptFocus = .resume
                        }
                    }
            }

            if modalState == .preparing {
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .focusable(true)
                    .focused($preparingOverlayFocus, equals: .capture)
                    .onMoveCommand { _ in }
                    .onPlayPauseCommand { }
                    .onExitCommand { }
                    .zIndex(40)
                    .onAppear {
                        DispatchQueue.main.async {
                            preparingOverlayFocus = .capture
                        }
                    }
            }
        }
        .onAppear {
            hasStartedStreaming = false
            restartInFlightToken = nil
            modalState = .none
            initialSeekAtMount = nil
            if let playbackContext {
                resumeTimeSeconds = WatchHistoryStore.shared.resumeTime(for: playbackContext)
            } else {
                resumeTimeSeconds = 0
            }
            if resumeTimeSeconds >= resumePromptThresholdSeconds {
                modalState = .resumePrompt
            } else {
                beginStreaming(initialSeek: resumeTimeSeconds > 0 ? resumeTimeSeconds : nil)
            }
        }
        .onChange(of: startupCoordinator.shouldShowLoadingOverlay) { isVisible in
            if isVisible {
                if hasStartedStreaming && startupCoordinator.state != .failed {
                    modalState = .preparing
                }
            } else if modalState == .preparing {
                modalState = .none
            }
        }
        .onChange(of: viewModel.playbackStage) { stage in
            guard hasStartedStreaming else { return }
            startupCoordinator.handleStage(stage)
        }
        .onChange(of: startupCoordinator.state) { state in
            if state == .failed && modalState == .preparing {
                modalState = .none
            }
        }
        .onChange(of: viewModel.streamURL) { url in
            guard hasStartedStreaming else { return }
            let isAvailable = url != nil
            startupCoordinator.handleStreamURLAvailable(isAvailable)
            if isAvailable {
                viewModel.markWaitingForFirstFrame()
                startupCoordinator.handleStage(.waitingFirstFrame)
            }
        }
        .onChange(of: startupCoordinator.pendingRestartToken) { token in
            guard let token else { return }
            attemptAutoRestart(using: token)
        }
        .onExitCommand {
            if modalState == .resumePrompt {
                dismiss()
                return
            }
            if modalState == .preparing {
                if startupCoordinator.state == .failed {
                    dismiss()
                }
                return
            }
        }
        .onDisappear {
            persistProgress(current: 0, duration: 0, force: true)
            if hasStartedStreaming {
                viewModel.stopEngine()
            }
        }
    }

    private func persistProgress(current: Double, duration: Double, force: Bool) {
        guard let playbackContext else { return }

        let now = Date()
        if !force && now.timeIntervalSince(lastPersistAt) < 2.0 {
            return
        }
        if current <= 0 {
            return
        }
        resumeTimeSeconds = max(resumeTimeSeconds, current)

        WatchHistoryStore.shared.recordProgress(
            context: playbackContext,
            currentTime: current,
            duration: duration
        )
        lastPersistAt = now
    }

    private func attemptAutoRestart(using token: UUID) {
        guard restartInFlightToken != token else { return }
        let shouldPreserveDownload = viewModel.largestFileCompletedBytes >= 32 * 1024 * 1024
            || viewModel.progress >= 0.25
        if shouldPreserveDownload {
            startupCoordinator.suppressRestartAndContinueWaiting(reason: "download-in-progress")
            return
        }

        restartInFlightToken = token
        AppLogger.debug(
            "[vlc.startup.restart] restarting local engine token=\(token.uuidString) " +
            "rateBps=\(Int(viewModel.downloadRateBytesPerSec)) " +
            "largest=\(viewModel.largestFileCompletedBytes)/\(viewModel.largestFileLengthBytes)"
        )

        viewModel.startStreaming(magnetLink: magnetURI)
        startupCoordinator.consumeRestartToken(token)
        loadingStartedAt = Date()
        restartInFlightToken = nil
    }

    private func beginStreaming(initialSeek: Double?) {
        initialSeekAtMount = initialSeek
        hasStartedStreaming = true
        modalState = .preparing
        resumePromptFocus = nil
        preparingOverlayFocus = .capture
        loadingStartedAt = Date()
        lastPersistAt = .distantPast
        restartInFlightToken = nil
        startupCoordinator.resetForNewSession()
        viewModel.startStreaming(magnetLink: magnetURI)
    }

    private var resumeChoiceOverlay: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 14) {
                Text("Kaldigin yer bulundu")
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                Text("Bu icerik en son \(formatResumeTime(resumeTimeSeconds)) civarinda kalmis.")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.white.opacity(0.82))
                Text("Nasil devam etmek istersin?")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white.opacity(0.72))

                VStack(alignment: .leading, spacing: 10) {
                    TVFocusablePressSurface(action: applyResumeFromHistory) { focused in
                        HStack(spacing: 10) {
                            Image(systemName: "play.fill")
                            Text("Kaldigin Yerden Devam Et")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .tvGlassCard(selected: true, focused: focused, pressed: false)
                    }
                    .focused($resumePromptFocus, equals: .resume)

                    TVFocusablePressSurface(action: applyStartFromBeginning) { focused in
                        HStack(spacing: 10) {
                            Image(systemName: "backward.end.fill")
                            Text("Bastan Baslat")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .tvGlassCard(selected: false, focused: focused, pressed: false)
                    }
                    .focused($resumePromptFocus, equals: .restart)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(24)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 30, y: 14)
        }
    }

    private func applyResumeFromHistory() {
        beginStreaming(initialSeek: resumeTimeSeconds)
    }

    private func applyStartFromBeginning() {
        beginStreaming(initialSeek: nil)
    }

    private func formatResumeTime(_ seconds: Double) -> String {
        let clamped = max(0, Int(seconds))
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    private func loadingOverlay(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        ProgressView()
                            .scaleEffect(0.95)
                            .tint(.white)
                        Text(title)
                            .font(.system(size: 24, weight: .heavy))
                            .foregroundColor(.white)
                    }
                    Text(subtitle)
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

    private var progressBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Ön hazırlık")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white.opacity(0.86))
                Spacer()
                Text("%\(Int(viewModel.progress))")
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
            ForEach(stageItems.indices, id: \.self) { idx in
                let item = stageItems[idx]
                let state = stageState(for: item.stage)

                HStack(spacing: 8) {
                    Image(systemName: state.icon)
                        .font(.caption.weight(.bold))
                    Text(item.title)
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                }
                .foregroundColor(state.foreground)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(state.background)
                .clipShape(Capsule())
            }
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

    private var progressFraction: CGFloat {
        CGFloat(min(max(viewModel.progress / 100.0, 0.0), 1.0))
    }

    private var clampedLoadingProgress: Double {
        min(max(viewModel.progress, 0.0), 100.0)
    }

    private var loadingDownloadedSummaryText: String {
        let percentText = "%\(Int(clampedLoadingProgress))"
        guard let totalGB = parseTotalGigabytes(from: selectedSource.displaySize) else {
            return percentText
        }
        let downloadedGB = totalGB * (clampedLoadingProgress / 100.0)
        return "\(percentText) • \(formatDataSize(gigabytes: downloadedGB)) / \(formatDataSize(gigabytes: totalGB))"
    }

    private var loadingDownloadRateText: String {
        let rate = viewModel.downloadRateBytesPerSec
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
        viewModel.connectedSeeders > 0 ? "\(viewModel.connectedSeeders)" : selectedSource.seeders
    }

    private var loadingPeersText: String {
        viewModel.activePeers >= 0 ? "\(viewModel.activePeers)" : "-"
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

    private var elapsedText: String {
        let elapsed = Int(Date().timeIntervalSince(loadingStartedAt))
        let minutes = elapsed / 60
        let seconds = elapsed % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private var stageItems: [(stage: PlaybackPreparationStage, title: String)] {
        [
            (.engineStarting, "Motor"),
            (.probing, "Hazırlık"),
            (.streamReady, "Bağlantı"),
            (.waitingFirstFrame, "İlk Kare")
        ]
    }

    private func stageState(for stage: PlaybackPreparationStage) -> (icon: String, foreground: Color, background: Color) {
        let order: [PlaybackPreparationStage] = [.engineStarting, .probing, .streamReady, .waitingFirstFrame, .readyForPlayback]
        let stageRank = order.firstIndex(of: stage) ?? 0
        let activeRank = order.firstIndex(of: viewModel.playbackStage) ?? 0

        if stageRank < activeRank || (viewModel.playbackStage == .readyForPlayback && stage == .waitingFirstFrame) {
            return ("checkmark", .white.opacity(0.95), Color.white.opacity(0.18))
        }

        if stageRank == activeRank {
            return ("waveform.path.ecg", .white.opacity(0.98), Color.white.opacity(0.24))
        }

        return ("circle", .white.opacity(0.62), Color.white.opacity(0.08))
    }
}
