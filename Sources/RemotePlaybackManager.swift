import Foundation
import Combine

@MainActor
final class RemotePlaybackManager: ObservableObject {
    enum SeekOverlayState: String, Equatable {
        case hidden
        case queued
        case priming
        case failed
    }

    enum State: Equatable {
        case idle
        case connecting
        case starting
        case buffering
        case ready
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var playbackURL: URL?
    @Published private(set) var sessionID: String?
    @Published private(set) var streamProgress: Double = 0
    @Published private(set) var downloadRateBytesPerSec: Double = 0
    @Published private(set) var connectedSeeders: Int = 0
    @Published private(set) var activePeers: Int = 0
    @Published private(set) var largestFileCompletedBytes: Int64 = 0
    @Published private(set) var largestFileLengthBytes: Int64 = 0
    @Published private(set) var audioTrackOptions: [AudioTrackOption] = []
    @Published private(set) var selectedAudioTrackIndex: Int?
    @Published private(set) var subtitleTrackOptions: [(index: Int, name: String)] = []
    @Published private(set) var selectedSubtitleTrackIndex: Int = -1
    @Published private(set) var timelineAnchorSeconds: Double = 0
    @Published private(set) var durationHintSeconds: Double = 0
    @Published private(set) var subtitleDelayMs: Int = 0
    @Published private(set) var seekState: String = "idle"
    @Published private(set) var seekGeneration: Int = 0
    @Published private(set) var dynamicRangeActive: String = "SDR"
    @Published private(set) var dynamicRangeInput: String = "unknown"
    @Published private(set) var dynamicRangeOutput: String = "unknown"
    @Published private(set) var dynamicRangeDecision: String = "unknown"
    @Published private(set) var dynamicRangeReason: String = ""
    @Published private(set) var manifestCodecs: String = ""
    @Published private(set) var manifestVideoRange: String = ""
    @Published private(set) var manifestContainer: String = ""
    @Published private(set) var inputVideoInfo = RemoteVideoInfo()
    @Published private(set) var outputVideoInfo = RemoteVideoInfo()
    @Published private(set) var diagnosticFlags: [String] = []
    @Published private(set) var ffmpegCommandSummary: String = ""
    @Published private(set) var ffmpegExitCode: Int?
    @Published private(set) var probeStage: String = ""
    @Published private(set) var probeMode: String = ""
    @Published private(set) var probeConfidence: String = ""
    @Published private(set) var trackInventorySource: String = ""
    @Published private(set) var probeExitCode: Int?
    @Published private(set) var probeStderrTail: String = ""
    @Published private(set) var clientLogCount: Int = 0
    @Published private(set) var lastClientEventAt: String = ""
    @Published private(set) var warnings: [String] = []
    @Published private(set) var isTrackInventoryReady: Bool = false
    @Published private(set) var pendingSeekTarget: Double?
    @Published private(set) var pendingSeekPreview: Double?
    @Published private(set) var activeSubtitleURL: URL?
    @Published private(set) var lastAppliedSeekGeneration: Int = 0
    @Published private(set) var seekOverlayState: SeekOverlayState = .hidden
    @Published private(set) var seekOverlayMessage: String = ""
    @Published private(set) var seekFailureToast: String?
    @Published private(set) var isSeekCommitInFlight: Bool = false
    @Published private(set) var pendingQueuedSeekTarget: Double?
    @Published private(set) var lastCommittedTarget: Double?

    private let client: RemoteServerClient
    private var eventTask: Task<Void, Never>?
    private var eventStream: RemoteServerClient.WebSocketStream?
    private var cleanupTask: Task<Void, Never>?
    private var currentConfig = RemoteServerConfig.defaults
    private var audioTrackIDByIndex: [Int: String] = [:]
    private var subtitleTrackIDsByIndex: [Int: String] = [:]
    private let clientInstanceID = RemotePlaybackManager.resolveClientInstanceID()
    private let maxEventReconnectAttempts = 5
    private var seekDebounceTask: Task<Void, Never>?
    private let debugLogger = PlayerDebugLogger()
    private var seekWaitTimeoutTask: Task<Void, Never>?
    private var clearToastTask: Task<Void, Never>?
    private var lastCommittedAt: Date?
    private var seekItemUnknownTimeoutTask: Task<Void, Never>?
    private var seekWaitingTimeoutTask: Task<Void, Never>?
    private var pendingPlaybackReadyAnchorByGeneration: [Int: Double] = [:]
    private var appliedAnchorForGeneration: [Int: Double] = [:]
    private var recoverAttemptsByGeneration: [Int: Int] = [:]
    private var recoverCooldownUntil: Date = .distantPast
    private var periodicLogFlushTask: Task<Void, Never>?
    private var isClientLogFlushInFlight = false
    private var lastFirstFrameAckGeneration: Int = 0

    init(client: RemoteServerClient = RemoteServerClient()) {
        self.client = client
    }

    func startSession(magnetURI: String, sourceTitle: String, preferredAudioLang: String = "tr", preferredSubtitleLang: String = "tr", serverConfig: RemoteServerConfig) {
        cleanupTask?.cancel()
        cleanupTask = nil
        resetState()
        currentConfig = serverConfig

        guard let baseURL = serverConfig.baseURL else {
            state = .failed("Server adresi geçersiz.")
            return
        }

        state = .connecting

        eventTask = Task { [weak self] in
            guard let self else { return }
            do {
                let created = try await client.createSession(
                    baseURL: baseURL,
                    magnetURI: magnetURI,
                    sourceTitle: sourceTitle,
                    preferredAudioLang: preferredAudioLang,
                    preferredSubtitleLang: preferredSubtitleLang,
                    clientInstanceId: clientInstanceID
                )

                await MainActor.run {
                    self.sessionID = created.sessionId
                    self.state = .starting
                    self.playbackURL = URL(string: created.playbackUrl)
                    self.startPeriodicLogFlush()
                }
                await debugLogger.bindSession(created.sessionId)
                await logClientEvent("session", "created", [
                    "sessionId": created.sessionId,
                    "state": created.state
                ])
                await self.flushClientLogs(reason: "session_created")

                let snapshot = try await client.fetchSession(baseURL: baseURL, sessionID: created.sessionId)
                await MainActor.run {
                    self.applySnapshot(snapshot)
                }
                await self.flushClientLogs(reason: "snapshot")
                await self.refreshDiagnostics(baseURL: baseURL, sessionID: created.sessionId)

                try await self.runEventLoop(baseURL: baseURL, sessionID: created.sessionId)
            } catch {
                await MainActor.run {
                    self.state = .failed(error.localizedDescription)
                }
            }
        }
    }

