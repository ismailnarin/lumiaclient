import Foundation

enum WatchEntryKind: String, Codable, Hashable {
    case movie
    case episode
}

struct PlaybackContext: Hashable {
    let tmdbID: Int
    let kind: WatchEntryKind
    let title: String
    let seasonNumber: Int?
    let episodeNumber: Int?
    let episodeTitle: String?
    let posterURL: URL?
    let backdropURL: URL?

    var key: String {
        switch kind {
        case .movie:
            return "movie-\(tmdbID)"
        case .episode:
            let season = seasonNumber ?? 0
            let episode = episodeNumber ?? 0
            return "episode-\(tmdbID)-s\(season)-e\(episode)"
        }
    }

    var subtitle: String {
        switch kind {
        case .movie:
            return "Film"
        case .episode:
            let season = seasonNumber ?? 0
            let episode = episodeNumber ?? 0
            let base = "S\(String(format: "%02d", season))E\(String(format: "%02d", episode))"
            if let episodeTitle, !episodeTitle.isEmpty {
                return "\(base) • \(episodeTitle)"
            }
            return base
        }
    }
}

struct WatchEntry: Codable, Identifiable, Hashable {
    let id: String
    let tmdbID: Int
    let kind: WatchEntryKind
    let title: String
    let subtitle: String
    let seasonNumber: Int?
    let episodeNumber: Int?
    let episodeTitle: String?
    let posterURLString: String?
    let backdropURLString: String?
    let watchedAt: Date
    let progressSeconds: Double
    let durationSeconds: Double
    let completed: Bool

    var resumeSeconds: Double {
        completed ? 0 : progressSeconds
    }

    var progressFraction: Double {
        guard durationSeconds > 0 else { return 0 }
        return min(max(progressSeconds / durationSeconds, 0), 1)
    }
}

struct EpisodeWatchStatus: Hashable {
    let completed: Bool
    let watchedAt: Date
    let resumeSeconds: Double
    let progressFraction: Double
}

@MainActor
final class WatchHistoryStore: ObservableObject {
    static let shared = WatchHistoryStore()

    @Published private(set) var entries: [WatchEntry] = []

    private let defaults: UserDefaults
    private let storageKey = "watch.history.entries.v1"

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    func recordProgress(context: PlaybackContext, currentTime: Double, duration: Double, at date: Date = Date()) {
        guard currentTime > 0 else { return }

        let existing = entriesByID[context.key]
        let normalizedDuration = max(duration, existing?.durationSeconds ?? 0)
        let normalizedProgress = max(currentTime, existing?.progressSeconds ?? 0)
        let completed = isCompleted(progressSeconds: normalizedProgress, durationSeconds: normalizedDuration)

        let entry = WatchEntry(
            id: context.key,
            tmdbID: context.tmdbID,
            kind: context.kind,
            title: context.title,
            subtitle: context.subtitle,
            seasonNumber: context.seasonNumber,
            episodeNumber: context.episodeNumber,
            episodeTitle: context.episodeTitle,
            posterURLString: context.posterURL?.absoluteString,
            backdropURLString: context.backdropURL?.absoluteString,
            watchedAt: date,
            progressSeconds: completed ? normalizedDuration : normalizedProgress,
            durationSeconds: normalizedDuration,
            completed: completed
        )
        upsert(entry)
    }

    func resumeTime(for context: PlaybackContext) -> Double {
        guard let entry = entriesByID[context.key], !entry.completed else { return 0 }
        return entry.resumeSeconds
    }

    func episodeStatus(tmdbID: Int, seasonNumber: Int, episodeNumber: Int) -> EpisodeWatchStatus? {
        let key = "episode-\(tmdbID)-s\(seasonNumber)-e\(episodeNumber)"
        guard let entry = entriesByID[key] else { return nil }
        return EpisodeWatchStatus(
            completed: entry.completed,
            watchedAt: entry.watchedAt,
            resumeSeconds: entry.resumeSeconds,
            progressFraction: entry.progressFraction
        )
    }

    func firstUnwatchedEpisode(in episodes: [TVEpisode], tmdbID: Int, seasonNumber: Int) -> TVEpisode? {
        for episode in episodes {
            let status = episodeStatus(tmdbID: tmdbID, seasonNumber: seasonNumber, episodeNumber: episode.episodeNumber)
            if status?.completed != true {
                return episode
            }
        }
        return episodes.first
    }

    private var entriesByID: [String: WatchEntry] {
        Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    }

    private func isCompleted(progressSeconds: Double, durationSeconds: Double) -> Bool {
        guard durationSeconds > 0 else { return false }
        let remaining = durationSeconds - progressSeconds
        let ratio = progressSeconds / durationSeconds
        return ratio >= 0.92 || remaining <= 120
    }

    private func upsert(_ entry: WatchEntry) {
        if let idx = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[idx] = entry
        } else {
            entries.append(entry)
        }
        entries.sort { $0.watchedAt > $1.watchedAt }
        persist()
    }

    private func load() {
        guard let data = defaults.data(forKey: storageKey) else {
            entries = []
            return
        }
        do {
            entries = try JSONDecoder().decode([WatchEntry].self, from: data)
            entries.sort { $0.watchedAt > $1.watchedAt }
        } catch {
            entries = []
        }
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(entries)
            defaults.set(data, forKey: storageKey)
        } catch {
            AppLogger.error("Watch history persist error: \(error.localizedDescription)")
        }
    }
}

extension WatchEntry {
    var posterURL: URL? {
        guard let posterURLString else { return nil }
        return URL(string: posterURLString)
    }

    var backdropURL: URL? {
        guard let backdropURLString else { return nil }
        return URL(string: backdropURLString)
    }
}

extension DateFormatter {
    static let watchHistoryDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "tr_TR")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}
