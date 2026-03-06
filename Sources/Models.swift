import Foundation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - TMDB Models
struct TMDBResponse: Codable {
    let page: Int
    let results: [MediaItem]
}

struct MediaItem: Codable, Identifiable, Hashable {
    let id: Int
    let title: String?
    let name: String? // for TV shows
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let firstAirDate: String?
    let voteAverage: Double?
    
    enum CodingKeys: String, CodingKey {
        case id, title, name, overview
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case releaseDate = "release_date"
        case firstAirDate = "first_air_date"
        case voteAverage = "vote_average"
    }
    
    var displayTitle: String { title ?? name ?? "Unknown" }
    var displayYear: String {
        let date = releaseDate ?? firstAirDate ?? ""
        return String(date.prefix(4))
    }
    var posterURL: URL? {
        guard let path = posterPath else { return nil }
        // Fetch w500 or w780 for tvOS as the screen is large
        return URL(string: "https://image.tmdb.org/t/p/w780\(path)")
    }
    var backdropURL: URL? {
        guard let path = backdropPath else { return nil }
        return URL(string: "https://image.tmdb.org/t/p/original\(path)")
    }
}

struct TVShowDetails: Codable {
    let id: Int
    let numberOfSeasons: Int?
    let seasons: [Season]?
    
    enum CodingKeys: String, CodingKey {
        case id
        case numberOfSeasons = "number_of_seasons"
        case seasons
    }
}

struct TVSeasonDetails: Codable {
    let id: Int
    let seasonNumber: Int
    let name: String?
    let overview: String?
    let episodes: [TVEpisode]

    enum CodingKeys: String, CodingKey {
        case id, name, overview, episodes
        case seasonNumber = "season_number"
    }
}

struct TVEpisode: Codable, Identifiable, Hashable {
    let id: Int
    let episodeNumber: Int
    let name: String?
    let overview: String?
    let airDate: String?
    let stillPath: String?
    let runtime: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, overview
        case episodeNumber = "episode_number"
        case airDate = "air_date"
        case stillPath = "still_path"
        case runtime
    }
}

struct Season: Codable, Identifiable, Hashable {
    let id: Int
    let seasonNumber: Int
    let name: String?
    let episodeCount: Int?
    
    enum CodingKeys: String, CodingKey {
        case id
        case seasonNumber = "season_number"
        case name
        case episodeCount = "episode_count"
    }
}

struct ExternalIDs: Codable {
    let id: Int
    let imdbId: String?
    
    enum CodingKeys: String, CodingKey {
        case id
        case imdbId = "imdb_id"
    }
}


// MARK: - Torrentio Models
struct StreamResponse: Codable {
    let streams: [TorrentSource]
}

enum HDRHint: String {
    case dolbyVision = "DV"
    case hdr = "HDR"
    case sdr = "SDR"
    case unknown = "?"
}

struct TorrentSource: Codable, Identifiable {
    var id: String { infoHash ?? url ?? title }
    let name: String
    let title: String
    let infoHash: String?
    let fileIdx: Int?
    let url: String? 
    let behaviorHints: BehaviorHints?
    
    struct BehaviorHints: Codable {
        let videoSize: Int64?
        let filename: String?
    }
    
    var displayResolution: String {
        let searchString = name + title
        if searchString.contains("4K") || searchString.contains("2160p") { return "4K" }
        if searchString.contains("1080p") { return "1080p" }
        if searchString.contains("720p") { return "720p" }
        return "SD"
    }
    
    var displaySize: String {
        if let size = behaviorHints?.videoSize {
            let gb = Double(size) / 1_000_000_000.0
            return String(format: "%.1f GB", gb)
        }
        
        // As a fallback, try to extract from title (e.g., 💾 2.3 GB)
        if let match = title.range(of: #"💾\s*([\d.]+)\s*(GB|MB)"#, options: .regularExpression) {
            return String(title[match]).replacingOccurrences(of: "💾", with: "").trimmingCharacters(in: .whitespaces)
        }
        
        return "Unknown"
    }
    
    var seeders: String {
        // Torrentio outputs seeders like: 👤 256
        if let match = title.range(of: #"👤\s*(\d+)"#, options: .regularExpression) {
            return String(title[match]).replacingOccurrences(of: "👤", with: "").trimmingCharacters(in: .whitespaces)
        }
        return "?"
    }
    
