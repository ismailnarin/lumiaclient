package main

import "C"

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/anacrolix/torrent"
	"github.com/anacrolix/torrent/storage"
)

type Engine struct {
	client    *torrent.Client
	torrents  map[string]*torrent.Torrent
	windows   map[string]*streamWindowState
	mutex     sync.Mutex
	server    *http.Server
	ServerURL string
}

type torrentPerformanceProfile int64

type streamWindowState struct {
	LastOffset               int64
	LastAt                   time.Time
	SeekBurstCount           int
	RequestedOffset          int64
	ActiveWindowFrom         int64
	ActiveWindowTo           int64
	PolicyMode               string
	StartupPhase             string
	StartupHeadTargetBytes   int64
	StartupHeadReadableBytes int64
	StartupWarmReadPassed    bool
	StartupTailPassed        bool
	BootstrapActive          bool
	FirstFrameCommitted      bool
	LastRangeAt              time.Time
	ContainerKind            string
}

type containerStartupPolicy struct {
	Kind              string
	HeadTargetBytes   int64
	WarmReadSpanBytes int64
	TailMetadataBytes int64
}

type startupReadinessSnapshot struct {
	ContainerKind               string `json:"containerKind"`
	HeadTargetBytes             int64  `json:"headTargetBytes"`
	ContiguousHeadReadableBytes int64  `json:"headReadableBytes"`
	WarmReadPassed              bool   `json:"warmReadPassed"`
	TailCheckPassed             bool   `json:"tailCheckPassed"`
	AttachReady                 bool   `json:"attachReady"`
}

const (
	profileStartupHigh torrentPerformanceProfile = iota
	profileSteadyPlayback
	profileSwitchingAudioOrSeek
)

const (
	maxConnsStartupHigh = 40
	maxConnsSteady      = 40
	maxConnsSwitching   = 44
	defaultProfileConns = maxConnsSteady
	buildFingerprintTag = "2026-02-27-vlc-startup-recovery"
)

var (
	globalEngine *Engine
	engineMutex  sync.Mutex
)

//export InitializeEngine
func InitializeEngine(cDataDir *C.char) {
	engineMutex.Lock()
	defer engineMutex.Unlock()

	if globalEngine != nil {
		return
	}

	os.Setenv("TORRENT_STORAGE_DEFAULT_FILE_IO", "classic")

	dataDir := C.GoString(cDataDir)
	cfg := torrent.NewDefaultClientConfig()
	cfg.DataDir = dataDir
	cfg.NoUpload = true
	cfg.ListenPort = 0
	cfg.NoDefaultPortForwarding = true
	cfg.DefaultStorage = storage.NewFile(dataDir)
	cfg.EstablishedConnsPerTorrent = 48
	cfg.HalfOpenConnsPerTorrent = 24
	cfg.TotalHalfOpenConns = 48
	cfg.DisablePEX = false

	tClient, err := torrent.NewClient(cfg)
	if err != nil {
		log.Printf("Failed to create torrent client: %v\n", err)
		return
	}

	globalEngine = &Engine{
		client:   tClient,
		torrents: make(map[string]*torrent.Torrent),
		windows:  make(map[string]*streamWindowState),
	}
}

