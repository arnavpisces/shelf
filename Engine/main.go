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
	"os/exec"
	"os/signal"
	"path/filepath"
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
	URL      string
	Title    string
	Start    int
}

func emit(format string, args ...any) { fmt.Printf(format+"\n", args...) }

func main() {
	debug.SetMemoryLimit(80 << 20)
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	if len(os.Args) == 2 && os.Args[1] == "--setup" {
		if err := setupPlayer(ctx); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		fmt.Println(playerPath())
		return
	}
	dir, err := os.MkdirTemp("/tmp", "shelf-")
	if err != nil {
		emit("error Cannot create playback cache.")
		return
	}
	defer os.RemoveAll(dir)
	// Warm the routing table without announcing any title or joining a swarm.
	var warm *torrent.Client
	if len(os.Args) == 2 && os.Args[1] == "--prepare" {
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
	// The parent keeps the pipe open for the lifetime of the session.
	go func() { _, _ = io.Copy(io.Discard, input); cancel() }()
	player := playerPath()
	if err := run(ctx, src, player, dir, warm); err != nil && ctx.Err() == nil {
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

func run(ctx context.Context, s source, player, dir string, c *torrent.Client) error {
	if s.URL != "" {
		u, e := url.Parse(s.URL)
		if e != nil || u.Scheme != "https" || u.Hostname() == "" || u.User != nil {
			return errors.New("Unsupported stream URL.")
		}
		return play(ctx, dir, player, s, s.URL)
	}
	hash, e := hex.DecodeString(s.InfoHash)
	if e != nil || len(hash) != 20 {
		return errors.New("Invalid torrent ID.")
	}
	if c == nil {
		var closeClient func()
		var err error
		c, closeClient, err = client(dir, false, pieceCapacity)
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
	session, stop := context.WithCancel(ctx)
	go stats(session, t)
	// Launch mpv while we acquire metadata. Send its URL once the file is known.
	load := make(chan string, 1)
	done := make(chan struct{})
	var playerErr error
	go func() { defer close(done); playerErr = launch(session, dir, player, s, load) }()
	defer func() { stop(); <-done }()

	select {
	case <-session.Done():
		return nil
	case <-done:
		return playerErr
	case <-time.After(60 * time.Second):
		return errors.New("No metadata after 60 seconds. Try a source with more seeders.")
	case <-t.GotInfo():
	}
	f, err := pick(t.Files(), s.FileIdx)
	if err != nil {
		return err
	}
	if f.Length() == 0 {
		return errors.New("Empty video file. Choose another source.")
	}
	prime(f)
	address, closeServer, err := serve(f, pieceCapacity)
	if err != nil {
		return errors.New("Could not open a local playback port.")
	}
	defer closeServer()
	emit("buffer")
	load <- address
	<-done
	return playerErr
}

func stats(ctx context.Context, t *torrent.Torrent) {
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
			emit("stats %d %.2f", st.ActivePeers, float64(n-prev)/(1<<20))
			prev = n
		}
	}
}

const pieceCapacity = 512 << 20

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

// Reserve the first transfer for the header, leaving the end of the file
// alone unless the demuxer actually asks for an index there.
func prime(f *torrent.File) {
	f.Torrent().Piece(f.BeginPieceIndex()).SetPriority(torrent.PiecePriorityNow)
}

// Keep probes and random seeks small. Only widen the window for sequential reads.
// The data lives in the rolling on-disk store, not in a Go byte slice.
func windowFor(length int64) torrent.ReadaheadFunc {
	limit := min(int64(64<<20), max(int64(12<<20), length/80))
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

func play(ctx context.Context, dir, player string, s source, address string) error {
	load := make(chan string, 1)
	load <- address
	return launch(ctx, dir, player, s, load)
}

func launch(ctx context.Context, dir, player string, s source, load <-chan string) error {
	session, stop := context.WithCancel(ctx)
	defer stop()
	socket := filepath.Join(dir, "state")
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	controls := filepath.Join(filepath.Dir(exe), "../Resources/controls.lua")
	if filepath.Base(exe) == "stream-test" {
		controls = filepath.Join(filepath.Dir(exe), "../Player/controls.lua")
	}
	if _, err := os.Stat(controls); err != nil {
		return errors.New("Missing playback controls. Rebuild Shelf.")
	}
	args := []string{
		"--no-osc", "--no-osd-bar", "--script=" + controls, "--script=" + filepath.Join(filepath.Dir(controls), "sync.lua"), "--demuxer-seekable-cache=yes",
		"--cache-pause-wait=0.6", "--stream-buffer-size=64KiB",
		"--no-config", "--no-ytdl", "--no-autoload-files", "--no-access-references",
		"--hwdec=videotoolbox", "--cache=yes", "--demuxer-max-bytes=32MiB",
		"--demuxer-max-back-bytes=16MiB", "--network-timeout=75", "--idle=once",
		"--input-ipc-server=" + socket, "--force-media-title=" + s.Title,
		"--title=${media-title}", "--start=" + fmt.Sprint(max(0, s.Start)),
	}
	cmd := exec.CommandContext(session, player, args...)
	cmd.Env = append(os.Environ(), "SHELF_SYNC_LEVELS="+filepath.Join(dir, "levels"))
	if err := cmd.Start(); err != nil {
		return errors.New("Cannot launch mpv. Restart Shelf to check player setup.")
	}
	// Keep direct stream URLs and the local access token out of the process list.
	go func() {
		select {
		case <-session.Done():
			return
		case address := <-load:
			if err := observe(session, socket, address); err != nil {
				stop()
			}
		}
	}()
	if err := cmd.Wait(); err != nil && ctx.Err() == nil {
		return errors.New("Playback failed. Try a different source or check your connection.")
	}
	return nil
}

func observe(ctx context.Context, socket, address string) error {
	expires := time.Now().Add(10 * time.Second)
	for ctx.Err() == nil {
		conn, err := net.Dial("unix", socket)
		if err != nil {
			if time.Now().After(expires) {
				return err
			}
			time.Sleep(25 * time.Millisecond)
			continue
		}
		defer conn.Close()
		if err := json.NewEncoder(conn).Encode(map[string]any{"command": []string{"loadfile", address, "replace"}}); err != nil {
			return err
		}
		reader := bufio.NewScanner(conn)
		for ctx.Err() == nil {
			conn.SetDeadline(time.Now().Add(3 * time.Second))
			fmt.Fprintln(conn, `{"command":["get_property","time-pos"],"request_id":1}`)
			fmt.Fprintln(conn, `{"command":["get_property","duration"],"request_id":2}`)
			var pos *float64
			for reader.Scan() {
				var r struct {
					ID   int `json:"request_id"`
					Data *float64
				}
				if json.Unmarshal(reader.Bytes(), &r) != nil {
					continue
				}
				if r.ID == 1 {
					pos = r.Data
				}
				if r.ID == 2 {
					if pos != nil && r.Data != nil {
						emit("position %d %d", int(*pos), int(*r.Data))
					}
					break
				}
			}
			if reader.Err() != nil {
				return reader.Err()
			}
			select {
			case <-ctx.Done():
				return nil
			case <-time.After(time.Second):
			}
		}
	}
	return nil
}
