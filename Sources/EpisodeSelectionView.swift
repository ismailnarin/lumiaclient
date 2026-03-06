import SwiftUI

struct EpisodeSelectionView: View {
    let item: MediaItem
    let imdbId: String
    @ObservedObject private var watchStore = WatchHistoryStore.shared

    @State private var details: TVShowDetails?
    @State private var selectedSeason: Season?
    @State private var seasonDetails: TVSeasonDetails?
    @State private var showSources = false
    @State private var sources: [TorrentSource] = []
    @State private var isFetchingSources = false
    @State private var selectedEpisode: Int = 1
    @State private var selectedEpisodeDetails: TVEpisode?
    @State private var infoMessage: String?
    @FocusState private var focusedTarget: FocusTarget?
    @FocusState private var focusedSeasonNumber: Int?
    @FocusState private var focusedEpisodeNumber: Int?
    private let frostStroke = Color.white.opacity(0.16)
    private let frostedFill = Color.white.opacity(0.04)

    private enum FocusTarget: Hashable {
        case sourceButton
    }

    private var seasons: [Season] {
        (details?.seasons ?? []).filter { $0.seasonNumber > 0 }
    }

    private var episodes: [TVEpisode] {
        seasonDetails?.episodes ?? []
    }

    var body: some View {
        ZStack {
            background

            VStack(spacing: 0) {
                topHeader
                    .padding(.horizontal, 56)
                    .padding(.top, 30)
                    .padding(.bottom, 18)

                HStack(alignment: .top, spacing: 16) {
                    seasonRail
                        .frame(width: 320)
                        .focusSection()

                    episodeShelf
                        .frame(maxWidth: .infinity)
                        .focusSection()

                    detailPane
                        .frame(width: 430)
                        .focusSection()
                }
                .padding(.horizontal, 56)

                Spacer(minLength: 0)
            }

            if isFetchingSources {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Kaynaklar hazırlanıyor...")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 18)
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(frostStroke, lineWidth: 1)
                )
            }
        }
        .task {
            await loadDetails()
        }
        .onChange(of: focusedSeasonNumber) { newValue in
            guard let seasonNumber = newValue else { return }
            guard selectedSeason?.seasonNumber != seasonNumber else { return }
            guard let season = seasons.first(where: { $0.seasonNumber == seasonNumber }) else { return }
            selectedSeason = season
            selectedEpisode = 1
            infoMessage = nil
            Task { await loadSeasonDetails(seasonNumber: seasonNumber) }
        }
        .onChange(of: focusedEpisodeNumber) { newValue in
            guard let episodeNumber = newValue else { return }
            guard let episode = episodes.first(where: { $0.episodeNumber == episodeNumber }) else { return }
            selectedEpisode = episodeNumber
            selectedEpisodeDetails = episode
        }
        .sheet(isPresented: $showSources) {
            SourceSelectionView(
                sources: sources,
                mediaTitle: "\(item.displayTitle) S\(String(format: "%02d", selectedSeason?.seasonNumber ?? 1))E\(String(format: "%02d", selectedEpisode))",
                backdropURL: item.backdropURL,
                previewInfo: episodePreviewInfo,
                playbackContext: selectedEpisodePlaybackContext
            )
        }
    }

    private var topHeader: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 8) {
                Text(item.displayTitle)
                    .font(.system(size: 50, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.86)

                Text(seasonHeadline)
                    .font(.headline.weight(.medium))
                    .foregroundColor(.white.opacity(0.68))
                    .lineLimit(1)
            }

            Spacer()

            if let infoMessage {
                Text(infoMessage)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white.opacity(0.94))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.28))
                    .clipShape(Capsule())
            }
        }
    }

    private var seasonHeadline: String {
        if let season = selectedSeason {
            return "Sezon \(season.seasonNumber) • \(episodes.count) Bölüm"
        }
        return "Sezonlar"
    }

    private var seasonRail: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sezonlar")
                .font(.subheadline.weight(.bold))
                .foregroundColor(.white)

            if seasons.isEmpty {
                railLoading("Sezonlar yükleniyor...")
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(seasons) { season in
                            SeasonPillCard(
                                season: season,
                                selected: selectedSeason?.id == season.id,
                                focused: focusedSeasonNumber == season.seasonNumber,
                                action: {
                                    selectedSeason = season
                                    selectedEpisode = 1
                                    infoMessage = nil
                                    Task { await loadSeasonDetails(seasonNumber: season.seasonNumber) }
                                }
                            )
                            .focused($focusedSeasonNumber, equals: season.seasonNumber)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(frostStroke, lineWidth: 1)
        )
    }

    private var episodeShelf: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bölümler")
                .font(.subheadline.weight(.bold))
                .foregroundColor(.white)

            if episodes.isEmpty {
                railLoading("Bölüm listesi hazırlanıyor...")
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(episodes) { episode in
                            EpisodeRowGlassCard(
                                episode: episode,
                                selected: selectedEpisode == episode.episodeNumber,
                                focused: focusedEpisodeNumber == episode.episodeNumber,
                                watchStatus: watchStore.episodeStatus(
                                    tmdbID: item.id,
                                    seasonNumber: selectedSeason?.seasonNumber ?? 0,
                                    episodeNumber: episode.episodeNumber
                                ),
                                action: {
                                    selectedEpisode = episode.episodeNumber
                                    selectedEpisodeDetails = episode
                                }
                            )
                            .focused($focusedEpisodeNumber, equals: episode.episodeNumber)
                        }
                    }
                    .padding(.bottom, 8)
                }
                .onMoveCommand { direction in
                    if direction == .right {
                        focusedTarget = .sourceButton
                    }
                }
            }
        }
        .padding(14)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(frostStroke, lineWidth: 1)
        )
    }

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Bölüm Detayı")
                .font(.subheadline.weight(.bold))
                .foregroundColor(.white)

            if let episode = selectedEpisodeDetails {
                detailHero(episode)

                Text(episodeTitle(episode))
                    .font(.title2.weight(.bold))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.9)

                Text(episodeOverview(episode))
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.78))
                    .lineLimit(7)

                if let season = selectedSeason {
                    Text("S\(String(format: "%02d", season.seasonNumber))E\(String(format: "%02d", episode.episodeNumber))")
                        .font(.caption.weight(.bold))
                        .foregroundColor(PlayerDesignTokens.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.14))
                        .clipShape(Capsule())
                }

                Button {
                    if let seasonNum = selectedSeason?.seasonNumber {
                        fetchSourcesAndShow(seasonNum: seasonNum, epNum: episode.episodeNumber)
                    }
                } label: {
                    SourceActionLabel(
                        isFetchingSources: isFetchingSources,
                        accent: PlayerDesignTokens.accent
                    )
                }
                .buttonStyle(GlassFocusButtonStyle(accent: PlayerDesignTokens.accent))
                .focused($focusedTarget, equals: .sourceButton)
                .disabled(isFetchingSources)
            } else {
                railLoading("Bölüm seçerek detayları görebilirsin.")
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(frostStroke, lineWidth: 1)
        )
    }

    private func detailHero(_ episode: TVEpisode) -> some View {
        ZStack(alignment: .bottomLeading) {
            if let stillPath = episode.stillPath,
               let stillURL = URL(string: "https://image.tmdb.org/t/p/w780\(stillPath)") {
                AsyncImage(url: stillURL) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Rectangle().fill(frostedFill)
                    }
                }
            } else {
                Rectangle().fill(frostedFill)
            }

            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.78)],
                startPoint: .top,
                endPoint: .bottom
            )

            Text("B\(String(format: "%02d", episode.episodeNumber))")
                .font(.caption.weight(.heavy))
                .foregroundColor(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.48))
                .clipShape(Capsule())
                .padding(10)
        }
        .frame(height: 180)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(frostStroke, lineWidth: 1)
        )
    }

    private func episodeTitle(_ episode: TVEpisode) -> String {
        let name = episode.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Bölüm \(episode.episodeNumber)" : name
    }

    private func episodeOverview(_ episode: TVEpisode) -> String {
        let text = episode.overview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "Bu bölüm için açıklama bulunmuyor." : text
    }

    private var episodePreviewInfo: SourcePreviewInfo? {
        guard let season = selectedSeason, let episode = selectedEpisodeDetails else { return nil }
        return SourcePreviewInfo(
            title: item.displayTitle,
            subtitle: "S\(String(format: "%02d", season.seasonNumber))E\(String(format: "%02d", episode.episodeNumber)) • \(episodeTitle(episode))",
            overview: episodeOverview(episode)
        )
    }

    private var selectedEpisodePlaybackContext: PlaybackContext? {
        guard let season = selectedSeason, let episode = selectedEpisodeDetails else { return nil }
        return PlaybackContext(
            tmdbID: item.id,
            kind: .episode,
            title: item.displayTitle,
            seasonNumber: season.seasonNumber,
            episodeNumber: episode.episodeNumber,
            episodeTitle: episodeTitle(episode),
            posterURL: item.posterURL,
            backdropURL: item.backdropURL
        )
    }

    private func railLoading(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(text)
                .foregroundColor(.white.opacity(0.72))
                .lineLimit(2)
        }
        .font(.subheadline)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(frostedFill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                colors: [Color.black.opacity(0.82), Color(red: 0.07, green: 0.07, blue: 0.09).opacity(0.88)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .edgesIgnoringSafeArea(.all)

            Circle()
                .fill(Color.white.opacity(0.09))
                .frame(width: 620, height: 620)
                .blur(radius: 120)
                .offset(x: -420, y: 260)
        }
    }

    private func loadDetails() async {
        do {
            details = try await TMDBService.shared.fetchTVShowDetails(tmdbId: item.id)
            if let firstSeason = seasons.first {
                selectedSeason = firstSeason
                focusedSeasonNumber = firstSeason.seasonNumber
                await loadSeasonDetails(seasonNumber: firstSeason.seasonNumber)
            }
            infoMessage = nil
        } catch {
            infoMessage = "Dizi bilgileri alınamadı."
        }
    }

    private func loadSeasonDetails(seasonNumber: Int) async {
        do {
            seasonDetails = try await TMDBService.shared.fetchTVSeasonDetails(tmdbId: item.id, seasonNumber: seasonNumber)
            let seasonEpisodes = seasonDetails?.episodes ?? []
            let initialEpisode = watchStore.firstUnwatchedEpisode(
                in: seasonEpisodes,
                tmdbID: item.id,
                seasonNumber: seasonNumber
            )
            selectedEpisodeDetails = initialEpisode
            selectedEpisode = initialEpisode?.episodeNumber ?? 1
            focusedEpisodeNumber = selectedEpisode
        } catch {
            seasonDetails = nil
            infoMessage = "Sezon detayları alınamadı."
        }
    }

    private func fetchSourcesAndShow(seasonNum: Int, epNum: Int) {
        isFetchingSources = true
        infoMessage = nil

        Task {
            do {
                let fetchedSources = try await TorrentioService.shared.fetchStreams(
                    forImdbId: imdbId,
                    type: .tv,
                    season: seasonNum,
                    episode: epNum
                )

                await MainActor.run {
                    sources = fetchedSources
                    isFetchingSources = false
                    if fetchedSources.isEmpty {
                        infoMessage = "Bu bölüm için kaynak bulunamadı."
                    } else {
                        showSources = true
                    }
                }
            } catch {
                await MainActor.run {
                    isFetchingSources = false
                    infoMessage = "Kaynak alınırken hata oluştu."
                }
            }
        }
    }
}

