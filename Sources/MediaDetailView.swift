import SwiftUI

struct MediaDetailView: View {

    let item: MediaItem
    let type: MediaType
    @ObservedObject private var watchStore = WatchHistoryStore.shared

    @State private var imdbId: String?
    @State private var errorMessage: String?

    @State private var movieSources: [TorrentSource] = []
    @State private var episodeSources: [TorrentSource] = []

    @State private var isLoadingMovieSources = false
    @State private var isLoadingTVDetails = false
    @State private var isLoadingEpisodeSources = false

    @State private var showDetails: TVShowDetails?
    @State private var seasonEpisodes: [TVEpisode] = []
    @State private var selectedSeasonNumber: Int = 1
    @State private var selectedEpisode: TVEpisode?

    @State private var playingMagnetWrapper: MagnetWrapper?
    @State private var serverMagnetWrapper: MagnetWrapper?
    @State private var sourceQuickFilter: SourceQuickFilter = .fourK
    @State private var sourceSortMode: SourceSortMode = .peer
    @State private var sourceLanguagePriority: SourceLanguagePriority = .english
    @State private var isSourceFilterPanelExpanded = false
    @State private var renderedSourceList: [TorrentSource] = []
    @State private var episodeSourceFetchTask: Task<Void, Never>?
    @State private var episodeSourceCache: [String: [TorrentSource]] = [:]

    @FocusState private var focusedSourceQuickFilter: SourceQuickFilter?
    @FocusState private var focusedSourceSortMode: SourceSortMode?
    @FocusState private var focusedSourceLanguagePriority: SourceLanguagePriority?
    @FocusState private var focusedInlineSourceID: String?
    private var sourceEngine: SourceSortFilterEngine {
        SourceSortFilterEngine(
            quickFilter: sourceQuickFilter,
            sortMode: sourceSortMode,
            languagePriority: sourceLanguagePriority
        )
    }

    private var seasons: [Season] {
        (showDetails?.seasons ?? []).filter { $0.seasonNumber > 0 }
    }

    private var activeRawSourceList: [TorrentSource] {
        type == .movie ? movieSources : episodeSources
    }

    private var currentSourceList: [TorrentSource] {
        renderedSourceList
    }

    private var sourceResultCountText: String {
        "\(currentSourceList.count) / \(activeRawSourceList.count) kaynak"
    }

    private var shouldShowSourceFilterReset: Bool {
        sourceQuickFilter != .fourK || sourceSortMode != .peer || sourceLanguagePriority != .english
    }

