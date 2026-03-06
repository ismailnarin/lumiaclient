import Foundation
import Combine

#if canImport(ffmpegkit)
import ffmpegkit
typealias ProbeMediaSession = MediaInformationSession
#else
typealias ProbeMediaSession = AnyObject
#endif

enum FFmpegPhase: Equatable {
    case idle
    case remuxInitializing
    case remuxRunning
    case waitingForSegments
    case failed(ExperimentalPlaybackErrorCode)

    var label: String {
        switch self {
        case .idle:
            return "FFmpeg Idle"
        case .remuxInitializing:
            return "Remux Başlatılıyor"
        case .remuxRunning:
            return "Remux Çalışıyor"
        case .waitingForSegments:
            return "Segment Bekleniyor"
        case .failed:
            return "Remux Hatası"
        }
    }
}

struct PlaybackPreparationInfo {
    let state: ExperimentalPlaybackState
    let ffmpegPhase: FFmpegPhase
    let progress: Double
    let downloadRate: Double
    let seeders: Int
    let peers: Int
    let elapsed: TimeInterval
}

struct AudioTrackOption: Identifiable, Equatable {
    let sourceStreamIndex: Int
    let mapSpecifier: String
    let displayName: String
    let codecName: String
    let language: String?
    let isSupportedForCopy: Bool

    var id: Int { sourceStreamIndex }
}

@MainActor
final class ExperimentalPlaybackManager: ObservableObject {
    @Published private(set) var state: ExperimentalPlaybackState = .idle
    @Published private(set) var session: ExperimentalPlaybackSession?
    @Published private(set) var ffmpegPhase: FFmpegPhase = .idle
    @Published private(set) var playlistInfo: PlaylistInfo?
    @Published private(set) var preparationInfo = PlaybackPreparationInfo(state: .idle, ffmpegPhase: .idle, progress: 0, downloadRate: 0, seeders: 0, peers: 0, elapsed: 0)
    @Published private(set) var streamProgress: Double = 0
    @Published private(set) var downloadRateBytesPerSec: Double = 0
    @Published private(set) var connectedSeeders: Int = 0
    @Published private(set) var activePeers: Int = 0
    @Published private(set) var largestFileCompletedBytes: Int64 = 0
    @Published private(set) var largestFileLengthBytes: Int64 = 0
    @Published private(set) var audioTrackOptions: [AudioTrackOption] = []
    @Published private(set) var selectedAudioTrackIndex: Int?
    @Published private(set) var durationHintSeconds: Double?
    @Published private(set) var isAudioSwitchInProgress = false
    @Published private(set) var pendingResumeAfterAudioSwitchSeconds: Double?

    private let streamViewModel = StreamingViewModel()
    private let hlsServer = LocalHLSServer()
    private var cancellables = Set<AnyCancellable>()
    private var streamSessionDirURL: URL?
    private var pendingCleanupSessionDirURL: URL?
    private var readinessTimer: Timer?
    private var readinessDeadline: Date?
    private var remuxToken = UUID()
    private var seekProfileResetToken = UUID()
    private var debugMetricsTimer: Timer?
    private var firstFrameWatchdog: DispatchWorkItem?
    private var didReceiveFirstFrame = false
    private var didUseStartupAACFallback = false

    private let readinessTimeout: TimeInterval = 28
    private let delayedSessionCleanup: TimeInterval = 12
    private let switchSessionCleanupDelay: TimeInterval = 3
    private let firstFrameWatchdogTimeout: TimeInterval = 4
    private let probeTimeout: TimeInterval = 8

    init() {
        streamViewModel.$streamURL
            .receive(on: DispatchQueue.main)
            .sink { [weak self] url in
                guard let self, let url else { return }
                self.handleStreamReady(url)
            }
            .store(in: &cancellables)

        streamViewModel.$errorMessage
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in
                guard let self, let message, !message.isEmpty else { return }
                self.fail(.streamNotReady, message)
            }
            .store(in: &cancellables)