    var magnetURI: String? {
        if let infoHash = infoHash {
            // Include popular default trackers to help finding peers instantly without DHT
            let trackers = [
                "udp://tracker.opentrackr.org:1337/announce",
                "udp://tracker.torrent.eu.org:451/announce",
                "udp://tracker.openbittorrent.com:6969/announce"
            ]
            
            var magnet = "magnet:?xt=urn:btih:\(infoHash)"
            for tracker in trackers {
                if let encodedTracker = tracker.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                    magnet += "&tr=\(encodedTracker)"
                }
            }
            return magnet
        }
        return url
    }

    var hdrHint: HDRHint {
        let blob = [name, title, behaviorHints?.filename ?? ""].joined(separator: " ").lowercased()
        if blob.contains("dolby vision") || blob.contains("dovi") || blob.contains(" dv ") {
            return .dolbyVision
        }
        if blob.contains("hdr") || blob.contains("hdr10") || blob.contains("hlg") {
            return .hdr
        }
        if blob.isEmpty {
            return .unknown
        }
        return .sdr
    }
}

struct DownloadedSubtitleMetadata: Codable, Hashable {
    let id: Int
    var title: String
    var language: String
    var downloadCount: Int
    var releaseName: String
}

enum VideoToneMode: String, Codable, CaseIterable, Hashable {
    case standard
    case oledBlack
    case greenFixLight
    case greenFixMedium
    case greenFixStrong

    static let storageKey = "player.video.tone.mode"

    var displayName: String {
        switch self {
        case .standard:
            return "Standart"
        case .oledBlack:
            return "OLED Siyah"
        case .greenFixLight:
            return "Yesil Fix Hafif"
        case .greenFixMedium:
            return "Yesil Fix Orta"
        case .greenFixStrong:
            return "Yesil Fix Guclu"
        }
    }

    static func load(from defaults: UserDefaults = .standard) -> VideoToneMode {
        guard let raw = defaults.string(forKey: storageKey),
              let mode = VideoToneMode(rawValue: raw) else {
            return .standard
        }
        return mode
    }

    func persist(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.storageKey)
    }
}

enum SubtitleFontWeight: String, Codable, CaseIterable, Hashable {
    case regular
    case semibold
    case bold

    var displayName: String {
        switch self {
        case .regular: return "Normal"
        case .semibold: return "Yarı Kalın"
        case .bold: return "Kalın"
        }
    }

    var vlcOutlineThickness: Int {
        switch self {
        case .regular: return 1
        case .semibold: return 4
        case .bold: return 7
        }
    }

    var vlcShadowOpacity: Int {
        switch self {
        case .regular: return 0
        case .semibold: return 26
        case .bold: return 42
        }
    }

    var enablesVLCBold: Bool {
        switch self {
        case .bold:
            return true
        default:
            return false
        }
    }

    static func fromPersistedValue(_ raw: String?) -> SubtitleFontWeight {
        guard let raw, let weight = SubtitleFontWeight(rawValue: raw.lowercased()) else {
            return .semibold
        }
        return weight
    }
}

struct SubtitleStyleSettings: Codable, Equatable {
    var fontSize: Double
    var fontWeight: SubtitleFontWeight
    var textColorHex: String
    var backgroundColorHex: String
    var backgroundOpacity: Double

    static let minFontSize: Double = 14
    static let maxFontSize: Double = 84
    static let maxRenderedFontSize: Double = 132

    static let defaults = SubtitleStyleSettings(
        fontSize: 28,
        fontWeight: .semibold,
        textColorHex: "#FFFFFF",
        backgroundColorHex: "#000000",
        backgroundOpacity: 0.25
    )

    static let fontSizeKey = "player.subtitle.style.fontSize"
    static let fontWeightKey = "player.subtitle.style.fontWeight"
    static let colorKey = "player.subtitle.style.colorHex"
    static let backgroundColorKey = "player.subtitle.style.backgroundColorHex"
    static let backgroundOpacityKey = "player.subtitle.style.backgroundOpacity"

    // Legacy keys kept for migration.
    private static let legacySizeKey = "player.subtitle.style.size"
    private static let legacyBackgroundKey = "player.subtitle.style.backgroundOpacity"

