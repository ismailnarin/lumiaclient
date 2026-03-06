import Foundation

struct RemoteAPIError: Error, LocalizedError {
    let code: String
    let message: String

    var errorDescription: String? {
        "\(code): \(message)"
    }
}

struct RemoteEventEnvelope: Decodable {
    let type: String
    let data: [String: JSONValue]
}

struct JSONErrorEnvelope: Decodable {
    struct Body: Decodable {
        let code: String
        let message: String
    }
    let error: Body
}

enum JSONValue: Decodable {
    case string(String)
    case int(Int)
    case int64(Int64)
    case double(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .int64(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.typeMismatch(JSONValue.self, DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unsupported JSON value"))
        }
    }

    var stringValue: String? {
        switch self {
        case .string(let v): return v
        default: return nil
        }
    }

    var intValue: Int? {
        switch self {
        case .int(let v): return v
        case .int64(let v): return Int(v)
        case .double(let v): return Int(v)
        default: return nil
        }
    }

    var int64Value: Int64? {
        switch self {
        case .int(let v): return Int64(v)
        case .int64(let v): return v
        case .double(let v): return Int64(v)
        default: return nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v): return Double(v)
        case .int64(let v): return Double(v)
        default: return nil
        }
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let v) = self { return v }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let v) = self { return v }
        return nil
    }
}

struct RemoteSessionCreateResponse: Decodable {
    let sessionId: String
    let state: String
    let playbackUrl: String
}

struct RemoteClientLogEntry: Codable {
    let ts: String
    let category: String
    let event: String
    let payload: [String: String]
}

struct RemoteClientLogBatchPayload: Codable {
    let clientBuild: String
    let device: String
    let osVersion: String
    let seekGeneration: Int
    let entries: [RemoteClientLogEntry]
}

final class RemoteServerClient {
    enum Endpoint {
        case health
        case sessions
        case session(String)
        case diagnostics(String)
        case audio(String)
        case subtitle(String)
        case subtitleDelay(String)
        case subtitleUpload(String)
        case seek(String)
        case firstFrame(String)
        case clientLog(String)

        var path: String {
            switch self {
            case .health:
                return "v1/health"
            case .sessions:
                return "v1/sessions"
            case .session(let id):
                return "v1/sessions/\(id)"
            case .diagnostics(let id):
                return "v1/sessions/\(id)/diagnostics"
            case .audio(let id):
                return "v1/sessions/\(id)/audio"
            case .subtitle(let id):
                return "v1/sessions/\(id)/subtitle"
            case .subtitleDelay(let id):
                return "v1/sessions/\(id)/subtitle/delay"
            case .subtitleUpload(let id):
                return "v1/sessions/\(id)/subtitle/upload"
            case .seek(let id):
                return "v1/sessions/\(id)/seek"
            case .firstFrame(let id):
                return "v1/sessions/\(id)/playback/first-frame"
            case .clientLog(let id):
                return "v1/sessions/\(id)/client-log"
            }
        }
    }