private struct SeasonPillCard: View {
    let season: Season
    let selected: Bool
    let focused: Bool
    let action: () -> Void
    private let accent = PlayerDesignTokens.accent

    var body: some View {
        TVFocusablePressSurface(action: action) { pressedFocused in
            let visualFocus = focused || pressedFocused

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sezon \(season.seasonNumber)")
                        .font(.headline.weight(.bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text("\(season.episodeCount ?? 0) bölüm")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.74))
                        .lineLimit(1)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 70)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(fillColor(focused: visualFocus))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(strokeColor(focused: visualFocus), lineWidth: visualFocus ? 2.2 : (selected ? 1.45 : 1))
            )
            .shadow(color: shadowColor(focused: visualFocus), radius: visualFocus ? 14 : (selected ? 8 : 0))
            .scaleEffect(visualFocus ? 1.01 : 1.0)
            .animation(.easeOut(duration: 0.14), value: visualFocus)
            .animation(.easeOut(duration: 0.14), value: selected)
        }
    }

    private func fillColor(focused: Bool) -> Color {
        switch (selected, focused) {
        case (true, true):
            return Color.white.opacity(0.24)
        case (true, false):
            return Color.white.opacity(0.13)
        case (false, true):
            return Color.white.opacity(0.19)
        case (false, false):
            return Color.white.opacity(0.06)
        }
    }

    private func strokeColor(focused: Bool) -> Color {
        if focused { return accent.opacity(0.95) }
        if selected { return Color.white.opacity(0.46) }
        return Color.white.opacity(0.12)
    }

    private func shadowColor(focused: Bool) -> Color {
        if focused { return Color.white.opacity(0.20) }
        if selected { return Color.white.opacity(0.10) }
        return .clear
    }
}

