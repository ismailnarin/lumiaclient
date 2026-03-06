import SwiftUI
import TVVLCKit

struct VLCVideoPlayer: UIViewRepresentable {
    let url: URL

    // Bindings to sync state with SwiftUI UI
    @Binding var isPlaying: Bool
    @Binding var currentTime: Float  // seconds
    @Binding var totalTime: Float    // seconds
    @Binding var seekToTime: Float?  // seek command

    // Subtitle bindings
    @Binding var subtitleTracks: [(index: Int, name: String)]
    @Binding var selectedSubtitleTrack: Int   // VLC track index (-1 = off, Int.max = external/auto)
    @Binding var externalSubtitleURL: URL?    // add external .srt slave
    @Binding var subtitleDelayMs: Int         // UI uses milliseconds
    @Binding var subtitleStyle: SubtitleStyleSettings
    @Binding var videoToneMode: VideoToneMode
    @Binding var audioTracks: [(index: Int, name: String)]
    @Binding var selectedAudioTrack: Int
    var startupLocked: Bool = false

    var onFirstFrameReady: (() -> Void)? = nil
    var onPlaybackProgressObserved: (() -> Void)? = nil

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        context.coordinator.attachPlayer(to: view, url: url, style: subtitleStyle, toneMode: videoToneMode)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.drawableView = uiView
        context.coordinator.startupLocked = startupLocked

        guard var activePlayer = context.coordinator.player else { return }

        // Playback state
        if isPlaying && !activePlayer.isPlaying {
            activePlayer.play()
        } else if !isPlaying && activePlayer.isPlaying {
            activePlayer.pause()
        }

        // Seek command
        if let targetTime = seekToTime {
            context.coordinator.handleSeekCommand(targetTime)
        }

        // Subtitle track selection
        let currentIndex = activePlayer.currentVideoSubTitleIndex
        if selectedSubtitleTrack != Int.max && selectedSubtitleTrack != Int(currentIndex) {
            activePlayer.currentVideoSubTitleIndex = Int32(selectedSubtitleTrack)
        }

        // Audio track selection
        let currentAudioTrackIndex = Int(activePlayer.currentAudioTrackIndex)
        if selectedAudioTrack != Int.min && selectedAudioTrack != currentAudioTrackIndex {
            activePlayer.currentAudioTrackIndex = Int32(selectedAudioTrack)
        }

        // Tone mode and subtitle style changes are handled via player recreation below.

        if context.coordinator.needsPlayerRecreate(for: subtitleStyle, toneMode: videoToneMode) {
            let didApply = context.coordinator.recreatePlayerKeepingState(
                style: subtitleStyle,
                url: url,
                desiredSubtitleTrack: selectedSubtitleTrack,
                toneMode: videoToneMode
            )
            if didApply {
                context.coordinator.appliedStyle = subtitleStyle
                context.coordinator.appliedStyleFingerprint = context.coordinator.styleFingerprint(for: subtitleStyle, toneMode: videoToneMode)
                context.coordinator.appliedVideoToneMode = videoToneMode
                if let recreatedPlayer = context.coordinator.player {
                    activePlayer = recreatedPlayer
                }
            }
        }
        context.coordinator.applyPendingStyleIfNeeded(url: url, desiredSubtitleTrack: selectedSubtitleTrack)

        // Subtitle delay (VLC expects microseconds)
        let desiredDelay = Int(subtitleDelayMs) * 1000
        if activePlayer.currentVideoSubTitleDelay != desiredDelay {
            activePlayer.currentVideoSubTitleDelay = desiredDelay
        }

        // Add external subtitle slave (run once per new URL)
        if let extURL = externalSubtitleURL,
           extURL != context.coordinator.lastExternalSubtitleURL {
            activePlayer.addPlaybackSlave(extURL, type: .subtitle, enforce: true)
            context.coordinator.lastExternalSubtitleURL = extURL
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.teardown(on: uiView)
    }

    class Coordinator: NSObject, VLCMediaPlayerDelegate {
        struct PlaybackSnapshot {
            let shouldResume: Bool
            let currentTimeMs: Int64
            let subtitleTrackIndex: Int
            let externalSubtitleURL: URL?
            let subtitleDelayUs: Int
            let audioTrackIndex: Int
            let audioDelayUs: Int
        }

