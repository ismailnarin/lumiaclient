import SwiftUI

private struct SearchDetailDestination: Identifiable {
    let item: MediaItem
    let type: MediaType
    var id: String { "\(item.id)-\(type == .movie ? "movie" : "tv")" }
}

struct SearchView: View {
    @State private var query: String = ""
    @State private var searchResults: [MediaItem] = []
    @State private var isSearching = false
    @State private var selectedDestination: SearchDetailDestination?

    // Timer for debouncing search strokes
    @State private var searchTask: Task<Void, Never>? = nil

    var body: some View {
        NavigationView {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.06, green: 0.06, blue: 0.08), Color(red: 0.02, green: 0.02, blue: 0.03)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .edgesIgnoringSafeArea(.all)

                VStack(alignment: .leading, spacing: 20) {
                    searchHeader

                    if isSearching {
                        statusPanel("Aranıyor...")
                    } else if searchResults.isEmpty && !query.isEmpty {
                        statusPanel("Sonuç bulunamadı.")
                    } else if searchResults.isEmpty {
                        statusPanel("Film veya dizi adı girerek aramaya başlayabilirsin.")
                    } else {
                        ScrollView {
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 250, maximum: 300), spacing: 28)],
                                spacing: 46
                            ) {
                                ForEach(searchResults) { item in
                                    let type: MediaType = item.name != nil ? .tv : .movie
                                    TVFocusablePressSurface {
                                        selectedDestination = SearchDetailDestination(item: item, type: type)
                                    } label: { focused in
                                        MediaCard(item: item, focused: focused)
                                    }
                                }
                            }
                            .padding(.horizontal, 56)
                            .padding(.bottom, 86)
                        }
                    }
                }
                .padding(.top, 36)
                .padding(.bottom, 24)
            }
            .navigationTitle("Arama")
        }
        .fullScreenCover(item: $selectedDestination) { destination in
            MediaDetailView(item: destination.item, type: destination.type)
        }
    }

    private var searchHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Film veya Dizi Ara")
                .font(.system(size: 38, weight: .heavy))
                .foregroundColor(.white)
                .padding(.horizontal, 56)

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.white.opacity(0.72))

                TextField("Örnek: Fallout", text: $query)
                    .font(.title3.weight(.semibold))
                    .foregroundColor(.white)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: query) { newValue in
                        performSearch(query: newValue)
                    }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(PlayerDesignTokens.panelBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(PlayerDesignTokens.panelStroke, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 56)
        }
    }

    private func statusPanel(_ text: String) -> some View {
        HStack(spacing: 10) {
            if isSearching {
                ProgressView()
            }
            Text(text)
                .font(.headline)
                .foregroundColor(.white.opacity(0.82))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .center)
        .background(PlayerDesignTokens.sectionBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(PlayerDesignTokens.sectionStroke, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 56)
    }

    private func performSearch(query: String) {
        // Debounce: Kullanıcı yazmayı bitirene kadar bekle
        searchTask?.cancel()

        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            searchResults = []
            isSearching = false
            return
        }

        searchTask = Task {
            do {
                // 0.5 saniye bekle
                try await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { return }

                await MainActor.run { isSearching = true }

                let results = try await TMDBService.shared.search(query: query)

                if Task.isCancelled { return }

                await MainActor.run {
                    self.searchResults = results
                    self.isSearching = false
                }
            } catch {
                if Task.isCancelled { return }
                AppLogger.error("Arama hatasi: \(error)")
                await MainActor.run {
                    self.isSearching = false
                }
            }
        }
    }
}
