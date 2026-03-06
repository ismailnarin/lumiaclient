import Foundation

enum SourceQuickFilter: String, CaseIterable, Hashable {
    case all = "Tümü"
    case fourK = "4K"
    case fullHD = "1080p"
    case dolbyVision = "DV"
    case hdr = "HDR"
}

enum SourceSortMode: String, CaseIterable, Hashable {
    case recommended = "Önerilen"
    case peer = "Peer"
    case size = "Boyut"
}

enum SourceLanguagePriority: String, CaseIterable, Hashable {
    case english = "EN Öncelik"
    case turkish = "TR Öncelik"
}

struct SourceSortFilterEngine {
    var quickFilter: SourceQuickFilter
    var sortMode: SourceSortMode
    var languagePriority: SourceLanguagePriority

    private static let sourceSizeRegex = try? NSRegularExpression(
        pattern: #"([0-9]+(?:\.[0-9]+)?)\s*(GB|MB)"#,
        options: [.caseInsensitive]
    )

    func render(_ sources: [TorrentSource]) -> [TorrentSource] {
        guard !sources.isEmpty else { return [] }
        let filtered = sources.filter(matchesQuickFilter)
        return filtered.sorted(by: compare)
    }

    func matchesQuickFilter(_ source: TorrentSource) -> Bool {
        switch quickFilter {
        case .all:
            return true
        case .fourK:
            return source.displayResolution == "4K"
        case .fullHD:
            return source.displayResolution == "1080p"
        case .dolbyVision:
            return source.hdrHint == .dolbyVision
        case .hdr:
            return source.hdrHint == .hdr || source.hdrHint == .dolbyVision
        }
    }

    private func compare(_ lhs: TorrentSource, _ rhs: TorrentSource) -> Bool {
        switch sortMode {
        case .recommended:
            return compareRecommended(lhs: lhs, rhs: rhs)
        case .peer:
            return compareByPeer(lhs: lhs, rhs: rhs)
        case .size:
            return compareBySize(lhs: lhs, rhs: rhs)
        }
    }

    private func compareRecommended(lhs: TorrentSource, rhs: TorrentSource) -> Bool {
        let lhsLanguage = languagePriorityScore(of: lhs)
        let rhsLanguage = languagePriorityScore(of: rhs)
        if lhsLanguage != rhsLanguage { return lhsLanguage > rhsLanguage }

        let lhsQuality = qualityRank(for: lhs.displayResolution)
        let rhsQuality = qualityRank(for: rhs.displayResolution)
        if lhsQuality != rhsQuality { return lhsQuality > rhsQuality }

        let lhsHDR = hdrRank(of: lhs)
        let rhsHDR = hdrRank(of: rhs)
        if lhsHDR != rhsHDR { return lhsHDR > rhsHDR }

        let lhsSeeders = seedersValue(of: lhs)
        let rhsSeeders = seedersValue(of: rhs)
        if lhsSeeders != rhsSeeders { return lhsSeeders > rhsSeeders }

        let lhsSize = sourceSizeGB(of: lhs)
        let rhsSize = sourceSizeGB(of: rhs)
        if lhsSize != rhsSize { return lhsSize > rhsSize }

        return lhs.id < rhs.id
    }

    private func compareByPeer(lhs: TorrentSource, rhs: TorrentSource) -> Bool {
        let lhsSeeders = seedersValue(of: lhs)
        let rhsSeeders = seedersValue(of: rhs)
        if lhsSeeders != rhsSeeders { return lhsSeeders > rhsSeeders }

        let lhsLanguage = languagePriorityScore(of: lhs)
        let rhsLanguage = languagePriorityScore(of: rhs)
        if lhsLanguage != rhsLanguage { return lhsLanguage > rhsLanguage }

        let lhsQuality = qualityRank(for: lhs.displayResolution)
        let rhsQuality = qualityRank(for: rhs.displayResolution)
        if lhsQuality != rhsQuality { return lhsQuality > rhsQuality }

        return lhs.id < rhs.id
    }

    private func compareBySize(lhs: TorrentSource, rhs: TorrentSource) -> Bool {
        let lhsSize = sourceSizeGB(of: lhs)
        let rhsSize = sourceSizeGB(of: rhs)
        if lhsSize != rhsSize { return lhsSize > rhsSize }

        let lhsSeeders = seedersValue(of: lhs)
        let rhsSeeders = seedersValue(of: rhs)
        if lhsSeeders != rhsSeeders { return lhsSeeders > rhsSeeders }

        let lhsLanguage = languagePriorityScore(of: lhs)
        let rhsLanguage = languagePriorityScore(of: rhs)
        if lhsLanguage != rhsLanguage { return lhsLanguage > rhsLanguage }

        return lhs.id < rhs.id
    }

    private func qualityRank(for resolution: String) -> Int {
        switch resolution {
        case "4K": return 4
        case "1080p": return 3
        case "720p": return 2
        default: return 1
        }
    }

    private func hdrRank(of source: TorrentSource) -> Int {
        switch source.hdrHint {
        case .dolbyVision: return 3
        case .hdr: return 2
        case .sdr: return 1
        case .unknown: return 0
        }
    }

    private func seedersValue(of source: TorrentSource) -> Int {
        Int(source.seeders.filter(\.isNumber)) ?? 0
    }

    private func sourceSizeGB(of source: TorrentSource) -> Double {
        if let bytes = source.behaviorHints?.videoSize, bytes > 0 {
            return Double(bytes) / 1_000_000_000.0
        }
        guard let regex = Self.sourceSizeRegex else { return 0 }
        let text = source.displaySize as NSString
        guard let match = regex.firstMatch(in: source.displaySize, range: NSRange(location: 0, length: text.length)),
              match.numberOfRanges >= 3 else {
            return 0
        }

        let rawValue = text.substring(with: match.range(at: 1))
        let rawUnit = text.substring(with: match.range(at: 2)).uppercased()
        guard let value = Double(rawValue) else { return 0 }
        if rawUnit == "GB" { return value }
        if rawUnit == "MB" { return value / 1024.0 }
        return 0
    }

    private func languageTags(of source: TorrentSource) -> Set<String> {
        let blob = [source.name, source.title, source.behaviorHints?.filename ?? ""]
            .joined(separator: " ")
            .lowercased()

        let tokens = Set(
            blob.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
        )

        var tags: Set<String> = []
        if !tokens.intersection(Set(["eng", "english", "en"])).isEmpty { tags.insert("en") }
        if !tokens.intersection(Set(["ita", "italian", "it"])).isEmpty { tags.insert("it") }
        if !tokens.intersection(Set(["tr", "tur", "turkish", "turkce"])).isEmpty { tags.insert("tr") }
        if tokens.contains("multi") || tokens.contains("dual") || blob.contains("multi audio") || blob.contains("multi-audio") {
            tags.insert("multi")
        }
        return tags
    }

    private func languagePriorityScore(of source: TorrentSource) -> Int {
        let tags = languageTags(of: source)
        switch languagePriority {
        case .english:
            if tags.contains("en") { return 4 }
            if tags.contains("multi") { return 3 }
            if tags.contains("tr") || tags.contains("it") { return 1 }
            return 0
        case .turkish:
            if tags.contains("tr") { return 4 }
            if tags.contains("multi") { return 3 }
            if tags.contains("en") || tags.contains("it") { return 1 }
            return 0
        }
    }
}
