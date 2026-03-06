import Foundation

struct VLCDiskBudgetPolicy {
    let maxCacheBytes: Int64
    let cleanupHighWatermarkBytes: Int64
    let cleanupLowWatermarkBytes: Int64
    let sessionTTL: TimeInterval
    let cleanupInterval: TimeInterval
    let recentGrace: TimeInterval

    static let homeTV = VLCDiskBudgetPolicy(
        maxCacheBytes: 12 * 1024 * 1024 * 1024,
        cleanupHighWatermarkBytes: 12 * 1024 * 1024 * 1024,
        cleanupLowWatermarkBytes: 9 * 1024 * 1024 * 1024,
        sessionTTL: 30 * 60,
        cleanupInterval: 8 * 60,
        recentGrace: 10 * 60
    )
}

final class VLCDiskBudgetManager {
    private struct CacheEntry {
        let url: URL
        let bytes: Int64
        let modifiedAt: Date
    }

    private static let queue = DispatchQueue(label: "AppleTVTorrent.VLCDiskBudget", qos: .utility)
    private static let stampFileName = ".cleanup-stamp"

    let policy: VLCDiskBudgetPolicy

    init(policy: VLCDiskBudgetPolicy) {
        self.policy = policy
    }

    func scheduleCleanup(directoryURL: URL, force: Bool = false) {
        let policy = self.policy
        Self.queue.async {
            performCleanup(directoryURL: directoryURL, policy: policy, force: force)
        }
    }

    private static func performCleanup(directoryURL: URL, policy: VLCDiskBudgetPolicy, force: Bool) {
        let fm = FileManager.default
        let stampURL = directoryURL.appendingPathComponent(stampFileName)
        let now = Date()

        guard shouldRunCleanup(stampURL: stampURL, policy: policy, now: now, force: force) else { return }

        guard let urls = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsSubdirectoryDescendants]
        ) else {
            return
        }

        var entries: [CacheEntry] = []
        var totalBytes: Int64 = 0

        for url in urls {
            if url.lastPathComponent == stampFileName || url.lastPathComponent == "vlc-session-registry.json" { continue }
            let bytes = recursiveSize(of: url, fileManager: fm)
            guard bytes > 0 else { continue }
            let modifiedAt = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            entries.append(CacheEntry(url: url, bytes: bytes, modifiedAt: modifiedAt))
            totalBytes += bytes
        }

        let staleCutoff = now.addingTimeInterval(-policy.sessionTTL)
        var retained: [CacheEntry] = []
        for entry in entries {
            if entry.modifiedAt < staleCutoff {
                if remove(entry.url, fm: fm) {
                    totalBytes -= entry.bytes
                    continue
                }
            }
            retained.append(entry)
        }

        if totalBytes > policy.cleanupHighWatermarkBytes {
            let recentCutoff = now.addingTimeInterval(-policy.recentGrace)
            let oldestFirst = retained.sorted { $0.modifiedAt < $1.modifiedAt }
            for entry in oldestFirst where totalBytes > policy.cleanupLowWatermarkBytes {
                if entry.modifiedAt >= recentCutoff { continue }
                if remove(entry.url, fm: fm) {
                    totalBytes -= entry.bytes
                }
            }
        }

        persistCleanupStamp(stampURL: stampURL, now: now)
    }

    private static func shouldRunCleanup(stampURL: URL, policy: VLCDiskBudgetPolicy, now: Date, force: Bool) -> Bool {
        if force { return true }
        guard let data = try? Data(contentsOf: stampURL),
              let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let last = TimeInterval(raw) else {
            return true
        }
        return now.timeIntervalSince1970 - last >= policy.cleanupInterval
    }

    private static func persistCleanupStamp(stampURL: URL, now: Date) {
        let raw = "\(now.timeIntervalSince1970)"
        try? raw.data(using: .utf8)?.write(to: stampURL, options: .atomic)
    }

    private static func remove(_ url: URL, fm: FileManager) -> Bool {
        do {
            try fm.removeItem(at: url)
            return true
        } catch {
            AppLogger.warn("Disk cleanup remove failed for \(url.lastPathComponent): \(error.localizedDescription)")
            return false
        }
    }

    private static func recursiveSize(of url: URL, fileManager: FileManager) -> Int64 {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }

        if !isDir.boolValue {
            return fileSize(of: url)
        }

        var total: Int64 = 0
        if let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey],
            options: [.skipsPackageDescendants]
        ) {
            for case let child as URL in enumerator {
                let isDirectory = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if !isDirectory {
                    total += fileSize(of: child)
                }
            }
        }
        return total
    }

    private static func fileSize(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey])
        if let v = values?.totalFileAllocatedSize { return Int64(v) }
        if let v = values?.fileAllocatedSize { return Int64(v) }
        if let v = values?.fileSize { return Int64(v) }
        return 0
    }
}