        var parent: VLCVideoPlayer
        weak var drawableView: UIView?
        var player: VLCMediaPlayer?
        var lastExternalSubtitleURL: URL?
        var appliedStyle: SubtitleStyleSettings?
        var appliedStyleFingerprint: String?
        var appliedVideoToneMode: VideoToneMode = .standard
        var startupLocked: Bool = false
        private var didResolveInitialSubtitleAutoSelection = false
        private var didResolveInitialAudioAutoSelection = false
        private var hasReportedFirstFrame = false
        private var attachedAt: CFTimeInterval = 0
        private var lastProgressDispatchAt: CFTimeInterval = 0
        private var lastStyleRecreateAt: CFTimeInterval = 0
        private var isRecreatingStyle = false
        private var lastHandledSeekCommand: Float?
        private var progressSignalCount = 0
        private var pendingStyleAfterStartupUnlock: SubtitleStyleSettings?
        private var pendingToneModeAfterStartupUnlock: VideoToneMode?
        private let minStyleRecreateInterval: CFTimeInterval = 0.55

        init(parent: VLCVideoPlayer) {
            self.parent = parent
        }

        func attachPlayer(to view: UIView, url: URL, style: SubtitleStyleSettings, toneMode: VideoToneMode) {
            drawableView = view
            hasReportedFirstFrame = false
            didResolveInitialSubtitleAutoSelection = false
            didResolveInitialAudioAutoSelection = false
            lastHandledSeekCommand = nil
            progressSignalCount = 0
            startupLocked = parent.startupLocked
            pendingStyleAfterStartupUnlock = nil
            pendingToneModeAfterStartupUnlock = nil

            let player = createPlayer(style: style, toneMode: toneMode)
            player.drawable = view
            player.delegate = self
            configureMedia(for: player, url: url, style: style)

            self.player = player
            self.appliedStyle = style
            self.appliedStyleFingerprint = styleFingerprint(for: style, toneMode: toneMode)
            self.appliedVideoToneMode = toneMode
            self.attachedAt = CACurrentMediaTime()
            self.lastProgressDispatchAt = 0
            self.lastStyleRecreateAt = CACurrentMediaTime()
            AppLogger.debug("[SubtitleStyle] initial apply: \(styleFingerprint(for: style, toneMode: toneMode))")

            player.play()
        }


        func styleFingerprint(for style: SubtitleStyleSettings, toneMode: VideoToneMode) -> String {
            // toneMode is handled via SwiftUI modifiers — not included in VLC fingerprint.
            let merged = style.vlcPlayerOptions + style.vlcMediaOptions
            return merged.joined(separator: "|")
        }

        func needsPlayerRecreate(for style: SubtitleStyleSettings, toneMode: VideoToneMode) -> Bool {
            let playbackConfigChanged = styleFingerprint(for: style, toneMode: toneMode) != appliedStyleFingerprint
            guard playbackConfigChanged else { return false }
            guard !isRecreatingStyle else { return false }
            if startupLocked {
                pendingStyleAfterStartupUnlock = style
                pendingToneModeAfterStartupUnlock = toneMode
                return false
            }

            let elapsed = CACurrentMediaTime() - lastStyleRecreateAt
            return elapsed >= minStyleRecreateInterval
        }

        func seek(to targetTime: Float) {
            guard let player else { return }
            let targetMs = Int64(max(0, targetTime) * 1000)
            setPlayerTime(player, milliseconds: targetMs)
        }

        func handleSeekCommand(_ targetTime: Float) {
            let clamped = max(0, targetTime)
            if let lastHandledSeekCommand, abs(lastHandledSeekCommand - clamped) < 0.01 {
                DispatchQueue.main.async {
                    self.parent.seekToTime = nil
                }
                return
            }
            lastHandledSeekCommand = clamped
            seek(to: clamped)
            DispatchQueue.main.async {
                self.parent.seekToTime = nil
            }
        }

