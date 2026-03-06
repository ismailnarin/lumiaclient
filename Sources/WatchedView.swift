import SwiftUI

private struct WatchedDetailDestination: Identifiable {
    let item: MediaItem
    let type: MediaType
    var id: String { "\(item.id)-\(type == .movie ? "movie" : "tv")" }
}

struct WatchedView: View {
    @ObservedObject private var watchStore = WatchHistoryStore.shared
    @State private var selectedDestination: WatchedDetailDestination?

    private var watchedEntries: [WatchEntry] {
        watchStore.entries
    }

    var body: some View {
        NavigationView {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.07, green: 0.07, blue: 0.09), Color(red: 0.02, green: 0.02, blue: 0.03)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .edgesIgnoringSafeArea(.all)

                if watchedEntries.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 48, weight: .regular))
                            .foregroundColor(.white.opacity(0.7))
                        Text("Henüz izleme geçmişi yok")
                            .font(.title3.weight(.bold))
                            .foregroundColor(.white)
                        Text("İzlediğin içerikler burada listelenecek.")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.66))
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            ForEach(watchedEntries) { entry in
                                TVFocusablePressSurface {
                                    selectedDestination = WatchedDetailDestination(
                                        item: entry.toMediaItem,
                                        type: entry.kind == .movie ? .movie : .tv
                                    )
                                } label: { focused in
                                    watchedRow(entry: entry, focused: focused)
                                }
                            }
                        }
                        .padding(.horizontal, 56)
                        .padding(.vertical, 30)
                    }
                }
            }
            .navigationTitle("İzledikleriniz")
        }
        .fullScreenCover(item: $selectedDestination) { destination in
            MediaDetailView(item: destination.item, type: destination.type)
        }
    }

    private func watchedRow(entry: WatchEntry, focused: Bool) -> some View {
        HStack(spacing: 18) {
            AsyncImage(url: entry.posterURL) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Rectangle().fill(Color.white.opacity(0.09))
                }
            }
            .frame(width: 120, height: 70)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 5) {
                Text(entry.title)
                    .font(.headline.weight(.bold))
                    .foregroundColor(.white)
                    .lineLimit(1)

                Text(entry.subtitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white.opacity(0.78))
                    .lineLimit(1)

                Text("İzleme: \(DateFormatter.watchHistoryDate.string(from: entry.watchedAt))")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.62))
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 7) {
                if entry.kind == .episode && entry.completed {
                    Label("İzlendi", systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.green)
                }
                Text(entry.completed ? "Bitti" : "Devam et")
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white.opacity(0.84))
                Text("%\(Int(entry.progressFraction * 100))")
                    .font(.caption2.weight(.bold))
                    .foregroundColor(.white.opacity(0.62))
            }
        }
        .padding(14)
        .background(PlayerDesignTokens.sectionBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(focused ? PlayerDesignTokens.cardFocusedStroke : PlayerDesignTokens.sectionStroke, lineWidth: focused ? 2.2 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .scaleEffect(focused ? 1.01 : 1.0)
        .animation(.easeOut(duration: 0.14), value: focused)
    }
}

private extension WatchEntry {
    var toMediaItem: MediaItem {
        MediaItem(
            id: tmdbID,
            title: kind == .movie ? title : nil,
            name: kind == .episode ? title : nil,
            overview: nil,
            posterPath: toTMDBPath(from: posterURLString),
            backdropPath: toTMDBPath(from: backdropURLString),
            releaseDate: nil,
            firstAirDate: nil,
            voteAverage: nil
        )
    }

    func toTMDBPath(from urlString: String?) -> String? {
        guard let urlString, let url = URL(string: urlString) else { return nil }
        return url.path
    }
}