    func stopSession() {
        let currentSessionID = sessionID
        let currentBaseURL = currentConfig.baseURL
        Task { [weak self] in
            await self?.flushClientLogs(reason: "stop_session", sessionID: currentSessionID, baseURL: currentBaseURL)
        }
        periodicLogFlushTask?.cancel()
        periodicLogFlushTask = nil
        eventTask?.cancel()
        eventTask = nil
        client.closeEvents(stream: eventStream)
        eventStream = nil

        guard let sessionID, let baseURL = currentConfig.baseURL else {
            resetState()
            return
        }

        cleanupTask?.cancel()
        cleanupTask = Task {
            await client.deleteSession(baseURL: baseURL, sessionID: sessionID)
        }

        resetState()
    }

    func selectAudioTrack(sourceStreamIndex: Int, resumeSeconds: Double) {
        guard let sessionID,
              let baseURL = currentConfig.baseURL,
              let trackID = audioTrackIDByIndex[sourceStreamIndex] else {
            return
        }

        selectedAudioTrackIndex = sourceStreamIndex
        Task { [weak self] in
            do {
                guard let self else { return }
                try await self.client.setAudioTrack(
                    baseURL: baseURL,
                    sessionID: sessionID,
                    trackID: trackID,
                    resumeSeconds: max(0, resumeSeconds)
                )
            } catch {
                await MainActor.run { self?.handleOperationError(error) }
            }
        }
    }

    func selectSubtitleTrack(embeddedIndex: Int, resumeSeconds: Double) {
        guard let sessionID,
              let baseURL = currentConfig.baseURL else {
            return
        }

        let trackID: String
        if embeddedIndex < 0 {
            trackID = "off"
        } else if let mapped = subtitleTrackIDsByIndex[embeddedIndex] {
            trackID = mapped
        } else {
            return
        }

        Task { [weak self] in
            do {
                guard let self else { return }
                try await self.client.setSubtitleTrack(
                    baseURL: baseURL,
                    sessionID: sessionID,
                    trackID: trackID,
                    resumeSeconds: max(0, resumeSeconds)
                )
            } catch {
                await MainActor.run { self?.handleOperationError(error) }
            }
        }
    }

    func uploadSubtitle(fileURL: URL) {
        guard let sessionID,
              let baseURL = currentConfig.baseURL else {
            return
        }

        Task { [weak self] in
            do {
                guard let self else { return }
                try await self.client.uploadSubtitle(baseURL: baseURL, sessionID: sessionID, fileURL: fileURL)
            } catch {
                await MainActor.run { self?.handleOperationError(error) }
            }
        }
    }

    func setSubtitleDelay(milliseconds: Int) {
        guard let sessionID,
              let baseURL = currentConfig.baseURL else {
            return
        }
        subtitleDelayMs = milliseconds

        Task { [weak self] in
            do {
                guard let self else { return }
                try await self.client.setSubtitleDelay(baseURL: baseURL, sessionID: sessionID, milliseconds: milliseconds)
            } catch {
                await MainActor.run { self?.handleOperationError(error) }
            }
        }
    }

    func queueSeekPreview(seconds: Double) {
        pendingSeekPreview = max(0, seconds)
    }

    func cancelSeekPreview() {
        pendingSeekPreview = nil
    }

    func commitSeekPreview() {
        guard let target = pendingSeekPreview else { return }
        pendingSeekPreview = nil
        commitSeek(seconds: target)
    }

    func commitSeek(seconds: Double) {
        guard let sessionID,
              let baseURL = currentConfig.baseURL else {
            return
        }
        let target = max(0, seconds)
        Task { [weak self] in
            await self?.logClientEvent("seek", "commit_request", [
                "target": String(format: "%.3f", target)
            ])
        }

        if isSeekCommitInFlight {
            if let queued = pendingQueuedSeekTarget, abs(queued - target) <= 0.75 {
                Task { [weak self] in
                    await self?.logClientEvent("seek", "commit_dropped_duplicate", [
                        "target": String(format: "%.3f", target),
                        "reason": "queued_match"
                    ])
                }
                return
            }
            pendingQueuedSeekTarget = target
            Task { [weak self] in
                await self?.logClientEvent("seek", "commit_dropped_inflight", [
                    "target": String(format: "%.3f", target)
                ])
            }
            return
        }

        if let lastTarget = lastCommittedTarget,
           let lastCommittedAt,
           abs(lastTarget - target) <= 0.75,
           Date().timeIntervalSince(lastCommittedAt) <= 1.0 {
            Task { [weak self] in
                await self?.logClientEvent("seek", "commit_dropped_duplicate", [
                    "target": String(format: "%.3f", target),
                    "reason": "recent_match"
                ])
            }
            return
        }

        beginCommit(target: target, baseURL: baseURL, sessionID: sessionID)
    }

    // Backward-compat call sites.
    func seek(seconds: Double) {
        commitSeek(seconds: seconds)
    }

    func sendFirstFrameAck() {
        guard let sessionID,
              let baseURL = currentConfig.baseURL else {
            return
        }
        let generation = seekGeneration
        Task { [weak self] in
            do {
                guard let self else { return }
                try await self.client.sendFirstFrameAck(baseURL: baseURL, sessionID: sessionID, generation: generation)
                await MainActor.run {
                    self.lastFirstFrameAckGeneration = max(self.lastFirstFrameAckGeneration, generation)
                }
                await self.logClientEvent("player", "first_frame_ack", [
                    "generation": "\(generation)"
                ])
                await self.flushClientLogs(reason: "first_frame_ack")
            } catch {
                // Ack hatasi oynatimi durdurmamali; sadece debug icin yutuyoruz.
            }
        }
    }

    func consumeSeekFailureToast() {
        seekFailureToast = nil
    }

    func recordPlayerEvent(category: String, event: String, payload: [String: String] = [:]) {
        handleSeekDiagnostics(category: category, event: event, payload: payload)
        Task { [weak self] in
            guard let self else { return }
            await self.logClientEvent(category, event, payload)
            if event == "playback_stalled" || event == "failed_to_end" || event == "video_diagnostics" || event == "first_frame_rendered" {
                await self.flushClientLogs(reason: "player_stall")
            }
        }
    }

