import Foundation

// MARK: - Models

struct SubtitleResult: Identifiable {
    let id: Int        // file_id for download
    let title: String
    let language: String
    let downloadCount: Int
    let releaseName: String
}

// MARK: - Service

class OpenSubtitlesService {
    static let shared = OpenSubtitlesService()

    private let apiKey = "iu5zydXhFC9ZmYx9V6GlxQ7eNx1CXjfp"
    private let baseURL = "https://api.opensubtitles.com/api/v1"

    private var token: String? // JWT from login (optional for anonymous use)

    // MARK: Search

    /// Search subtitles by query string (movie/show title).
    /// - Parameters:
    ///   - query: The title to search for.
    ///   - language: ISO 639-1/2 language code, e.g. "tr", "en". Empty = all.
    func search(query: String, language: String = "") async throws -> [SubtitleResult] {
        var components = URLComponents(string: "\(baseURL)/subtitles")!
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "query", value: query)
        ]
        if !language.isEmpty {
            queryItems.append(URLQueryItem(name: "languages", value: language))
        }
        components.queryItems = queryItems

        var request = URLRequest(url: components.url!)
        request.setValue(apiKey, forHTTPHeaderField: "Api-Key")
        request.setValue("AppleTVTorrent/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SubtitleError.searchFailed
        }

        let decoded = try JSONDecoder().decode(SearchResponse.self, from: data)
        return decoded.data.compactMap { item in
            guard let attrs = item.attributes,
                  let files = attrs.files, let firstFile = files.first,
                  let fileId = firstFile.fileId else { return nil }
            return SubtitleResult(
                id: fileId,
                title: attrs.featureDetails?.title ?? attrs.release ?? query,
                language: attrs.language ?? "?",
                downloadCount: attrs.downloadCount ?? 0,
                releaseName: attrs.release ?? ""
            )
        }
    }

    // MARK: Download

    /// Download a subtitle file to the caches directory and return its local URL.
    func download(fileId: Int) async throws -> URL {
        // Step 1: Get download link
        let dlURL = URL(string: "\(baseURL)/download")!
        var dlRequest = URLRequest(url: dlURL)
        dlRequest.httpMethod = "POST"
        dlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        dlRequest.setValue(apiKey, forHTTPHeaderField: "Api-Key")
        dlRequest.setValue("AppleTVTorrent/1.0", forHTTPHeaderField: "User-Agent")
        dlRequest.httpBody = try JSONEncoder().encode(["file_id": fileId])

        let (dlData, dlResponse) = try await URLSession.shared.data(for: dlRequest)
        guard let dlHttp = dlResponse as? HTTPURLResponse, dlHttp.statusCode == 200 else {
            throw SubtitleError.downloadFailed
        }

        let linkResponse = try JSONDecoder().decode(DownloadLinkResponse.self, from: dlData)
        guard let link = linkResponse.link, let fileURL = URL(string: link) else {
            throw SubtitleError.downloadFailed
        }

        // Step 2: Download the actual .srt file
        let (tempURL, _) = try await URLSession.shared.download(from: fileURL)

        let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let destURL = cacheDir.appendingPathComponent("subtitle_\(fileId).srt")
        try? FileManager.default.removeItem(at: destURL)
        try FileManager.default.moveItem(at: tempURL, to: destURL)

        return destURL
    }
}

// MARK: - Errors

enum SubtitleError: LocalizedError {
    case searchFailed, downloadFailed
    var errorDescription: String? {
        switch self {
        case .searchFailed: return "Altyazı araması başarısız oldu."
        case .downloadFailed: return "Altyazı indirilemedi."
        }
    }
}

// MARK: - Codable Response Models

private struct SearchResponse: Codable {
    let data: [SubtitleItem]
}

private struct SubtitleItem: Codable {
    let attributes: SubtitleAttributes?
}

private struct SubtitleAttributes: Codable {
    let language: String?
    let downloadCount: Int?
    let release: String?
    let files: [SubtitleFile]?
    let featureDetails: FeatureDetails?

    enum CodingKeys: String, CodingKey {
        case language
        case downloadCount = "download_count"
        case release
        case files
        case featureDetails = "feature_details"
    }
}

private struct SubtitleFile: Codable {
    let fileId: Int?
    enum CodingKeys: String, CodingKey {
        case fileId = "file_id"
    }
}

private struct FeatureDetails: Codable {
    let title: String?
}

private struct DownloadLinkResponse: Codable {
    let link: String?
}
