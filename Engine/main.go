package main

import (
	"bufio"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"runtime/debug"
	"strings"
	"syscall"
	"time"

	"github.com/anacrolix/torrent"
	store "github.com/anacrolix/torrent/storage/sqlite"
	"golang.org/x/time/rate"
)

type source struct {
	InfoHash string
	FileIdx  *int
	managed  bool // only the Mac launcher can opt into a private session cache
}

func emit(format string, args ...any) { fmt.Printf(format+"\n", args...) }

func main() {
	debug.SetMemoryLimit(80 << 20)
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	// Managed helpers use a private directory owned by Shelf.
	// It can survive restarts for one exact source.
	managed := len(os.Args) > 1 && os.Args[1] == "--session"
	dir := "."
	if !managed {
		tmp, err := os.MkdirTemp("/tmp", "shelf-")
		if err != nil {
			emit("error Cannot create playback cache.")
			return
		}
		dir = tmp
		defer os.RemoveAll(dir)
	}
	// Warm the routing table without announcing any title or joining a swarm.
	var warm *torrent.Client
	if os.Args[len(os.Args)-1] == "--prepare" {
		if c, cleanup, e := client(dir, false, pieceCapacity); e == nil {
			warm = c
			defer cleanup()
		}
	}
	input := bufio.NewReader(os.Stdin)
	line, err := input.ReadBytes('\n')
	var src source
	if err == io.EOF {
		return
	}
	if err != nil || json.Unmarshal(line, &src) != nil {
		emit("error Invalid source.")
		return
	}
	src.managed = managed
	// The parent keeps the pipe open for the lifetime of the session.
	go func() { _, _ = io.Copy(io.Discard, input); cancel() }()
	if err := run(ctx, src, dir, warm); err != nil && ctx.Err() == nil {
		emit("error %s", err)
	}
}

func client(dir string, offline bool, capacity int64) (*torrent.Client, func(), error) {
	var opts store.NewDirectStorageOpts
	opts.Path = filepath.Join(dir, "buffer.db")
	opts.Capacity = capacity
	opts.MmapSizeOk = true
	opts.SetJournalMode = "memory"
	storage, err := store.NewDirectStorage(opts)
	if err != nil {
		return nil, nil, err
	}
	cfg := torrent.NewDefaultClientConfig()
	cfg.DataDir = dir
	cfg.DefaultStorage = storage
	cfg.ListenPort = 0
	cfg.NoDefaultPortForwarding = true
	cfg.NoUpload = true
	// Evicted pieces may be needed on a later seek, even after reaching EOF.
	cfg.DropMutuallyCompletePeers = false
	cfg.DisableWebtorrent = true
	cfg.DisableWebseeds = true
	cfg.EstablishedConnsPerTorrent = 56
	cfg.HalfOpenConnsPerTorrent = 28
	cfg.NominalDialTimeout = 9 * time.Second
	cfg.MinDialTimeout = 2 * time.Second
	cfg.DialRateLimiter = rate.NewLimiter(24, 32)
	cfg.MaxUnverifiedBytes = 128 << 20
	if runtime.GOOS == "android" {
		cfg.EstablishedConnsPerTorrent = 24
		cfg.HalfOpenConnsPerTorrent = 12
		cfg.MaxUnverifiedBytes = 16 << 20
	}
	if offline {
		localOnly(cfg)
	}
	c, err := torrent.NewClient(cfg)
	if err != nil {
		storage.Close()
		return nil, nil, err
	}
	return c, func() { c.Close(); storage.Close() }, nil
}

func localOnly(cfg *torrent.ClientConfig) {
	cfg.NoDHT = true
	cfg.DisableTrackers = true
	cfg.DisableIPv6 = true
	cfg.NoDefaultPortForwarding = true
	cfg.ListenHost = func(string) string { return "127.0.0.1" }
}

func pick(files []*torrent.File, idx *int) (*torrent.File, error) {
	if idx != nil && *idx >= 0 && *idx < len(files) {
		return files[*idx], nil
	}
	if idx != nil || len(files) == 0 {
		return nil, errors.New("This file is missing. Choose another source.")
	}
	f := files[0]
	for _, v := range files[1:] {
		if v.Length() > f.Length() {
			f = v
		}
	}
	return f, nil
}

func run(ctx context.Context, s source, dir string, c *torrent.Client) error {
	return stream(ctx, s, dir, c, pieceCapacity, 0, emit)
}