//export StartHTTP
func StartHTTP(port int) *C.char {
	engineMutex.Lock()
	defer engineMutex.Unlock()

	if globalEngine == nil {
		return C.CString("")
	}

	e := globalEngine
	if e.server != nil {
		return C.CString(e.ServerURL)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/stream", e.streamHandler)

	var ln net.Listener
	var actualPort int
	for try := 0; try < 20; try++ {
		p := port + try
		addr := fmt.Sprintf("127.0.0.1:%d", p)
		var err error
		ln, err = net.Listen("tcp", addr)
		if err == nil {
			actualPort = p
			break
		}
		log.Printf("Port %d unavailable: %v\n", p, err)
	}
	if ln == nil {
		log.Printf("Could not bind any port in range %d-%d\n", port, port+19)
		return C.CString("")
	}

	addr := fmt.Sprintf("127.0.0.1:%d", actualPort)
	e.server = &http.Server{Addr: addr, Handler: mux}
	e.ServerURL = fmt.Sprintf("http://%s/stream", addr)

	go func() {
		log.Printf("HTTP server listening on %s\n", e.ServerURL)
		if err := e.server.Serve(ln); err != nil && err != http.ErrServerClosed {
			log.Printf("HTTP server error: %v\n", err)
			engineMutex.Lock()
			if globalEngine == e {
				e.server = nil
			}
			engineMutex.Unlock()
		}
	}()

	return C.CString(e.ServerURL)
}

//export GetEngineBuildFingerprint
func GetEngineBuildFingerprint() *C.char {
	return C.CString(fmt.Sprintf(
		"startup=%d steady=%d switching=%d windowing=on piece_completion=nosqlite build=%s",
		maxConnsStartupHigh,
		maxConnsSteady,
		maxConnsSwitching,
		buildFingerprintTag,
	))
}

//export MarkFirstFrameCommitted
func MarkFirstFrameCommitted(cHash *C.char) {
	engineMutex.Lock()
	e := globalEngine
	engineMutex.Unlock()
	if e == nil {
		return
	}

	hash := strings.TrimSpace(C.GoString(cHash))
	if hash == "" {
		return
	}

	e.mutex.Lock()
	defer e.mutex.Unlock()
	if state, ok := e.windows[hash]; ok && state != nil {
		state.FirstFrameCommitted = true
		state.BootstrapActive = false
		state.StartupPhase = "steady_playback"
		state.PolicyMode = "steady_window"
	}
}

//export AddMagnet
func AddMagnet(cMagnetURI *C.char) *C.char {
	engineMutex.Lock()
	e := globalEngine
	engineMutex.Unlock()

	if e == nil {
		return C.CString("Error: Engine not initialized")
	}

	magnetURI := C.GoString(cMagnetURI)
	t, err := e.client.AddMagnet(magnetURI)
	if err != nil {
		return C.CString(fmt.Sprintf("Error: %v", err))
	}
	hash := t.InfoHash().String()
	applyProfileToTorrent(t, profileStartupHigh, hash)

	go func() {
		<-t.GotInfo()
		log.Printf("Got Info for: %s (pieces: %d, length: %d MB)\n", t.Name(), t.NumPieces(), t.Length()/1024/1024)
		largest := findLargestFile(t)
		if largest != nil {
			policy := detectContainerStartupPolicy(largest.DisplayPath())
			e.applyStartupBootstrapWindow(hash, t, largest, policy)
			log.Printf("Streaming target selected: %s (%d MB)\n", largest.DisplayPath(), largest.Length()/1024/1024)
		}
	}()

	e.mutex.Lock()
	e.torrents[hash] = t
	e.windows[hash] = &streamWindowState{PolicyMode: "startup_window", StartupPhase: "metadata_ready"}
	e.mutex.Unlock()

	return C.CString(hash)
}

//export SetTorrentPerformanceProfile
func SetTorrentPerformanceProfile(cHash *C.char, profile int64) {
	engineMutex.Lock()
	e := globalEngine
	engineMutex.Unlock()
	if e == nil {
		return
	}

	hash := strings.TrimSpace(C.GoString(cHash))
	if hash == "" {
		return
	}

	e.mutex.Lock()
	t, exists := e.torrents[hash]
	e.mutex.Unlock()
	if !exists || t == nil {
		log.Printf("Profile request ignored, torrent not found: hash=%s profile=%d\n", shortHash(hash), profile)
		return
	}

	applyProfileToTorrent(t, torrentPerformanceProfile(profile), hash)
}

//export GetProgress
func GetProgress(cHash *C.char) float64 {
	engineMutex.Lock()
	e := globalEngine
	engineMutex.Unlock()
	if e == nil {
		return 0
	}

	hash := C.GoString(cHash)
	e.mutex.Lock()
	t, exists := e.torrents[hash]
	e.mutex.Unlock()
	if !exists || t.Info() == nil {
		return 0
	}

	bytesCompleted := t.BytesCompleted()
	length := t.Length()
	if length == 0 {
		return 0
	}
	return float64(bytesCompleted) / float64(length) * 100.0
}

func (e *Engine) streamHandler(w http.ResponseWriter, r *http.Request) {
	defer func() {
		if rec := recover(); rec != nil {
			log.Printf("stream handler panic recovered: %v", rec)
			http.Error(w, "Stream temporarily unavailable", http.StatusServiceUnavailable)
		}
	}()

	hash := r.URL.Query().Get("hash")
	e.mutex.Lock()
	t, exists := e.torrents[hash]
	e.mutex.Unlock()
	if !exists {
		http.Error(w, "Torrent not found", http.StatusNotFound)
		return
	}

	if r.URL.Query().Get("stats") == "1" {
		e.writeStats(w, t, hash)
		return
	}

	if r.Header.Get("X-Stream-Probe") == "1" {
		select {
		case <-t.GotInfo():
		default:
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusServiceUnavailable)
			_ = json.NewEncoder(w).Encode(startupReadinessSnapshot{})
			return
		}

		largest := findLargestFile(t)
		if largest == nil {
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusServiceUnavailable)
			_ = json.NewEncoder(w).Encode(startupReadinessSnapshot{})
			return
		}

		policy := detectContainerStartupPolicy(largest.DisplayPath())
		snapshot := e.probeStartupReadiness(hash, largest, policy)
		status := http.StatusServiceUnavailable
		if snapshot.AttachReady {
			status = http.StatusOK
		}
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		_ = json.NewEncoder(w).Encode(snapshot)
		return
	}

	<-t.GotInfo()
	largest := findLargestFile(t)
	if largest == nil {
		http.Error(w, "No files found in torrent", http.StatusNotFound)
		return
	}

	reader := largest.NewReader()
	defer reader.Close()

	requestedOffset := extractRequestedOffset(r)
	if state := e.getOrCreateWindowState(hash); state != nil {
		state.LastRangeAt = time.Now()
	}
	e.applyPlaybackWindow(hash, t, largest, requestedOffset)

	reader.SetContext(r.Context())
	reader.SetResponsive()
	reader.SetReadahead(8 * 1024 * 1024)

	http.ServeContent(w, r, largest.DisplayPath(), time.Time{}, reader)
}