    private func resetState() {
        state = .idle
        playbackURL = nil
        sessionID = nil
        streamProgress = 0
        downloadRateBytesPerSec = 0
        connectedSeeders = 0
        activePeers = 0
        largestFileCompletedBytes = 0
        largestFileLengthBytes = 0
        audioTrackOptions = []
        selectedAudioTrackIndex = nil
        timelineAnchorSeconds = 0
        durationHintSeconds = 0
        subtitleDelayMs = 0
        subtitleTrackOptions = []
        selectedSubtitleTrackIndex = -1
        seekState = "idle"
        seekGeneration = 0
        lastAppliedSeekGeneration = 0
        seekOverlayState = .hidden
        seekOverlayMessage = ""
        seekFailureToast = nil
        isSeekCommitInFlight = false
        pendingQueuedSeekTarget = nil
        lastCommittedTarget = nil
        dynamicRangeActive = "SDR"
        dynamicRangeInput = "unknown"
        dynamicRangeOutput = "unknown"
        dynamicRangeDecision = "unknown"
        dynamicRangeReason = ""
        manifestCodecs = ""
        manifestVideoRange = ""
        manifestContainer = ""
        inputVideoInfo = RemoteVideoInfo()
        outputVideoInfo = RemoteVideoInfo()
        diagnosticFlags = []
        ffmpegCommandSummary = ""
        ffmpegExitCode = nil
        probeStage = ""
        probeMode = ""
        probeConfidence = ""
        trackInventorySource = ""
        probeExitCode = nil
        probeStderrTail = ""
        clientLogCount = 0
        lastClientEventAt = ""
        warnings = []
        isTrackInventoryReady = false
        pendingSeekTarget = nil
        pendingSeekPreview = nil
        activeSubtitleURL = nil
        audioTrackIDByIndex = [:]
        subtitleTrackIDsByIndex = [:]
        seekDebounceTask?.cancel()
        seekDebounceTask = nil
        seekWaitTimeoutTask?.cancel()
        seekWaitTimeoutTask = nil
        clearToastTask?.cancel()
        clearToastTask = nil
        seekItemUnknownTimeoutTask?.cancel()
        seekItemUnknownTimeoutTask = nil
        seekWaitingTimeoutTask?.cancel()
        seekWaitingTimeoutTask = nil
        pendingPlaybackReadyAnchorByGeneration.removeAll()
        appliedAnchorForGeneration.removeAll()
        recoverAttemptsByGeneration.removeAll()
        recoverCooldownUntil = .distantPast
        periodicLogFlushTask?.cancel()
        periodicLogFlushTask = nil
        isClientLogFlushInFlight = false
        lastFirstFrameAckGeneration = 0
    }

    private func runEventLoop(baseURL: URL, sessionID: String) async throws {
        var reconnectAttempt = 0
        while !Task.isCancelled {
            let stream = client.connectEvents(baseURL: baseURL, sessionID: sessionID)
            await MainActor.run {
                self.eventStream = stream
            }
            await logClientEvent("network", "ws_connected", ["sessionId": sessionID, "attempt": "\(reconnectAttempt)"])
            do {
                while !Task.isCancelled {
                    let event = try await client.receiveEvent(stream: stream)
                    reconnectAttempt = 0
                    await MainActor.run {
                        self.applyEvent(event)
                    }
                }
            } catch {
                client.closeEvents(stream: stream)
                await MainActor.run {
                    self.eventStream = nil
                }
                await logClientEvent("network", "ws_disconnected", ["error": error.localizedDescription])
                guard !Task.isCancelled else { return }
                reconnectAttempt += 1
                if reconnectAttempt > maxEventReconnectAttempts {
                    await flushClientLogs(reason: "ws_max_reconnect")
                    throw error
                }
                let snapshot = try await client.fetchSession(baseURL: baseURL, sessionID: sessionID)
                await MainActor.run {
                    self.applySnapshot(snapshot)
                }
                await self.refreshDiagnostics(baseURL: baseURL, sessionID: sessionID)
                await logClientEvent("network", "ws_reconnect_attempt", ["attempt": "\(reconnectAttempt)"])
                try? await Task.sleep(nanoseconds: 600_000_000)
            }
        }
    }

    deinit {
        eventTask?.cancel()
        client.closeEvents(stream: eventStream)
        cleanupTask?.cancel()
    }