    struct WebSocketStream {
        let task: URLSessionWebSocketTask
    }

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func createSession(baseURL: URL, magnetURI: String, sourceTitle: String, preferredAudioLang: String, preferredSubtitleLang: String, clientInstanceId: String) async throws -> RemoteSessionCreateResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent(Endpoint.sessions.path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "magnetUri": magnetURI,
            "sourceTitle": sourceTitle,
            "preferredAudioLang": preferredAudioLang,
            "preferredSubtitleLang": preferredSubtitleLang,
            "clientInstanceId": clientInstanceId
        ])

        let (data, response) = try await session.data(for: request)
        try validateResponse(data: data, response: response)
        return try JSONDecoder().decode(RemoteSessionCreateResponse.self, from: data)
    }

    func fetchSession(baseURL: URL, sessionID: String) async throws -> RemoteSessionSnapshot {
        var request = URLRequest(url: baseURL.appendingPathComponent(Endpoint.session(sessionID).path))
        request.httpMethod = "GET"
        let (data, response) = try await session.data(for: request)
        try validateResponse(data: data, response: response)
        return try JSONDecoder().decode(RemoteSessionSnapshot.self, from: data)
    }

    func fetchDiagnostics(baseURL: URL, sessionID: String) async throws -> RemoteSessionDiagnostics {
        var request = URLRequest(url: baseURL.appendingPathComponent(Endpoint.diagnostics(sessionID).path))
        request.httpMethod = "GET"
        let (data, response) = try await session.data(for: request)
        try validateResponse(data: data, response: response)
        return try JSONDecoder().decode(RemoteSessionDiagnostics.self, from: data)
    }

    func deleteSession(baseURL: URL, sessionID: String) async {
        var request = URLRequest(url: baseURL.appendingPathComponent(Endpoint.session(sessionID).path))
        request.httpMethod = "DELETE"
        _ = try? await session.data(for: request)
    }

    func setAudioTrack(baseURL: URL, sessionID: String, trackID: String, resumeSeconds: Double? = nil) async throws {
        var payload: [String: Any] = ["trackId": trackID]
        if let resumeSeconds {
            payload["seconds"] = max(0, resumeSeconds)
        }
        try await sendJSONVoid(baseURL: baseURL, endpoint: .audio(sessionID), body: payload, method: "PUT")
    }

    func setSubtitleTrack(baseURL: URL, sessionID: String, trackID: String, resumeSeconds: Double? = nil) async throws {
        var payload: [String: Any] = ["trackId": trackID]
        if let resumeSeconds {
            payload["seconds"] = max(0, resumeSeconds)
        }
        try await sendJSONVoid(baseURL: baseURL, endpoint: .subtitle(sessionID), body: payload, method: "PUT")
    }

    func setSubtitleDelay(baseURL: URL, sessionID: String, milliseconds: Int) async throws {
        try await sendJSONVoid(baseURL: baseURL, endpoint: .subtitleDelay(sessionID), body: ["milliseconds": milliseconds], method: "PUT")
    }

    func seek(baseURL: URL, sessionID: String, seconds: Double, reason: String = "timeline_commit") async throws {
        try await sendJSONVoid(
            baseURL: baseURL,
            endpoint: .seek(sessionID),
            body: ["seconds": seconds, "reason": reason],
            method: "POST"
        )
    }

    func sendFirstFrameAck(baseURL: URL, sessionID: String, generation: Int) async throws {
        try await sendJSONVoid(
            baseURL: baseURL,
            endpoint: .firstFrame(sessionID),
            body: ["generation": generation],
            method: "POST"
        )
    }

    func sendClientLogs(baseURL: URL, sessionID: String, payload: RemoteClientLogBatchPayload) async throws {
        let encoder = JSONEncoder()
        var request = URLRequest(url: baseURL.appendingPathComponent(Endpoint.clientLog(sessionID).path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(payload)
        let (data, response) = try await session.data(for: request)
        try validateResponse(data: data, response: response)
    }

    func uploadSubtitle(baseURL: URL, sessionID: String, fileURL: URL) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent(Endpoint.subtitleUpload(sessionID).path))
        request.httpMethod = "POST"

        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let fileData = try Data(contentsOf: fileURL)
        let filename = fileURL.lastPathComponent
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        try validateResponse(data: data, response: response)
    }

    func connectEvents(baseURL: URL, sessionID: String) -> WebSocketStream {
        let wsURL = baseURL
            .appendingPathComponent("v1/sessions/\(sessionID)/events")
            .absoluteString
            .replacingOccurrences(of: "http://", with: "ws://")
            .replacingOccurrences(of: "https://", with: "wss://")
        let task = session.webSocketTask(with: URL(string: wsURL)!)
        task.resume()
        return WebSocketStream(task: task)
    }

    func closeEvents(stream: WebSocketStream?) {
        guard let stream else { return }
        stream.task.cancel(with: .goingAway, reason: nil)
    }

    func receiveEvent(stream: WebSocketStream) async throws -> RemoteEventEnvelope {
        let message = try await stream.task.receive()
        switch message {
        case .data(let data):
            return try JSONDecoder().decode(RemoteEventEnvelope.self, from: data)
        case .string(let text):
            guard let data = text.data(using: .utf8) else {
                throw RemoteAPIError(code: "invalid_ws_payload", message: "WebSocket payload is not UTF-8")
            }
            return try JSONDecoder().decode(RemoteEventEnvelope.self, from: data)
        @unknown default:
            throw RemoteAPIError(code: "unknown_ws_message", message: "Unknown WebSocket message type")
        }
    }

    private func sendJSONVoid(baseURL: URL, endpoint: Endpoint, body: [String: Any], method: String) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent(endpoint.path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        try validateResponse(data: data, response: response)
    }

    private func validateResponse(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw RemoteAPIError(code: "invalid_response", message: "Server response is not HTTP")
        }
        guard (200..<300).contains(http.statusCode) else {
            if let envelope = try? JSONDecoder().decode(JSONErrorEnvelope.self, from: data) {
                throw RemoteAPIError(code: envelope.error.code, message: envelope.error.message)
            }
            let text = String(data: data, encoding: .utf8) ?? "Unknown server error"
            throw RemoteAPIError(code: "http_\(http.statusCode)", message: text)
        }
    }
}
