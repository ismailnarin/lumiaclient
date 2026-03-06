import SwiftUI

private struct CatalogLayoutTokens {
    static let contentLeading: CGFloat = 72
    static let contentTrailing: CGFloat = 72
    static let sectionGap: CGFloat = 32
    static let railVerticalGap: CGFloat = 12
    static let heroHeight: CGFloat = 360
    static let heroCornerRadius: CGFloat = 24
    static let drawerWidth: CGFloat = 420
}

private struct CatalogMotionTokens {
    static let focusedScale: CGFloat = 1.008
    static let maxTilt: Double = 4.2
    static let maxShift: CGFloat = 4.5
}

private struct PlatformShelf: Identifiable {
    let platform: TMDBService.StreamingPlatform
    let movies: [MediaItem]
    let shows: [MediaItem]

    var id: String { platform.title }
}

private struct CategoryShelf: Identifiable {
    let id = UUID()
    let title: String
    let type: MediaType
    let items: [MediaItem]
}

private struct MediaDetailDestination: Identifiable {
    let item: MediaItem
    let type: MediaType
    var id: String { "\(item.id)-\(type == .movie ? "movie" : "tv")" }
}

private enum CatalogMediaFilter: CaseIterable {
    case all
    case movie
    case tv

    var displayName: String {
        switch self {
        case .all:
            return "Tüm Türler"
        case .movie:
            return "Filmler"
        case .tv:
            return "Diziler"
        }
    }
}

private enum CatalogRailGroup: String {
    case popular
    case platform
    case category
}

private enum CatalogRailGroupFilter: CaseIterable {
    case all
    case popular
    case platform
    case category

    var displayName: String {
        switch self {
        case .all:
            return "Tüm Raflar"
        case .popular:
            return "Popüler"
        case .platform:
            return "Platformlar"
        case .category:
            return "Kategoriler"
        }
    }
}

private enum CatalogQualityFilter: CaseIterable {
    case all
    case highRated
    case recent
    case trend

    var displayName: String {
        switch self {
        case .all:
            return "Tüm Kaliteler"
        case .highRated:
            return "Yüksek Puan"
        case .recent:
            return "Yeni"
        case .trend:
            return "Trend"
        }
    }
}

private struct CatalogFilterState {
    var media: CatalogMediaFilter = .all
    var railGroup: CatalogRailGroupFilter = .all
    var quality: CatalogQualityFilter = .all

    static let defaults = CatalogFilterState()
}

private struct CatalogRail: Identifiable {
    let id: String
    let title: String
    let type: MediaType
    let group: CatalogRailGroup
    let icon: String
    let items: [MediaItem]
}

private enum CatalogFetchState {
    case loading
    case loaded
    case error(String)
}

private enum CatalogFocusTarget: Hashable {
    case filterChip
    case heroCTA
    case drawerMedia
    case drawerRail
    case drawerQuality
    case drawerReset
    case retry
    case emptyReset
    case emptyBack
    case card(String)
}

struct CatalogView: View {
    @State private var trendingMovies: [MediaItem] = []
    @State private var trendingTVShows: [MediaItem] = []
    @State private var platformShelves: [PlatformShelf] = []
    @State private var categoryShelves: [CategoryShelf] = []

    @State private var fetchState: CatalogFetchState = .loading
    @State private var filters: CatalogFilterState = .defaults
    @State private var isFilterDrawerOpen = false
    @State private var selectedDestination: MediaDetailDestination?

    @State private var hasAssignedInitialFocus = false
    @State private var focusRestoreTarget: CatalogFocusTarget = .heroCTA
    @FocusState private var focusedTarget: CatalogFocusTarget?

    private let movieCategories: [(title: String, genreId: Int)] = [
        ("Aksiyon Filmleri", 28),
        ("Bilim Kurgu", 878),
        ("Gerilim", 53)
    ]

    private let tvCategories: [(title: String, genreId: Int)] = [
        ("Suç Dizileri", 80),
        ("Drama Dizileri", 18),
        ("Komedi Dizileri", 35)
    ]