    var body: some View {
        ZStack {
            background

            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    headerCard

                    if type == .tv {
                        episodesSection
                    }

                    sourcesSection

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.headline)
                            .foregroundColor(.red.opacity(0.95))
                    }
                }
                .padding(.horizontal, 52)
                .padding(.top, 34)
                .padding(.bottom, 70)
            }
        }
        .task {
            await bootstrap()
        }
        .onAppear {
            recalculateRenderedSources()
        }
        .onChange(of: sourceQuickFilter) { _ in
            recalculateRenderedSources()
        }
        .onChange(of: sourceSortMode) { _ in
            recalculateRenderedSources()
        }
        .onChange(of: sourceLanguagePriority) { _ in
            recalculateRenderedSources()
        }
        .onDisappear {
            episodeSourceFetchTask?.cancel()
        }
        .fullScreenCover(item: $playingMagnetWrapper) { wrapper in
            LocalPlayerScreen(
                magnetURI: wrapper.uri,
                mediaTitle: item.displayTitle,
                selectedSource: wrapper.source,
                playbackContext: currentPlaybackContext
            )
                .edgesIgnoringSafeArea(.all)
        }
        .fullScreenCover(item: $serverMagnetWrapper) { wrapper in
            ServerPlayerScreen(
                magnetURI: wrapper.uri,
                mediaTitle: item.displayTitle,
                selectedSource: wrapper.source
            )
            .edgesIgnoringSafeArea(.all)
        }
    }

    private var background: some View {
        ZStack {
            AsyncImage(url: item.backdropURL ?? item.posterURL) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .edgesIgnoringSafeArea(.all)
                } else {
                    Color.black.edgesIgnoringSafeArea(.all)
                }
            }

            LinearGradient(
                colors: [Color.black.opacity(0.92), Color.black.opacity(0.58)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .edgesIgnoringSafeArea(.all)
        }
    }

    private var headerCard: some View {
        HStack(alignment: .top, spacing: 34) {
            poster

            VStack(alignment: .leading, spacing: 16) {
                topMetadata

                Text(item.displayTitle)
                    .font(.system(size: 58, weight: .heavy))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.86)

                Text(item.overview?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? item.overview! : "Bu içerik için açıklama bulunmuyor.")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundColor(.white.opacity(0.80))
                    .lineLimit(6)
                    .minimumScaleFactor(0.9)

                if type == .movie && isLoadingMovieSources {
                    loadingChip("Kaynaklar hazırlanıyor...")
                }

                if type == .tv && isLoadingTVDetails {
                    loadingChip("Bölümler hazırlanıyor...")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 48)
        .padding(.vertical, 40)
        .background(PlayerDesignTokens.panelBackground)
        .overlay(
            RoundedRectangle(cornerRadius: PlayerDesignTokens.cornerLarge, style: .continuous)
                .stroke(PlayerDesignTokens.panelStroke, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: PlayerDesignTokens.cornerLarge, style: .continuous))
    }

    private var poster: some View {
        AsyncImage(url: item.posterURL) { phase in
            if let image = phase.image {
                image
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.white.opacity(0.22), lineWidth: 1)
                    )
            } else {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 300, height: 450)
            }
        }
    }

    private var topMetadata: some View {
        HStack(spacing: 10) {
            if let rating = item.voteAverage, rating > 0 {
                metaBadge(icon: "star.fill", text: String(format: "%.1f", rating), color: .yellow)
            }

            if !item.displayYear.isEmpty {
                metaBadge(icon: "calendar", text: item.displayYear, color: .white)
            }

            metaBadge(icon: type == .movie ? "film.fill" : "tv.fill", text: type == .movie ? "Film" : "Dizi", color: .white.opacity(0.92))
        }
    }

    private var episodesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Bölümler")
                .font(.system(size: 34, weight: .heavy))
                .foregroundColor(.white)

            if !seasons.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(seasons) { season in
                            TVFocusablePressSurface {
                                if selectedSeasonNumber != season.seasonNumber {
                                    selectedSeasonNumber = season.seasonNumber
                                    Task { await loadSeason(seasonNumber: season.seasonNumber) }
                                }
                            } label: { focused in
                                Text("Sezon \(season.seasonNumber)")
                                    .font(.headline.weight(.semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .tvGlassCard(
                                        selected: selectedSeasonNumber == season.seasonNumber,
                                        focused: focused,
                                        pressed: false
                                    )
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            if seasonEpisodes.isEmpty && !isLoadingTVDetails {
                emptyPanel(title: "Bölüm bulunamadı", subtitle: "Bu dizi için bölüm listesi alınamadı.")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(seasonEpisodes) { episode in
                            TVFocusablePressSurface(action: {}, onFocusChanged: { focused in
                                if focused && selectedEpisode?.id != episode.id {
                                    selectedEpisode = episode
                                    scheduleEpisodeSourceLoad(for: episode)
                                }
                            }) { focused in
                                EpisodeListCard(
                                    episode: episode,
                                    selected: selectedEpisode?.id == episode.id,
                                    focused: focused,
                                    watchStatus: watchStore.episodeStatus(
                                        tmdbID: item.id,
                                        seasonNumber: selectedSeasonNumber,
                                        episodeNumber: episode.episodeNumber
                                    )
                                )
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
                .onMoveCommand { direction in
                    if direction == .down {
                        focusSourceFilterToolbar()
                    }
                }
            }
        }
    }

    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text(sourceSectionTitle)
                    .font(.system(size: 34, weight: .heavy))
                    .foregroundColor(.white)

                Text(sourceResultCountText)
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(.white.opacity(0.84))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.10))
                    .clipShape(Capsule())
            }

            if !activeRawSourceList.isEmpty {
                sourceFilterDisclosureBar
                if isSourceFilterPanelExpanded {
                    sourceFilterToolbar
                }
                sourceRoutePolicyHint
            }

            if isLoadingSourceList {
                loadingPanel("Kaynaklar getiriliyor...")
            } else if currentSourceList.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    emptyPanel(title: "Filtreye uygun kaynak bulunamadı", subtitle: "Filtreleri değiştirip tekrar deneyebilirsin.")

                    if shouldShowSourceFilterReset {
                        TVFocusablePressSurface(action: resetSourceFilters) { focused in
                            Text("Filtreleri Sıfırla")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .tvGlassCard(selected: false, focused: focused, pressed: false)
                        }
                    }
                }
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(Array(currentSourceList.enumerated()), id: \.offset) { index, source in
                        let sourceIdentity = SourceListIdentity(source: source, index: index)
                        HStack(spacing: 10) {
                            TVFocusablePressSurface {
                                if let magnet = source.magnetURI {
                                    playingMagnetWrapper = MagnetWrapper(uri: magnet, source: source, selectionIdentity: sourceIdentity)
                                }
                            } label: { focused in
                                InlineSourceRow(source: source, focused: focused)
                            }
                            .focused($focusedInlineSourceID, equals: sourceIdentity.focusKey)
                            .frame(maxWidth: .infinity)

                            TVFocusablePressSurface {
                                if let magnet = source.magnetURI {
                                    serverMagnetWrapper = MagnetWrapper(uri: magnet, source: source, selectionIdentity: sourceIdentity)
                                }
                            } label: { focused in
                                VStack(spacing: 6) {
                                    Image(systemName: "sparkles.tv.fill")
                                        .font(.system(size: 18, weight: .bold))
                                    Text("Remote")
                                        .font(.caption.weight(.black))
                                    Text("Server")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundColor(.white.opacity(0.84))
                                }
                                .foregroundColor(.white)
                                .frame(width: 112, height: 92)
                                .tvGlassCard(selected: false, focused: focused, pressed: false)
                            }
                            .fixedSize(horizontal: true, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private var sourceSectionTitle: String {
        if type == .movie {
            return "Kaynaklar"
        }
        guard let episode = selectedEpisode else { return "Bölüm Kaynakları" }
        return "S\(String(format: "%02d", selectedSeasonNumber))E\(String(format: "%02d", episode.episodeNumber)) Kaynakları"
    }

    private var isLoadingSourceList: Bool {
        type == .movie ? isLoadingMovieSources : isLoadingEpisodeSources
    }

    private var sourceFilterToolbar: some View {
        SourceToolbarContainer {
            SourceToolbarSection(
                title: "Filtre",
                options: SourceQuickFilter.allCases,
                selected: $sourceQuickFilter,
                focused: $focusedSourceQuickFilter
            )
            SourceToolbarSection(
                title: "Sıralama",
                options: SourceSortMode.allCases,
                selected: $sourceSortMode,
                focused: $focusedSourceSortMode
            )
            SourceToolbarSection(
                title: "Dil",
                options: SourceLanguagePriority.allCases,
                selected: $sourceLanguagePriority,
                focused: $focusedSourceLanguagePriority
            )
        }
    }

    private var sourceFilterDisclosureBar: some View {
        TVFocusablePressSurface(action: toggleSourceFilterPanel) { focused in
            HStack(spacing: 10) {
                Image(systemName: isSourceFilterPanelExpanded ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .font(.headline.weight(.bold))
                Text(isSourceFilterPanelExpanded ? "Filtreleri Kapat" : "Filtreleri Ac")
                    .font(.subheadline.weight(.black))
                Text("•")
                    .foregroundColor(.white.opacity(0.45))
                Text(sourceFilterSummary)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white.opacity(0.78))
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .rotationEffect(.degrees(isSourceFilterPanelExpanded ? 180 : 0))
                    .foregroundColor(.white.opacity(0.82))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .tvGlassCard(selected: isSourceFilterPanelExpanded, focused: focused, pressed: false)
        }
    }

    private var sourceFilterSummary: String {
        "Filtre: \(sourceQuickFilter.rawValue) | Sira: \(sourceSortMode.rawValue) | Dil: \(sourceLanguagePriority.rawValue)"
    }

    private var sourceRoutePolicyHint: some View {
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

    private func loadingChip(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(text)
                .foregroundColor(.white.opacity(0.86))
                .font(.subheadline.weight(.semibold))
        }
    }

    private func loadingPanel(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text)
                .font(.headline)
                .foregroundColor(.white.opacity(0.86))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlayerDesignTokens.sectionBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(PlayerDesignTokens.sectionStroke, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func emptyPanel(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline.weight(.bold))
                .foregroundColor(.white)
            Text(subtitle)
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
    }

    private func metaBadge(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(text)
        }
        .font(.subheadline.weight(.bold))
        .foregroundColor(color)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.09))
        .clipShape(Capsule())
    }

    private func bootstrap() async {
        do {
            imdbId = try await TMDBService.shared.getIMDBId(for: item.id, type: type)
            errorMessage = nil
        } catch {
            errorMessage = "IMDb bilgisi alınamadı."
            return
        }

        if type == .movie {
            await loadMovieSources()
        } else {
            await loadTVInitial()
        }
    }

    private func loadMovieSources() async {
        guard let imdbId else { return }
        isLoadingMovieSources = true
        do {
            movieSources = try await TorrentioService.shared.fetchStreams(
                forImdbId: imdbId,
                type: .movie,
                season: nil,
                episode: nil
            )
            recalculateRenderedSources()
            errorMessage = movieSources.isEmpty ? "Film için kaynak bulunamadı." : nil
        } catch {
            errorMessage = "Kaynak alınırken hata oluştu."
        }
        isLoadingMovieSources = false
    }

    private func loadTVInitial() async {
        isLoadingTVDetails = true
        do {
            showDetails = try await TMDBService.shared.fetchTVShowDetails(tmdbId: item.id)
            if let firstSeason = seasons.first {
                selectedSeasonNumber = firstSeason.seasonNumber
                await loadSeason(seasonNumber: firstSeason.seasonNumber)
            }
        } catch {
            errorMessage = "Dizi detayları alınamadı."
        }
        isLoadingTVDetails = false
    }

    private func loadSeason(seasonNumber: Int) async {
        isLoadingTVDetails = true
        do {
            let details = try await TMDBService.shared.fetchTVSeasonDetails(tmdbId: item.id, seasonNumber: seasonNumber)
            seasonEpisodes = details.episodes
            selectedEpisode = watchStore.firstUnwatchedEpisode(
                in: seasonEpisodes,
                tmdbID: item.id,
                seasonNumber: seasonNumber
            )
            episodeSourceFetchTask?.cancel()
            if let firstEpisode = selectedEpisode {
                await loadSources(for: firstEpisode, seasonNumber: seasonNumber)
            } else {
                episodeSources = []
                recalculateRenderedSources()
            }
            errorMessage = nil
        } catch {
            seasonEpisodes = []
            selectedEpisode = nil
            episodeSources = []
            recalculateRenderedSources()
            errorMessage = "Sezon bölümleri alınamadı."
        }
        isLoadingTVDetails = false
    }

    private func loadSourcesForSelectedEpisode() async {
        guard let episode = selectedEpisode else { return }
        await loadSources(for: episode, seasonNumber: selectedSeasonNumber)
    }

    private func scheduleEpisodeSourceLoad(for episode: TVEpisode) {
        episodeSourceFetchTask?.cancel()
        let seasonNumber = selectedSeasonNumber
        episodeSourceFetchTask = Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            await loadSources(for: episode, seasonNumber: seasonNumber)
        }
    }

    private func loadSources(for episode: TVEpisode, seasonNumber: Int) async {
        guard let imdbId else { return }
        let cacheKey = "\(seasonNumber)-\(episode.episodeNumber)"

        if let cached = episodeSourceCache[cacheKey] {
            guard selectedSeasonNumber == seasonNumber, selectedEpisode?.id == episode.id else { return }
            episodeSources = cached
            recalculateRenderedSources()
            errorMessage = cached.isEmpty ? "Bu bölüm için kaynak bulunamadı." : nil
            return
        }

        isLoadingEpisodeSources = true
        defer { isLoadingEpisodeSources = false }

        do {
            let fetched = try await TorrentioService.shared.fetchStreams(
                forImdbId: imdbId,
                type: .tv,
                season: seasonNumber,
                episode: episode.episodeNumber
            )
            guard !Task.isCancelled else { return }

            episodeSourceCache[cacheKey] = fetched
            guard selectedSeasonNumber == seasonNumber, selectedEpisode?.id == episode.id else { return }

            episodeSources = fetched
            recalculateRenderedSources()
            errorMessage = fetched.isEmpty ? "Bu bölüm için kaynak bulunamadı." : nil
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "Bölüm kaynakları alınamadı."
        }
    }

    private func filteredAndSortedSources(_ sources: [TorrentSource]) -> [TorrentSource] {
        sourceEngine.render(sources)
    }

    private func resetSourceFilters() {
        sourceQuickFilter = .fourK
        sourceSortMode = .peer
        sourceLanguagePriority = .english
    }

    private func focusSourceFilterToolbar() {
        // On down from episode shelves, jump directly into first source row.
        guard !currentSourceList.isEmpty else { return }
        focusedInlineSourceID = SourceListIdentity(source: currentSourceList[0], index: 0).focusKey
    }

    private func recalculateRenderedSources() {
        renderedSourceList = filteredAndSortedSources(activeRawSourceList)
        let renderedFocusIDs = renderedSourceList.enumerated().map { SourceListIdentity(source: $0.element, index: $0.offset).focusKey }
        if let focusedInlineSourceID, !renderedFocusIDs.contains(focusedInlineSourceID) {
            self.focusedInlineSourceID = renderedFocusIDs.first
        } else if focusedInlineSourceID == nil {
            focusedInlineSourceID = renderedFocusIDs.first
        }
    }

    private func toggleSourceFilterPanel() {
        isSourceFilterPanelExpanded.toggle()
        if isSourceFilterPanelExpanded {
            focusedSourceQuickFilter = sourceQuickFilter
            focusedSourceSortMode = sourceSortMode
            focusedSourceLanguagePriority = sourceLanguagePriority
        } else {
            focusedSourceQuickFilter = nil
            focusedSourceSortMode = nil
            focusedSourceLanguagePriority = nil
            if let firstSource = currentSourceList.first {
                focusedInlineSourceID = SourceListIdentity(source: firstSource, index: 0).focusKey
            }
        }
    }

    private var currentPlaybackContext: PlaybackContext? {
        if type == .movie {
            return PlaybackContext(
                tmdbID: item.id,
                kind: .movie,
                title: item.displayTitle,
                seasonNumber: nil,
                episodeNumber: nil,
                episodeTitle: nil,
                posterURL: item.posterURL,
                backdropURL: item.backdropURL
            )
        }

        guard let selectedEpisode else { return nil }
        let episodeTitle = selectedEpisode.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        return PlaybackContext(
            tmdbID: item.id,
            kind: .episode,
            title: item.displayTitle,
            seasonNumber: selectedSeasonNumber,
            episodeNumber: selectedEpisode.episodeNumber,
            episodeTitle: episodeTitle?.isEmpty == true ? nil : episodeTitle,
            posterURL: item.posterURL,
            backdropURL: item.backdropURL
        )
    }

}

