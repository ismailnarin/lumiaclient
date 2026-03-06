import Foundation

final class VLCSessionRegistry {
    struct SessionRecord: Codable {
        var hash: String
        var startedAt: Date
        var lastSeenAt: Date
        var isActive: Bool
    }

    private let registryURL: URL
    private var records: [String: SessionRecord] = [:]

    init(directoryURL: URL) {
        registryURL = directoryURL.appendingPathComponent("vlc-session-registry.json")
        load()
    }

    func touchActive(hash: String, now: Date = Date()) {
        let existing = records[hash]
        records[hash] = SessionRecord(
            hash: hash,
            startedAt: existing?.startedAt ?? now,
            lastSeenAt: now,
            isActive: true
        )
        save()
    }

    func markInactive(hash: String, now: Date = Date()) {
        guard var record = records[hash] else { return }
        record.lastSeenAt = now
        record.isActive = false
        records[hash] = record
        save()
    }

    func activeHashes() -> Set<String> {
        Set(records.values.filter { $0.isActive }.map(\.hash))
    }

    func markAllInactive(now: Date = Date()) {
        guard !records.isEmpty else { return }
        for (key, var value) in records {
            value.lastSeenAt = now
            value.isActive = false
            records[key] = value
        }
        save()
    }

    func purgeExpired(ttl: TimeInterval, now: Date = Date()) {
        guard ttl > 0 else { return }
        records = records.filter { _, record in
            record.isActive || now.timeIntervalSince(record.lastSeenAt) <= ttl
        }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: registryURL) else { return }
        if let decoded = try? JSONDecoder().decode([String: SessionRecord].self, from: data) {
            records = decoded
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: registryURL, options: .atomic)
    }
}