    private var allRails: [CatalogRail] {
        var rails: [CatalogRail] = [
            CatalogRail(id: "popular-movies", title: "Popüler Filmler", type: .movie, group: .popular, icon: "film", items: trendingMovies),
            CatalogRail(id: "popular-tv", title: "Popüler Diziler", type: .tv, group: .popular, icon: "tv", items: trendingTVShows)
        ]

        rails += platformShelves.flatMap { shelf in
            [
                CatalogRail(
                    id: "platform-\(shelf.platform.rawValue)-movie",
                    title: "\(shelf.platform.title) Öne Çıkan Filmler",
                    type: .movie,
                    group: .platform,
                    icon: "play.rectangle",
                    items: shelf.movies
                ),
                CatalogRail(
                    id: "platform-\(shelf.platform.rawValue)-tv",
                    title: "\(shelf.platform.title) Öne Çıkan Diziler",
                    type: .tv,
                    group: .platform,
                    icon: "play.tv",
                    items: shelf.shows
                )
            ]
        }

        rails += categoryShelves.map { shelf in
            CatalogRail(
                id: "category-\(shelf.id.uuidString)",
                title: shelf.title,
                type: shelf.type,
                group: .category,
                icon: "square.grid.2x2",
                items: shelf.items
            )
        }

        return rails
    }

    private var filteredRails: [CatalogRail] {
        allRails.compactMap { rail in
            guard passesMediaFilter(type: rail.type) else { return nil }
            guard passesRailGroupFilter(group: rail.group) else { return nil }

            let items = rail.items.filter(passesQualityFilter)
            return items.isEmpty ? nil : CatalogRail(id: rail.id, title: rail.title, type: rail.type, group: rail.group, icon: rail.icon, items: items)
        }
    }

    private var featuredItem: (item: MediaItem, type: MediaType)? {
        if let movie = trendingMovies.first(where: { passesMediaFilter(type: .movie) && passesQualityFilter($0) }) {
            return (movie, .movie)
        }

        if let show = trendingTVShows.first(where: { passesMediaFilter(type: .tv) && passesQualityFilter($0) }) {
            return (show, .tv)
        }

        guard let firstRail = filteredRails.first, let firstItem = firstRail.items.first else {
            return nil
        }
        return (firstItem, firstRail.type)
    }