        streamViewModel.$progress
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                self?.streamProgress = value
                self?.updatePreparationInfo()
            }
            .store(in: &cancellables)

        streamViewModel.$downloadRateBytesPerSec
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                self?.downloadRateBytesPerSec = value
                self?.updatePreparationInfo()
            }
            .store(in: &cancellables)

        streamViewModel.$connectedSeeders
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                self?.connectedSeeders = value
                self?.updatePreparationInfo()
            }
            .store(in: &cancellables)

        streamViewModel.$activePeers
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                self?.activePeers = value
                self?.updatePreparationInfo()
            }
            .store(in: &cancellables)

        streamViewModel.$largestFileCompletedBytes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                self?.largestFileCompletedBytes = value
            }
            .store(in: &cancellables)

        streamViewModel.$largestFileLengthBytes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                self?.largestFileLengthBytes = value
            }
            .store(in: &cancellables)
    }

    // Added `currentHDRHint` state to remember it for `handleStreamReady` output
    private var currentHDRHint: HDRHint? = nil

    func start(magnetURI: String, hdrHint: HDRHint?) {
        resetForNewStart()
        currentHDRHint = hdrHint
        didReceiveFirstFrame = false
        didUseStartupAACFallback = false
        isAudioSwitchInProgress = false
        pendingResumeAfterAudioSwitchSeconds = nil
        startDebugMetricsTimer()
        setState(.preparingStream)
        streamViewModel.startStreaming(magnetLink: magnetURI)
    }

    private func resetForNewStart() {
        remuxToken = UUID()
        cancelFirstFrameWatchdog()
        readinessTimer?.invalidate()
        readinessTimer = nil
        readinessDeadline = nil

        #if canImport(ffmpegkit)
        FFmpegKit.cancel()
        #endif

        hlsServer.stop()
        cleanupSessionDirectory(delay: delayedSessionCleanup)
        if let pendingCleanupSessionDirURL {
            scheduleDirectoryCleanup(pendingCleanupSessionDirURL, delay: delayedSessionCleanup)
            self.pendingCleanupSessionDirURL = nil
        }

        session = nil
        streamProgress = 0
        downloadRateBytesPerSec = 0
        connectedSeeders = 0
        activePeers = 0
        largestFileCompletedBytes = 0
        largestFileLengthBytes = 0
        audioTrackOptions = []
        selectedAudioTrackIndex = nil
        durationHintSeconds = nil
        isAudioSwitchInProgress = false
        pendingResumeAfterAudioSwitchSeconds = nil
        didReceiveFirstFrame = false
        didUseStartupAACFallback = false
        playlistInfo = nil
        stopDebugMetricsTimer()
        setFFmpegPhase(.idle)
        updatePreparationInfo()
    }

    func stop() {
        resetForNewStart()
        streamViewModel.stopEngine()
        if case .failed = state {
            // Keep failed state for UI until next start.
        } else {
        setState(.idle)
        }
    }

    func notifySeekAction(targetSeconds: Double, currentPlaybackSeconds: Double) {
        streamViewModel.applyPerformanceProfile(.switchingAudioOrSeek)
        let token = UUID()
        seekProfileResetToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
            guard let self, self.seekProfileResetToken == token else { return }
            if case .ready = self.state {
                self.streamViewModel.applyPerformanceProfile(.steadyPlayback)
            }
        }

        guard case .ready = state,
              let currentSession = session else {
            return
        }

        let target = max(0, targetSeconds)
        let delta = abs(target - max(0, currentPlaybackSeconds))
        // Large timeline jumps need a remux restart near target time; local HLS seek alone can stick at old head.
        guard delta >= 75 else {
            return
        }

        pendingResumeAfterAudioSwitchSeconds = target
        setState(.startingRemux)
        startDebugMetricsTimer()
        beginRemuxSession(
            inputURL: currentSession.streamInputURL,
            hash: currentSession.hash,
            preferredAudioSourceStreamIndex: selectedAudioTrackIndex,
            isAudioSwitch: false,
            forceAAC: false,
            startAtSeconds: max(0, target - 2.0)
        )
    }

    func selectAudioTrack(sourceStreamIndex: Int, resumeTimeSeconds: Double) {
        guard case .ready = state,
              let currentSession = session,
              selectedAudioTrackIndex != sourceStreamIndex,
              audioTrackOptions.contains(where: { $0.sourceStreamIndex == sourceStreamIndex }) else {
            return
        }

        cancelFirstFrameWatchdog()
        isAudioSwitchInProgress = true
        pendingResumeAfterAudioSwitchSeconds = max(0, resumeTimeSeconds)
        streamViewModel.applyPerformanceProfile(.switchingAudioOrSeek)
        setState(.switchingAudio)
        startDebugMetricsTimer()

        beginRemuxSession(
            inputURL: currentSession.streamInputURL,
            hash: currentSession.hash,
            preferredAudioSourceStreamIndex: sourceStreamIndex,
            isAudioSwitch: true,
            forceAAC: false,
            startAtSeconds: max(0, resumeTimeSeconds - 1.0)
        )
    }

    func markAudioSwitchSeekConsumed() {
        pendingResumeAfterAudioSwitchSeconds = nil
    }

    func notifyFirstFrameRendered() {
        guard !didReceiveFirstFrame else { return }
        didReceiveFirstFrame = true
        cancelFirstFrameWatchdog()
    }

    private func handleStreamReady(_ inputURL: URL) {
        guard case .preparingStream = state else { return }
        let hash = URLComponents(url: inputURL, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == "hash" })?
            .value ?? UUID().uuidString

        setState(.startingRemux)
        beginRemuxSession(
            inputURL: inputURL,
            hash: hash,
            preferredAudioSourceStreamIndex: selectedAudioTrackIndex,
            isAudioSwitch: false,
            forceAAC: false,
            startAtSeconds: 0
        )
    }

    private func beginRemuxSession(
        inputURL: URL,
        hash: String,
        preferredAudioSourceStreamIndex: Int?,
        isAudioSwitch: Bool,
        forceAAC: Bool,
        startAtSeconds: Double
    ) {
        let previousSessionDir = streamSessionDirURL
        #if canImport(ffmpegkit)
        FFmpegKit.cancel()
        #endif

        do {
            let sessionId = UUID().uuidString
            let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("temp_stream", isDirectory: true)
            let sessionDir = root.appendingPathComponent(sessionId, isDirectory: true)
            try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)

            streamSessionDirURL = sessionDir

            let playlist = try hlsServer.start(rootDirectory: sessionDir, sessionId: sessionId)
            let hlsURL = playlist.playlistURL
            playlistInfo = playlist

            if (isAudioSwitch || forceAAC), let previousSessionDir {
                pendingCleanupSessionDirURL = previousSessionDir
            }

            session = ExperimentalPlaybackSession(
                id: sessionId,
                hash: hash,
                streamInputURL: inputURL,
                hlsRootURL: sessionDir,
                hlsServerURL: hlsURL,
                timelineAnchorSeconds: max(0, startAtSeconds),
                startedAt: Date()
            )

            startRemux(
                inputURL: inputURL,
                outputDir: sessionDir,
                hdrHint: currentHDRHint,
                preferredAudioSourceStreamIndex: preferredAudioSourceStreamIndex,
                forceAAC: forceAAC,
                startAtSeconds: max(0, startAtSeconds)
            )
        } catch {
            fail(.internalError, error.localizedDescription)
        }
    }

    private func startRemux(
        inputURL: URL,
        outputDir: URL,
        hdrHint: HDRHint?,
        preferredAudioSourceStreamIndex: Int?,
        forceAAC: Bool,
        startAtSeconds: Double
    ) {
        #if canImport(ffmpegkit)
        let token = UUID()
        remuxToken = token
        setFFmpegPhase(.remuxInitializing)
        let playlistPath = outputDir.appendingPathComponent("index.m3u8").path
        let segmentPath = outputDir.appendingPathComponent("segment_%03d.m4s").path
        let tag = videoTag(for: hdrHint, inputPath: inputURL.path)
        var didLaunchRemux = false

        let launchRemux: (ProbeMediaSession?, Bool) -> Void = { [weak self] probeSession, didTimeout in
            DispatchQueue.main.async {
                guard let self, self.remuxToken == token, !didLaunchRemux else { return }
                didLaunchRemux = true

                let trackOptions = didTimeout ? [] : self.audioTrackOptions(from: probeSession)
                let durationHint = didTimeout ? nil : self.parseDurationHintSeconds(from: probeSession)
                let selectedTrack = self.resolveSelectedAudioTrack(
                    from: trackOptions,
                    preferredSourceStreamIndex: preferredAudioSourceStreamIndex
                )
                let selectedSourceStreamIndex = selectedTrack?.sourceStreamIndex
                let selectedMapSpecifier = selectedTrack?.mapSpecifier ?? "0:a:0?"
                let audioArgs = self.audioArguments(for: selectedTrack, forceAAC: forceAAC)

                if didTimeout {
                    #if DEBUG
                    AppLogger.debug("[FFmpegAudio] FFprobe timeout. map=0:a:0? mode=fallback")
                    #endif
                }

                self.audioTrackOptions = trackOptions
                self.selectedAudioTrackIndex = selectedSourceStreamIndex
                self.durationHintSeconds = durationHint

                #if DEBUG
                let codecLog = selectedTrack?.codecName ?? "aac"
                let modeLog: String
                if forceAAC {
                    modeLog = "transcode(aac-forced)"
                } else {
                    modeLog = (selectedTrack?.isSupportedForCopy ?? false) ? "copy" : "transcode(aac)"
                }
                AppLogger.debug("[FFmpegAudio] stream=\(selectedSourceStreamIndex?.description ?? "none") map=\(selectedMapSpecifier) codec=\(codecLog) mode=\(modeLog)")
                #endif

                let commandArgs = [
                    "-hide_banner",
                    "-loglevel", "warning",
                    "-fflags", "+genpts",
                    "-avoid_negative_ts", "make_zero",
                    "-reconnect", "1",
                    "-reconnect_streamed", "1",
                    "-reconnect_delay_max", "5",
                    "-ss", String(format: "%.3f", startAtSeconds),
                    "-i", "\"\(inputURL.absoluteString)\"",
                    "-map", "0:v:0",
                    "-c:v", "copy",
                    "-tag:v", tag,
                    "-map", selectedMapSpecifier
                ] + audioArgs + [
                    "-sn",
                    "-dn",
                    "-f", "hls",
                    "-hls_time", "4",
                    "-hls_list_size", "0",
                    "-hls_flags", "independent_segments",
                    "-hls_segment_type", "fmp4",
                    "-hls_segment_filename", "\"\(segmentPath)\"",
                    "-master_pl_name", "index.m3u8",
                    "\"\(playlistPath)\""
                ]

                let command = commandArgs.joined(separator: " ")
                FFmpegKit.executeAsync(command) { ffmpegSession in
                    guard let ffmpegSession = ffmpegSession else { return }
                    DispatchQueue.main.async {
                        guard self.remuxToken == token else { return }
                        if let code = ffmpegSession.getReturnCode(), !ReturnCode.isSuccess(code) {
                            let failStack = ffmpegSession.getFailStackTrace() ?? ffmpegSession.getOutput() ?? "FFmpeg return code: \(code.getValue())"
                            self.fail(.remuxStartFailed, failStack, token: token)
                        }
                    }
                }

                self.setFFmpegPhase(.remuxRunning)
                self.setState(.bufferingHLS)
                self.startReadinessWatch()
                self.streamViewModel.applyPerformanceProfile(.startupHigh)
            }
        }

        let probeTimeoutWorkItem = DispatchWorkItem {
            launchRemux(nil, true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + probeTimeout, execute: probeTimeoutWorkItem)

        FFprobeKit.getMediaInformationAsync(inputURL.absoluteString) { [weak self] probeSession in
            guard let self = self, self.remuxToken == token else { return }
            probeTimeoutWorkItem.cancel()
            launchRemux(probeSession, false)
        }
        #else
        fail(.remuxStartFailed, "FFmpegKit modülü bulunamadı.")
        #endif
    }

    private func audioTrackOptions(from probeSession: ProbeMediaSession?) -> [AudioTrackOption] {
        #if canImport(ffmpegkit)
        guard let streams = probeSession?.getMediaInformation()?.getStreams() as? [StreamInformation] else {
            return []
        }

        var options: [AudioTrackOption] = []
        var audioStreamOrdinal = 0
        for stream in streams where stream.getType() == "audio" {
            let props = stream.getAllProperties() as? [String: Any]
            let codecName = ((props?["codec_name"] as? String) ?? "unknown").lowercased()
            let sourceStreamIndex = stream.getIndex()?.intValue
                ?? (props?["index"] as? Int)
                ?? ((props?["index"] as? String).flatMap { Int($0) })
                ?? audioStreamOrdinal
            let language = ((props?["tags"] as? [String: Any])?["language"] as? String)?.uppercased()
            let isSupportedForCopy = supportsAudioCopy(codecName: codecName)
            let languageLabel = language?.isEmpty == false ? language! : "AUDIO"
            let modeLabel = isSupportedForCopy ? "COPY" : "AAC"
            let displayName = "\(languageLabel) • \(codecName.uppercased()) • \(modeLabel) • #\(sourceStreamIndex)"

            options.append(
                AudioTrackOption(
                    sourceStreamIndex: sourceStreamIndex,
                    mapSpecifier: "0:a:\(audioStreamOrdinal)",
                    displayName: displayName,
                    codecName: codecName,
                    language: language,
                    isSupportedForCopy: isSupportedForCopy
                )
            )
            audioStreamOrdinal += 1
        }
        return options
        #else
        _ = probeSession
        return []
        #endif
    }

    private func resolveSelectedAudioTrack(
        from options: [AudioTrackOption],
        preferredSourceStreamIndex: Int?
    ) -> AudioTrackOption? {
        if let preferredSourceStreamIndex,
           let preferred = options.first(where: { $0.sourceStreamIndex == preferredSourceStreamIndex }) {
            return preferred
        }
        if let current = selectedAudioTrackIndex,
           let currentTrack = options.first(where: { $0.sourceStreamIndex == current }) {
            return currentTrack
        }
        return options.first
    }

    private func supportsAudioCopy(codecName: String) -> Bool {
        codecName == "aac" || codecName == "ac3" || codecName == "eac3"
    }

    private func parseDurationHintSeconds(from probeSession: ProbeMediaSession?) -> Double? {
        #if canImport(ffmpegkit)
        guard let rawDuration = probeSession?.getMediaInformation()?.getDuration() else {
            return nil
        }
        let trimmed = rawDuration.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let duration = Double(trimmed), duration > 0 else {
            return nil
        }
        return duration
        #else
        _ = probeSession
        return nil
        #endif
    }

    private func audioArguments(for selectedTrack: AudioTrackOption?, forceAAC: Bool) -> [String] {
        if forceAAC {
            return ["-c:a", "aac", "-b:a", "320k", "-ac", "2"]
        }
        guard let selectedTrack else {
            return ["-c:a", "aac", "-b:a", "320k", "-ac", "2"]
        }
        if selectedTrack.isSupportedForCopy {
            return ["-c:a", "copy"]
        }
        return ["-c:a", "aac", "-b:a", "320k", "-ac", "2"]
    }

    private func videoTag(for hint: HDRHint?, inputPath: String) -> String {
        if hint == .dolbyVision || hint == .hdr || inputPath.lowercased().contains("265") {
            return "hvc1"
        }
        return "avc1"
    }

    private func startReadinessWatch() {
        readinessTimer?.invalidate()
        readinessDeadline = Date().addingTimeInterval(readinessTimeout)

        readinessTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkReadiness()
            }
        }
    }

    private func checkReadiness() {
        guard case .bufferingHLS = state,
              let session,
              let deadline = readinessDeadline else { return }

        if Date() > deadline {
            fail(.hlsTimeout, "HLS playlist/segment hazır değil.")
            return
        }

        let playlistURL = session.hlsRootURL.appendingPathComponent("index.m3u8")
        guard FileManager.default.fileExists(atPath: playlistURL.path) else { return }

        var segmentCount = 0
        if let enumerator = FileManager.default.enumerator(at: session.hlsRootURL, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator {
                if url.pathExtension == "m4s" || url.pathExtension == "ts" {
                    segmentCount += 1
                }
            }
        }

        if segmentCount >= 1 {
            let wasAudioSwitch = isAudioSwitchInProgress
            readinessTimer?.invalidate()
            readinessTimer = nil
            setFFmpegPhase(.waitingForSegments)
            setState(.ready)
            isAudioSwitchInProgress = false
            streamViewModel.applyPerformanceProfile(.steadyPlayback)
            if !wasAudioSwitch {
                startFirstFrameWatchdogIfNeeded(for: session)
            }
            if let pendingCleanupSessionDirURL {
                scheduleDirectoryCleanup(pendingCleanupSessionDirURL, delay: switchSessionCleanupDelay)
                self.pendingCleanupSessionDirURL = nil
            }
        }
    }

    private func fail(_ code: ExperimentalPlaybackErrorCode, _ detail: String, token: UUID? = nil) {
        if let token, token != remuxToken {
            return
        }
        remuxToken = UUID()
        cancelFirstFrameWatchdog()

        readinessTimer?.invalidate()
        readinessTimer = nil

        #if canImport(ffmpegkit)
        FFmpegKit.cancel()
        #endif

        hlsServer.stop()
        streamViewModel.stopEngine()
        cleanupSessionDirectory(delay: delayedSessionCleanup)
        if let pendingCleanupSessionDirURL {
            scheduleDirectoryCleanup(pendingCleanupSessionDirURL, delay: delayedSessionCleanup)
            self.pendingCleanupSessionDirURL = nil
        }
        isAudioSwitchInProgress = false
        pendingResumeAfterAudioSwitchSeconds = nil
        stopDebugMetricsTimer()
        setFFmpegPhase(.failed(code))
        setState(.failed(code, detail))
    }

    private func startFirstFrameWatchdogIfNeeded(for currentSession: ExperimentalPlaybackSession) {
        guard !didReceiveFirstFrame else { return }
        cancelFirstFrameWatchdog()
        let expectedSessionId = currentSession.id
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleFirstFrameWatchdogTimeout(expectedSessionId: expectedSessionId)
            }
        }
        firstFrameWatchdog = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + firstFrameWatchdogTimeout, execute: workItem)
    }

    private func cancelFirstFrameWatchdog() {
        firstFrameWatchdog?.cancel()
        firstFrameWatchdog = nil
    }

    private func handleFirstFrameWatchdogTimeout(expectedSessionId: String) {
        guard let currentSession = session, currentSession.id == expectedSessionId else { return }
        guard case .ready = state else { return }
        guard !didReceiveFirstFrame else { return }

        if didUseStartupAACFallback {
            fail(.avOpenFailed, "İlk görüntü alınamadı. AAC fallback denendi ancak oynatma başlatılamadı.")
            return
        }

        didUseStartupAACFallback = true
        setState(.startingRemux)
        beginRemuxSession(
            inputURL: currentSession.streamInputURL,
            hash: currentSession.hash,
            preferredAudioSourceStreamIndex: selectedAudioTrackIndex,
            isAudioSwitch: false,
            forceAAC: true,
            startAtSeconds: currentSession.timelineAnchorSeconds
        )
    }

    private func cleanupSessionDirectory(delay: TimeInterval = 0) {
        guard let currentSessionDir = streamSessionDirURL else { return }
        let directoryURL = currentSessionDir
        streamSessionDirURL = nil

        if delay <= 0 {
            try? FileManager.default.removeItem(at: directoryURL)
            return
        }

        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) {
            try? FileManager.default.removeItem(at: directoryURL)
        }
    }

    private func scheduleDirectoryCleanup(_ directoryURL: URL, delay: TimeInterval) {
        if delay <= 0 {
            try? FileManager.default.removeItem(at: directoryURL)
            return
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) {
            try? FileManager.default.removeItem(at: directoryURL)
        }
    }

    private func setState(_ newState: ExperimentalPlaybackState) {
        state = newState
        updatePreparationInfo()
    }

    private func setFFmpegPhase(_ phase: FFmpegPhase) {
        ffmpegPhase = phase
        updatePreparationInfo()
    }

    private func updatePreparationInfo() {
        let elapsed = session.map { Date().timeIntervalSince($0.startedAt) } ?? 0
        preparationInfo = PlaybackPreparationInfo(
            state: state,
            ffmpegPhase: ffmpegPhase,
            progress: streamProgress,
            downloadRate: downloadRateBytesPerSec,
            seeders: connectedSeeders,
            peers: activePeers,
            elapsed: elapsed
        )
    }

    private func startDebugMetricsTimer() {
#if DEBUG
        debugMetricsTimer?.invalidate()
        debugMetricsTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let selectedAudio = self.selectedAudioTrackIndex?.description ?? "none"
                AppLogger.debug(
                    "[PerfSummary] state=\(self.state) ffmpeg=\(self.ffmpegPhase.label) " +
                    "progress=\(Int(self.streamProgress))% rate=\(Int(self.downloadRateBytesPerSec))B/s " +
                    "seed=\(self.connectedSeeders) peer=\(self.activePeers) audio=\(selectedAudio)"
                )
            }
        }
#endif
    }

    private func stopDebugMetricsTimer() {
        debugMetricsTimer?.invalidate()
        debugMetricsTimer = nil
    }
}
