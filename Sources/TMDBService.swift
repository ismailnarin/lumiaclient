import Foundation

enum MediaType {
    case movie
    case tv
}

class TMDBService {
    static let shared = TMDBService()
    
    // The user will need to provide their own TMDB API Key.
    // TMDB API v3 Key
    var apiKey = "e9f6ad70ec421a8c7101682e24b4ca5e" 
    private let baseURL = "https://api.tmdb.org/3"

    enum StreamingPlatform: Int, CaseIterable {
        case netflix = 8
        case primeVideo = 9
        case disneyPlus = 337
        case appleTVPlus = 350

        var title: String {
            switch self {
            case .netflix: return "Netflix"
            case .primeVideo: return "Prime Video"
            case .disneyPlus: return "Disney+"
            case .appleTVPlus: return "Apple TV+"
            }
        }
    }
    
    func fetchTrendingMovies() async throws -> [MediaItem] {
        guard let url = URL(string: "\(baseURL)/trending/movie/week?api_key=\(apiKey)&language=tr-TR") else { throw URLError(.badURL) }
        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(TMDBResponse.self, from: data)
        return response.results
    }
    
    func fetchTrendingTVShows() async throws -> [MediaItem] {
        guard let url = URL(string: "\(baseURL)/trending/tv/week?api_key=\(apiKey)&language=tr-TR") else { throw URLError(.badURL) }
        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(TMDBResponse.self, from: data)
        return response.results
    }
    
    func search(query: String) async throws -> [MediaItem] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        guard let url = URL(string: "\(baseURL)/search/multi?api_key=\(apiKey)&query=\(encodedQuery)&language=tr-TR") else { throw URLError(.badURL) }
        
        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(TMDBResponse.self, from: data)
        // Sadece Dizi veya Film olanları döndür (Kişileri hariç tut)
        return response.results.filter { $0.title != nil || $0.name != nil }
    }
    
    func fetchTVShowDetails(tmdbId: Int) async throws -> TVShowDetails {
        guard let url = URL(string: "\(baseURL)/tv/\(tmdbId)?api_key=\(apiKey)&language=tr-TR") else { throw URLError(.badURL) }
        
        let (data, _) = try await URLSession.shared.data(from: url)
        return try JSONDecoder().decode(TVShowDetails.self, from: data)
    }

    func fetchTVSeasonDetails(tmdbId: Int, seasonNumber: Int) async throws -> TVSeasonDetails {
        guard let url = URL(string: "\(baseURL)/tv/\(tmdbId)/season/\(seasonNumber)?api_key=\(apiKey)&language=tr-TR") else {
            throw URLError(.badURL)
        }
        let (data, _) = try await URLSession.shared.data(from: url)
        return try JSONDecoder().decode(TVSeasonDetails.self, from: data)
    }

    func discoverMovies(providerId: Int? = nil, genreId: Int? = nil, page: Int = 1) async throws -> [MediaItem] {
        var components = URLComponents(string: "\(baseURL)/discover/movie")!
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "language", value: "tr-TR"),
            URLQueryItem(name: "sort_by", value: "popularity.desc"),
            URLQueryItem(name: "watch_region", value: "US"),
            URLQueryItem(name: "with_watch_monetization_types", value: "flatrate"),
            URLQueryItem(name: "page", value: String(page))
        ]

        if let providerId {
            queryItems.append(URLQueryItem(name: "with_watch_providers", value: String(providerId)))
        }
        if let genreId {
            queryItems.append(URLQueryItem(name: "with_genres", value: String(genreId)))
        }

        components.queryItems = queryItems
        guard let url = components.url else { throw URLError(.badURL) }

        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(TMDBResponse.self, from: data)
        return response.results
    }

    func discoverTV(providerId: Int? = nil, genreId: Int? = nil, page: Int = 1) async throws -> [MediaItem] {
        var components = URLComponents(string: "\(baseURL)/discover/tv")!
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "language", value: "tr-TR"),
            URLQueryItem(name: "sort_by", value: "popularity.desc"),
            URLQueryItem(name: "watch_region", value: "US"),
            URLQueryItem(name: "with_watch_monetization_types", value: "flatrate"),
            URLQueryItem(name: "page", value: String(page))
        ]

        if let providerId {
            queryItems.append(URLQueryItem(name: "with_watch_providers", value: String(providerId)))
        }
        if let genreId {
            queryItems.append(URLQueryItem(name: "with_genres", value: String(genreId)))
        }

        components.queryItems = queryItems
        guard let url = components.url else { throw URLError(.badURL) }

        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(TMDBResponse.self, from: data)
        return response.results
    }
    
    func getIMDBId(for tmdbId: Int, type: MediaType) async throws -> String? {
        let typeStr = type == .movie ? "movie" : "tv"
        guard let url = URL(string: "\(baseURL)/\(typeStr)/\(tmdbId)/external_ids?api_key=\(apiKey)") else { throw URLError(.badURL) }
        
        let (data, _) = try await URLSession.shared.data(from: url)
        let decoder = JSONDecoder()
        
        // ExternalIDs modelimiz Models.swift içerisinde
        let ids = try decoder.decode(ExternalIDs.self, from: data)
        return ids.imdbId
    }
}