    private func applySnapshot(_ snapshot: RemoteSessionSnapshot) {
        sessionID = snapshot.id
        if let url = URL(string: snapshot.playbackUrl) {
            playbackURL = url
        }
        timelineAnchorSeconds = snapshot.timelineAnchorSeconds
        durationHintSeconds = max(0, snapshot.durationHintSeconds)
        subtitleDelayMs = snapshot.subtitleDelayMs
        seekState = snapshot.seekState
        seekGeneration = snapshot.seekGeneration
        dynamicRangeActive = snapshot.dynamicRangeActive
        dynamicRangeInput = snapshot.dynamicRangeInput
        dynamicRangeOutput = snapshot.dynamicRangeOutput
        dynamicRangeDecision = snapshot.dynamicRangeDecision
        dynamicRangeReason = snapshot.dynamicRangeReason
        manifestCodecs = snapshot.manifestCodecs
        manifestVideoRange = snapshot.manifestVideoRange
        manifestContainer = snapshot.manifestContainer
        inputVideoInfo = snapshot.inputVideoInfo
        outputVideoInfo = snapshot.outputVideoInfo
        diagnosticFlags = snapshot.diagnosticFlags
        ffmpegCommandSummary = snapshot.ffmpegCommandSummary
        ffmpegExitCode = snapshot.ffmpegExitCode
        probeStage = snapshot.probeStage
        probeMode = snapshot.probeMode
        probeConfidence = snapshot.probeConfidence
        trackInventorySource = snapshot.trackInventorySource
        probeExitCode = snapshot.probeExitCode
        probeStderrTail = snapshot.probeStderrTail
        clientLogCount = snapshot.clientLogCount
        lastClientEventAt = snapshot.lastClientEventAt
        warnings = snapshot.warnings
        isTrackInventoryReady = snapshot.trackInventoryReady
        if snapshot.activeSubtitleUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            activeSubtitleURL = nil
        } else {
            activeSubtitleURL = URL(string: snapshot.activeSubtitleUrl)
        }
        applyTrackSnapshot(
            audioTracks: snapshot.audioTracks,
            subtitleTracks: snapshot.subtitleTracks,
            selectedAudioTrackID: snapshot.selectedAudioTrack,
            selectedSubtitleTrackID: snapshot.selectedSubtitleTrack
        )
        applyStats(snapshot.stats)
        Task { [weak self] in
            await self?.logClientEvent("session", "snapshot", [
                "state": snapshot.state,
                "seekState": snapshot.seekState,
                "seekGeneration": "\(snapshot.seekGeneration)"
            ])
        }
        if snapshot.state.lowercased() == "failed",
           let lastError = snapshot.lastError,
           !lastError.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            state = .failed(lastError)
            return
        }
        applySessionState(snapshot.state)
    }

    private func applyEvent(_ event: RemoteEventEnvelope) {
        Task { [weak self] in
            guard let self else { return }
            await self.logClientEvent("ws_event", event.type, self.debugPayload(for: event))
        }
        switch event.type {
        case "session_state":
            if let stateValue = event.data["state"]?.stringValue {
                applySessionState(stateValue)
            }
        case "stats":
            let done = event.data["bytesDone"]?.int64Value ?? 0
            let total = event.data["bytesTotal"]?.int64Value ?? 0
            let rate = event.data["downloadRateBps"]?.doubleValue ?? 0
            let seeders = event.data["seeders"]?.intValue ?? 0
            let peers = event.data["peers"]?.intValue ?? 0
            applyStats(RemoteStatsSnapshot(bytesDone: done, bytesTotal: total, downloadRateBps: Int64(rate), seeders: seeders, peers: peers))
        case "tracks", "tracks_refined":
            let audio = decodeTracks(event.data["audioTracks"])
            let subtitles = decodeTracks(event.data["subtitleTracks"])
            let selectedAudioID = event.data["selectedAudioTrack"]?.stringValue ?? ""
            let selectedSubtitleID = event.data["selectedSubtitleTrack"]?.stringValue ?? "off"
            if let delay = event.data["subtitleDelayMs"]?.intValue {
                subtitleDelayMs = delay
            }
            if !audio.isEmpty || !subtitles.isEmpty {
                isTrackInventoryReady = event.type == "tracks_refined" || audio.contains(where: { !$0.id.lowercased().hasPrefix("auto") && !$0.codec.isEmpty })
                applyTrackSnapshot(
                    audioTracks: audio,
                    subtitleTracks: subtitles,
                    selectedAudioTrackID: selectedAudioID,
                    selectedSubtitleTrackID: selectedSubtitleID
                )
            }
            if event.type == "tracks_refined" {
                refreshDiagnosticsIfPossible()
            }
        case "probe_upgraded":
            refreshDiagnosticsIfPossible()
        case "playback_ready":
            let incomingGeneration = event.data["seekGeneration"]?.intValue ?? seekGeneration
            if incomingGeneration < lastAppliedSeekGeneration {
                Task { [weak self] in
                    await self?.logClientEvent("seek", "playback_ready_ignored_stale_generation", [
                        "generation": "\(incomingGeneration)",
                        "lastAppliedGeneration": "\(self?.lastAppliedSeekGeneration ?? -1)"
                    ])
                }
                break
            }
            if let playback = event.data["playbackUrl"]?.stringValue, let url = URL(string: playback) {
                playbackURL = playbackURLForGeneration(base: url, generation: incomingGeneration)
            }
            if let readyAnchor = event.data["timelineAnchorSeconds"]?.doubleValue {
                pendingPlaybackReadyAnchorByGeneration[incomingGeneration] = max(0, readyAnchor)
            }
            durationHintSeconds = max(0, event.data["durationHintSeconds"]?.doubleValue ?? durationHintSeconds)
            seekGeneration = max(seekGeneration, incomingGeneration)
            if incomingGeneration > lastFirstFrameAckGeneration {
                lastFirstFrameAckGeneration = 0
            }
            state = .ready
            Task { [weak self] in
                await self?.logClientEvent("seek", "playback_ready_cached", [
                    "generation": "\(incomingGeneration)",
                    "anchor": String(format: "%.3f", event.data["timelineAnchorSeconds"]?.doubleValue ?? 0)
                ])
                await self?.flushClientLogs(reason: "playback_ready")
            }
        case "seek_status":
            let incomingState = event.data["state"]?.stringValue ?? seekState
            let incomingGeneration = event.data["generation"]?.intValue ?? seekGeneration
            if incomingGeneration < lastAppliedSeekGeneration {
                Task { [weak self] in
                    await self?.logClientEvent("seek", "state_ignored_stale", [
                        "generation": "\(incomingGeneration)",
                        "lastAppliedGeneration": "\(self?.lastAppliedSeekGeneration ?? -1)",
                        "state": incomingState
                    ])
                }
                break
            }
            seekGeneration = max(seekGeneration, incomingGeneration)
            transitionSeekState(to: incomingState, generation: incomingGeneration)
            if seekState == "applied" {
                let resolvedAnchor: Double
                if let applied = event.data["applied"]?.doubleValue {
                    resolvedAnchor = max(0, applied)
                } else if let target = event.data["target"]?.doubleValue {
                    resolvedAnchor = max(0, target)
                } else if let playbackAnchor = pendingPlaybackReadyAnchorByGeneration[incomingGeneration] {
                    resolvedAnchor = max(0, playbackAnchor)
                } else {
                    resolvedAnchor = max(0, timelineAnchorSeconds)
                }
                timelineAnchorSeconds = resolvedAnchor
                appliedAnchorForGeneration[incomingGeneration] = resolvedAnchor
                pendingPlaybackReadyAnchorByGeneration[incomingGeneration] = nil
                lastAppliedSeekGeneration = incomingGeneration
                pendingSeekTarget = nil
                seekOverlayState = .hidden
                seekOverlayMessage = ""
                seekWaitTimeoutTask?.cancel()
                seekWaitTimeoutTask = nil
                isSeekCommitInFlight = false
                Task { [weak self] in
                    await self?.logClientEvent("seek", "applied", [
                        "generation": "\(incomingGeneration)",
                        "anchor": String(format: "%.3f", resolvedAnchor)
                    ])
                    await self?.logClientEvent("seek", "applied_anchor_finalized", [
                        "generation": "\(incomingGeneration)",
                        "anchor_after": String(format: "%.3f", resolvedAnchor)
                    ])
                    await self?.flushClientLogs(reason: "seek_applied")
                }
                consumeQueuedSeekIfNeeded()
            } else if seekState == "queued" {
                seekOverlayState = .queued
                seekOverlayMessage = "Hedef kuyruğa alındı: \(formatTime(event.data["target"]?.doubleValue ?? pendingSeekTarget ?? timelineAnchorSeconds))"
                scheduleSeekWaitTimeout()
            } else if seekState == "pending" || seekState == "priming" || seekState == "commit_sent" {
                seekOverlayState = .priming
                seekOverlayMessage = "Hedef hazırlanıyor: \(formatTime(event.data["target"]?.doubleValue ?? pendingSeekTarget ?? timelineAnchorSeconds))"
                scheduleSeekWaitTimeout()
            } else if seekState == "failed" {
                seekOverlayState = .failed
                seekOverlayMessage = "Hedef hazırlanamadı."
                pendingSeekTarget = nil
                seekWaitTimeoutTask?.cancel()
                seekWaitTimeoutTask = nil
                isSeekCommitInFlight = false
                showSeekFailureToast("Hedef hazırlanamadı, mevcut konumda devam ediyor.")
                Task { [weak self] in
                    await self?.flushClientLogs(reason: "seek_failed")
                }
                consumeQueuedSeekIfNeeded()
            } else if let target = event.data["target"]?.doubleValue {
                pendingSeekTarget = max(0, target)
            }
        case "track_apply":
            guard event.data["kind"]?.stringValue == "subtitle" else { break }
            if let subtitlePath = event.data["subtitleUrl"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) {
                if subtitlePath.isEmpty {
                    activeSubtitleURL = nil
                } else {
                    activeSubtitleURL = URL(string: subtitlePath)
                }
            }
        case "dynamic_range_active":
            if let value = event.data["value"]?.stringValue, !value.isEmpty {
                dynamicRangeActive = value
            }
            if let value = event.data["input"]?.stringValue, !value.isEmpty {
                dynamicRangeInput = value
            }
            if let value = event.data["output"]?.stringValue, !value.isEmpty {
                dynamicRangeOutput = value
            }
            if let value = event.data["decision"]?.stringValue, !value.isEmpty {
                dynamicRangeDecision = value
            }
            if let value = event.data["reason"]?.stringValue {
                dynamicRangeReason = value
            }
            refreshDiagnosticsIfPossible()
        case "dynamic_range_analysis":
            if let value = event.data["input"]?.stringValue, !value.isEmpty {
                dynamicRangeInput = value
            }
            if let value = event.data["reason"]?.stringValue {
                dynamicRangeReason = value
            }
            refreshDiagnosticsIfPossible()
        case "ffmpeg_launch":
            if let value = event.data["summary"]?.stringValue {
                ffmpegCommandSummary = value
            }
            if let value = event.data["decision"]?.stringValue, !value.isEmpty {
                dynamicRangeDecision = value
            }
            refreshDiagnosticsIfPossible()
        case "manifest_analysis":
            manifestCodecs = event.data["codecs"]?.stringValue ?? manifestCodecs
            manifestVideoRange = event.data["videoRange"]?.stringValue ?? manifestVideoRange
            manifestContainer = event.data["container"]?.stringValue ?? manifestContainer
        case "dynamic_range_decision":
            dynamicRangeInput = event.data["input"]?.stringValue ?? dynamicRangeInput
            dynamicRangeOutput = event.data["output"]?.stringValue ?? dynamicRangeOutput
            dynamicRangeDecision = event.data["decision"]?.stringValue ?? dynamicRangeDecision
            dynamicRangeReason = event.data["reason"]?.stringValue ?? dynamicRangeReason
        case "warning":
            if let values = event.data["flags"]?.arrayValue?.compactMap(\.stringValue), !values.isEmpty {
                diagnosticFlags = Array(Set(diagnosticFlags + values)).sorted()
                warnings = Array(Set(warnings + values)).sorted()
            } else if let message = event.data["message"]?.stringValue, !message.isEmpty {
                warnings = Array(Set(warnings + [message])).sorted()
            }
            refreshDiagnosticsIfPossible()
            Task { [weak self] in
                await self?.flushClientLogs(reason: "warning")
            }
        case "error":
            let message = event.data["message"]?.stringValue ?? "Remote playback error"
            let severity = event.data["severity"]?.stringValue?.lowercased() ?? "fatal"
            if severity == "warning", case .ready = state {
                Task { [weak self] in
                    await self?.logClientEvent("error", "warning", ["message": message])
                }
                break
            }
            Task { [weak self] in
                await self?.logClientEvent("error", "fatal", ["message": message])
                await self?.flushClientLogs(reason: "fatal_error")
            }
            state = .failed(message)
        default:
            break
        }
    }

    private func debugPayload(for event: RemoteEventEnvelope) -> [String: String] {
        var payload: [String: String] = [:]
        switch event.type {
        case "seek_status":
            payload["state"] = event.data["state"]?.stringValue ?? ""
            payload["target"] = formatOptional(event.data["target"]?.doubleValue)
            payload["applied"] = formatOptional(event.data["applied"]?.doubleValue)
            payload["generation"] = "\(event.data["generation"]?.intValue ?? seekGeneration)"
        case "playback_ready":
            payload["anchor"] = formatOptional(event.data["timelineAnchorSeconds"]?.doubleValue)
            payload["generation"] = "\(event.data["seekGeneration"]?.intValue ?? seekGeneration)"
            payload["playbackUrl"] = event.data["playbackUrl"]?.stringValue ?? ""
        case "session_state":
            payload["state"] = event.data["state"]?.stringValue ?? ""
            payload["detail"] = event.data["detail"]?.stringValue ?? ""
        case "error":
            payload["severity"] = event.data["severity"]?.stringValue ?? ""
            payload["code"] = event.data["code"]?.stringValue ?? ""
            payload["message"] = event.data["message"]?.stringValue ?? ""
        case "pipeline_restart":
            payload["reason"] = event.data["reason"]?.stringValue ?? ""
            payload["generation"] = "\(event.data["generation"]?.intValue ?? seekGeneration)"
            payload["attempt"] = event.data["attempt"]?.stringValue ?? ""
            payload["seek"] = formatOptional(event.data["seek"]?.doubleValue)
        case "dynamic_range_active":
            payload["value"] = event.data["value"]?.stringValue ?? ""
            payload["attempt"] = event.data["attempt"]?.stringValue ?? ""
            payload["verified"] = "\(event.data["verified"]?.intValue ?? 0)"
            payload["fallbackReason"] = event.data["fallbackReason"]?.stringValue ?? ""
            payload["input"] = event.data["input"]?.stringValue ?? ""
            payload["output"] = event.data["output"]?.stringValue ?? ""
            payload["decision"] = event.data["decision"]?.stringValue ?? ""
        case "dynamic_range_analysis", "dynamic_range_decision":
            payload["input"] = event.data["input"]?.stringValue ?? ""
            payload["output"] = event.data["output"]?.stringValue ?? ""
            payload["decision"] = event.data["decision"]?.stringValue ?? ""
            payload["reason"] = event.data["reason"]?.stringValue ?? ""
        case "ffmpeg_launch":
            payload["summary"] = event.data["summary"]?.stringValue ?? ""
            payload["decision"] = event.data["decision"]?.stringValue ?? ""
        case "manifest_analysis":
            payload["codecs"] = event.data["codecs"]?.stringValue ?? ""
            payload["videoRange"] = event.data["videoRange"]?.stringValue ?? ""
        case "warning":
            payload["message"] = event.data["message"]?.stringValue ?? ""
        case "stats":
            payload["bytesDone"] = "\(event.data["bytesDone"]?.int64Value ?? 0)"
            payload["bytesTotal"] = "\(event.data["bytesTotal"]?.int64Value ?? 0)"
            payload["rateBps"] = "\(event.data["downloadRateBps"]?.int64Value ?? 0)"
            payload["seeders"] = "\(event.data["seeders"]?.intValue ?? 0)"
            payload["peers"] = "\(event.data["peers"]?.intValue ?? 0)"
        default:
            break
        }
        return payload.filter { !$0.value.isEmpty }
    }

    private func formatOptional(_ value: Double?) -> String {
        guard let value else { return "" }
        return String(format: "%.3f", value)
    }

    private static func resolveClientInstanceID(defaults: UserDefaults = .standard) -> String {
        let key = "remote.client.instance.id"
        if let existing = defaults.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString.lowercased()
        defaults.set(created, forKey: key)
        return created
    }

    private func refreshDiagnosticsIfPossible() {
        guard let sessionID, let baseURL = currentConfig.baseURL else { return }
        Task { [weak self] in
            await self?.refreshDiagnostics(baseURL: baseURL, sessionID: sessionID)
        }
    }

    private func refreshDiagnostics(baseURL: URL, sessionID: String) async {
        do {
            let diagnostics = try await client.fetchDiagnostics(baseURL: baseURL, sessionID: sessionID)
            await MainActor.run {
                self.dynamicRangeInput = diagnostics.dynamicRangeInput
                self.dynamicRangeOutput = diagnostics.dynamicRangeOutput
                self.dynamicRangeDecision = diagnostics.dynamicRangeDecision
                self.dynamicRangeReason = diagnostics.dynamicRangeReason
                self.manifestCodecs = diagnostics.manifestCodecs
                self.manifestVideoRange = diagnostics.manifestVideoRange
                self.manifestContainer = diagnostics.manifestContainer
                self.inputVideoInfo = diagnostics.inputVideoInfo
                self.outputVideoInfo = diagnostics.outputVideoInfo
                self.diagnosticFlags = diagnostics.diagnosticFlags
                self.ffmpegCommandSummary = diagnostics.ffmpegCommandSummary
                self.ffmpegExitCode = diagnostics.ffmpegExitCode
                self.probeStage = diagnostics.probeStage
                self.probeMode = diagnostics.probeMode
                self.probeConfidence = diagnostics.probeConfidence
                self.trackInventorySource = diagnostics.trackInventorySource
                self.probeExitCode = diagnostics.probeExitCode
                self.probeStderrTail = diagnostics.probeStderrTail
                self.clientLogCount = diagnostics.clientLogCount
                self.lastClientEventAt = diagnostics.lastClientEventAt
                self.warnings = diagnostics.warnings
                self.isTrackInventoryReady = diagnostics.trackInventorySource == "ffprobe"
            }
        } catch {
            await logClientEvent("diagnostics", "fetch_failed", ["error": error.localizedDescription])
        }
    }

    private func applyStats(_ stats: RemoteStatsSnapshot) {
        largestFileCompletedBytes = max(0, stats.bytesDone)
        largestFileLengthBytes = max(0, stats.bytesTotal)
        if largestFileLengthBytes > 0 {
            let progress = (Double(largestFileCompletedBytes) / Double(largestFileLengthBytes)) * 100
            streamProgress = min(100, max(0, progress))
        }
        downloadRateBytesPerSec = Double(stats.downloadRateBps)
        connectedSeeders = stats.seeders
        activePeers = stats.peers
    }

    private func applySessionState(_ value: String) {
        switch value.lowercased() {
        case "starting", "metadata_ready", "probing", "transcoding":
            state = .starting
        case "track_ready":
            state = .starting
        case "buffering":
            state = .buffering
        case "ready":
            state = .ready
        case "failed":
            if case .failed = state {
                return
            }
            state = .failed("Server pipeline failed")
        case "closed":
            state = .idle
        default:
            break
        }
    }

    private func applyTrackSnapshot(
        audioTracks: [RemoteTrackOption],
        subtitleTracks: [RemoteTrackOption],
        selectedAudioTrackID: String,
        selectedSubtitleTrackID: String
    ) {
        if !audioTracks.isEmpty {
            var mapped: [AudioTrackOption] = []
            var idMap: [Int: String] = [:]
            for (index, track) in audioTracks.enumerated() {
                let streamIndex = track.sourceStreamIndex >= 0 ? track.sourceStreamIndex : index
                idMap[streamIndex] = track.id
                mapped.append(
                    AudioTrackOption(
                        sourceStreamIndex: streamIndex,
                        mapSpecifier: track.id,
                        displayName: track.name,
                        codecName: track.codec,
                        language: track.language,
                        isSupportedForCopy: true
                    )
                )
                if track.id == selectedAudioTrackID {
                    selectedAudioTrackIndex = streamIndex
                }
            }
            audioTrackIDByIndex = idMap
            audioTrackOptions = mapped
            if selectedAudioTrackIndex == nil {
                selectedAudioTrackIndex = audioTrackOptions.first?.sourceStreamIndex
            }
        }

        if !subtitleTracks.isEmpty {
            var map: [Int: String] = [:]
            var listed: [(index: Int, name: String)] = []
            for track in subtitleTracks where track.id.lowercased() != "off" {
                let key = track.sourceStreamIndex >= 0 ? track.sourceStreamIndex : map.count
                map[key] = track.id
                listed.append((index: key, name: track.name))
                if track.id == selectedSubtitleTrackID {
                    selectedSubtitleTrackIndex = key
                }
            }
            subtitleTrackIDsByIndex = map
            subtitleTrackOptions = listed
            if selectedSubtitleTrackID == "off" {
                selectedSubtitleTrackIndex = -1
            }
        }
    }

    private func decodeTracks(_ value: JSONValue?) -> [RemoteTrackOption] {
        guard let arr = value?.arrayValue else { return [] }
        let objects: [[String: Any]] = arr.compactMap { item in
            guard let obj = item.objectValue else { return nil }
            return jsonObject(from: obj)
        }
        guard JSONSerialization.isValidJSONObject(objects),
              let data = try? JSONSerialization.data(withJSONObject: objects),
              let tracks = try? JSONDecoder().decode([RemoteTrackOption].self, from: data) else {
            return []
        }
        return tracks
    }

    private func jsonObject(from source: [String: JSONValue]) -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, value) in source {
            switch value {
            case .string(let v): result[key] = v
            case .int(let v): result[key] = v
            case .int64(let v): result[key] = v
            case .double(let v): result[key] = v
            case .bool(let v): result[key] = v
            case .array(let array):
                result[key] = array.map { item -> Any in
                    switch item {
                    case .string(let v): return v
                    case .int(let v): return v
                    case .int64(let v): return v
                    case .double(let v): return v
                    case .bool(let v): return v
                    case .object(let o): return jsonObject(from: o)
                    case .array(let nested):
                        return nested.compactMap { nestedItem -> Any? in
                            switch nestedItem {
                            case .string(let v): return v
                            case .int(let v): return v
                            case .int64(let v): return v
                            case .double(let v): return v
                            case .bool(let v): return v
                            case .object(let o): return jsonObject(from: o)
                            case .array: return nil
                            case .null: return nil
                            }
                        }
                    case .null:
                        return NSNull()
                    }
                }
            case .object(let obj): result[key] = jsonObject(from: obj)
            case .null: result[key] = NSNull()
            }
        }
        return result
    }

    private func playbackURLForGeneration(base: URL, generation: Int) -> URL {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        var items = components?.queryItems ?? []
        items.removeAll { $0.name == "gen" || $0.name == "ts" }
        items.append(URLQueryItem(name: "gen", value: String(generation)))
        items.append(URLQueryItem(name: "ts", value: String(Int(Date().timeIntervalSince1970))))
        components?.queryItems = items
        return components?.url ?? base
    }

    private func handleOperationError(_ error: Error) {
        if let apiError = error as? RemoteAPIError {
            let code = apiError.code.lowercased()
            if (code == "not_found" || code == "session_not_found" || code == "http_404"), case .ready = state {
                return
            }
        }
        Task { [weak self] in
            await self?.logClientEvent("error", "operation_failed", ["error": error.localizedDescription])
            await self?.flushClientLogs(reason: "operation_failed")
        }
        state = .failed(error.localizedDescription)
    }

    private func showSeekFailureToast(_ message: String) {
        seekFailureToast = message
        clearToastTask?.cancel()
        clearToastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.seekFailureToast = nil
            }
        }
    }

    private func scheduleSeekWaitTimeout() {
        seekWaitTimeoutTask?.cancel()
        let timeout = resolveClientSeekWaitTimeout()
        seekWaitTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.seekOverlayState != .hidden else { return }
                self.seekOverlayState = .failed
                self.seekOverlayMessage = "Seek zaman aşımı."
                self.isSeekCommitInFlight = false
                self.showSeekFailureToast("Seek zaman aşımı, mevcut konumda devam ediyor.")
            }
            await self?.flushClientLogs(reason: "seek_timeout_client")
        }
    }

    private func resolveClientSeekWaitTimeout() -> Double {
        let raw = ProcessInfo.processInfo.environment["REMOTE_AV_CLIENT_SEEK_WAIT_TIMEOUT_SEC"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let value = Double(raw), value >= 8, value <= 90 {
            return value
        }
        return 25
    }

    private func logClientEvent(_ category: String, _ event: String, _ payload: [String: String]) async {
        await debugLogger.append(
            category: category,
            event: event,
            payload: payload,
            seekGeneration: seekGeneration
        )
        if await debugLogger.pendingCount() >= 10 {
            await flushClientLogs(reason: "batch_threshold")
        }
    }

    private func flushClientLogs(reason: String) async {
        await flushClientLogs(reason: reason, sessionID: sessionID, baseURL: currentConfig.baseURL)
    }

    private func flushClientLogs(reason: String, sessionID: String?, baseURL: URL?) async {
        guard let sessionID, let baseURL else { return }
        guard !isClientLogFlushInFlight else { return }
        guard let payload = await debugLogger.snapshotPayload(
            clientBuild: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
            seekGeneration: seekGeneration,
            maxEntries: 50
        ) else {
            return
        }
        isClientLogFlushInFlight = true
        defer { isClientLogFlushInFlight = false }
        for attempt in 0...1 {
            do {
                try await client.sendClientLogs(baseURL: baseURL, sessionID: sessionID, payload: payload)
                await debugLogger.dropFirst(payload.entries.count)
                return
            } catch {
                if attempt == 1 {
                    await debugLogger.append(
                        category: "network",
                        event: "client_log_upload_failed",
                        payload: [
                            "reason": reason,
                            "error": error.localizedDescription
                        ],
                        seekGeneration: seekGeneration
                    )
                    return
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func startPeriodicLogFlush() {
        periodicLogFlushTask?.cancel()
        periodicLogFlushTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.flushClientLogs(reason: "periodic")
            }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let clamped = max(0, Int(seconds))
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    private func beginCommit(target: Double, baseURL: URL, sessionID: String) {
        let clampedTarget = max(0, target)
        pendingSeekTarget = clampedTarget
        pendingQueuedSeekTarget = nil
        isSeekCommitInFlight = true
        lastCommittedTarget = clampedTarget
        lastCommittedAt = Date()
        transitionSeekState(to: "commit_sent", generation: seekGeneration)
        seekOverlayState = .queued
        seekOverlayMessage = "Hedef hazırlanıyor: \(formatTime(clampedTarget))"
        scheduleSeekWaitTimeout()
        Task { [weak self] in
            await self?.logClientEvent("seek", "commit_accepted", [
                "target": String(format: "%.3f", clampedTarget)
            ])
        }

        seekDebounceTask?.cancel()
        seekDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            do {
                guard let self else { return }
                let actualTarget = self.pendingSeekTarget ?? clampedTarget
                try await self.client.seek(baseURL: baseURL, sessionID: sessionID, seconds: max(0, actualTarget))
                await self.logClientEvent("seek", "commit_sent", [
                    "target": String(format: "%.3f", actualTarget)
                ])
            } catch {
                await MainActor.run {
                    self?.isSeekCommitInFlight = false
                    self?.handleOperationError(error)
                }
            }
        }
    }

    private func consumeQueuedSeekIfNeeded() {
        guard !isSeekCommitInFlight, let queued = pendingQueuedSeekTarget else { return }
        guard let baseURL = currentConfig.baseURL, let sessionID else { return }
        pendingQueuedSeekTarget = nil
        beginCommit(target: queued, baseURL: baseURL, sessionID: sessionID)
    }

    private func transitionSeekState(to newState: String, generation: Int) {
        let previous = seekState
        seekState = newState
        Task { [weak self] in
            await self?.logClientEvent("seek", "state_transition", [
                "from": previous,
                "to": newState,
                "generation": "\(generation)"
            ])
        }
    }

    private func handleSeekDiagnostics(category: String, event: String, payload: [String: String]) {
        guard category == "player" else { return }
        if event == "item_status" {
            if payload["value"] == "0" {
                scheduleUnknownItemTimeout()
            } else {
                seekItemUnknownTimeoutTask?.cancel()
                seekItemUnknownTimeoutTask = nil
            }
        }
        if event == "time_control_status" {
            if payload["value"] == "1" {
                scheduleWaitingTimeout()
            } else {
                seekWaitingTimeoutTask?.cancel()
                seekWaitingTimeoutTask = nil
            }
        }
    }

    private func scheduleUnknownItemTimeout() {
        seekItemUnknownTimeoutTask?.cancel()
        seekItemUnknownTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled else { return }
            guard let self, self.lastFirstFrameAckGeneration >= max(self.seekGeneration, self.lastAppliedSeekGeneration) else { return }
            await self.logClientEvent("player", "item_status_unknown_timeout", [:])
            await self.flushClientLogs(reason: "item_status_unknown_timeout")
            await self.recoverPlaybackIfStuck(
                generation: self.seekGeneration,
                reason: "item_status_unknown_timeout"
            )
        }
    }

    private func scheduleWaitingTimeout() {
        seekWaitingTimeoutTask?.cancel()
        seekWaitingTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            guard let self, self.lastFirstFrameAckGeneration >= max(self.seekGeneration, self.lastAppliedSeekGeneration) else { return }
            await self.logClientEvent("player", "time_control_waiting_timeout", [:])
            await self.flushClientLogs(reason: "time_control_waiting_timeout")
            await self.recoverPlaybackIfStuck(
                generation: self.seekGeneration,
                reason: "time_control_waiting_timeout"
            )
        }
    }

    private func recoverPlaybackIfStuck(generation: Int, reason: String) async {
        guard currentConfig.baseURL != nil, sessionID != nil else { return }
        guard Date() >= recoverCooldownUntil else { return }
        let appliedGeneration = max(generation, lastAppliedSeekGeneration)
        let attempts = recoverAttemptsByGeneration[appliedGeneration] ?? 0
        if attempts >= 2 {
            await logClientEvent("seek", "seek_failed_recover_exhausted", [
                "generation": "\(appliedGeneration)",
                "reason": reason
            ])
            await MainActor.run {
                showSeekFailureToast("Oynatma toparlanamadı. Tekrar dene.")
            }
            return
        }
        recoverAttemptsByGeneration[appliedGeneration] = attempts + 1
        recoverCooldownUntil = Date().addingTimeInterval(2)
        let anchorBefore = appliedAnchorForGeneration[appliedGeneration] ?? timelineAnchorSeconds
        await logClientEvent("seek", "recover_started", [
            "generation": "\(appliedGeneration)",
            "attempt": "\(attempts + 1)",
            "reason": reason,
            "anchor_before": String(format: "%.3f", anchorBefore)
        ])
        if let currentURL = playbackURL {
            let refreshed = playbackURLForGeneration(base: currentURL, generation: max(appliedGeneration, seekGeneration))
            await MainActor.run {
                seekOverlayState = .priming
                seekOverlayMessage = "Oynatma toparlanıyor"
                playbackURL = refreshed
            }
        }
        await flushClientLogs(reason: "recover_started")
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        guard !Task.isCancelled else { return }
        if seekState == "failed" {
            await logClientEvent("seek", "recover_failed", [
                "generation": "\(appliedGeneration)",
                "attempt": "\(attempts + 1)"
            ])
            await flushClientLogs(reason: "recover_failed")
            if attempts + 1 >= 2 {
                await MainActor.run {
                    showSeekFailureToast("Oynatma toparlanamadı. Tekrar dene.")
                }
            }
            return
        }
        await logClientEvent("seek", "recover_completed", [
            "generation": "\(appliedGeneration)",
            "attempt": "\(attempts + 1)",
            "anchor_after": String(format: "%.3f", timelineAnchorSeconds)
        ])
        await MainActor.run {
            if seekOverlayState == .priming {
                seekOverlayState = .hidden
                seekOverlayMessage = ""
            }
        }
    }
}

extension RemotePlaybackManager: PlayerTelemetryLogging {
    func logPlayerEvent(_ category: String, _ event: String, payload: [String: String]) {
        recordPlayerEvent(category: category, event: event, payload: payload)
    }
}

actor PlayerDebugLogger {
    private let maxInMemoryEntries = 2000
    private var entries: [RemoteClientLogEntry] = []
    private var sessionID: String = "unknown"
    private var logFileURL: URL?

    func bindSession(_ sessionID: String) {
        self.sessionID = sanitize(sessionID)
        ensureLogFile()
        entries.removeAll(keepingCapacity: true)
    }

    func append(category: String, event: String, payload: [String: String], seekGeneration: Int) {
        let item = RemoteClientLogEntry(
            ts: ISO8601DateFormatter().string(from: Date()),
            category: sanitize(category),
            event: sanitize(event),
            payload: payload.mapValues { sanitize($0) }
        )
        entries.append(item)
        if entries.count > maxInMemoryEntries {
            entries.removeFirst(entries.count - maxInMemoryEntries)
        }
        appendToFile(item: item, seekGeneration: seekGeneration)
    }

    func snapshotPayload(clientBuild: String, seekGeneration: Int, maxEntries: Int) -> RemoteClientLogBatchPayload? {
        guard !entries.isEmpty else { return nil }
        let count = max(1, min(maxEntries, entries.count))
        let drained = Array(entries.prefix(count))
        return RemoteClientLogBatchPayload(
            clientBuild: clientBuild,
            device: sanitize(DeviceInfo.deviceModel),
            osVersion: sanitize(DeviceInfo.osVersion),
            seekGeneration: seekGeneration,
            entries: drained
        )
    }

    func dropFirst(_ count: Int) {
        guard count > 0, !entries.isEmpty else { return }
        entries.removeFirst(min(count, entries.count))
    }

    func pendingCount() -> Int {
        entries.count
    }

    private func ensureLogFile() {
        if logFileURL != nil {
            return
        }
        let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let base = cacheDir?
            .appendingPathComponent("AppleTVTorrent", isDirectory: true)
            .appendingPathComponent("player-logs", isDirectory: true)
        guard let base else { return }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let filename = "session-\(sessionID).log"
        logFileURL = base.appendingPathComponent(filename)
        if let url = logFileURL, !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
    }

    private func appendToFile(item: RemoteClientLogEntry, seekGeneration: Int) {
        ensureLogFile()
        guard let logFileURL else { return }
        let payloadText = item.payload.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        let line = "\(item.ts) session=\(sessionID) gen=\(seekGeneration) \(item.category)/\(item.event) \(payloadText)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: logFileURL) {
            defer { try? handle.close() }
            do {
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } catch {
                return
            }
        }
    }

    private func sanitize(_ input: String) -> String {
        var value = input.replacingOccurrences(of: "\n", with: " ")
        if let components = URLComponents(string: value), let scheme = components.scheme, (scheme == "http" || scheme == "https") {
            var sanitized = components
            sanitized.query = nil
            value = sanitized.string ?? value
        }
        if value.count > 400 {
            value = String(value.prefix(400))
        }
        return value
    }
}

private enum DeviceInfo {
    static var osVersion: String {
        ProcessInfo.processInfo.operatingSystemVersionString
    }

    static var deviceModel: String {
        #if os(tvOS)
        return "AppleTV"
        #else
        return "Unknown"
        #endif
    }
}