    static func load(from defaults: UserDefaults = .standard) -> SubtitleStyleSettings {
        var style = SubtitleStyleSettings.defaults

        if let savedFont = defaults.object(forKey: fontSizeKey) as? NSNumber {
            style.fontSize = savedFont.doubleValue
        } else if let legacySize = defaults.string(forKey: legacySizeKey) {
            switch legacySize {
            case "small": style.fontSize = 20
            case "large": style.fontSize = 34
            default: style.fontSize = 28
            }
        }

        style.fontWeight = SubtitleFontWeight.fromPersistedValue(
            defaults.string(forKey: fontWeightKey)
        )

        if let savedColor = defaults.string(forKey: colorKey) {
            if let normalized = normalizeHexColor(savedColor) {
                style.textColorHex = normalized
            } else {
                switch savedColor {
                case "yellow": style.textColorHex = "#F8E71C"
                case "cyan": style.textColorHex = "#50E3C2"
                default: style.textColorHex = "#FFFFFF"
                }
            }
        }

        if let savedBackgroundColor = defaults.string(forKey: backgroundColorKey),
           let normalized = normalizeHexColor(savedBackgroundColor) {
            style.backgroundColorHex = normalized
        }

        if let savedOpacityNumber = defaults.object(forKey: backgroundOpacityKey) as? NSNumber {
            style.backgroundOpacity = savedOpacityNumber.doubleValue
        } else if let savedOpacityString = defaults.string(forKey: backgroundOpacityKey) {
            if let parsed = Double(savedOpacityString) {
                style.backgroundOpacity = parsed
            } else {
                style.backgroundOpacity = legacyBackgroundOpacity(from: savedOpacityString)
            }
        } else if let legacyBackground = defaults.string(forKey: legacyBackgroundKey) {
            style.backgroundOpacity = legacyBackgroundOpacity(from: legacyBackground)
        }

        style.fontSize = clamp(style.fontSize, min: minFontSize, max: maxFontSize)
        style.backgroundOpacity = clamp(style.backgroundOpacity, min: 0, max: 1)
        return style
    }

    func persist(to defaults: UserDefaults = .standard) {
        defaults.set(clampedFontSize, forKey: Self.fontSizeKey)
        defaults.set(clampedFontWeight.rawValue, forKey: Self.fontWeightKey)
        defaults.set(vlcFriendlyTextHex, forKey: Self.colorKey)
        defaults.set(vlcFriendlyBackgroundHex, forKey: Self.backgroundColorKey)
        defaults.set(clampedBackgroundOpacity, forKey: Self.backgroundOpacityKey)
    }

    var vlcPlayerOptions: [String] {
        var options: [String] = [
            "--text-renderer=freetype",
            "--freetype-color=\(vlcFriendlyTextHex)",
            "--freetype-outline-thickness=\(vlcOutlineThickness)",
            "--freetype-shadow-opacity=\(vlcShadowOpacity)",
            "--freetype-rel-fontsize=0",
            "--freetype-fontsize=\(vlcAbsoluteFontSize)",
            "--freetype-background-color=\(vlcFriendlyBackgroundHex)"
        ]

        if vlcBoldEnabled {
            options.append("--freetype-bold")
        }

        if clampedBackgroundOpacity <= 0.01 {
            options.append("--freetype-background-opacity=0")
        } else {
            options.append("--freetype-background-opacity=\(Int(clampedBackgroundOpacity * 255.0))")
        }
        return options
    }

    // Keep media-level fallback options for subtitle renderers that ignore libvlc init options.
    var vlcMediaOptions: [String] {
        var options: [String] = [
            ":subsdec-encoding=UTF-8",
            ":text-renderer=freetype",
            ":freetype-color=\(vlcFriendlyTextHex)",
            ":freetype-outline-thickness=\(vlcOutlineThickness)",
            ":freetype-shadow-opacity=\(vlcShadowOpacity)",
            ":freetype-rel-fontsize=0",
            ":freetype-fontsize=\(vlcAbsoluteFontSize)",
            ":freetype-background-color=\(vlcFriendlyBackgroundHex)"
        ]

        if vlcBoldEnabled {
            options.append(":freetype-bold")
        }

        if clampedBackgroundOpacity <= 0.01 {
            options.append(":freetype-background-opacity=0")
        } else {
            options.append(":freetype-background-opacity=\(Int(clampedBackgroundOpacity * 255.0))")
        }

        return options
    }

    var clampedFontSize: Double {
        Self.clamp(fontSize, min: Self.minFontSize, max: Self.maxFontSize)
    }

    var clampedBackgroundOpacity: Double {
        Self.clamp(backgroundOpacity, min: 0, max: 1)
    }

    var clampedFontWeight: SubtitleFontWeight {
        fontWeight
    }

    // Effective render size adapts to output resolution (e.g. 4K TVs) while
    // keeping the saved setting logical and stable across devices.
    var effectiveRenderedFontSize: Double {
        let scaled = clampedFontSize * displayFontScaleMultiplier
        return Self.clamp(scaled, min: Self.minFontSize, max: Self.maxRenderedFontSize)
    }

    private var vlcAbsoluteFontSize: Int {
        Int(effectiveRenderedFontSize.rounded())
    }

    private var vlcOutlineThickness: Int {
        clampedFontWeight.vlcOutlineThickness
    }

    private var vlcShadowOpacity: Int {
        clampedFontWeight.vlcShadowOpacity
    }