    var body: some View {
        NavigationView {
            ZStack(alignment: .leading) {
                mainContent
                    .disabled(isFilterDrawerOpen)
                    .blur(radius: isFilterDrawerOpen ? 2.2 : 0)
                    .overlay(drawerDimmer)

                if isFilterDrawerOpen {
                    filterDrawer
                        .transition(.move(edge: .leading).combined(with: .opacity))
                        .zIndex(2)
                }
            }
            .background(catalogBackground)
            .onPlayPauseCommand {
                toggleFilterDrawer()
            }
            .onExitCommand {
                guard isFilterDrawerOpen else { return }
                closeFilterDrawer(restoreFocus: true)
            }
            .onMoveCommand { direction in
                guard isFilterDrawerOpen else { return }
                if direction == .left {
                    closeFilterDrawer(restoreFocus: true)
                } else if let current = focusedTarget, !isDrawerTarget(current) {
                    focusedTarget = .drawerMedia
                }
            }
        }
        .task {
            await fetchCatalog()
        }
        .fullScreenCover(item: $selectedDestination, onDismiss: {
            restoreFocusAfterDetailDismiss()
        }) { destination in
            MediaDetailView(item: destination.item, type: destination.type)
        }
        .onChange(of: focusedTarget) { newTarget in
            if isFilterDrawerOpen {
                guard let newTarget else {
                    DispatchQueue.main.async {
                        focusedTarget = .drawerMedia
                    }
                    return
                }
                if !isDrawerTarget(newTarget) {
                    DispatchQueue.main.async {
                        focusedTarget = .drawerMedia
                    }
                }
                return
            }
            guard let newTarget else { return }
            guard !isDrawerTarget(newTarget) else { return }
            focusRestoreTarget = newTarget
        }
        .onChange(of: isFilterDrawerOpen) { opened in
            guard opened else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                focusedTarget = .drawerMedia
            }
        }
        .onAppear {
            if !hasAssignedInitialFocus {
                assignInitialFocusIfPossible()
            }
        }
    }

    private var mainContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CatalogLayoutTokens.sectionGap) {
                topControlRow

                switch fetchState {
                case .loading:
                    loadingPanel
                case .error(let message):
                    errorPanel(message)
                case .loaded:
                    if let featured = featuredItem {
                        heroSection(item: featured.item, type: featured.type)
                    }

                    if filteredRails.isEmpty {
                        emptyPanel
                    } else {
                        ForEach(filteredRails) { rail in
                            mediaRail(rail)
                        }
                    }
                }
            }
            .padding(.top, 34)
            .padding(.bottom, 84)
        }
    }

    private var topControlRow: some View {
        HStack(spacing: 14) {
            TVFocusablePressSurfaceTagged(tag: CatalogFocusTarget.filterChip, focused: $focusedTarget) {
                toggleFilterDrawer()
            } label: { focused in
                HStack(spacing: 9) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.callout.weight(.semibold))
                    Text("Filtreler")
                        .font(.subheadline.weight(.medium))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 20)
                .padding(.vertical, 11)
                .tvGlassCard(selected: isFilterDrawerOpen, focused: focused)
                .tvParallaxMotion(
                    focused: focused,
                    focusedScale: CatalogMotionTokens.focusedScale,
                    maxTilt: CatalogMotionTokens.maxTilt,
                    maxShift: CatalogMotionTokens.maxShift
                )
            }

            Spacer(minLength: 0)

            filterSummary
        }
        .padding(.leading, CatalogLayoutTokens.contentLeading)
        .padding(.trailing, CatalogLayoutTokens.contentTrailing)
    }

    private var filterSummary: some View {
        HStack(spacing: 9) {
            chip(filters.media.displayName)
            chip(filters.railGroup.displayName)
            chip(filters.quality.displayName)
        }
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundColor(.white.opacity(0.82))
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(PlayerDesignTokens.sectionBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(PlayerDesignTokens.sectionStroke, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func heroSection(item: MediaItem, type: MediaType) -> some View {
        TVFocusablePressSurfaceTagged(tag: CatalogFocusTarget.heroCTA, focused: $focusedTarget) {
            openDetail(item: item, type: type, focusTarget: .heroCTA)
        } label: { focused in
            CatalogHeroView(item: item, type: type, focused: focused)
                .tvParallaxMotion(
                    focused: focused,
                    focusedScale: CatalogMotionTokens.focusedScale,
                    maxTilt: CatalogMotionTokens.maxTilt,
                    maxShift: CatalogMotionTokens.maxShift
                )
        }
        .padding(.leading, CatalogLayoutTokens.contentLeading)
        .padding(.trailing, CatalogLayoutTokens.contentTrailing)
    }

    private func mediaRail(_ rail: CatalogRail) -> some View {
        VStack(alignment: .leading, spacing: CatalogLayoutTokens.railVerticalGap) {
            CatalogSectionHeader(text: rail.title, icon: rail.icon)
                .padding(.leading, CatalogLayoutTokens.contentLeading)
                .padding(.trailing, CatalogLayoutTokens.contentTrailing)
            mediaRailContent(rail)
        }
    }

    private func mediaRailContent(_ rail: CatalogRail) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 22) {
                ForEach(rail.items) { item in
                    let target = CatalogFocusTarget.card(cardID(for: rail.id, itemID: item.id))
                    TVFocusablePressSurfaceTagged(tag: target, focused: $focusedTarget) {
                        openDetail(item: item, type: rail.type, focusTarget: target)
                    } label: { focused in
                        MediaCard(item: item, focused: focused)
                            .tvParallaxMotion(
                                focused: focused,
                                focusedScale: CatalogMotionTokens.focusedScale,
                                maxTilt: CatalogMotionTokens.maxTilt,
                                maxShift: CatalogMotionTokens.maxShift
                            )
                    }
                }
            }
            .padding(.leading, CatalogLayoutTokens.contentLeading)
            .padding(.trailing, CatalogLayoutTokens.contentTrailing)
            .padding(.vertical, 8)
        }
    }

    private var drawerDimmer: some View {
        Color.black.opacity(isFilterDrawerOpen ? 0.36 : 0)
            .ignoresSafeArea()
            .allowsHitTesting(isFilterDrawerOpen)
            .onLongPressGesture(minimumDuration: 0.01) {
                closeFilterDrawer(restoreFocus: true)
            }
    }

    private var filterDrawer: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Keşfet Filtreleri")
                .font(.title3.weight(.semibold))
                .foregroundColor(.white)

            drawerControl(
                title: "Tür",
                value: filters.media.displayName,
                tag: .drawerMedia,
                action: {
                    filters.media = nextCase(from: filters.media)
                    resetInitialFocusFlag()
                }
            )

            drawerControl(
                title: "Raf Grubu",
                value: filters.railGroup.displayName,
                tag: .drawerRail,
                action: {
                    filters.railGroup = nextCase(from: filters.railGroup)
                    resetInitialFocusFlag()
                }
            )

            drawerControl(
                title: "Kalite",
                value: filters.quality.displayName,
                tag: .drawerQuality,
                action: {
                    filters.quality = nextCase(from: filters.quality)
                    resetInitialFocusFlag()
                }
            )

            TVFocusablePressSurfaceTagged(tag: CatalogFocusTarget.drawerReset, focused: $focusedTarget) {
                filters = .defaults
                resetInitialFocusFlag()
            } label: { focused in
                Text("Filtreleri Sıfırla")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .tvGlassCard(selected: false, focused: focused)
                    .tvParallaxMotion(
                        focused: focused,
                        focusedScale: CatalogMotionTokens.focusedScale,
                        maxTilt: CatalogMotionTokens.maxTilt,
                        maxShift: CatalogMotionTokens.maxShift
                    )
            }
        }
        .padding(24)
        .frame(width: CatalogLayoutTokens.drawerWidth)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(PlayerDesignTokens.panelBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 0, style: .continuous)
                .stroke(PlayerDesignTokens.panelStroke, lineWidth: 1)
        )
        .ignoresSafeArea()
    }

    private func drawerControl(title: String, value: String, tag: CatalogFocusTarget, action: @escaping () -> Void) -> some View {
        TVFocusablePressSurfaceTagged(tag: tag, focused: $focusedTarget, action: action) { focused in
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white.opacity(0.72))
                HStack(spacing: 8) {
                    Text(value)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right.circle.fill")
                        .foregroundColor(.white.opacity(0.68))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .tvGlassCard(selected: false, focused: focused)
            .tvParallaxMotion(
                focused: focused,
                focusedScale: CatalogMotionTokens.focusedScale,
                maxTilt: CatalogMotionTokens.maxTilt,
                maxShift: CatalogMotionTokens.maxShift
            )
        }
    }

    private var loadingPanel: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text("Katalog hazırlanıyor...")
                .font(.title3.weight(.semibold))
        }
        .foregroundColor(.white.opacity(0.9))
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 190)
    }

    private func errorPanel(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Katalog yüklenemedi")
                .font(.title3.weight(.semibold))
                .foregroundColor(.white)

            Text(message)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.78))

            TVFocusablePressSurfaceTagged(tag: CatalogFocusTarget.retry, focused: $focusedTarget) {
                Task { await fetchCatalog() }
            } label: { focused in
                HStack(spacing: 10) {
                    Image(systemName: "arrow.clockwise")
                    Text("Tekrar Dene")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .tvGlassCard(selected: false, focused: focused)
                .tvParallaxMotion(
                    focused: focused,
                    focusedScale: CatalogMotionTokens.focusedScale,
                    maxTilt: CatalogMotionTokens.maxTilt,
                    maxShift: CatalogMotionTokens.maxShift
                )
            }
        }
        .padding(22)
        .background(PlayerDesignTokens.sectionBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(PlayerDesignTokens.sectionStroke, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.leading, CatalogLayoutTokens.contentLeading)
        .padding(.trailing, CatalogLayoutTokens.contentTrailing)
        .padding(.top, 92)
    }

    private var emptyPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Filtrelere göre içerik bulunamadı")
                .font(.title3.weight(.semibold))
                .foregroundColor(.white)

            Text("Filtreleri sıfırlayarak tüm keşfet raflarını tekrar gösterebilirsin.")
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.74))

            HStack(spacing: 14) {
                TVFocusablePressSurfaceTagged(tag: CatalogFocusTarget.emptyReset, focused: $focusedTarget) {
                    filters = .defaults
                    resetInitialFocusFlag()
                } label: { focused in
                    Text("Filtreleri Sıfırla")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .tvGlassCard(selected: false, focused: focused)
                        .tvParallaxMotion(
                            focused: focused,
                            focusedScale: CatalogMotionTokens.focusedScale,
                            maxTilt: CatalogMotionTokens.maxTilt,
                            maxShift: CatalogMotionTokens.maxShift
                        )
                }

                TVFocusablePressSurfaceTagged(tag: CatalogFocusTarget.emptyBack, focused: $focusedTarget) {
                    filters.railGroup = .popular
                    filters.quality = .all
                    resetInitialFocusFlag()
                } label: { focused in
                    Text("Popülere Dön")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .tvGlassCard(selected: false, focused: focused)
                        .tvParallaxMotion(
                            focused: focused,
                            focusedScale: CatalogMotionTokens.focusedScale,
                            maxTilt: CatalogMotionTokens.maxTilt,
                            maxShift: CatalogMotionTokens.maxShift
                        )
                }
            }
        }
        .padding(22)
        .background(PlayerDesignTokens.sectionBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(PlayerDesignTokens.sectionStroke, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.leading, CatalogLayoutTokens.contentLeading)
        .padding(.trailing, CatalogLayoutTokens.contentTrailing)
        .padding(.top, 28)
    }

    private var catalogBackground: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.07, green: 0.07, blue: 0.1), Color(red: 0.03, green: 0.03, blue: 0.05)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [Color.white.opacity(0.08), Color.clear],
                center: .topTrailing,
                startRadius: 48,
                endRadius: 720
            )

            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.2)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }

    private func fetchCatalog() async {
        await MainActor.run {
            fetchState = .loading
        }

        do {
            async let movies = TMDBService.shared.fetchTrendingMovies()
            async let shows = TMDBService.shared.fetchTrendingTVShows()

            var fetchedPlatformShelves: [PlatformShelf] = []
            for platform in TMDBService.StreamingPlatform.allCases {
                async let platformMovies = TMDBService.shared.discoverMovies(providerId: platform.rawValue)
                async let platformShows = TMDBService.shared.discoverTV(providerId: platform.rawValue)
                let shelf = try await PlatformShelf(
                    platform: platform,
                    movies: Array(platformMovies.prefix(12)),
                    shows: Array(platformShows.prefix(12))
                )
                fetchedPlatformShelves.append(shelf)
            }

            var fetchedCategoryShelves: [CategoryShelf] = []
            for category in movieCategories {
                let items = try await TMDBService.shared.discoverMovies(genreId: category.genreId)
                fetchedCategoryShelves.append(CategoryShelf(title: category.title, type: .movie, items: Array(items.prefix(14))))
            }
            for category in tvCategories {
                let items = try await TMDBService.shared.discoverTV(genreId: category.genreId)
                fetchedCategoryShelves.append(CategoryShelf(title: category.title, type: .tv, items: Array(items.prefix(14))))
            }

            let (fetchedMovies, fetchedShows) = try await (movies, shows)

            await MainActor.run {
                trendingMovies = fetchedMovies
                trendingTVShows = fetchedShows
                platformShelves = fetchedPlatformShelves
                categoryShelves = fetchedCategoryShelves
                fetchState = .loaded
                hasAssignedInitialFocus = false
                assignInitialFocusIfPossible()
            }
        } catch {
            AppLogger.error("Katalog getirme hatası: \(error)")
            await MainActor.run {
                fetchState = .error("Bağlantıyı kontrol edip tekrar deneyin.")
                hasAssignedInitialFocus = false
                focusedTarget = .retry
            }
        }
    }

    private func toggleFilterDrawer() {
        if isFilterDrawerOpen {
            closeFilterDrawer(restoreFocus: true)
        } else {
            if let current = focusedTarget, !isDrawerTarget(current) {
                focusRestoreTarget = current
            }

            withAnimation(.easeOut(duration: 0.2)) {
                isFilterDrawerOpen = true
            }
        }
    }

    private func closeFilterDrawer(restoreFocus: Bool) {
        withAnimation(.easeOut(duration: 0.2)) {
            isFilterDrawerOpen = false
        }

        guard restoreFocus else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            focusedTarget = resolveRestoredTarget()
        }
    }

    private func resolveRestoredTarget() -> CatalogFocusTarget {
        switch focusRestoreTarget {
        case .card(let id):
            let stillExists = filteredRails.contains { rail in
                rail.items.contains { item in cardID(for: rail.id, itemID: item.id) == id }
            }
            if stillExists {
                return focusRestoreTarget
            }
            if let firstCard = firstCardFocusTarget {
                return firstCard
            }
            return .filterChip
        case .heroCTA:
            if featuredItem != nil {
                return .heroCTA
            }
            if let firstCard = firstCardFocusTarget {
                return firstCard
            }
            return .filterChip
        default:
            if let firstCard = firstCardFocusTarget {
                return firstCard
            }
            return .filterChip
        }
    }

    private func restoreFocusAfterDetailDismiss() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            focusedTarget = resolveRestoredTarget()
        }
    }

    private var firstCardFocusTarget: CatalogFocusTarget? {
        guard let firstRail = filteredRails.first, let firstItem = firstRail.items.first else {
            return nil
        }
        return .card(cardID(for: firstRail.id, itemID: firstItem.id))
    }

    private func assignInitialFocusIfPossible() {
        guard !hasAssignedInitialFocus else { return }

        let initialTarget: CatalogFocusTarget
        switch fetchState {
        case .loading:
            return
        case .error:
            initialTarget = .retry
        case .loaded:
            if featuredItem != nil {
                initialTarget = .heroCTA
            } else if let firstCard = firstCardFocusTarget {
                initialTarget = firstCard
            } else {
                initialTarget = .filterChip
            }
        }

        hasAssignedInitialFocus = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            focusedTarget = initialTarget
            if !isDrawerTarget(initialTarget) {
                focusRestoreTarget = initialTarget
            }
        }
    }

    private func openDetail(item: MediaItem, type: MediaType, focusTarget: CatalogFocusTarget) {
        focusRestoreTarget = focusTarget
        selectedDestination = MediaDetailDestination(item: item, type: type)
    }

    private func cardID(for railID: String, itemID: Int) -> String {
        "\(railID)-\(itemID)"
    }

    private func resetInitialFocusFlag() {
        hasAssignedInitialFocus = false
        assignInitialFocusIfPossible()
    }

    private func nextCase<T: CaseIterable & Equatable>(from value: T) -> T {
        let all = Array(T.allCases)
        guard let currentIndex = all.firstIndex(of: value) else {
            return all.first ?? value
        }
        let nextIndex = all.index(after: currentIndex)
        return nextIndex < all.endIndex ? all[nextIndex] : (all.first ?? value)
    }

    private func isDrawerTarget(_ target: CatalogFocusTarget) -> Bool {
        switch target {
        case .drawerMedia, .drawerRail, .drawerQuality, .drawerReset:
            return true
        default:
            return false
        }
    }

    private func passesMediaFilter(type: MediaType) -> Bool {
        switch filters.media {
        case .all:
            return true
        case .movie:
            return type == .movie
        case .tv:
            return type == .tv
        }
    }

    private func passesRailGroupFilter(group: CatalogRailGroup) -> Bool {
        switch filters.railGroup {
        case .all:
            return true
        case .popular:
            return group == .popular
        case .platform:
            return group == .platform
        case .category:
            return group == .category
        }
    }

    private func passesQualityFilter(_ item: MediaItem) -> Bool {
        switch filters.quality {
        case .all:
            return true
        case .highRated:
            return (item.voteAverage ?? 0) >= 7.2
        case .recent:
            let currentYear = Calendar.current.component(.year, from: Date())
            guard let year = Int(item.displayYear) else { return false }
            return year >= (currentYear - 1)
        case .trend:
            let vote = item.voteAverage ?? 0
            return vote >= 6.8 || isRecent(item)
        }
    }

    private func isRecent(_ item: MediaItem) -> Bool {
        let currentYear = Calendar.current.component(.year, from: Date())
        guard let year = Int(item.displayYear) else { return false }
        return year >= (currentYear - 2)
    }
}

