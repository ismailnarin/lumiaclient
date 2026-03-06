import SwiftUI

private enum SubtitlePanel: String, CaseIterable {
    case embedded = "Mevcut"
    case online = "Online"
    case style = "Stil"
}

private enum SubtitleStyleControl: Hashable {
    case sizeDecrease
    case sizeIncrease
    case opacityDecrease
    case opacityIncrease
}

private enum SubtitleStyleSection: String, CaseIterable, Hashable {
    case size = "Boyut"
    case fontWeight = "Yazı Kalınlığı"
    case textColor = "Yazı Rengi"
    case backgroundColor = "Arkaplan Rengi"
    case backgroundOpacity = "Arkaplan Opaklığı"

    var subtitle: String {
        switch self {
        case .size: return "Altyazı font boyutunu ayarla"
        case .fontWeight: return "Yazı kalınlık seviyesini ayarla"
        case .textColor: return "Yazı rengini paletten seç"
        case .backgroundColor: return "Arkaplan rengini paletten seç"
        case .backgroundOpacity: return "Arkaplan görünürlüğünü ayarla"
        }
    }

    var icon: String {
        switch self {
        case .size: return "textformat.size"
        case .fontWeight: return "bold"
        case .textColor: return "paintpalette"
        case .backgroundColor: return "rectangle.fill"
        case .backgroundOpacity: return "circle.lefthalf.filled"
        }
    }
}

struct SubtitleSelectionView: View {
    let embeddedTracks: [(index: Int, name: String)]
    @Binding var selectedSubtitleTrack: Int
    @Binding var externalSubtitleURL: URL?
    @Binding var downloadedSubtitleURLs: [Int: URL]
    @Binding var downloadedSubtitleMetadata: [Int: DownloadedSubtitleMetadata]
    @Binding var selectedDownloadedSubtitleFileID: Int?
    @Binding var subtitleStyle: SubtitleStyleSettings
    let mediaTitle: String
    let suggestedSearchQuery: String?
    let contextLabel: String?
    var onClose: (() -> Void)? = nil

    init(
        embeddedTracks: [(index: Int, name: String)],
        selectedSubtitleTrack: Binding<Int>,
        externalSubtitleURL: Binding<URL?>,
        downloadedSubtitleURLs: Binding<[Int: URL]>,
        downloadedSubtitleMetadata: Binding<[Int: DownloadedSubtitleMetadata]>,
        selectedDownloadedSubtitleFileID: Binding<Int?>,
        subtitleStyle: Binding<SubtitleStyleSettings>,
        mediaTitle: String,
        suggestedSearchQuery: String? = nil,
        contextLabel: String? = nil,
        onClose: (() -> Void)? = nil
    ) {
        self.embeddedTracks = embeddedTracks
        self._selectedSubtitleTrack = selectedSubtitleTrack
        self._externalSubtitleURL = externalSubtitleURL
        self._downloadedSubtitleURLs = downloadedSubtitleURLs
        self._downloadedSubtitleMetadata = downloadedSubtitleMetadata
        self._selectedDownloadedSubtitleFileID = selectedDownloadedSubtitleFileID
        self._subtitleStyle = subtitleStyle
        self.mediaTitle = mediaTitle
        self.suggestedSearchQuery = suggestedSearchQuery
        self.contextLabel = contextLabel
        self.onClose = onClose
    }

    @Environment(\.dismiss) private var dismiss

    @State private var panel: SubtitlePanel = .embedded
    @State private var searchQuery: String = ""
    @State private var languageFilter: String = "tr"
    @State private var searchResults: [SubtitleResult] = []
    @State private var isSearching = false
    @State private var isDownloading: Int? = nil
    @State private var errorMessage: String? = nil
    @State private var activeStyleSection: SubtitleStyleSection? = nil
    @FocusState private var focusedTab: SubtitlePanel?
    @FocusState private var focusedEmbeddedTrack: Int?
    @FocusState private var focusedOnlineResultID: Int?
    @FocusState private var focusedLanguageCode: String?
    @FocusState private var focusedStyleSection: SubtitleStyleSection?
    @FocusState private var focusedStyleControl: SubtitleStyleControl?
    @FocusState private var focusedFontWeight: SubtitleFontWeight?
    @FocusState private var focusedTextColorHex: String?
    @FocusState private var focusedBackgroundColorHex: String?
    @FocusState private var focusedStyleBackButton: Bool