    private var vlcBoldEnabled: Bool {
        clampedFontWeight.enablesVLCBold
    }

    private var displayFontScaleMultiplier: Double {
        #if canImport(UIKit)
        let native = UIScreen.main.nativeBounds
        let maxEdge = Double(max(native.width, native.height))
        switch maxEdge {
        case ..<1400:
            return 1.00   // 720p/1080p
        case ..<1900:
            return 1.15   // 1440p-ish
        case ..<2600:
            return 1.45   // 4K output on Apple TV
        default:
            return 1.60   // future/high-density outputs
        }
        #else
        return 1.0
        #endif
    }

    private var vlcFriendlyTextHex: String {
        Self.vlcHex(from: textColorHex, fallback: "0xFFFFFF")
    }

    private var vlcFriendlyBackgroundHex: String {
        Self.vlcHex(from: backgroundColorHex, fallback: "0x000000")
    }

    private static func normalizeHexColor(_ raw: String) -> String? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "0x", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        guard cleaned.count == 6,
              cleaned.range(of: "^[0-9A-F]{6}$", options: .regularExpression) != nil else {
            return nil
        }
        return "#\(cleaned)"
    }

    private static func vlcHex(from raw: String, fallback: String) -> String {
        guard let normalized = normalizeHexColor(raw) else { return fallback }
        return "0x" + normalized.dropFirst()
    }

    private static func legacyBackgroundOpacity(from raw: String) -> Double {
        switch raw {
        case "off": return 0.0
        case "medium": return 0.45
        case "high": return 0.68
        case "low": return 0.25
        default: return 0.25
        }
    }

    private static func clamp(_ value: Double, min minValue: Double, max maxValue: Double) -> Double {
        Swift.max(minValue, Swift.min(maxValue, value))
    }
}

enum ExperimentalPlaybackState: Equatable {
    case idle
    case preparingStream
    case startingRemux
    case switchingAudio
    case bufferingHLS
    case ready
    case failed(ExperimentalPlaybackErrorCode, String)
}

enum ExperimentalPlaybackErrorCode: String, Codable, Equatable {
    case streamNotReady = "EXP_STREAM_NOT_READY"
    case remuxStartFailed = "EXP_REMUX_START_FAILED"
    case hlsTimeout = "EXP_HLS_TIMEOUT"
    case avOpenFailed = "EXP_AV_OPEN_FAILED"
    case internalError = "EXP_INTERNAL"

    var displayMessage: String {
        switch self {
        case .streamNotReady:
            return "Torrent akışı hazırlanamadı."
        case .remuxStartFailed:
            return "Remux işlemi başlatılamadı."
        case .hlsTimeout:
            return "HLS segmentleri zamanında oluşmadı."
        case .avOpenFailed:
            return "AVPlayer akışı açamadı."
        case .internalError:
            return "Beklenmeyen bir hata oluştu."
        }
    }
}

struct ExperimentalPlaybackSession: Identifiable, Equatable {
    let id: String
    let hash: String
    let streamInputURL: URL
    let hlsRootURL: URL
    let hlsServerURL: URL
    let timelineAnchorSeconds: Double
    let startedAt: Date
}

struct RemoteServerConfig: Codable, Equatable {
    var host: String
    var port: Int

    static let defaults = RemoteServerConfig(host: "127.0.0.1", port: 8090)
    private static let storageKey = "remote.server.config"

    var baseURL: URL? {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "http"
        components.host = trimmedHost
        components.port = port
        return components.url
    }

    static func load(from defaults: UserDefaults = .standard) -> RemoteServerConfig {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(RemoteServerConfig.self, from: data) else {
            return .defaults
        }
        return decoded
    }

    func persist(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}

struct RemoteTrackOption: Codable, Identifiable, Equatable {
    let id: String
    let sourceStreamIndex: Int
    let name: String
    let language: String
    let codec: String
    let isDefault: Bool
    let isForced: Bool
    let ready: Bool

    private enum CodingKeys: String, CodingKey {
        case id, sourceStreamIndex, name, language, codec, isDefault, isForced, ready
    }

    init(id: String, sourceStreamIndex: Int, name: String, language: String, codec: String, isDefault: Bool, isForced: Bool, ready: Bool) {
        self.id = id
        self.sourceStreamIndex = sourceStreamIndex
        self.name = name
        self.language = language
        self.codec = codec
        self.isDefault = isDefault
        self.isForced = isForced
        self.ready = ready
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        sourceStreamIndex = try container.decodeIfPresent(Int.self, forKey: .sourceStreamIndex) ?? 0
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? id
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "und"
        codec = try container.decodeIfPresent(String.self, forKey: .codec) ?? ""
        isDefault = try container.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        isForced = try container.decodeIfPresent(Bool.self, forKey: .isForced) ?? false
        ready = try container.decodeIfPresent(Bool.self, forKey: .ready) ?? true
    }
}

struct RemoteStatsSnapshot: Codable, Equatable {
    let bytesDone: Int64
    let bytesTotal: Int64
    let downloadRateBps: Int64
    let seeders: Int
    let peers: Int

