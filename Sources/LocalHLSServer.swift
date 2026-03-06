import Foundation

struct PlaylistInfo {
    let playlistURL: URL
    let createdAt: Date
    let port: UInt16
}

final class LocalHLSServer {
    private(set) var baseURL: URL?
    private var rootDirectories: [String: URL] = [:]

    func start(rootDirectory: URL, sessionId: String, preferredPort: UInt16 = 19080) throws -> PlaylistInfo {
        rootDirectories[sessionId] = rootDirectory
        guard let base = stubBaseURL(for: preferredPort) else {
            throw NSError(
                domain: "LocalHLSServer",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "HLS localhost URL oluşturulamadı."]
            )
        }
        baseURL = base

        return PlaylistInfo(
            playlistURL: base
                .appendingPathComponent(sessionId)
                .appendingPathComponent("index.m3u8"),
            createdAt: Date(),
            port: UInt16(base.port ?? Int(preferredPort))
        )
    }

    func unregisterSession(_ sessionId: String) {
        rootDirectories.removeValue(forKey: sessionId)
    }

    func stop() {
        baseURL = nil
        rootDirectories.removeAll()
    }

    private func stubBaseURL(for preferredPort: UInt16) -> URL? {
        URL(string: "http://127.0.0.1:\(preferredPort)")
    }
}