    private let languageOptions: [(code: String, label: String)] = [
        ("tr", "TR"),
        ("en", "EN"),
        ("", "Tümü")
    ]

    private let colorPaletteHex: [String] = [
        "#FFFFFF", "#F8E71C", "#FFD166", "#FF8C42", "#FF5A5F", "#E91E63",
        "#A855F7", "#6366F1", "#4FC3F7", "#00BCD4", "#2DD4BF", "#34D399",
        "#84CC16", "#A3E635", "#C0CA33", "#BDBDBD", "#8D99AE", "#6B7280",
        "#4B5563", "#2C2C2C", "#000000", "#22C55E", "#F97316", "#38BDF8"
    ]

    private var normalizedEmbeddedTracks: [(index: Int, name: String)] {
        embeddedTracks.filter { track in
            let normalized = cleanedTrackName(track.name).lowercased()
            let isOffName = normalized == "kapalı" || normalized == "off" || normalized.contains("disable")
            return track.index != -1 && !isOffName
        }
    }

    private var downloadedSubtitleResults: [SubtitleResult] {
        downloadedSubtitleURLs.keys.sorted { lhs, rhs in
            if lhs == selectedDownloadedSubtitleFileID { return true }
            if rhs == selectedDownloadedSubtitleFileID { return false }
            return lhs < rhs
        }
        .map { id in
            if let meta = downloadedSubtitleMetadata[id] {
                return SubtitleResult(
                    id: id,
                    title: meta.title,
                    language: meta.language,
                    downloadCount: meta.downloadCount,
                    releaseName: meta.releaseName
                )
            }

            let filename = downloadedSubtitleURLs[id]?.lastPathComponent ?? "subtitle_\(id).srt"
            return SubtitleResult(
                id: id,
                title: "İndirilen altyazı #\(id)",
                language: "--",
                downloadCount: 0,
                releaseName: filename
            )
        }
    }

    private var visibleSearchResults: [SubtitleResult] {
        searchResults.filter { downloadedSubtitleURLs[$0.id] == nil }
    }

    private var preferredOnlineFocusID: Int? {
        if let selected = selectedDownloadedSubtitleFileID, downloadedSubtitleURLs[selected] != nil {
            return selected
        }
        if let firstDownloaded = downloadedSubtitleResults.first?.id {
            return firstDownloaded
        }
        return visibleSearchResults.first?.id
    }