func applyProfileToTorrent(t *torrent.Torrent, profile torrentPerformanceProfile, hash string) {
	profileName, maxConns := resolveProfile(profile)
	old := t.SetMaxEstablishedConns(maxConns)
	log.Printf("Performance profile applied: hash=%s profile=%s maxEstablishedConns=%d old=%d\n", shortHash(hash), profileName, maxConns, old)
}

func resolveProfile(profile torrentPerformanceProfile) (string, int) {
	switch profile {
	case profileStartupHigh:
		return "startup_high", maxConnsStartupHigh
	case profileSteadyPlayback:
		return "steady_playback", maxConnsSteady
	case profileSwitchingAudioOrSeek:
		return "switching_audio_or_seek", maxConnsSwitching
	default:
		return "default", defaultProfileConns
	}
}

func shortHash(hash string) string {
	if len(hash) >= 8 {
		return hash[:8]
	}
	if hash == "" {
		return "-"
	}
	return hash
}

func findLargestFile(t *torrent.Torrent) *torrent.File {
	var largest *torrent.File
	var maxLen int64
	for _, f := range t.Files() {
		if f.Length() > maxLen {
			maxLen = f.Length()
			largest = f
		}
	}
	return largest
}

func looksLikeMP4Path(path string) bool {
	lower := strings.ToLower(strings.TrimSpace(path))
	return strings.HasSuffix(lower, ".mp4") || strings.HasSuffix(lower, ".m4v") || strings.HasSuffix(lower, ".mov")
}

func looksLikeMKVPath(path string) bool {
	lower := strings.ToLower(strings.TrimSpace(path))
	return strings.HasSuffix(lower, ".mkv")
}

func detectContainerStartupPolicy(path string) containerStartupPolicy {
	switch {
	case looksLikeMP4Path(path):
		return containerStartupPolicy{Kind: "mp4", HeadTargetBytes: 24 * 1024 * 1024, WarmReadSpanBytes: 256 * 1024, TailMetadataBytes: 12 * 1024 * 1024}
	case looksLikeMKVPath(path):
		return containerStartupPolicy{Kind: "mkv", HeadTargetBytes: 96 * 1024 * 1024, WarmReadSpanBytes: 512 * 1024, TailMetadataBytes: 0}
	default:
		return containerStartupPolicy{Kind: "unknown", HeadTargetBytes: 64 * 1024 * 1024, WarmReadSpanBytes: 384 * 1024, TailMetadataBytes: 0}
	}
}