// A nonzero fixture port is supplied only by the local test harness.
// Never accept a peer address or tracker list from a provider.
func stream(ctx context.Context, s source, dir string, c *torrent.Client, capacity int64, fixture int, report func(string, ...any)) error {
	hash, e := hex.DecodeString(s.InfoHash)
	if e != nil || len(hash) != 20 {
		return errors.New("Invalid torrent ID.")
	}
	if c == nil {
		var closeClient func()
		var err error
		c, closeClient, err = client(dir, fixture != 0, capacity)
		if err != nil {
			return errors.New("Could not start the torrent engine. Check disk space.")
		}
		defer closeClient()
	}
	// Use known discovery services and DHT. Never dial arbitrary tracker URLs from a response.
	q := url.Values{"xt": {"urn:btih:" + s.InfoHash}, "tr": {"udp://tracker.opentrackr.org:1337/announce", "udp://open.stealth.si:80/announce", "udp://tracker.torrent.eu.org:451/announce",
		"udp://open.demonii.com:1337/announce", "udp://open.tracker.cl:1337/announce", "udp://exodus.desync.com:6969/announce"}}
	t, err := c.AddMagnet("magnet:?" + q.Encode())
	if err != nil {
		return errors.New("Invalid magnet.")
	}
	// SetInfoBytes verifies the metadata against this magnet before using any
	// cached pieces. The original provider URL is never written to the cache.
	infoPath := filepath.Join(dir, "info")
	restored := false
	if s.managed {
		if b, e := os.ReadFile(infoPath); e == nil && len(b) > 0 {
			restored = t.SetInfoBytes(b) == nil
		}
	}
	if fixture != 0 {
		t.AddPeers([]torrent.PeerInfo{{Addr: &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: fixture}}})
	}
	session, stop := context.WithCancel(ctx)
	go stats(session, t, report)
	defer stop()
	select {
	case <-session.Done():
		return nil
	case <-time.After(60 * time.Second):
		return errors.New("No metadata after 60 seconds. Try a source with more seeders.")
	case <-t.GotInfo():
	}
	if s.managed && !restored {
		// Metadata is a hint. Failure to cache it must not block playback.
		_ = os.WriteFile(infoPath, t.Metainfo().InfoBytes, 0600)
	}
	f, err := pick(t.Files(), s.FileIdx)
	if err != nil {
		return err
	}
	if f.Length() == 0 {
		return errors.New("Empty video file. Choose another source.")
	}
	prime(f)
	if runtime.GOOS == "android" || runtime.GOOS == "darwin" {
		defer primeIndex(f)()
	}
	address, closeServer, err := serve(f, capacity)
	if err != nil {
		return errors.New("Could not open a local playback port.")
	}
	defer closeServer()
	report("ready %s", address)
	<-session.Done()
	return nil
}

func stats(ctx context.Context, t *torrent.Torrent, report func(string, ...any)) {
	ticker := time.NewTicker(time.Second)
	defer ticker.Stop()
	var prev int64
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			st := t.Stats()
			n := st.BytesReadData.Int64()
			report("stats %d %.2f", st.ActivePeers, float64(n-prev)/(1<<20))
			prev = n
		}
	}
}

const pieceCapacity = 512 << 20

// Read one byte from already verified startup pieces to update SQLite LRU.
// No reader or network request is created. Keep the header (including a
// possible unaligned first piece) and tail within the existing disk budget.
func refreshStartup(f *torrent.File, slots int) {
	if slots < 16 {
		return
	}
	t := f.Torrent()
	first, last := f.BeginPieceIndex(), f.EndPieceIndex()-1
	header := min(1+int((4<<20)/t.Info().PieceLength), slots/8-1, 32)
	var probe [1]byte
	for i := 0; i <= header; i++ {
		index := first + i
		if i == header {
			index = last
		}
		if index > last {
			break
		}
		piece := t.Piece(index)
		if !piece.State().Complete {
			continue
		}
		if _, err := piece.Storage().ReadAt(probe[:], 0); err != nil {
			piece.UpdateCompletion()
		}
	}
}

// SQLite evicts old pieces independently of the torrent's in-memory completion
// bitmap. Recheck the oldest verified pieces as the disk window rolls forward.
// Otherwise both sides can believe we're finished and disconnect before a seek.
func watchEvictions(f *torrent.File, capacity int64) func() {
	t := f.Torrent()
	if int64(f.EndPieceIndex()-f.BeginPieceIndex())*t.Info().PieceLength <= capacity {
		return func() {}
	}
	sub := t.SubscribePieceStateChanges()
	stopped := make(chan struct{})
	stop := make(chan struct{})
	go func() {
		defer close(stopped)
		defer sub.Close()
		count := max(1, int(capacity/t.Info().PieceLength))
		seen := make(map[int]bool)
		var ready []int
		completed := 0
		for {
			select {
			case <-stop:
				return
			case event, ok := <-sub.Values:
				if !ok {
					return
				}
				if !event.Complete || seen[event.Index] {
					continue
				}
				seen[event.Index] = true
				completed++
				if runtime.GOOS == "darwin" && completed%max(1, count/4) == 0 {
					refreshStartup(f, count)
				}
				ready = append(ready, event.Index)
				if len(ready) > count {
					i := ready[0]
					ready = ready[1:]
					delete(seen, i)
					t.Piece(i).UpdateCompletion()
				}
			}
		}
	}()
	return func() { close(stop); <-stopped }
}