private struct CatalogSectionHeader: View {
    let text: String
    let icon: String

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white.opacity(0.8))

            Text(text)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .foregroundColor(.white)
        }
        .overlay(alignment: .bottomLeading) {
            Rectangle()
                .fill(Color.white.opacity(0.18))
                .frame(width: 88, height: 1)
                .offset(y: 8)
        }
    }
}

private struct CatalogHeroView: View {
    let item: MediaItem
    let type: MediaType
    let focused: Bool

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: item.backdropURL ?? item.posterURL) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Rectangle().fill(Color.black.opacity(0.34))
                }
            }

            LinearGradient(
                colors: [Color.black.opacity(0.05), Color.black.opacity(0.78)],
                startPoint: .top,
                endPoint: .bottom
            )

            GeometryReader { proxy in
                VStack(alignment: .leading, spacing: 11) {
                    Text("Bu Haftanın Öne Çıkanı")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white.opacity(0.85))

                    Text(item.displayTitle)
                        .font(.system(size: 36, weight: .semibold, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(2)

                    if let overview = item.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.74))
                            .lineLimit(2)
                    }

                    HStack(spacing: 10) {
                        Text(type == .movie ? "Film" : "Dizi")
                        if !item.displayYear.isEmpty {
                            Text(item.displayYear)
                        }
                        if let vote = item.voteAverage {
                            Text(String(format: "TMDB %.1f", vote))
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white.opacity(0.88))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.12))
                    .clipShape(Capsule())
                }
                .padding(28)
                .frame(maxWidth: proxy.size.width * 0.58, alignment: .leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .frame(height: CatalogLayoutTokens.heroHeight)
        .clipShape(RoundedRectangle(cornerRadius: CatalogLayoutTokens.heroCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CatalogLayoutTokens.heroCornerRadius, style: .continuous)
                .stroke(focused ? PlayerDesignTokens.cardFocusedStroke.opacity(0.92) : PlayerDesignTokens.panelStroke, lineWidth: focused ? 1.8 : 1.0)
        )
        .shadow(color: focused ? Color.white.opacity(0.16) : Color.black.opacity(0.22), radius: focused ? 14 : 8, y: 8)
    }
}

struct MediaCard: View {
    let item: MediaItem
    let focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack {
                AsyncImage(url: item.posterURL) { phase in
                    switch phase {
                    case .empty:
                        Rectangle()
                            .fill(Color.gray.opacity(0.24))
                            .overlay(ProgressView())
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    case .failure:
                        Rectangle()
                            .fill(Color.gray.opacity(0.2))
                            .overlay(Image(systemName: "film").font(.largeTitle))
                    @unknown default:
                        EmptyView()
                    }
                }
            }
            .frame(width: 248, height: 360)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(focused ? PlayerDesignTokens.cardFocusedStroke : Color.white.opacity(0.12), lineWidth: focused ? 1.8 : 1.0)
            )

            Text(item.displayTitle)
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .frame(width: 248, alignment: .leading)

            HStack(spacing: 8) {
                Text(item.displayYear.isEmpty ? "-" : item.displayYear)
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.7))

                if let vote = item.voteAverage {
                    Text(String(format: "%.1f", vote))
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.white.opacity(0.8))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.12))
                        .clipShape(Capsule())
                }
            }
            .frame(width: 248, alignment: .leading)
        }
        .padding(10)
        .tvGlassCard(selected: false, focused: focused)
    }
}