        @discardableResult
        func recreatePlayerKeepingState(style: SubtitleStyleSettings, url: URL, desiredSubtitleTrack: Int, toneMode: VideoToneMode) -> Bool {
            guard let oldPlayer = player, let view = drawableView else { return false }
            guard !isRecreatingStyle else { return false }
            isRecreatingStyle = true
            defer {
                isRecreatingStyle = false
                lastStyleRecreateAt = CACurrentMediaTime()
            }

            let snapshot = captureSnapshot(from: oldPlayer, desiredSubtitleTrack: desiredSubtitleTrack)
            hasReportedFirstFrame = false
            lastHandledSeekCommand = nil
            progressSignalCount = 0
            AppLogger.debug("[SubtitleStyle] recreating player with: \(styleFingerprint(for: style, toneMode: toneMode))")

            oldPlayer.delegate = nil
            oldPlayer.drawable = nil
            oldPlayer.stop()

            let newPlayer = createPlayer(style: style, toneMode: toneMode)
            newPlayer.drawable = view
            newPlayer.delegate = self
            configureMedia(for: newPlayer, url: url, style: style)

            player = newPlayer
            appliedVideoToneMode = toneMode
            newPlayer.play()

            restorePlaybackState(snapshot, on: newPlayer)

            return true
        }

        func applyPendingStyleIfNeeded(url: URL, desiredSubtitleTrack: Int) {
            guard !startupLocked else { return }
            guard let pendingStyle = pendingStyleAfterStartupUnlock,
                  let pendingToneMode = pendingToneModeAfterStartupUnlock else { return }
            pendingStyleAfterStartupUnlock = nil
            pendingToneModeAfterStartupUnlock = nil
            let didApply = recreatePlayerKeepingState(
                style: pendingStyle,
                url: url,
                desiredSubtitleTrack: desiredSubtitleTrack,
                toneMode: pendingToneMode
            )
            if didApply {
                appliedStyle = pendingStyle
                appliedStyleFingerprint = styleFingerprint(for: pendingStyle, toneMode: pendingToneMode)
                appliedVideoToneMode = pendingToneMode
            }
        }

        func mediaPlayerTimeChanged(_ aNotification: Notification) {
            guard let player = player else { return }
            DispatchQueue.main.async {
                if self.parent.seekToTime == nil {
                    let newCurrentTime = Float(self.timeMilliseconds(player.time)) / 1000.0
                    if abs(self.parent.currentTime - newCurrentTime) > 0.01 {
                        self.parent.currentTime = newCurrentTime
                    }
                }

                let mediaLengthMs = self.timeMilliseconds(player.media?.length)
                if mediaLengthMs > 0 {
                    let newTotalTime = Float(mediaLengthMs) / 1000.0
                    if abs(self.parent.totalTime - newTotalTime) > 0.01 {
                        self.parent.totalTime = newTotalTime
                    }
                }

                if self.parent.isPlaying != player.isPlaying {
                    self.parent.isPlaying = player.isPlaying
                }
                self.refreshSubtitleTracks(player: player)
                self.refreshAudioTracks(player: player)
                self.reportFirstFrameIfNeeded(player: player)
                self.reportPlaybackProgressObservedIfNeeded(player: player)
            }
        }

        func mediaPlayerStateChanged(_ aNotification: Notification) {
            guard let player = player else { return }
            DispatchQueue.main.async {
                if self.parent.isPlaying != player.isPlaying {
                    self.parent.isPlaying = player.isPlaying
                }
                self.refreshSubtitleTracks(player: player)
                self.refreshAudioTracks(player: player)
                self.reportFirstFrameIfNeeded(player: player)
                self.reportPlaybackProgressObservedIfNeeded(player: player)
            }
        }

        func teardown(on uiView: UIView) {
            let cleanup = {
                guard let player = self.player else { return }
                player.delegate = nil
                player.drawable = nil
                player.stop()
                self.player = nil
                self.drawableView = nil
            }

            if Thread.isMainThread {
                cleanup()
            } else {
                DispatchQueue.main.async(execute: cleanup)
            }
        }

