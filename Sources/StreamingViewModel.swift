import Foundation
import Combine

enum PlaybackPreparationStage: Equatable {
    case engineStarting
    case probing
    case streamReady
    case waitingFirstFrame
    case readyForPlayback
}

enum TorrentPerformanceProfile: Int64 {
    case startupHigh = 0
    case steadyPlayback = 1
    case switchingAudioOrSeek = 2
}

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

    func markAllInactive(now: Date = Date()) {
        for (key, var value) in records {
            value.lastSeenAt = now
            value.isActive = false
            records[key] = value
        }
        save()
    }

    func purgeExpired(ttl: TimeInterval, now: Date = Date()) {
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

final class VLCDiskBudgetManager {
    private struct CacheEntry {
        let url: URL
        let bytes: Int64
        let modifiedAt: Date
    }

    private static let queue = DispatchQueue(label: "AppleTVTorrent.VLCDiskBudget", qos: .utility)
    let policy: VLCDiskBudgetPolicy

    init(policy: VLCDiskBudgetPolicy) {
        self.policy = policy
    }

    func scheduleCleanup(directoryURL: URL, force: Bool = false) {
        let policy = self.policy
        Self.queue.async {
            Self.performCleanup(directoryURL: directoryURL, policy: policy, force: force)
        }
    }

    private static func performCleanup(directoryURL: URL, policy: VLCDiskBudgetPolicy, force: Bool) {
        let fm = FileManager.default
        let stampURL = directoryURL.appendingPathComponent(".cleanup-stamp")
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
            if url.lastPathComponent == ".cleanup-stamp" || url.lastPathComponent == "vlc-session-registry.json" { continue }
            let bytes = recursiveSize(of: url, fileManager: fm)
            guard bytes > 0 else { continue }
            let modifiedAt = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            entries.append(CacheEntry(url: url, bytes: bytes, modifiedAt: modifiedAt))
            totalBytes += bytes
        }

        let staleCutoff = now.addingTimeInterval(-policy.sessionTTL)
        var retained: [CacheEntry] = []
        for entry in entries {
            if entry.modifiedAt < staleCutoff, remove(entry.url, fm: fm) {
                totalBytes -= entry.bytes
            } else {
                retained.append(entry)
            }
        }

        if totalBytes > policy.cleanupHighWatermarkBytes {
            let recentCutoff = now.addingTimeInterval(-policy.recentGrace)
            for entry in retained.sorted(by: { $0.modifiedAt < $1.modifiedAt }) where totalBytes > policy.cleanupLowWatermarkBytes {
                if entry.modifiedAt >= recentCutoff { continue }
                if remove(entry.url, fm: fm) {
                    totalBytes -= entry.bytes
                }
            }
        }

        let raw = "\(now.timeIntervalSince1970)"
        try? raw.data(using: .utf8)?.write(to: stampURL, options: .atomic)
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

class StreamingViewModel: ObservableObject {
    @Published var isLoading = false
    @Published var streamURL: URL?
    @Published var errorMessage: String?
    @Published var progress: Double = 0.0
    @Published var playbackStage: PlaybackPreparationStage = .engineStarting
    @Published var downloadRateBytesPerSec: Double = 0.0
    @Published var connectedSeeders: Int = 0
    @Published var activePeers: Int = 0
    @Published var largestFileCompletedBytes: Int64 = 0
    @Published var largestFileLengthBytes: Int64 = 0
    @Published var windowRequestedOffset: Int64 = 0
    @Published var windowActiveStart: Int64 = 0
    @Published var windowActiveEnd: Int64 = 0
    @Published var windowPolicyMode: String = "startup_window"
    @Published var startupHeadTargetBytes: Int64 = 0
    @Published var startupHeadReadableBytes: Int64 = 0
    @Published var startupAttachReady: Bool = false
    @Published var startupContainerKind: String = "unknown"
    @Published var startupPhase: String = "metadata_ready"

    private var currentHash: String?
    private var activeInfoHash: String?
    private var sessionStartedAt: Date?
    private var lastSeenAt: Date?
    private var progressTimer: Timer?
    private var streamCheckInFlight = false
    private var statsCheckInFlight = false
    private var streamReadySuccessCount = 0
    private var streamReadinessScore = 0.0
    private var streamProbeStartDate: Date?
    private var streamProbeAttempt = 0
    private var nextProbeAt: Date = .distantPast
    private var lastStatsBytesRead: Int64?
    private var lastStatsSampleDate: Date?
    private var didConfirmHTTPServer = false

    private let metricsPollInterval: TimeInterval = 0.5
    private let serverPort: Int32 = 8080
    private let engineDataDirURL: URL
    private let startupPolicy = VLCStartupPolicy.fastStart
    private let diskPolicy = VLCDiskBudgetPolicy.homeTV
    private lazy var diskBudgetManager = VLCDiskBudgetManager(policy: diskPolicy)
    private lazy var sessionRegistry = VLCSessionRegistry(directoryURL: engineDataDirURL)

    // Large torrents can stay low in global progress while being streamable.
    private let minimumConsecutiveProbeSuccesses = 2

    private struct RuntimeStatsResponse: Decodable {
        let bytesReadData: Int64
        let bytesReadUsefulData: Int64
        let activePeers: Int
        let connectedSeeders: Int
        let pendingPeers: Int
        let totalPeers: Int
        let largestBytesCompleted: Int64
        let largestLength: Int64
        let requestedOffset: Int64?
        let activeWindowStart: Int64?
        let activeWindowEnd: Int64?
        let policyMode: String?
        let startupHeadTargetBytes: Int64?
        let startupHeadReadableBytes: Int64?
        let startupWarmReadPassed: Bool?
        let startupTailPassed: Bool?
        let attachReady: Bool?
        let containerKind: String?
        let startupPhase: String?
    }

    private struct ProbeReadinessResponse: Decodable {
        let containerKind: String
        let headTargetBytes: Int64
        let headReadableBytes: Int64
        let warmReadPassed: Bool
        let tailCheckPassed: Bool
        let attachReady: Bool
    }

    init() {
        let paths = NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true)
        let baseCacheDir = paths.first ?? NSTemporaryDirectory()
        let engineCacheURL = URL(fileURLWithPath: baseCacheDir, isDirectory: true)
            .appendingPathComponent("AppleTVTorrentEngineCache", isDirectory: true)
        self.engineDataDirURL = engineCacheURL

        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: engineCacheURL.path) {
            try? fileManager.createDirectory(at: engineCacheURL, withIntermediateDirectories: true)
        }

        // Keep warm cache for a short TTL instead of wiping every session.
        sessionRegistry.markAllInactive()
        sessionRegistry.purgeExpired(ttl: diskPolicy.sessionTTL)
        diskBudgetManager.scheduleCleanup(directoryURL: engineCacheURL, force: false)

        engineCacheURL.path.withCString { cString in
            InitializeEngine(UnsafeMutablePointer(mutating: cString))
        }
        logEngineFingerprint(context: "init")
    }

    func startStreaming(magnetLink: String) {
        restartEngineRuntime()

        isLoading = true
        errorMessage = nil
        streamURL = nil
        progress = 0.0
        playbackStage = .engineStarting
        streamReadySuccessCount = 0
        streamReadinessScore = 0
        streamProbeStartDate = Date()
        streamProbeAttempt = 0
        nextProbeAt = .distantPast
        downloadRateBytesPerSec = 0
        connectedSeeders = 0
        activePeers = 0
        largestFileCompletedBytes = 0
        largestFileLengthBytes = 0
        windowRequestedOffset = 0
        windowActiveStart = 0
        windowActiveEnd = 0
        windowPolicyMode = "startup_window"
        startupHeadTargetBytes = 0
        startupHeadReadableBytes = 0
        startupAttachReady = false
        startupContainerKind = "unknown"
        startupPhase = "metadata_ready"
        lastStatsBytesRead = nil
        lastStatsSampleDate = nil
        didConfirmHTTPServer = false
        logEngineFingerprint(context: "startStreaming")

        guard let cUrlStr = StartHTTP(Int64(serverPort)) else {
            errorMessage = "Failed to start HTTP server"
            isLoading = false
            return
        }
        let urlStr = String(cString: cUrlStr).trimmingCharacters(in: .whitespacesAndNewlines)
        free(cUrlStr)

        guard !urlStr.isEmpty, URL(string: urlStr) != nil else {
            errorMessage = "Failed to start HTTP server"
            isLoading = false
            return
        }

        var hash = ""
        magnetLink.withCString { cMagnet in
            if let cHash = AddMagnet(UnsafeMutablePointer(mutating: cMagnet)) {
                hash = String(cString: cHash)
                free(cHash)
            }
        }

        if hash.hasPrefix("Error") || hash.isEmpty {
            errorMessage = "Failed to add torrent: \(hash)"
            isLoading = false
            return
        }

        currentHash = hash
        activeInfoHash = hash
        let now = Date()
        sessionStartedAt = now
        lastSeenAt = now
        sessionRegistry.touchActive(hash: hash, now: now)
        sessionRegistry.purgeExpired(ttl: diskPolicy.sessionTTL, now: now)
        diskBudgetManager.scheduleCleanup(directoryURL: engineDataDirURL, force: false)

        playbackStage = .probing
        applyPerformanceProfile(.startupHigh)
        AppLogger.debug("[vlc.startup.state] event=start-stream hash=\(hash)")

        startProgressTracking(hash: hash, serverURLString: urlStr)
    }

    func markWaitingForFirstFrame() {
        guard streamURL != nil else { return }
        if playbackStage == .streamReady {
            playbackStage = .waitingFirstFrame
        }
    }

    func markFirstFrameReady() {
        guard streamURL != nil else { return }
        playbackStage = .readyForPlayback
        isLoading = false
        applyPerformanceProfile(.steadyPlayback)
        guard let currentHash else { return }
        currentHash.withCString { cHash in
            MarkFirstFrameCommitted(UnsafeMutablePointer(mutating: cHash))
        }
    }

    func applyPerformanceProfile(_ profile: TorrentPerformanceProfile) {
        guard let currentHash, !currentHash.isEmpty else { return }
        currentHash.withCString { cHash in
            SetTorrentPerformanceProfile(UnsafeMutablePointer(mutating: cHash), Int64(profile.rawValue))
        }
#if DEBUG
        AppLogger.debug("[EngineProfile] profile=\(profile) hash=\(currentHash)")
#endif
    }

    private func startProgressTracking(hash: String, serverURLString: String) {
        progressTimer?.invalidate()
        fetchRuntimeStats(serverURLString: serverURLString, hash: hash)

        progressTimer = Timer.scheduledTimer(withTimeInterval: metricsPollInterval, repeats: true) { [weak self] _ in
            guard let self else { return }

            var prog: Double = 0.0
            hash.withCString { cHash in
                prog = GetProgress(UnsafeMutablePointer(mutating: cHash))
            }

            DispatchQueue.main.async {
                if self.largestFileLengthBytes > 0 {
                    let fileProgress = (Double(self.largestFileCompletedBytes) / Double(self.largestFileLengthBytes)) * 100.0
                    self.progress = min(100, max(0, fileProgress))
                } else {
                    self.progress = prog
                }

                let now = Date()
                self.lastSeenAt = now
                if let activeInfoHash = self.activeInfoHash {
                    self.sessionRegistry.touchActive(hash: activeInfoHash, now: now)
                }

                self.fetchRuntimeStats(serverURLString: serverURLString, hash: hash)

                if self.streamURL == nil {
                    if self.playbackStage == .engineStarting {
                        self.playbackStage = .probing
                    }

                    if let started = self.streamProbeStartDate,
                       Date().timeIntervalSince(started) < self.startupPolicy.probeWarmupSeconds {
                        return
                    }

                    if Date() < self.nextProbeAt {
                        return
                    }

                    let fullURLString = "\(serverURLString)?hash=\(hash)"
                    if let url = URL(string: fullURLString) {
                        self.checkStreamReadiness(url: url, progressSnapshot: self.progress)
                    }
                }
            }
        }
    }

    private func checkStreamReadiness(url: URL, progressSnapshot: Double) {
        guard streamURL == nil, !streamCheckInFlight else { return }
        streamCheckInFlight = true
        streamProbeAttempt += 1

        let timeout = min(10.0, 2.6 + (Double(streamProbeAttempt) * 0.6))

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("bytes=0-2048", forHTTPHeaderField: "Range")
        request.setValue("1", forHTTPHeaderField: "X-Stream-Probe")

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config)

        session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            defer {
                self.streamCheckInFlight = false
                session.invalidateAndCancel()
            }

            if let httpResponse = response as? HTTPURLResponse {
                let probe = data.flatMap { try? JSONDecoder().decode(ProbeReadinessResponse.self, from: $0) }
                let headReadable = probe?.headReadableBytes ?? 0
                let headTarget = probe?.headTargetBytes ?? 0
                let attachReady = probe?.attachReady ?? false
                let warmReadPassed = probe?.warmReadPassed ?? false
                let tailPassed = probe?.tailCheckPassed ?? false
                let containerKind = probe?.containerKind ?? "unknown"

                AppLogger.debug(
                    "[vlc.startup.probe] attempt=\(self.streamProbeAttempt) status=\(httpResponse.statusCode) " +
                    "attachReady=\(attachReady) container=\(containerKind) head=\(headReadable)/\(headTarget) " +
                    "warm=\(warmReadPassed) tail=\(tailPassed) rateBps=\(Int(self.downloadRateBytesPerSec)) " +
                    "largest=\(self.largestFileCompletedBytes)/\(self.largestFileLengthBytes)"
                )

                DispatchQueue.main.async {
                    self.startupHeadTargetBytes = max(0, headTarget)
                    self.startupHeadReadableBytes = max(0, headReadable)
                    self.startupAttachReady = attachReady
                    self.startupContainerKind = containerKind
                }

                if httpResponse.statusCode == 200 && attachReady {
                    self.didConfirmHTTPServer = true
                    self.streamReadySuccessCount += 1
                    self.streamReadinessScore = min(12.0, self.streamReadinessScore + 3.0)
                    self.nextProbeAt = .distantPast

                    if self.streamReadySuccessCount >= self.minimumConsecutiveProbeSuccesses {
                        DispatchQueue.main.async {
                            if self.streamURL == nil {
                                self.streamURL = url
                                self.playbackStage = .streamReady
                                self.startupPhase = "stream_attach_ready"
                                AppLogger.debug("[vlc.startup.probe] event=ready attach-safe head=\(headReadable)/\(headTarget)")
                            }
                        }
                    }
                } else if httpResponse.statusCode == 503 {
                    self.streamReadySuccessCount = 0
                    self.streamReadinessScore = max(0, self.streamReadinessScore - 0.4)
                    self.nextProbeAt = Date().addingTimeInterval(min(4.0, 0.8 + Double(self.streamProbeAttempt) * 0.25))
                } else {
                    self.streamReadySuccessCount = 0
                    self.streamReadinessScore = max(0, self.streamReadinessScore - 0.8)
                    self.nextProbeAt = Date().addingTimeInterval(1.0)
                }
            } else if let err = error as NSError?, err.code == -1004 {
                self.streamReadySuccessCount = 0
                self.streamReadinessScore = max(0, self.streamReadinessScore - 1.0)
                self.nextProbeAt = Date().addingTimeInterval(min(4.0, 0.8 + Double(self.streamProbeAttempt) * 0.25))
                if self.streamProbeAttempt % 5 == 0 {
                    AppLogger.debug("[vlc.startup.probe] server booting, connection refused, retrying")
                }
            } else if let err = error as NSError?, err.code == -1001 {
                self.streamReadySuccessCount = 0
                self.streamReadinessScore = max(0, self.streamReadinessScore - 0.7)
                self.nextProbeAt = Date().addingTimeInterval(min(4.0, 0.8 + Double(self.streamProbeAttempt) * 0.25))
                if self.streamProbeAttempt % 5 == 0 {
                    AppLogger.debug("[vlc.startup.probe] timeout waiting first byte: \(err.localizedDescription)")
                }
            } else {
                self.streamReadySuccessCount = 0
                self.streamReadinessScore = max(0, self.streamReadinessScore - 0.8)
                self.nextProbeAt = Date().addingTimeInterval(1.0)
            }
        }.resume()
    }

    private func fetchRuntimeStats(serverURLString: String, hash: String) {
        guard !statsCheckInFlight else { return }
        guard let url = URL(string: "\(serverURLString)?hash=\(hash)&stats=1") else { return }

        statsCheckInFlight = true

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 1.8
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.8
        config.timeoutIntervalForResource = 1.8
        let session = URLSession(configuration: config)

        session.dataTask(with: request) { [weak self] data, response, _ in
            guard let self else { return }
            defer {
                self.statsCheckInFlight = false
                session.invalidateAndCancel()
            }

            guard let http = response as? HTTPURLResponse, http.statusCode == 200, let data else { return }
            guard let stats = try? JSONDecoder().decode(RuntimeStatsResponse.self, from: data) else { return }

            let now = Date()
            let metricBytes: Int64
            if stats.largestLength > 0 {
                metricBytes = stats.largestBytesCompleted
            } else {
                metricBytes = max(stats.bytesReadUsefulData, stats.bytesReadData)
            }

            DispatchQueue.main.async {
                let monotonicMetric = max(metricBytes, self.lastStatsBytesRead ?? 0)
                self.largestFileCompletedBytes = max(0, stats.largestBytesCompleted)
                self.largestFileLengthBytes = max(0, stats.largestLength)
                if self.largestFileLengthBytes > 0 {
                    let fileProgress = (Double(self.largestFileCompletedBytes) / Double(self.largestFileLengthBytes)) * 100.0
                    self.progress = min(100, max(0, fileProgress))
                }

                self.connectedSeeders = stats.connectedSeeders
                self.activePeers = max(stats.activePeers, stats.totalPeers)
                self.windowRequestedOffset = max(0, stats.requestedOffset ?? 0)
                self.windowActiveStart = max(0, stats.activeWindowStart ?? 0)
                self.windowActiveEnd = max(0, stats.activeWindowEnd ?? 0)
                self.windowPolicyMode = stats.policyMode ?? "unknown"
                self.startupHeadTargetBytes = max(0, stats.startupHeadTargetBytes ?? self.startupHeadTargetBytes)
                self.startupHeadReadableBytes = max(0, stats.startupHeadReadableBytes ?? self.startupHeadReadableBytes)
                self.startupAttachReady = stats.attachReady ?? self.startupAttachReady
                self.startupContainerKind = stats.containerKind ?? self.startupContainerKind
                self.startupPhase = stats.startupPhase ?? self.startupPhase

                if let lastBytes = self.lastStatsBytesRead,
                   let lastDate = self.lastStatsSampleDate {
                    let deltaBytes = monotonicMetric - lastBytes
                    let deltaTime = now.timeIntervalSince(lastDate)
                    if deltaBytes > 0 && deltaTime > 0.15 {
                        let instantRate = Double(deltaBytes) / deltaTime
                        if self.downloadRateBytesPerSec <= 0 {
                            self.downloadRateBytesPerSec = instantRate
                        } else {
                            self.downloadRateBytesPerSec = (self.downloadRateBytesPerSec * 0.65) + (instantRate * 0.35)
                        }
                    } else if deltaTime > 0.15 {
                        self.downloadRateBytesPerSec *= 0.85
                        if self.downloadRateBytesPerSec < 1024 {
                            self.downloadRateBytesPerSec = 0
                        }
                    }
                }

                self.lastStatsBytesRead = monotonicMetric
                self.lastStatsSampleDate = now
            }
        }.resume()
    }

    func stopEngine() {
        if let activeInfoHash {
            sessionRegistry.markInactive(hash: activeInfoHash)
        }
        sessionRegistry.purgeExpired(ttl: diskPolicy.sessionTTL)
        diskBudgetManager.scheduleCleanup(directoryURL: engineDataDirURL, force: true)

        progressTimer?.invalidate()
        progressTimer = nil
        playbackStage = .engineStarting
        statsCheckInFlight = false
        streamCheckInFlight = false
        streamReadinessScore = 0
        downloadRateBytesPerSec = 0
        connectedSeeders = 0
        activePeers = 0
        largestFileCompletedBytes = 0
        largestFileLengthBytes = 0
        windowRequestedOffset = 0
        windowActiveStart = 0
        windowActiveEnd = 0
        windowPolicyMode = "startup_window"
        startupHeadTargetBytes = 0
        startupHeadReadableBytes = 0
        startupAttachReady = false
        startupContainerKind = "unknown"
        startupPhase = "metadata_ready"
        lastStatsBytesRead = nil
        lastStatsSampleDate = nil
        didConfirmHTTPServer = false
        streamURL = nil
        currentHash = nil
        activeInfoHash = nil
        sessionStartedAt = nil
        lastSeenAt = nil
        StopEngine()
    }

    private func restartEngineRuntime() {
        StopEngine()
        engineDataDirURL.path.withCString { cString in
            InitializeEngine(UnsafeMutablePointer(mutating: cString))
        }
        logEngineFingerprint(context: "restartEngineRuntime")
    }

    func clearCache() {
        diskBudgetManager.scheduleCleanup(directoryURL: engineDataDirURL, force: true)
    }

    private func logEngineFingerprint(context: String) {
        guard let raw = GetEngineBuildFingerprint() else { return }
        let fingerprint = String(cString: raw)
        free(raw)
        AppLogger.debug("[engine.fingerprint] context=\(context) value=\(fingerprint)")
        if !fingerprint.contains("startup=40") || !fingerprint.contains("windowing=on") || !fingerprint.contains("piece_completion=nosqlite") {
            AppLogger.warn("[engine.binary.mismatch] unexpected fingerprint=\(fingerprint)")
        }
    }
}