private struct EpisodeListCard: View {
    let episode: TVEpisode
    let selected: Bool
    let focused: Bool
    let watchStatus: EpisodeWatchStatus?

    private var episodeTitle: String {
        let trimmed = episode.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Bölüm \(episode.episodeNumber)" : trimmed
    }

    private var episodeOverview: String {
        let trimmed = episode.overview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Bu bölüm için açıklama bulunmuyor." : trimmed
    }

    private var runtimeText: String {
        if let runtime = episode.runtime, runtime > 0 { return "\(runtime) dk" }
        return "Süre yok"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomLeading) {
                if let stillPath = episode.stillPath,
                   let stillURL = URL(string: "https://image.tmdb.org/t/p/w500\(stillPath)") {
                    AsyncImage(url: stillURL) { phase in
                        if let image = phase.image {
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            Rectangle().fill(Color.white.opacity(0.12))
                        }
                    }
                } else {
                    Rectangle().fill(Color.white.opacity(0.12))
                }

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.82)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                HStack(spacing: 8) {
                    Text("B\(String(format: "%02d", episode.episodeNumber))")
                    Text(runtimeText)
                }
                .font(.caption.weight(.heavy))
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.52))
                .clipShape(Capsule())
                .padding(10)
            }
            .frame(width: 340, height: 188)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            Text(episodeTitle)
                .font(.headline.weight(.bold))
                .foregroundColor(.white)
                .lineLimit(1)

            Text(episodeOverview)
                .font(.caption)
                .foregroundColor(.white.opacity(0.72))
                .lineLimit(2)

            HStack(spacing: 8) {
                if watchStatus != nil {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundColor(.green)
                        .font(.caption.weight(.bold))
                }
                if let watchedAt = watchStatus?.watchedAt {
                    Text(DateFormatter.watchHistoryDate.string(from: watchedAt))
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.white.opacity(0.62))
                        .lineLimit(1)
                }
            }
        }
        .frame(width: 340, alignment: .leading)
        .padding(12)
        .tvGlassCard(selected: selected, focused: focused, pressed: false)
    }
}

private struct InlineSourceRow: View {
    let source: TorrentSource
    let focused: Bool

    var body: some View {
        HStack(spacing: 16) {
            Text(source.displayResolution)
                .font(.headline.weight(.heavy))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.16))
                .clipShape(Capsule())

            VStack(alignment: .leading, spacing: 4) {
                Text(source.name)
                    .font(.headline.weight(.bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(source.title)
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.68))
                    .lineLimit(2)
            }

            Spacer()

            HStack(spacing: 12) {
                Text("👤 \(source.seeders)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.green.opacity(0.95))
                Text(source.displaySize)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white.opacity(0.88))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .tvGlassCard(focused: focused)
    }
}
