import Foundation

class TorrentioService {
    static let shared = TorrentioService()
    
    // Ana public Torrentio sunucusu. İleride ayar ekranından değiştirilebilir yapılabilir.
    private let baseURL = "https://torrentio.strem.fun/stream"
    
    func fetchStreams(forImdbId imdbId: String, type: MediaType, season: Int? = nil, episode: Int? = nil) async throws -> [TorrentSource] {
        var urlStr = ""
        
        if type == .movie {
            // Film formatı: /stream/movie/tt1234567.json
            urlStr = "\(baseURL)/movie/\(imdbId).json"
        } else {
            // Dizi formatı: /stream/series/tt1234567:1:1.json (IMDB_ID:SEZON:BÖLÜM)
            guard let s = season, let e = episode else { 
                AppLogger.warn("Dizi dizinleri icin Sezon ve Bolum numarasi sarttir.")
                return [] 
            }
            urlStr = "\(baseURL)/series/\(imdbId):\(s):\(e).json"
        }
        
        guard let url = URL(string: urlStr) else { throw URLError(.badURL) }
        
        // Timeout süresini biraz uzatalım çünkü Torrentio bazen geç yanıt verebilir
        var request = URLRequest(url: url)
        request.timeoutInterval = 15.0 
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            AppLogger.warn("Torrentio hatasi: sunucu yanit vermedi veya ID bulunamadi.")
            return []
        }
        
        let decoder = JSONDecoder()
        do {
            let streamResponse = try decoder.decode(StreamResponse.self, from: data)
            return streamResponse.streams
        } catch {
            AppLogger.error("Torrentio JSON cozumlenemedi: \(error.localizedDescription)")
            return []
        }
    }
}