private struct EpisodeRowGlassCard: View {
    let episode: TVEpisode
    let selected: Bool
    let focused: Bool
    let watchStatus: EpisodeWatchStatus?
    let action: () -> Void
    private let accent = PlayerDesignTokens.accent

    private var titleText: String {
        let name = episode.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Bölüm \(episode.episodeNumber)" : name
    }

    private var overviewText: String {
        let text = episode.overview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "Açıklama bulunmuyor." : text
    }

    var body: some View {
        TVFocusablePressSurface(action: action) { pressedFocused in
            let visualFocus = focused || pressedFocused

            HStack(spacing: 12) {
                Text("B\(String(format: "%02d", episode.episodeNumber))")
                    .font(.caption.weight(.heavy))
                    .foregroundColor(accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.14))
                    .clipShape(Capsule())

                VStack(alignment: .leading, spacing: 3) {
                    Text(titleText)
                        .font(.headline.weight(.bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(overviewText)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.72))
                        .lineLimit(1)
                }

                Spacer()

                if selected {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.title3)
                        .foregroundColor(.white)
                }

                if watchStatus != nil {
                    VStack(alignment: .trailing, spacing: 3) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundColor(.green)
                            .font(.subheadline.weight(.bold))
                        if let watchedAt = watchStatus?.watchedAt {
                            Text(DateFormatter.watchHistoryDate.string(from: watchedAt))
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(.white.opacity(0.68))
                                .lineLimit(1)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 78, maxHeight: 78, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(fillColor(focused: visualFocus))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(strokeColor(focused: visualFocus), lineWidth: visualFocus ? 2.2 : (selected ? 1.45 : 1))
            )
            .shadow(color: shadowColor(focused: visualFocus), radius: visualFocus ? 15 : (selected ? 8 : 0))
            .scaleEffect(visualFocus ? 1.01 : 1.0)
            .animation(.easeOut(duration: 0.14), value: visualFocus)
            .animation(.easeOut(duration: 0.14), value: selected)
        }
    }