        private func createPlayer(style: SubtitleStyleSettings, toneMode: VideoToneMode) -> VLCMediaPlayer {
            let requestedOptions = Self.basePlayerOptions + tonePlayerOptions(for: toneMode) + style.vlcPlayerOptions
            let options = sanitize(
                requestedOptions,
                removingAnyPrefixIn: Self.unsupportedPlayerOptionPrefixes
            )
            if options.count != requestedOptions.count {
                AppLogger.debug("[SubtitleStyle] removed unsupported player options for this libvlc build")
            }
            AppLogger.debug("[SubtitleStyle] libvlc options -> \(options.joined(separator: " "))")
            return VLCMediaPlayer(options: options)
        }

        private func tonePlayerOptions(for toneMode: VideoToneMode) -> [String] {
            // adjust-* values must NOT be passed as init options — VLC rejects them.
            // Actual values are applied at runtime via applyVideoTone(_:to:).
            return []
        }

        private func configureMedia(for player: VLCMediaPlayer, url: URL, style: SubtitleStyleSettings) {
            let media = VLCMedia(url: url)
            let requestedOptions = style.vlcMediaOptions
            let options = sanitize(
                requestedOptions,
                removingAnyPrefixIn: Self.unsupportedMediaOptionPrefixes
            )
            if options.count != requestedOptions.count {
                AppLogger.debug("[SubtitleStyle] removed unsupported media options for this libvlc build")
            }
            AppLogger.debug("[SubtitleStyle] media options -> \(options.joined(separator: " "))")
            options.forEach { media.addOption($0) }
            player.media = media
        }

        private static let basePlayerOptions: [String] = [
            "--no-video-title-show"
        ]

        // Some tvOS TVVLCKit builds reject malformed bool syntax like
        // "--freetype-bold=0". Keep boolean flags, drop only key=value forms.
        private static let unsupportedPlayerOptionPrefixes: [String] = [
            "--freetype-bold="
        ]

        private static let unsupportedMediaOptionPrefixes: [String] = [
            ":freetype-bold="
        ]

        private func sanitize(_ options: [String], removingAnyPrefixIn unsupportedPrefixes: [String]) -> [String] {
            options.filter { option in
                unsupportedPrefixes.contains(where: { option.hasPrefix($0) }) == false
            }
        }

        private func captureSnapshot(from player: VLCMediaPlayer, desiredSubtitleTrack: Int) -> PlaybackSnapshot {
            let shouldResume = player.isPlaying
            let currentMs = max(currentPlaybackMilliseconds(from: player), Int64(parent.currentTime * 1000.0))
            let subtitleTrack = desiredSubtitleTrack == Int.max ? Int(player.currentVideoSubTitleIndex) : desiredSubtitleTrack

            return PlaybackSnapshot(
                shouldResume: shouldResume,
                currentTimeMs: currentMs,
                subtitleTrackIndex: subtitleTrack,
                externalSubtitleURL: lastExternalSubtitleURL,
                subtitleDelayUs: player.currentVideoSubTitleDelay,
                audioTrackIndex: Int(player.currentAudioTrackIndex),
                audioDelayUs: player.currentAudioPlaybackDelay
            )
        }

        private func restorePlaybackState(_ snapshot: PlaybackSnapshot, on player: VLCMediaPlayer) {
            if let extURL = snapshot.externalSubtitleURL {
                player.addPlaybackSlave(extURL, type: .subtitle, enforce: true)
                lastExternalSubtitleURL = extURL
            }

            if snapshot.subtitleTrackIndex != Int.max {
                player.currentVideoSubTitleIndex = Int32(snapshot.subtitleTrackIndex)
            }

            player.currentVideoSubTitleDelay = snapshot.subtitleDelayUs
            player.currentAudioTrackIndex = Int32(snapshot.audioTrackIndex)
            player.currentAudioPlaybackDelay = snapshot.audioDelayUs

            let restoreBlock: () -> Void = {
                self.setPlayerTime(player, milliseconds: snapshot.currentTimeMs)
                if snapshot.subtitleTrackIndex != Int.max {
                    player.currentVideoSubTitleIndex = Int32(snapshot.subtitleTrackIndex)
                }
                player.currentVideoSubTitleDelay = snapshot.subtitleDelayUs
                player.currentAudioTrackIndex = Int32(snapshot.audioTrackIndex)
                player.currentAudioPlaybackDelay = snapshot.audioDelayUs

                if snapshot.shouldResume {
                    if !player.isPlaying {
                        player.play()
                    }
                } else {
                    player.pause()
                }
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.20, execute: restoreBlock)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: restoreBlock)
        }