    private enum CodingKeys: String, CodingKey {
        case bytesDone, bytesTotal, downloadRateBps, seeders, peers
    }

    init(bytesDone: Int64, bytesTotal: Int64, downloadRateBps: Int64, seeders: Int, peers: Int) {
        self.bytesDone = bytesDone
        self.bytesTotal = bytesTotal
        self.downloadRateBps = downloadRateBps
        self.seeders = seeders
        self.peers = peers
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bytesDone = try container.decodeIfPresent(Int64.self, forKey: .bytesDone) ?? 0
        bytesTotal = try container.decodeIfPresent(Int64.self, forKey: .bytesTotal) ?? 0
        downloadRateBps = try container.decodeIfPresent(Int64.self, forKey: .downloadRateBps) ?? 0
        seeders = try container.decodeIfPresent(Int.self, forKey: .seeders) ?? 0
        peers = try container.decodeIfPresent(Int.self, forKey: .peers) ?? 0
    }
}

struct RemoteVideoInfo: Codable, Equatable {
    let codec: String
    let profile: String
    let pixelFormat: String
    let bitDepth: Int
    let colorPrimaries: String
    let colorTransfer: String
    let colorSpace: String
    let colorRange: String
    let masterDisplayPresent: Bool
    let contentLightLevelPresent: Bool
    let dolbyVisionProfile: String
    let dolbyVisionRpuPresent: Bool

    private enum CodingKeys: String, CodingKey {
        case codec, profile, bitDepth, colorPrimaries, colorTransfer, colorSpace, colorRange
        case pixelFormat = "pixelFormat"
        case masterDisplayPresent, contentLightLevelPresent, dolbyVisionProfile, dolbyVisionRpuPresent
    }

    init(
        codec: String = "",
        profile: String = "",
        pixelFormat: String = "",
        bitDepth: Int = 0,
        colorPrimaries: String = "",
        colorTransfer: String = "",
        colorSpace: String = "",
        colorRange: String = "",
        masterDisplayPresent: Bool = false,
        contentLightLevelPresent: Bool = false,
        dolbyVisionProfile: String = "",
        dolbyVisionRpuPresent: Bool = false
    ) {
        self.codec = codec
        self.profile = profile
        self.pixelFormat = pixelFormat
        self.bitDepth = bitDepth
        self.colorPrimaries = colorPrimaries
        self.colorTransfer = colorTransfer
        self.colorSpace = colorSpace
        self.colorRange = colorRange
        self.masterDisplayPresent = masterDisplayPresent
        self.contentLightLevelPresent = contentLightLevelPresent
        self.dolbyVisionProfile = dolbyVisionProfile
        self.dolbyVisionRpuPresent = dolbyVisionRpuPresent
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        codec = try container.decodeIfPresent(String.self, forKey: .codec) ?? ""
        profile = try container.decodeIfPresent(String.self, forKey: .profile) ?? ""
        pixelFormat = try container.decodeIfPresent(String.self, forKey: .pixelFormat) ?? ""
        bitDepth = try container.decodeIfPresent(Int.self, forKey: .bitDepth) ?? 0
        colorPrimaries = try container.decodeIfPresent(String.self, forKey: .colorPrimaries) ?? ""
        colorTransfer = try container.decodeIfPresent(String.self, forKey: .colorTransfer) ?? ""
        colorSpace = try container.decodeIfPresent(String.self, forKey: .colorSpace) ?? ""
        colorRange = try container.decodeIfPresent(String.self, forKey: .colorRange) ?? ""
        masterDisplayPresent = try container.decodeIfPresent(Bool.self, forKey: .masterDisplayPresent) ?? false
        contentLightLevelPresent = try container.decodeIfPresent(Bool.self, forKey: .contentLightLevelPresent) ?? false
        dolbyVisionProfile = try container.decodeIfPresent(String.self, forKey: .dolbyVisionProfile) ?? ""
        dolbyVisionRpuPresent = try container.decodeIfPresent(Bool.self, forKey: .dolbyVisionRpuPresent) ?? false
    }
}

struct RemoteSessionDiagnostics: Codable, Equatable {
    let dynamicRangeInput: String
    let dynamicRangeOutput: String
    let dynamicRangeDecision: String
    let dynamicRangeReason: String
    let manifestCodecs: String
    let manifestVideoRange: String
    let manifestContainer: String
    let inputVideoInfo: RemoteVideoInfo
    let outputVideoInfo: RemoteVideoInfo
    let diagnosticFlags: [String]
    let ffmpegCommandSummary: String
    let ffmpegExitCode: Int?
    let probeStage: String
    let probeMode: String
    let probeConfidence: String
    let trackInventorySource: String
    let probeExitCode: Int?
    let probeStderrTail: String
    let clientLogCount: Int
    let lastClientEventAt: String
    let warnings: [String]