    private func fillColor(focused: Bool) -> Color {
        switch (selected, focused) {
        case (true, true):
            return Color.white.opacity(0.24)
        case (true, false):
            return Color.white.opacity(0.13)
        case (false, true):
            return Color.white.opacity(0.19)
        case (false, false):
            return Color.white.opacity(0.06)
        }
    }

    private func strokeColor(focused: Bool) -> Color {
        if focused { return accent.opacity(0.95) }
        if selected { return Color.white.opacity(0.46) }
        return Color.white.opacity(0.12)
    }

    private func shadowColor(focused: Bool) -> Color {
        if focused { return Color.white.opacity(0.20) }
        if selected { return Color.white.opacity(0.10) }
        return .clear
    }
}

private struct SourceActionLabel: View {
    let isFetchingSources: Bool
    let accent: Color
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isFetchingSources ? "hourglass" : "play.fill")
            Text(isFetchingSources ? "Kaynaklar getiriliyor" : "Kaynakları Aç")
        }
        .font(.headline.weight(.semibold))
        .foregroundColor(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(isFocused ? 0.30 : 0.20))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(accent.opacity(isFocused ? 0.96 : 0.72), lineWidth: isFocused ? 2 : 1.2)
        )
        .shadow(color: Color.white.opacity(isFocused ? 0.20 : 0.10), radius: isFocused ? 16 : 8)
        .scaleEffect(isFocused ? 1.01 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isFocused)
    }
}

private struct GlassFocusButtonStyle: ButtonStyle {
    let accent: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.06 : 0)
            .shadow(color: accent.opacity(configuration.isPressed ? 0.18 : 0.12), radius: configuration.isPressed ? 8 : 5)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