func serve(f *torrent.File, capacity int64) (string, func(), error) {
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return "", nil, err
	}
	var token [24]byte
	rand.Read(token[:])
	ext := strings.ToLower(filepath.Ext(f.Path()))
	switch ext {
	case ".mp4", ".mkv", ".avi", ".webm", ".mov", ".m4v", ".ts", ".mpg", ".m2ts", ".mpeg", ".wmv", ".flv":
	default:
		ext = ".bin"
	}
	path := "/" + hex.EncodeToString(token[:]) + "/movie" + ext
	server := &http.Server{ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 30 * time.Second, Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Host != ln.Addr().String() || r.URL.Path != path || (r.Method != "GET" && r.Method != "HEAD") {
			http.NotFound(w, r)
			return
		}
		reader := &rangeReader{Reader: f.NewReader(), ctx: r.Context(), interval: initialProbe, missing: func(pos int64) int64 {
			if pos < 0 || pos >= f.Length() {
				return 0
			}
			t := f.Torrent()
			return t.PieceBytesMissing(int((pos + f.Offset()) / t.Info().PieceLength))
		}}
		defer reader.Close()
		reader.SetReadaheadFunc(windowFor(f.Length()))
		w.Header().Set("Content-Type", "application/octet-stream")
		w.Header().Set("Cache-Control", "no-store")
		http.ServeContent(w, r, "movie"+ext, time.Time{}, reader)
	})}
	stopWatching := watchEvictions(f, capacity)
	go server.Serve(ln)
	return "http://" + ln.Addr().String() + path, func() { server.Close(); stopWatching() }, nil
}

// The first transfer is always the header, ahead of speculative index data.
func prime(f *torrent.File) {
	f.Torrent().Piece(f.BeginPieceIndex()).SetPriority(torrent.PiecePriorityNow)
}

// Both mpv and Media3 can request an MKV cue table or MP4 index at the end before
// returning to the first sample. Overlap that single piece with the header.
// Release both hints once a player is reading so an eviction cannot pin them.
func primeIndex(f *torrent.File) func() {
	t := f.Torrent()
	first, last := f.BeginPieceIndex(), f.EndPieceIndex()-1
	switch strings.ToLower(filepath.Ext(f.Path())) {
	case ".mkv", ".mp4", ".webm", ".m4v":
	default:
		last = first
	}
	if last > first && t.Info().PieceLength <= 8<<20 {
		t.Piece(last).SetPriority(torrent.PiecePriorityReadahead)
	} else {
		last = first
	}
	// This is only a startup hint. Active readers own their own priorities.
	done := make(chan struct{})
	delay := 25 * time.Second
	if runtime.GOOS == "darwin" {
		// Give slow swarms the full opening read timeout. Dropping the tail
		// early can strand a partially downloaded index behind a slow header.
		delay = 75 * time.Second
	}
	timer := time.AfterFunc(delay, func() {
		defer close(done)
		t.Piece(first).SetPriority(torrent.PiecePriorityNone)
		if last != first {
			t.Piece(last).SetPriority(torrent.PiecePriorityNone)
		}
	})
	return func() {
		if !timer.Stop() {
			<-done
		}
	}
}

// Keep probes and random seeks small. Only widen the window for sequential reads.
// The data lives in the rolling on-disk store, not in a Go byte slice.
func windowFor(length int64) torrent.ReadaheadFunc {
	limit := min(int64(64<<20), max(int64(12<<20), length/80))
	if runtime.GOOS == "android" {
		limit = min(limit, 16<<20)
	}
	return func(r torrent.ReadaheadContext) int64 {
		read := max(int64(0), r.CurrentPos-r.ContiguousReadStartPos)
		switch {
		case read == 0:
			return 1 // only the verified piece containing the requested byte
		case read < 256<<10:
			return 1 << 20
		case read < 2<<20:
			return 4 << 20
		default:
			return min(limit, (12<<20)+2*(read-(2<<20)))
		}
	}
}