    private var initialSearchQuery: String {
        let candidate = suggestedSearchQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return candidate.isEmpty ? mediaTitle : candidate
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.black.opacity(0.96), Color(red: 0.08, green: 0.08, blue: 0.10)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .edgesIgnoringSafeArea(.all)

            VStack(alignment: .leading, spacing: 16) {
                header
                panelSwitcher

                switch panel {
                case .embedded:
                    embeddedPanel
                case .online:
                    onlinePanel
                case .style:
                    stylePanel
                }
            }
            .padding(.horizontal, 42)
            .padding(.vertical, 28)
        }
        .onAppear {
            searchQuery = initialSearchQuery
            panel = normalizedEmbeddedTracks.isEmpty ? .online : .embedded
            activeStyleSection = nil
            focusedTab = panel
            focusedEmbeddedTrack = selectedSubtitleTrack
            focusedOnlineResultID = preferredOnlineFocusID
            focusedLanguageCode = languageFilter
            focusedStyleSection = .textColor
            focusedStyleControl = .sizeIncrease
            focusedFontWeight = subtitleStyle.clampedFontWeight
            focusedTextColorHex = normalizedHex(subtitleStyle.textColorHex)
            focusedBackgroundColorHex = normalizedHex(subtitleStyle.backgroundColorHex)
        }
        .focusSection()
        .onExitCommand {
            closePanel()
        }
        .onChange(of: panel) { newPanel in
            focusedTab = newPanel
            if newPanel == .embedded {
                focusedEmbeddedTrack = selectedSubtitleTrack
            } else if newPanel == .online {
                focusedOnlineResultID = preferredOnlineFocusID
            } else if newPanel == .style {
                activeStyleSection = nil
                focusedStyleSection = .textColor
                focusedStyleControl = .sizeIncrease
                focusedFontWeight = subtitleStyle.clampedFontWeight
                focusedTextColorHex = normalizedHex(subtitleStyle.textColorHex)
                focusedBackgroundColorHex = normalizedHex(subtitleStyle.backgroundColorHex)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Altyazılar")
                .font(.system(size: 34, weight: .heavy))
                .foregroundColor(.white)

            Text(mediaTitle)
                .font(.headline.weight(.medium))
                .foregroundColor(.white.opacity(0.65))
                .lineLimit(1)

            if let contextLabel,
               !contextLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(contextLabel)
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.52))
                    .lineLimit(1)
            }
        }
    }

    private var panelSwitcher: some View {
        HStack(spacing: 8) {
            ForEach(SubtitlePanel.allCases, id: \.rawValue) { option in
                SubtitleTabButton(title: option.rawValue, selected: panel == option, focused: focusedTab == option) {
                    panel = option
                }
                .focused($focusedTab, equals: option)
            }
            Spacer()
        }
    }

    private var embeddedPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Oynatıcıdaki Altyazılar")
                .font(.headline.weight(.semibold))
                .foregroundColor(.white)

            ScrollView {
                LazyVStack(spacing: 10) {
                    subtitleTrackButton(name: "Kapalı", trackIndex: -1, focused: focusedEmbeddedTrack == -1)
                        .focused($focusedEmbeddedTrack, equals: -1)

                    ForEach(normalizedEmbeddedTracks, id: \.index) { track in
                        subtitleTrackButton(
                            name: cleanedTrackName(track.name),
                            trackIndex: track.index,
                            focused: focusedEmbeddedTrack == track.index
                        )
                        .focused($focusedEmbeddedTrack, equals: track.index)
                    }

                    if normalizedEmbeddedTracks.isEmpty {
                        emptyStateCard(title: "Gömülü altyazı yok", subtitle: "Online sekmesinden altyazı indirip kullanabilirsin.")
                    }
                }
            }
        }
    }

    private var onlinePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField(
                    "",
                    text: $searchQuery,
                    prompt: Text("Film veya bölüm adı").foregroundColor(.white.opacity(0.44))
                )
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .foregroundColor(.white)
                    .tint(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(PlayerDesignTokens.sectionBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                TVFocusablePressSurface(action: {
                    if !(isSearching || searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                        performSearch()
                    }
                }) { focused in
                    HStack(spacing: 8) {
                        if isSearching {
                            ProgressView().scaleEffect(0.85)
                        } else {
                            Image(systemName: "magnifyingglass")
                        }
                        Text("Ara")
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .tvGlassCard(focused: focused)
                }
                .disabled(isSearching || searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack(spacing: 8) {
                ForEach(languageOptions, id: \.code) { option in
                    SubtitleChip(title: option.label, selected: languageFilter == option.code, focused: focusedLanguageCode == option.code) {
                        languageFilter = option.code
                    }
                    .focused($focusedLanguageCode, equals: option.code)
                }
                Spacer()
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundColor(.red.opacity(0.96))
            }

            ScrollView {
                LazyVStack(spacing: 10) {
                    if !downloadedSubtitleResults.isEmpty {
                        onlineSectionHeader("İndirilenler")
                        ForEach(downloadedSubtitleResults) { result in
                            subtitleSearchRow(result, focused: focusedOnlineResultID == result.id)
                                .focused($focusedOnlineResultID, equals: result.id)
                        }
                    }

                    if !visibleSearchResults.isEmpty {
                        onlineSectionHeader("Arama Sonuçları")
                        ForEach(visibleSearchResults) { result in
                            subtitleSearchRow(result, focused: focusedOnlineResultID == result.id)
                                .focused($focusedOnlineResultID, equals: result.id)
                        }
                    } else if searchResults.isEmpty && downloadedSubtitleResults.isEmpty && !isSearching {
                        emptyStateCard(title: "Henüz sonuç yok", subtitle: "Arama yaparak OpenSubtitles sonuçlarını getir.")
                    } else if !downloadedSubtitleResults.isEmpty && searchResults.isEmpty && !isSearching {
                        emptyStateCard(title: "Arama sonucu yok", subtitle: "İndirilen altyazılar yukarıda hazır.")
                    }
                }
            }
        }
    }

    private var stylePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Altyazı Stili")
                .font(.headline.weight(.semibold))
                .foregroundColor(.white)
            if let activeSection = activeStyleSection {
                styleDetailPanel(activeSection)
            } else {
                styleCategoryPanel
            }

            stylePreview

            Text("Not: ASS/SSA veya görüntü tabanlı altyazılarda stil etkisi kaynak formatına göre sınırlı olabilir. Seçimler uygulama kapanıp açılsa da korunur.")
                .font(.caption)
                .foregroundColor(.white.opacity(0.58))

            Spacer()
        }
    }

    private var styleCategoryPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Stil Kategorileri")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white.opacity(0.86))

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                ForEach(SubtitleStyleSection.allCases, id: \.self) { section in
                    TVFocusablePressSurface(action: {
                        openStyleSection(section)
                    }) { pressedFocused in
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: section.icon)
                                .font(.headline.weight(.semibold))
                                .foregroundColor(.white.opacity(0.95))
                            Text(section.rawValue)
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Text(section.subtitle)
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.65))
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .tvGlassCard(
                            selected: false,
                            focused: focusedStyleSection == section,
                            pressed: pressedFocused
                        )
                    }
                    .focused($focusedStyleSection, equals: section)
                }
            }
        }
    }

    private func styleDetailPanel(_ section: SubtitleStyleSection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TVFocusablePressSurface(action: {
                    activeStyleSection = nil
                    focusedStyleSection = section
                }) { pressedFocused in
                    Label("Stil Kategorileri", systemImage: "chevron.left")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .tvGlassCard(selected: false, focused: focusedStyleBackButton, pressed: pressedFocused)
                }
                .focused($focusedStyleBackButton)

                VStack(alignment: .leading, spacing: 2) {
                    Text(section.rawValue)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.white.opacity(0.95))
                    Text(section.subtitle)
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.68))
                }
            }

            switch section {
            case .size:
                styleSection(title: "Boyut") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            sizeAdjustButton(
                                title: "Küçült",
                                icon: "minus",
                                control: .sizeDecrease
                            ) {
                                subtitleStyle.fontSize = max(
                                    SubtitleStyleSettings.minFontSize,
                                    subtitleStyle.clampedFontSize - 1
                                )
                            }

                            VStack(spacing: 2) {
                                Text("\(Int(subtitleStyle.clampedFontSize.rounded())) px")
                                    .font(.headline.weight(.bold))
                                    .foregroundColor(.white)
                                Text("Ekranda: \(Int(subtitleStyle.effectiveRenderedFontSize.rounded())) px")
                                    .font(.caption2.weight(.medium))
                                    .foregroundColor(.white.opacity(0.6))
                            }
                            .padding(.horizontal, 8)

                            sizeAdjustButton(
                                title: "Büyüt",
                                icon: "plus",
                                control: .sizeIncrease
                            ) {
                                subtitleStyle.fontSize = min(
                                    SubtitleStyleSettings.maxFontSize,
                                    subtitleStyle.clampedFontSize + 1
                                )
                            }
                        }

                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.16))
                            Capsule()
                                .fill(Color.white.opacity(0.92))
                                .frame(width: max(12, 420 * sizeProgressRatio))
                        }
                        .frame(width: 420, height: 6)
                    }
                }
            case .fontWeight:
                styleSection(title: "Yazı Kalınlığı") {
                    HStack(spacing: 8) {
                        ForEach(SubtitleFontWeight.allCases, id: \.self) { weight in
                            fontWeightButton(weight: weight, focused: focusedFontWeight == weight)
                                .focused($focusedFontWeight, equals: weight)
                        }
                    }
                }
            case .textColor:
                styleSection(title: "Yazı Rengi") {
                    colorPaletteGrid(
                        selectedHex: subtitleStyle.textColorHex,
                        focusedHex: focusedTextColorHex,
                        focusBinding: $focusedTextColorHex
                    ) { chosen in
                        let normalized = normalizedHex(chosen)
                        subtitleStyle.textColorHex = normalized
                        focusedTextColorHex = normalized
                    }
                }
            case .backgroundColor:
                styleSection(title: "Arkaplan Rengi") {
                    colorPaletteGrid(
                        selectedHex: subtitleStyle.backgroundColorHex,
                        focusedHex: focusedBackgroundColorHex,
                        focusBinding: $focusedBackgroundColorHex
                    ) { chosen in
                        let normalized = normalizedHex(chosen)
                        subtitleStyle.backgroundColorHex = normalized
                        focusedBackgroundColorHex = normalized
                    }
                }
            case .backgroundOpacity:
                styleSection(title: "Arkaplan Opaklığı") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            sizeAdjustButton(
                                title: "Azalt",
                                icon: "minus",
                                control: .opacityDecrease
                            ) {
                                subtitleStyle.backgroundOpacity = max(0, subtitleStyle.clampedBackgroundOpacity - 0.05)
                            }

                            Text("%\(Int((subtitleStyle.clampedBackgroundOpacity * 100).rounded()))")
                                .font(.headline.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)

                            sizeAdjustButton(
                                title: "Artır",
                                icon: "plus",
                                control: .opacityIncrease
                            ) {
                                subtitleStyle.backgroundOpacity = min(1, subtitleStyle.clampedBackgroundOpacity + 0.05)
                            }
                        }

                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.16))
                            Capsule()
                                .fill(Color.white.opacity(0.92))
                                .frame(width: max(12, 360 * opacityProgressRatio))
                        }
                        .frame(width: 360, height: 6)
                    }
                }
            }
        }
        .onMoveCommand { direction in
            handleStyleDetailMove(direction: direction, section: section)
        }
    }

    private var stylePreview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Önizleme")
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.88))

            Text("Altyazı örnek metni")
                .font(previewFont)
                .foregroundColor(previewColor)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(previewBackgroundColor.opacity(subtitleStyle.clampedBackgroundOpacity))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(10)
        .background(PlayerDesignTokens.sectionBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func styleSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.84))
            content()
        }
    }

    private var previewFont: Font {
        .system(size: min(subtitleStyle.clampedFontSize, 30), weight: previewFontWeight)
    }

    private var previewFontWeight: Font.Weight {
        switch subtitleStyle.clampedFontWeight {
        case .regular: return .regular
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }

    private var previewColor: Color {
        colorFromHex(subtitleStyle.textColorHex, fallback: .white)
    }

    private var previewBackgroundColor: Color {
        colorFromHex(subtitleStyle.backgroundColorHex, fallback: .black)
    }

    private var sizeProgressRatio: CGFloat {
        let minValue = SubtitleStyleSettings.minFontSize
        let maxValue = SubtitleStyleSettings.maxFontSize
        guard maxValue > minValue else { return 0 }
        return CGFloat((subtitleStyle.clampedFontSize - minValue) / (maxValue - minValue))
    }

    private var opacityProgressRatio: CGFloat {
        CGFloat(subtitleStyle.clampedBackgroundOpacity)
    }

    private func openStyleSection(_ section: SubtitleStyleSection) {
        activeStyleSection = section
        DispatchQueue.main.async {
            focusedStyleBackButton = false
            focusedStyleControl = nil
            focusedFontWeight = nil
            focusedTextColorHex = nil
            focusedBackgroundColorHex = nil
            switch section {
            case .size:
                focusedStyleControl = .sizeIncrease
            case .fontWeight:
                focusedFontWeight = subtitleStyle.clampedFontWeight
            case .textColor:
                focusedTextColorHex = normalizedHex(subtitleStyle.textColorHex)
            case .backgroundColor:
                focusedBackgroundColorHex = normalizedHex(subtitleStyle.backgroundColorHex)
            case .backgroundOpacity:
                focusedStyleControl = .opacityIncrease
            }
        }
    }

    private func fontWeightButton(weight: SubtitleFontWeight, focused: Bool) -> some View {
        TVFocusablePressSurface(action: {
            subtitleStyle.fontWeight = weight
        }) { pressedFocused in
            Text(weight.displayName)
                .font(.footnote.weight(.bold))
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .tvGlassCard(
                    selected: subtitleStyle.clampedFontWeight == weight,
                    focused: focused,
                    pressed: pressedFocused
                )
        }
    }

    private func sizeAdjustButton(title: String, icon: String, control: SubtitleStyleControl, action: @escaping () -> Void) -> some View {
        TVFocusablePressSurface(action: action) { pressedFocused in
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.footnote.weight(.bold))
            .foregroundColor(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .tvGlassCard(selected: false, focused: focusedStyleControl == control, pressed: pressedFocused)
        }
        .focused($focusedStyleControl, equals: control)
    }

    private func colorPaletteGrid(
        selectedHex: String,
        focusedHex: String?,
        focusBinding: FocusState<String?>.Binding,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(46), spacing: 8), count: 9), spacing: 8) {
            ForEach(colorPaletteHex, id: \.self) { hex in
                colorSwatchButton(
                    hex: hex,
                    selected: normalizedHex(selectedHex) == normalizedHex(hex),
                    focused: normalizedHex(focusedHex ?? "") == normalizedHex(hex),
                    onSelect: { onSelect(hex) }
                )
                .focused(focusBinding, equals: hex)
            }
        }
    }

    private func colorSwatchButton(hex: String, selected: Bool, focused: Bool, onSelect: @escaping () -> Void) -> some View {
        TVFocusablePressSurface(action: onSelect) { pressedFocused in
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(colorFromHex(hex, fallback: .white))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.white.opacity(selected ? 0.92 : 0.22), lineWidth: selected ? 2.1 : 1)
                )
                .overlay(
                    Group {
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                                .foregroundColor(Color.black.opacity(0.82))
                        }
                    }
                )
                .frame(width: 46, height: 28)
                .tvGlassCard(selected: selected, focused: focused, pressed: pressedFocused)
        }
    }

    private func handleStyleDetailMove(direction: MoveCommandDirection, section: SubtitleStyleSection) {
        switch direction {
        case .right:
            guard focusedStyleBackButton else { return }
            switch section {
            case .size:
                focusedStyleControl = .sizeDecrease
            case .fontWeight:
                focusedFontWeight = subtitleStyle.clampedFontWeight
            case .textColor:
                focusedTextColorHex = normalizedHex(subtitleStyle.textColorHex)
            case .backgroundColor:
                focusedBackgroundColorHex = normalizedHex(subtitleStyle.backgroundColorHex)
            case .backgroundOpacity:
                focusedStyleControl = .opacityDecrease
            }
        case .left:
            switch section {
            case .size:
                if focusedStyleControl == .sizeDecrease {
                    focusedStyleBackButton = true
                }
            case .fontWeight:
                if focusedFontWeight == .regular {
                    focusedStyleBackButton = true
                }
            case .textColor:
                if isFirstPaletteColumnFocused(focusedTextColorHex) {
                    focusedStyleBackButton = true
                }
            case .backgroundColor:
                if isFirstPaletteColumnFocused(focusedBackgroundColorHex) {
                    focusedStyleBackButton = true
                }
            case .backgroundOpacity:
                if focusedStyleControl == .opacityDecrease {
                    focusedStyleBackButton = true
                }
            }
        default:
            break
        }
    }

    private func isFirstPaletteColumnFocused(_ focusedHex: String?) -> Bool {
        guard let focusedHex else { return false }
        guard let index = colorPaletteHex.firstIndex(where: { normalizedHex($0) == normalizedHex(focusedHex) }) else {
            return false
        }
        let paletteColumnCount = 9
        return index % paletteColumnCount == 0
    }

    private func normalizedHex(_ raw: String) -> String {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "0x", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        guard cleaned.count == 6 else { return "#FFFFFF" }
        return "#\(cleaned)"
    }

    private func colorFromHex(_ hex: String, fallback: Color) -> Color {
        let cleaned = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "0x", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6,
              let intValue = Int(cleaned, radix: 16) else { return fallback }
        let red = Double((intValue >> 16) & 0xFF) / 255.0
        let green = Double((intValue >> 8) & 0xFF) / 255.0
        let blue = Double(intValue & 0xFF) / 255.0
        return Color(red: red, green: green, blue: blue)
    }

    private func subtitleSearchRow(_ result: SubtitleResult, focused: Bool) -> some View {
        TVFocusablePressSurface(action: { if isDownloading == nil { applyOrDownloadSubtitle(result) } }) { pressedFocused in
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(result.title)
                        .font(.headline.weight(.semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    Text("\(result.language.uppercased()) • \(result.downloadCount) indirme")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.62))

                    if !result.releaseName.isEmpty {
                        Text(result.releaseName)
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.48))
                            .lineLimit(1)
                    }

                    HStack(spacing: 7) {
                        if downloadedSubtitleURLs[result.id] != nil {
                            resultBadge("İndirildi", color: .white.opacity(0.22))
                        }
                        if selectedDownloadedSubtitleFileID == result.id {
                            resultBadge("Seçili", color: .green.opacity(0.58))
                        }
                    }
                }

                Spacer()

                Group {
                    if isDownloading == result.id {
                        ProgressView()
                    } else if selectedDownloadedSubtitleFileID == result.id {
                        Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                    } else if downloadedSubtitleURLs[result.id] != nil {
                        Image(systemName: "checkmark.circle").foregroundColor(.white.opacity(0.85))
                    } else {
                        Image(systemName: "arrow.down.circle.fill").foregroundColor(.white)
                    }
                }
                .font(.title3)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .tvGlassCard(
                selected: selectedDownloadedSubtitleFileID == result.id,
                focused: focused,
                pressed: pressedFocused
            )
        }
        .disabled(isDownloading != nil)
    }

    private func subtitleTrackButton(name: String, trackIndex: Int, focused: Bool) -> some View {
        TVFocusablePressSurface(action: {
            selectedSubtitleTrack = trackIndex
            selectedDownloadedSubtitleFileID = nil
            closePanel()
        }) { pressedFocused in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.headline.weight(.semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    Text(trackIndex == -1 ? "Altyazılar kapalı" : "Gömülü parça")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.55))
                }

                Spacer()

                if selectedSubtitleTrack == trackIndex {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundColor(.green)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .tvGlassCard(
                selected: selectedSubtitleTrack == trackIndex,
                focused: focused,
                pressed: pressedFocused
            )
        }
    }

    private func resultBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundColor(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.92))
            .clipShape(Capsule())
    }

    private func onlineSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.bold))
            .foregroundColor(.white.opacity(0.74))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }

    private func emptyStateCard(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundColor(.white)
            Text(subtitle)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.62))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(PlayerDesignTokens.sectionBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func cleanedTrackName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Bilinmeyen Altyazı" : trimmed
    }

    private func performSearch() {
        isSearching = true
        errorMessage = nil

        Task {
            do {
                let results = try await OpenSubtitlesService.shared.search(query: searchQuery, language: languageFilter)
                await MainActor.run {
                    searchResults = results
                    for result in results {
                        downloadedSubtitleMetadata[result.id] = DownloadedSubtitleMetadata(
                            id: result.id,
                            title: result.title,
                            language: result.language,
                            downloadCount: result.downloadCount,
                            releaseName: result.releaseName
                        )
                    }
                    isSearching = false
                    focusedOnlineResultID = preferredOnlineFocusID
                    if results.isEmpty && downloadedSubtitleResults.isEmpty {
                        errorMessage = "Sonuç bulunamadı."
                    }
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isSearching = false
                }
            }
        }
    }

    private func applyOrDownloadSubtitle(_ result: SubtitleResult) {
        downloadedSubtitleMetadata[result.id] = DownloadedSubtitleMetadata(
            id: result.id,
            title: result.title,
            language: result.language,
            downloadCount: result.downloadCount,
            releaseName: result.releaseName
        )

        if let existingURL = downloadedSubtitleURLs[result.id] {
            externalSubtitleURL = existingURL
            selectedSubtitleTrack = Int.max
            selectedDownloadedSubtitleFileID = result.id
            closePanel()
            return
        }

        isDownloading = result.id
        errorMessage = nil

        Task {
            do {
                let localURL = try await OpenSubtitlesService.shared.download(fileId: result.id)
                await MainActor.run {
                    downloadedSubtitleURLs[result.id] = localURL
                    externalSubtitleURL = localURL
                    selectedSubtitleTrack = Int.max
                    selectedDownloadedSubtitleFileID = result.id
                    isDownloading = nil
                    closePanel()
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isDownloading = nil
                }
            }
        }
    }

    private func closePanel() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }
}

private struct SubtitleTabButton: View {
    let title: String
    let selected: Bool
    let focused: Bool
    let action: () -> Void

    var body: some View {
        TVFocusablePressSurface(action: action) { pressedFocused in
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .tvGlassCard(selected: selected, focused: focused, pressed: pressedFocused)
        }
    }
}

private struct SubtitleChip: View {
    let title: String
    let selected: Bool
    let focused: Bool
    let action: () -> Void

    var body: some View {
        TVFocusablePressSurface(action: action) { pressedFocused in
            Text(title)
                .font(.footnote.weight(.bold))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .tvGlassCard(selected: selected, focused: focused, pressed: pressedFocused)
        }
    }
}