        private func reportFirstFrameIfNeeded(player: VLCMediaPlayer) {
            guard !hasReportedFirstFrame else { return }
            let playbackMs = currentPlaybackMilliseconds(from: player)
            let hasProgress = playbackMs > 0 || player.position > 0.001
            let mediaLengthMs = timeMilliseconds(player.media?.length)
            let state = player.state
            let playableState = state == .playing || state == .buffering || state == .paused
            let hasDurationAndPlayableState = mediaLengthMs > 0 && playableState && playbackMs > 500
            let elapsedSinceAttach = CACurrentMediaTime() - attachedAt
            let strictProgressFallback = elapsedSinceAttach > 1.2
                && progressSignalCount >= 2
                && hasProgress
                && hasDurationAndPlayableState
            guard player.hasVideoOut || strictProgressFallback else { return }

            hasReportedFirstFrame = true
            let callback = parent.onFirstFrameReady
            DispatchQueue.main.async {
                callback?()
            }
        }

        private func reportPlaybackProgressObservedIfNeeded(player: VLCMediaPlayer) {
            let playbackMs = currentPlaybackMilliseconds(from: player)
            let hasProgress = playbackMs > 0 || player.position > 0.001
            let mediaLengthMs = timeMilliseconds(player.media?.length)
            let state = player.state
            let playableState = state == .playing || state == .buffering || state == .paused
            let hasDurationAndPlayableState = mediaLengthMs > 0 && playableState
            guard player.hasVideoOut || (hasProgress && hasDurationAndPlayableState) else { return }

            let now = CACurrentMediaTime()
            let minimumDispatchInterval = startupLocked ? 0.5 : 0.25
            if now - lastProgressDispatchAt < minimumDispatchInterval { return }
            lastProgressDispatchAt = now
            progressSignalCount += 1

            let callback = parent.onPlaybackProgressObserved
            DispatchQueue.main.async {
                callback?()
            }
        }

        private func currentPlaybackMilliseconds(from player: VLCMediaPlayer) -> Int64 {
            let fromTime = timeMilliseconds(player.time)
            if fromTime > 0 {
                return fromTime
            }
            return Int64(parent.currentTime * 1000.0)
        }

        private func setPlayerTime(_ player: VLCMediaPlayer, milliseconds: Int64) {
            guard milliseconds > 0 else { return }
            player.time = VLCTime(number: NSNumber(value: milliseconds))
        }

        private func timeMilliseconds(_ time: VLCTime?) -> Int64 {
            Int64(time?.value?.int64Value ?? 0)
        }

        // Populate subtitle track list when VLC reports tracks
        private func refreshSubtitleTracks(player: VLCMediaPlayer) {
            guard let names = player.videoSubTitlesNames as? [String],
                  let indices = player.videoSubTitlesIndexes as? [NSNumber],
                  !names.isEmpty else { return }

            let tracks = zip(indices, names).map { (index: $0.intValue, name: $1) }
            if tracks.map(\.index) != self.parent.subtitleTracks.map(\.index)
                || tracks.map(\.name) != self.parent.subtitleTracks.map(\.name) {
                self.parent.subtitleTracks = tracks
            }

            applyInitialTurkishSubtitleSelectionIfNeeded(tracks: tracks, player: player)
        }

        private func applyInitialTurkishSubtitleSelectionIfNeeded(
            tracks: [(index: Int, name: String)],
            player: VLCMediaPlayer
        ) {
            guard !didResolveInitialSubtitleAutoSelection else { return }
            // Do not override explicit external subtitle selection.
            guard parent.selectedSubtitleTrack != Int.max else {
                didResolveInitialSubtitleAutoSelection = true
                return
            }

            // Only auto-pick once when subtitle is still in default "Kapalı" state.
            guard parent.selectedSubtitleTrack == -1 || Int(player.currentVideoSubTitleIndex) == -1 else {
                didResolveInitialSubtitleAutoSelection = true
                return
            }

            guard let turkishTrack = preferredTurkishTrackIndex(in: tracks) else {
                didResolveInitialSubtitleAutoSelection = true
                return
            }

            parent.selectedSubtitleTrack = turkishTrack
            player.currentVideoSubTitleIndex = Int32(turkishTrack)
            didResolveInitialSubtitleAutoSelection = true
        }