func canReadOffset(file *torrent.File, offset int64, timeout time.Duration) bool {
	reader := file.NewReader()
	defer reader.Close()
	reader.SetResponsive()
	reader.SetReadahead(2 * 1024 * 1024)

	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	reader.SetContext(ctx)

	if offset > 0 {
		if _, err := reader.Seek(offset, io.SeekStart); err != nil {
			return false
		}
	}

	buf := make([]byte, 1)
	n, err := reader.Read(buf)
	if n > 0 {
		return true
	}
	return err == nil
}

func canReadSpan(file *torrent.File, offset int64, span int64, timeout time.Duration) bool {
	reader := file.NewReader()
	defer reader.Close()
	reader.SetResponsive()
	reader.SetReadahead(maxInt64(2*1024*1024, span))

	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	reader.SetContext(ctx)

	if offset > 0 {
		if _, err := reader.Seek(offset, io.SeekStart); err != nil {
			return false
		}
	}

	remaining := span
	buf := make([]byte, 32*1024)
	for remaining > 0 {
		chunk := minInt64(int64(len(buf)), remaining)
		n, err := reader.Read(buf[:chunk])
		if n <= 0 {
			return false
		}
		remaining -= int64(n)
		if err == io.EOF {
			break
		}
		if err != nil {
			return false
		}
	}
	return true
}

func measureContiguousReadableHead(file *torrent.File, maxBytes int64, timeout time.Duration) int64 {
	if maxBytes <= 0 {
		return 0
	}
	step := int64(4 * 1024 * 1024)
	if maxBytes < step {
		step = maxBytes
	}

	var readable int64
	for probeEnd := step; probeEnd <= maxBytes; probeEnd += step {
		if !canReadOffset(file, probeEnd-1, timeout) {
			break
		}
		readable = probeEnd
	}
	if readable == 0 && canReadOffset(file, 0, timeout) {
		return minInt64(maxBytes, 512*1024)
	}
	return minInt64(readable, maxBytes)
}

func extractRequestedOffset(r *http.Request) int64 {
	header := strings.TrimSpace(r.Header.Get("Range"))
	if header == "" || !strings.HasPrefix(header, "bytes=") {
		return 0
	}
	raw := strings.TrimPrefix(header, "bytes=")
	segments := strings.SplitN(raw, ",", 2)
	first := strings.TrimSpace(segments[0])
	bounds := strings.SplitN(first, "-", 2)
	if len(bounds) != 2 || bounds[0] == "" {
		return 0
	}
	offset, err := strconv.ParseInt(bounds[0], 10, 64)
	if err != nil || offset < 0 {
		return 0
	}
	return offset
}

func (e *Engine) applyPlaybackWindow(hash string, t *torrent.Torrent, file *torrent.File, requestedOffset int64) {
	state := e.getOrCreateWindowState(hash)
	if state == nil {
		return
	}
	if !state.FirstFrameCommitted {
		e.applyOverlappedStartupAndLiveWindow(hash, t, file, requestedOffset)
		return
	}
	e.applyDynamicWindow(hash, t, file, requestedOffset, false)
}