    private enum CodingKeys: String, CodingKey {
        case dynamicRangeInput, dynamicRangeOutput, dynamicRangeDecision, dynamicRangeReason
        case manifestCodecs, manifestVideoRange, manifestContainer
        case inputVideoInfo, outputVideoInfo, diagnosticFlags
        case ffmpegCommandSummary, ffmpegExitCode, warnings
        case probeStage, probeMode, probeConfidence, trackInventorySource, probeExitCode, probeStderrTail
        case clientLogCount, lastClientEventAt
    }

    init(
        dynamicRangeInput: String = "unknown",
        dynamicRangeOutput: String = "unknown",
        dynamicRangeDecision: String = "unknown",
        dynamicRangeReason: String = "",
        manifestCodecs: String = "",
        manifestVideoRange: String = "",
        manifestContainer: String = "",
        inputVideoInfo: RemoteVideoInfo = RemoteVideoInfo(),
        outputVideoInfo: RemoteVideoInfo = RemoteVideoInfo(),
        diagnosticFlags: [String] = [],
        ffmpegCommandSummary: String = "",
        ffmpegExitCode: Int? = nil,
        probeStage: String = "",
        probeMode: String = "",
        probeConfidence: String = "",
        trackInventorySource: String = "",
        probeExitCode: Int? = nil,
        probeStderrTail: String = "",
        clientLogCount: Int = 0,
        lastClientEventAt: String = "",
        warnings: [String] = []
    ) {
        self.dynamicRangeInput = dynamicRangeInput
        self.dynamicRangeOutput = dynamicRangeOutput
        self.dynamicRangeDecision = dynamicRangeDecision
        self.dynamicRangeReason = dynamicRangeReason
        self.manifestCodecs = manifestCodecs
        self.manifestVideoRange = manifestVideoRange
        self.manifestContainer = manifestContainer
        self.inputVideoInfo = inputVideoInfo
        self.outputVideoInfo = outputVideoInfo
        self.diagnosticFlags = diagnosticFlags
        self.ffmpegCommandSummary = ffmpegCommandSummary
        self.ffmpegExitCode = ffmpegExitCode
        self.probeStage = probeStage
        self.probeMode = probeMode
        self.probeConfidence = probeConfidence
        self.trackInventorySource = trackInventorySource
        self.probeExitCode = probeExitCode
        self.probeStderrTail = probeStderrTail
        self.clientLogCount = clientLogCount
        self.lastClientEventAt = lastClientEventAt
        self.warnings = warnings
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        dynamicRangeInput = try container.decodeIfPresent(String.self, forKey: .dynamicRangeInput) ?? "unknown"
        dynamicRangeOutput = try container.decodeIfPresent(String.self, forKey: .dynamicRangeOutput) ?? "unknown"
        dynamicRangeDecision = try container.decodeIfPresent(String.self, forKey: .dynamicRangeDecision) ?? "unknown"
        dynamicRangeReason = try container.decodeIfPresent(String.self, forKey: .dynamicRangeReason) ?? ""
        manifestCodecs = try container.decodeIfPresent(String.self, forKey: .manifestCodecs) ?? ""
        manifestVideoRange = try container.decodeIfPresent(String.self, forKey: .manifestVideoRange) ?? ""
        manifestContainer = try container.decodeIfPresent(String.self, forKey: .manifestContainer) ?? ""
        inputVideoInfo = try container.decodeIfPresent(RemoteVideoInfo.self, forKey: .inputVideoInfo) ?? RemoteVideoInfo()
        outputVideoInfo = try container.decodeIfPresent(RemoteVideoInfo.self, forKey: .outputVideoInfo) ?? RemoteVideoInfo()
        diagnosticFlags = try container.decodeIfPresent([String].self, forKey: .diagnosticFlags) ?? []
        ffmpegCommandSummary = try container.decodeIfPresent(String.self, forKey: .ffmpegCommandSummary) ?? ""
        ffmpegExitCode = try container.decodeIfPresent(Int.self, forKey: .ffmpegExitCode)
        probeStage = try container.decodeIfPresent(String.self, forKey: .probeStage) ?? ""
        probeMode = try container.decodeIfPresent(String.self, forKey: .probeMode) ?? ""
        probeConfidence = try container.decodeIfPresent(String.self, forKey: .probeConfidence) ?? ""
        trackInventorySource = try container.decodeIfPresent(String.self, forKey: .trackInventorySource) ?? ""
        probeExitCode = try container.decodeIfPresent(Int.self, forKey: .probeExitCode)
        probeStderrTail = try container.decodeIfPresent(String.self, forKey: .probeStderrTail) ?? ""
        clientLogCount = try container.decodeIfPresent(Int.self, forKey: .clientLogCount) ?? 0
        lastClientEventAt = try container.decodeIfPresent(String.self, forKey: .lastClientEventAt) ?? ""
        warnings = try container.decodeIfPresent([String].self, forKey: .warnings) ?? []
    }
}

struct RemoteSessionSnapshot: Codable, Equatable {
    let id: String
    let state: String
    let playbackUrl: String
    let createdAt: String
    let durationHintSeconds: Double
    let sourceTitle: String
    let preferredAudioLang: String
    let preferredSubtitleLang: String
    let audioTracks: [RemoteTrackOption]
    let subtitleTracks: [RemoteTrackOption]
    let selectedAudioTrack: String
    let selectedSubtitleTrack: String
    let subtitleDelayMs: Int
    let positionSeconds: Double
    let timelineAnchorSeconds: Double
    let pendingSeekSeconds: Double
    let appliedSeekSeconds: Double
    let seekState: String
    let seekGeneration: Int
    let seekQueueDepth: Int
    let seekDroppedCount: Int
    let dynamicRangeActive: String
    let dynamicRangeAttempt: String
    let dynamicRangeInput: String
    let dynamicRangeOutput: String
    let dynamicRangeDecision: String
    let dynamicRangeReason: String
    let manifestCodecs: String
    let manifestVideoRange: String
    let manifestContainer: String
    let inputVideoInfo: RemoteVideoInfo
    let outputVideoInfo: RemoteVideoInfo
    let diagnosticFlags: [String]
    let ffmpegCommandSummary: String
    let ffmpegExitCode: Int?
    let probeStage: String
    let probeMode: String
    let probeConfidence: String
    let trackInventorySource: String
    let probeExitCode: Int?
    let probeStderrTail: String
    let clientLogCount: Int
    let lastClientEventAt: String
    let warnings: [String]
    let trackInventoryReady: Bool
    let activeSubtitleUrl: String
    let stats: RemoteStatsSnapshot
    let lastError: String?