        private func preferredTurkishTrackIndex(in tracks: [(index: Int, name: String)]) -> Int? {
            let preferredTokens: Set<String> = ["tr", "tur", "turk", "turkce", "turkish"]

            for track in tracks {
                let normalized = normalizedSubtitleTrackName(track.name)
                let tokens = normalized
                    .components(separatedBy: CharacterSet.alphanumerics.inverted)
                    .filter { !$0.isEmpty }

                if !Set(tokens).intersection(preferredTokens).isEmpty {
                    return track.index
                }

                if normalized.contains("turkce") || normalized.contains("turkish") {
                    return track.index
                }
            }
            return nil
        }

        private func normalizedSubtitleTrackName(_ raw: String) -> String {
            raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                .replacingOccurrences(of: "ı", with: "i")
                .lowercased()
        }

        private func refreshAudioTracks(player: VLCMediaPlayer) {
            guard let names = player.audioTrackNames as? [String],
                  let indices = player.audioTrackIndexes as? [NSNumber],
                  !names.isEmpty else { return }

            let tracks = zip(indices, names).map { (index: $0.intValue, name: $1) }
            if tracks.map(\.index) != self.parent.audioTracks.map(\.index)
                || tracks.map(\.name) != self.parent.audioTracks.map(\.name) {
                self.parent.audioTracks = tracks
            }

            let current = Int(player.currentAudioTrackIndex)
            applyInitialPreferredAudioSelectionIfNeeded(tracks: tracks, player: player)

            let hasExplicitSelection = self.parent.selectedAudioTrack != Int.min
            if !hasExplicitSelection && self.parent.selectedAudioTrack != current {
                self.parent.selectedAudioTrack = current
            }
        }

        private func applyInitialPreferredAudioSelectionIfNeeded(
            tracks: [(index: Int, name: String)],
            player: VLCMediaPlayer
        ) {
            guard !didResolveInitialAudioAutoSelection else { return }
            guard parent.selectedAudioTrack == Int.min else {
                didResolveInitialAudioAutoSelection = true
                return
            }
            guard let preferredTrack = preferredInitialAudioTrack(in: tracks) else {
                didResolveInitialAudioAutoSelection = true
                return
            }

            didResolveInitialAudioAutoSelection = true
            parent.selectedAudioTrack = preferredTrack.index

            let current = Int(player.currentAudioTrackIndex)
            if current != preferredTrack.index {
                player.currentAudioTrackIndex = Int32(preferredTrack.index)
            }
            AppLogger.debug("[VLCAudio] initial track=\(preferredTrack.index) name=\(preferredTrack.name)")
        }

        private func preferredInitialAudioTrack(in tracks: [(index: Int, name: String)]) -> (index: Int, name: String)? {
            let playableTracks = tracks.filter { $0.index >= 0 }
            guard !playableTracks.isEmpty else { return nil }

            if let english = playableTracks.first(where: isPreferredEnglishAudioTrack(_:)) {
                return english
            }

            return playableTracks.first
        }

        private func isPreferredEnglishAudioTrack(_ track: (index: Int, name: String)) -> Bool {
            let normalized = normalizedAudioTrackName(track.name)
            let englishTokens = [
                "english", "eng", "en ", "(en)", "[en]", "en-", "enus", "en-us", "en_gb", "en-gb"
            ]
            if englishTokens.contains(where: { normalized.contains($0) }) {
                return true
            }

            let words = Set(
                normalized.components(separatedBy: CharacterSet.alphanumerics.inverted)
                    .filter { !$0.isEmpty }
            )
            return words.contains("en") || words.contains("eng") || words.contains("english")
        }

        private func normalizedAudioTrackName(_ raw: String) -> String {
            raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                .replacingOccurrences(of: "ı", with: "i")
                .lowercased()
        }
    }
}