func (e *Engine) applyDynamicWindow(hash string, t *torrent.Torrent, file *torrent.File, requestedOffset int64, keepBootstrap bool) {
	info := t.Info()
	if info == nil || info.PieceLength <= 0 {
		return
	}
	file.Download()
	totalPieces := file.EndPieceIndex() - file.BeginPieceIndex()
	if totalPieces <= 0 {
		return
	}

	now := time.Now()
	state := e.getOrCreateWindowState(hash)
	jump := absInt64(requestedOffset - state.LastOffset)
	if jump > 64*1024*1024 && now.Sub(state.LastAt) <= 8*time.Second {
		state.SeekBurstCount++
	} else if now.Sub(state.LastAt) > 8*time.Second {
		state.SeekBurstCount = 0
	}

	aheadBytes := int64(256 * 1024 * 1024)
	behindBytes := int64(96 * 1024 * 1024)
	policyMode := "steady_window"
	if state.SeekBurstCount >= 1 {
		aheadBytes = 384 * 1024 * 1024
		behindBytes = 160 * 1024 * 1024
		policyMode = "switching_window"
	}

	pieceLen := int64(info.PieceLength)
	currentPiece := int(requestedOffset / pieceLen)
	if currentPiece < 0 {
		currentPiece = 0
	}
	if currentPiece >= totalPieces {
		currentPiece = totalPieces - 1
	}

	hotAheadPieces := maxInt(24, int((aheadBytes/3)/pieceLen))
	hotBackPieces := maxInt(12, int((behindBytes/3)/pieceLen))
	aheadPieces := maxInt(hotAheadPieces, int(aheadBytes/pieceLen))
	backPieces := maxInt(hotBackPieces, int(behindBytes/pieceLen))
	windowStart := maxInt(0, currentPiece-backPieces)
	windowEnd := minInt(totalPieces-1, currentPiece+aheadPieces)

	if state.ActiveWindowFrom <= requestedOffset && requestedOffset <= state.ActiveWindowTo {
		margin := int64(8 * pieceLen)
		if requestedOffset-margin > state.ActiveWindowFrom && requestedOffset+margin < state.ActiveWindowTo {
			state.LastAt = now
			state.LastOffset = requestedOffset
			state.RequestedOffset = requestedOffset
			state.PolicyMode = policyMode
			return
		}
	}

	containerPolicy := detectContainerStartupPolicy(file.DisplayPath())
	startupHeadPieces := int(containerPolicy.HeadTargetBytes / pieceLen)
	if startupHeadPieces < 8 {
		startupHeadPieces = 8
	}
	startupSecondaryPieces := startupHeadPieces + maxInt(8, startupHeadPieces/2)
	startupTailPieces := 0
	if containerPolicy.TailMetadataBytes > 0 {
		startupTailPieces = int(containerPolicy.TailMetadataBytes / pieceLen)
		if startupTailPieces < 4 {
			startupTailPieces = 4
		}
	}

	localIdx := 0
	for piece := range file.Pieces() {
		switch {
		case localIdx >= currentPiece-hotBackPieces && localIdx <= currentPiece+hotAheadPieces:
			piece.SetPriority(torrent.PiecePriorityNow)
		case keepBootstrap && localIdx < startupHeadPieces:
			piece.SetPriority(torrent.PiecePriorityNow)
		case localIdx < windowStart || localIdx > windowEnd:
			if keepBootstrap && (localIdx < startupSecondaryPieces || (startupTailPieces > 0 && localIdx >= totalPieces-startupTailPieces)) {
				piece.SetPriority(torrent.PiecePriorityHigh)
			} else {
				piece.SetPriority(torrent.PiecePriorityNone)
			}
		case localIdx >= currentPiece-hotBackPieces*2 && localIdx <= currentPiece+hotAheadPieces*2:
			piece.SetPriority(torrent.PiecePriorityHigh)
		case keepBootstrap && localIdx < startupSecondaryPieces:
			piece.SetPriority(torrent.PiecePriorityHigh)
		default:
			piece.SetPriority(torrent.PiecePriorityReadahead)
		}
		localIdx++
	}

	if keepBootstrap && looksLikeMP4Path(file.DisplayPath()) && startupTailPieces > 0 {
		startTail := maxInt(0, totalPieces-startupTailPieces)
		localIdx = 0
		for piece := range file.Pieces() {
			if localIdx >= startTail {
				piece.SetPriority(torrent.PiecePriorityHigh)
			}
			localIdx++
		}
	}

	state.LastAt = now
	state.LastOffset = requestedOffset
	state.RequestedOffset = requestedOffset
	state.ActiveWindowFrom = int64(windowStart) * pieceLen
	state.ActiveWindowTo = int64(windowEnd+1)*pieceLen - 1
	if keepBootstrap {
		state.PolicyMode = "startup_overlap"
		state.BootstrapActive = true
		state.StartupPhase = "waiting_first_frame"
	} else {
		state.PolicyMode = policyMode
		state.BootstrapActive = false
		state.StartupPhase = "steady_playback"
	}
}

func (e *Engine) applyOverlappedStartupAndLiveWindow(hash string, t *torrent.Torrent, file *torrent.File, requestedOffset int64) {
	state := e.getOrCreateWindowState(hash)
	if state == nil {
		return
	}
	keepBootstrap := true
	if !state.LastRangeAt.IsZero() && time.Since(state.LastRangeAt) > 18*time.Second {
		keepBootstrap = false
	}
	e.applyDynamicWindow(hash, t, file, requestedOffset, keepBootstrap)
}