    private enum CodingKeys: String, CodingKey {
        case id, state, playbackUrl, createdAt, durationHintSeconds, sourceTitle, preferredAudioLang, preferredSubtitleLang
        case audioTracks, subtitleTracks, selectedAudioTrack, selectedSubtitleTrack
        case subtitleDelayMs, positionSeconds, timelineAnchorSeconds, pendingSeekSeconds, appliedSeekSeconds, seekState, seekGeneration, seekQueueDepth, seekDroppedCount, dynamicRangeActive, dynamicRangeAttempt
        case dynamicRangeInput, dynamicRangeOutput, dynamicRangeDecision, dynamicRangeReason
        case manifestCodecs, manifestVideoRange, manifestContainer
        case inputVideoInfo, outputVideoInfo, diagnosticFlags, ffmpegCommandSummary, ffmpegExitCode
        case probeStage, probeMode, probeConfidence, trackInventorySource, probeExitCode, probeStderrTail
        case clientLogCount, lastClientEventAt
        case warnings
        case trackInventoryReady, activeSubtitleUrl, stats, lastError
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        state = try container.decodeIfPresent(String.self, forKey: .state) ?? "starting"
        playbackUrl = try container.decodeIfPresent(String.self, forKey: .playbackUrl) ?? ""
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        durationHintSeconds = try container.decodeIfPresent(Double.self, forKey: .durationHintSeconds) ?? 0
        sourceTitle = try container.decodeIfPresent(String.self, forKey: .sourceTitle) ?? ""
        preferredAudioLang = try container.decodeIfPresent(String.self, forKey: .preferredAudioLang) ?? ""
        preferredSubtitleLang = try container.decodeIfPresent(String.self, forKey: .preferredSubtitleLang) ?? ""
        audioTracks = try container.decodeIfPresent([RemoteTrackOption].self, forKey: .audioTracks) ?? []
        subtitleTracks = try container.decodeIfPresent([RemoteTrackOption].self, forKey: .subtitleTracks) ?? []
        selectedAudioTrack = try container.decodeIfPresent(String.self, forKey: .selectedAudioTrack) ?? ""
        selectedSubtitleTrack = try container.decodeIfPresent(String.self, forKey: .selectedSubtitleTrack) ?? "off"
        subtitleDelayMs = try container.decodeIfPresent(Int.self, forKey: .subtitleDelayMs) ?? 0
        positionSeconds = try container.decodeIfPresent(Double.self, forKey: .positionSeconds) ?? 0
        timelineAnchorSeconds = try container.decodeIfPresent(Double.self, forKey: .timelineAnchorSeconds) ?? 0
        pendingSeekSeconds = try container.decodeIfPresent(Double.self, forKey: .pendingSeekSeconds) ?? 0
        appliedSeekSeconds = try container.decodeIfPresent(Double.self, forKey: .appliedSeekSeconds) ?? 0
        seekState = try container.decodeIfPresent(String.self, forKey: .seekState) ?? "idle"
        seekGeneration = try container.decodeIfPresent(Int.self, forKey: .seekGeneration) ?? 0
        seekQueueDepth = try container.decodeIfPresent(Int.self, forKey: .seekQueueDepth) ?? 0
        seekDroppedCount = try container.decodeIfPresent(Int.self, forKey: .seekDroppedCount) ?? 0
        dynamicRangeActive = try container.decodeIfPresent(String.self, forKey: .dynamicRangeActive) ?? "SDR"
        dynamicRangeAttempt = try container.decodeIfPresent(String.self, forKey: .dynamicRangeAttempt) ?? "copy"
        dynamicRangeInput = try container.decodeIfPresent(String.self, forKey: .dynamicRangeInput) ?? "unknown"
        dynamicRangeOutput = try container.decodeIfPresent(String.self, forKey: .dynamicRangeOutput) ?? dynamicRangeActive
        dynamicRangeDecision = try container.decodeIfPresent(String.self, forKey: .dynamicRangeDecision) ?? dynamicRangeAttempt
        dynamicRangeReason = try container.decodeIfPresent(String.self, forKey: .dynamicRangeReason) ?? ""
        manifestCodecs = try container.decodeIfPresent(String.self, forKey: .manifestCodecs) ?? ""
        manifestVideoRange = try container.decodeIfPresent(String.self, forKey: .manifestVideoRange) ?? ""
        manifestContainer = try container.decodeIfPresent(String.self, forKey: .manifestContainer) ?? ""
        inputVideoInfo = try container.decodeIfPresent(RemoteVideoInfo.self, forKey: .inputVideoInfo) ?? RemoteVideoInfo()
        outputVideoInfo = try container.decodeIfPresent(RemoteVideoInfo.self, forKey: .outputVideoInfo) ?? RemoteVideoInfo()
        diagnosticFlags = try container.decodeIfPresent([String].self, forKey: .diagnosticFlags) ?? []
        ffmpegCommandSummary = try container.decodeIfPresent(String.self, forKey: .ffmpegCommandSummary) ?? ""
        ffmpegExitCode = try container.decodeIfPresent(Int.self, forKey: .ffmpegExitCode)
        probeStage = try container.decodeIfPresent(String.self, forKey: .probeStage) ?? ""
        probeMode = try container.decodeIfPresent(String.self, forKey: .probeMode) ?? ""
        probeConfidence = try container.decodeIfPresent(String.self, forKey: .probeConfidence) ?? ""
        trackInventorySource = try container.decodeIfPresent(String.self, forKey: .trackInventorySource) ?? ""
        probeExitCode = try container.decodeIfPresent(Int.self, forKey: .probeExitCode)
        probeStderrTail = try container.decodeIfPresent(String.self, forKey: .probeStderrTail) ?? ""
        clientLogCount = try container.decodeIfPresent(Int.self, forKey: .clientLogCount) ?? 0
        lastClientEventAt = try container.decodeIfPresent(String.self, forKey: .lastClientEventAt) ?? ""
        warnings = try container.decodeIfPresent([String].self, forKey: .warnings) ?? []
        trackInventoryReady = try container.decodeIfPresent(Bool.self, forKey: .trackInventoryReady) ?? false
        activeSubtitleUrl = try container.decodeIfPresent(String.self, forKey: .activeSubtitleUrl) ?? ""
        stats = try container.decodeIfPresent(RemoteStatsSnapshot.self, forKey: .stats) ?? RemoteStatsSnapshot(bytesDone: 0, bytesTotal: 0, downloadRateBps: 0, seeders: 0, peers: 0)
        lastError = try container.decodeIfPresent(String.self, forKey: .lastError)
    }
}