func (e *Engine) probeStartupReadiness(hash string, file *torrent.File, policy containerStartupPolicy) startupReadinessSnapshot {
	headReadable := measureContiguousReadableHead(file, policy.HeadTargetBytes, 900*time.Millisecond)
	warmThreshold := minInt64(policy.HeadTargetBytes, maxInt64(policy.WarmReadSpanBytes, 2*1024*1024))
	warmReadPassed := headReadable >= warmThreshold
	if warmReadPassed {
		sampleOffset := maxInt64(0, minInt64(headReadable-policy.WarmReadSpanBytes, policy.HeadTargetBytes/2))
		warmReadPassed = canReadSpan(file, sampleOffset, policy.WarmReadSpanBytes, 1100*time.Millisecond)
	}

	tailPassed := true
	if policy.TailMetadataBytes > 0 {
		tailOffset := maxInt64(0, file.Length()-policy.TailMetadataBytes)
		tailPassed = canReadOffset(file, tailOffset, 900*time.Millisecond)
	}

	attachReady := headReadable >= policy.HeadTargetBytes && warmReadPassed && tailPassed
	state := e.getOrCreateWindowState(hash)
	state.ContainerKind = policy.Kind
	state.StartupHeadTargetBytes = policy.HeadTargetBytes
	state.StartupHeadReadableBytes = headReadable
	state.StartupWarmReadPassed = warmReadPassed
	state.StartupTailPassed = tailPassed
	state.StartupPhase = "startup_buffering"
	if attachReady {
		state.StartupPhase = "stream_attach_ready"
	}

	return startupReadinessSnapshot{
		ContainerKind:               policy.Kind,
		HeadTargetBytes:             policy.HeadTargetBytes,
		ContiguousHeadReadableBytes: headReadable,
		WarmReadPassed:              warmReadPassed,
		TailCheckPassed:             tailPassed,
		AttachReady:                 attachReady,
	}
}

func (e *Engine) getOrCreateWindowState(hash string) *streamWindowState {
	e.mutex.Lock()
	defer e.mutex.Unlock()
	existing, ok := e.windows[hash]
	if ok {
		return existing
	}
	state := &streamWindowState{PolicyMode: "startup_window", StartupPhase: "metadata_ready"}
	e.windows[hash] = state
	return state
}

func (e *Engine) snapshotWindowState(hash string) streamWindowState {
	e.mutex.Lock()
	defer e.mutex.Unlock()
	state, ok := e.windows[hash]
	if !ok || state == nil {
		return streamWindowState{PolicyMode: "startup_window", StartupPhase: "metadata_ready"}
	}
	return *state
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}

func minInt(a, b int) int {
	if a < b {
		return a
	}
	return b
}

func maxInt64(a, b int64) int64 {
	if a > b {
		return a
	}
	return b
}

func minInt64(a, b int64) int64 {
	if a < b {
		return a
	}
	return b
}

func absInt64(v int64) int64 {
	if v < 0 {
		return -v
	}
	return v
}

func (e *Engine) applyStartupBootstrapWindow(hash string, t *torrent.Torrent, f *torrent.File, policy containerStartupPolicy) {
	info := t.Info()
	if info == nil || info.PieceLength <= 0 {
		return
	}
	f.Download()

	totalPieces := f.EndPieceIndex() - f.BeginPieceIndex()
	if totalPieces <= 0 {
		return
	}

	headPieces := int(policy.HeadTargetBytes / info.PieceLength)
	if headPieces < 8 {
		headPieces = 8
	}
	if headPieces > totalPieces {
		headPieces = totalPieces
	}

	tailPieces := 0
	if policy.TailMetadataBytes > 0 {
		tailPieces = int(policy.TailMetadataBytes / info.PieceLength)
		if tailPieces < 4 {
			tailPieces = 4
		}
		if tailPieces > totalPieces/4 {
			tailPieces = totalPieces / 4
		}
	}

	idx := 0
	for piece := range f.Pieces() {
		if idx < headPieces {
			piece.SetPriority(torrent.PiecePriorityNow)
		} else if tailPieces > 0 && idx >= totalPieces-tailPieces {
			piece.SetPriority(torrent.PiecePriorityHigh)
		} else if idx < headPieces*2 {
			piece.SetPriority(torrent.PiecePriorityHigh)
		}
		idx++
	}

	state := e.getOrCreateWindowState(hash)
	state.StartupHeadTargetBytes = policy.HeadTargetBytes
	state.StartupHeadReadableBytes = 0
	state.StartupWarmReadPassed = false
	state.StartupTailPassed = policy.TailMetadataBytes == 0
	state.BootstrapActive = true
	state.FirstFrameCommitted = false
	state.StartupPhase = "startup_buffering"
	state.ContainerKind = policy.Kind

	log.Printf("Bootstrap priority applied: container=%s headPieces=%d tailPieces=%d totalPieces=%d file=%s\n", policy.Kind, headPieces, tailPieces, totalPieces, f.DisplayPath())
}

type streamStatsPayload struct {
	BytesReadData            int64  `json:"bytesReadData"`
	BytesReadUseful          int64  `json:"bytesReadUsefulData"`
	ActivePeers              int    `json:"activePeers"`
	ConnectedSeeders         int    `json:"connectedSeeders"`
	PendingPeers             int    `json:"pendingPeers"`
	TotalPeers               int    `json:"totalPeers"`
	LargestBytesDone         int64  `json:"largestBytesCompleted"`
	LargestBytesLength       int64  `json:"largestLength"`
	RequestedOffset          int64  `json:"requestedOffset"`
	ActiveWindowStart        int64  `json:"activeWindowStart"`
	ActiveWindowEnd          int64  `json:"activeWindowEnd"`
	PolicyMode               string `json:"policyMode"`
	StartupHeadTargetBytes   int64  `json:"startupHeadTargetBytes"`
	StartupHeadReadableBytes int64  `json:"startupHeadReadableBytes"`
	StartupWarmReadPassed    bool   `json:"startupWarmReadPassed"`
	StartupTailPassed        bool   `json:"startupTailPassed"`
	AttachReady              bool   `json:"attachReady"`
	ContainerKind            string `json:"containerKind"`
	StartupPhase             string `json:"startupPhase"`
}

func (e *Engine) writeStats(w http.ResponseWriter, t *torrent.Torrent, hash string) {
	stats := t.Stats()

	var largestCompleted int64
	var largestLength int64
	if t.Info() != nil {
		if largest := findLargestFile(t); largest != nil {
			largestCompleted = largest.BytesCompleted()
			largestLength = largest.Length()
		}
	}

	window := e.snapshotWindowState(hash)
	payload := streamStatsPayload{
		BytesReadData:            stats.BytesReadData.Int64(),
		BytesReadUseful:          stats.BytesReadUsefulData.Int64(),
		ActivePeers:              stats.ActivePeers,
		ConnectedSeeders:         stats.ConnectedSeeders,
		PendingPeers:             stats.PendingPeers,
		TotalPeers:               stats.TotalPeers,
		LargestBytesDone:         largestCompleted,
		LargestBytesLength:       largestLength,
		RequestedOffset:          window.RequestedOffset,
		ActiveWindowStart:        window.ActiveWindowFrom,
		ActiveWindowEnd:          window.ActiveWindowTo,
		PolicyMode:               window.PolicyMode,
		StartupHeadTargetBytes:   window.StartupHeadTargetBytes,
		StartupHeadReadableBytes: window.StartupHeadReadableBytes,
		StartupWarmReadPassed:    window.StartupWarmReadPassed,
		StartupTailPassed:        window.StartupTailPassed,
		AttachReady:              window.StartupHeadTargetBytes > 0 && window.StartupHeadReadableBytes >= window.StartupHeadTargetBytes && window.StartupWarmReadPassed && window.StartupTailPassed,
		ContainerKind:            window.ContainerKind,
		StartupPhase:             window.StartupPhase,
	}

	w.Header().Set("Content-Type", "application/json")
	if err := json.NewEncoder(w).Encode(payload); err != nil {
		http.Error(w, "stats encode failed", http.StatusInternalServerError)
	}
}

//export StopEngine
func StopEngine() {
	engineMutex.Lock()
	e := globalEngine
	globalEngine = nil
	engineMutex.Unlock()
	if e == nil {
		return
	}
	if e.server != nil {
		e.server.Close()
		e.server = nil
		e.ServerURL = ""
	}
	if e.client != nil {
		e.client.Close()
		e.client = nil
	}
	e.mutex.Lock()
	e.torrents = make(map[string]*torrent.Torrent)
	e.windows = make(map[string]*streamWindowState)
	e.mutex.Unlock()
}

func main() {}
