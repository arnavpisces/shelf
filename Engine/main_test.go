package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"testing"
	"time"

	"github.com/anacrolix/torrent"
	"github.com/anacrolix/torrent/bencode"
	"github.com/anacrolix/torrent/metainfo"
	"golang.org/x/time/rate"
)

func checked(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}

// Each run uses a fresh two-peer loopback swarm and empty disk store.
func localVideo(t *testing.T, data []byte, capacity int64, limit *rate.Limiter) *torrent.File {
	t.Helper()
	root := t.TempDir()
	path := filepath.Join(root, "demo")
	checked(t, os.Mkdir(path, 0700))
	checked(t, os.WriteFile(filepath.Join(path, "a.txt"), []byte("readme"), 0600))
	checked(t, os.WriteFile(filepath.Join(path, "b.mp4"), data, 0600))
	info := metainfo.Info{PieceLength: 256 << 10}
	checked(t, info.BuildFromFilePath(path))
	raw, err := bencode.Marshal(info)
	checked(t, err)
	mi := &metainfo.MetaInfo{InfoBytes: raw}
	cfg := torrent.NewDefaultClientConfig()
	localOnly(cfg)
	cfg.ListenPort = 0
	cfg.DataDir = root
	cfg.Seed = true
	if limit != nil {
		cfg.UploadRateLimiter = limit
	}
	seed, err := torrent.NewClient(cfg)
	checked(t, err)
	t.Cleanup(func() { seed.Close() })
	_, err = seed.AddTorrent(mi)
	checked(t, err)
	cl, cleanup, err := client(t.TempDir(), true, capacity)
	checked(t, err)
	t.Cleanup(cleanup)
	tr, err := cl.AddMagnet("magnet:?xt=urn:btih:" + mi.HashInfoBytes().HexString())
	checked(t, err)
	tr.AddClientPeer(seed)
	select {
	case <-tr.GotInfo():
	case <-time.After(8 * time.Second):
		t.Fatal("metadata timed out")
	}
	files := tr.Files()
	idx := 0
	small, err := pick(files, &idx)
	checked(t, err)
	if small.Length() != 6 {
		t.Fatal("fileIdx ignored")
	}
	idx = 2
	if _, err := pick(files, &idx); err == nil {
		t.Fatal("bad index")
	}
	f, err := pick(files, nil)
	checked(t, err)
	return f
}

func TestLatency(t *testing.T) {
	data := make([]byte, 12<<20)
	rand.Read(data)
	const capacity = 32 << 20
	f := localVideo(t, data, capacity, rate.NewLimiter(1024*1024, 64<<10))
	start := time.Now()
	prime(f)
	address, closeServer, err := serve(f, capacity)
	checked(t, err)
	defer closeServer()
	h := http.Client{Timeout: 15 * time.Second}
	for _, offset := range []int{0, 8 << 20} {
		req, e := http.NewRequest("GET", address, nil)
		checked(t, e)
		req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", offset, offset+65535))
		resp, e := h.Do(req)
		checked(t, e)
		body, e := io.ReadAll(resp.Body)
		resp.Body.Close()
		checked(t, e)
		if resp.StatusCode != 206 || !bytes.Equal(data[offset:offset+65536], body) {
			t.Fatal("invalid range response")
		}
		t.Logf("64 KiB at %d: %d ms", offset, time.Since(start).Milliseconds())
		start = time.Now()
	}
}

func TestStream(t *testing.T) {
	var data []byte
	if sample := os.Getenv("SHELF_SAMPLE"); sample != "" {
		var err error
		data, err = os.ReadFile(sample)
		checked(t, err)
	} else {
		data = make([]byte, 84<<20)
		rand.Read(data)
	}
	capacity := int64(512 << 20)
	if os.Getenv("SHELF_SAMPLE") == "" {
		capacity = 32 << 20
	}
	f := localVideo(t, data, capacity, nil)
	tr := f.Torrent()
	prime(f)
	address, closeServer, err := serve(f, capacity)
	checked(t, err)
	defer closeServer()
	h := http.Client{Timeout: 10 * time.Second}
	for _, start := range []int{len(data) - 100, 0, 27650} {
		req, err := http.NewRequest("GET", address, nil)
		checked(t, err)
		req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", start, start+99))
		resp, err := h.Do(req)
		checked(t, err)
		b, err := io.ReadAll(resp.Body)
		resp.Body.Close()
		checked(t, err)
		if resp.StatusCode != 206 || !bytes.Equal(b, data[start:start+100]) {
			t.Fatal("seek failed", start, resp.Status)
		}
	}
	// Read more than the test cache holds, then seek back into evicted data.
	if int64(len(data)) > capacity {
		for _, length := range []int{len(data), 1 << 20} {
			if runtime.GOOS == "darwin" && length < len(data) {
				for _, i := range []int{f.BeginPieceIndex(), f.EndPieceIndex() - 1} {
					if !tr.Piece(i).Storage().Completion().Complete {
						t.Fatalf("startup piece %d was evicted", i)
					}
				}
			}
			got, err := h.Get(address)
			checked(t, err)
			b, err := io.ReadAll(io.LimitReader(got.Body, int64(length)))

			got.Body.Close()
			if err != nil {
				t.Fatalf("read %d of %d, peers %d, pieces %d: %v", len(b), length, tr.Stats().ActivePeers, tr.Stats().PiecesComplete, err)
			}
			if !bytes.Equal(b, data[:length]) {
				t.Fatalf("cache rollover: got %d / %d", len(b), length)
			}
		}
	}
	res, err := h.Get(address + "bad")
	checked(t, err)
	res.Body.Close()
	if res.StatusCode != 404 {
		t.Fatal("invalid route allowed")
	}
	if os.Getenv("SHELF_SAMPLE") != "" {
		emit("ready %s", address)
		io.Copy(io.Discard, os.Stdin)
	}
}

func TestAdaptiveWindow(t *testing.T) {
	window := windowFor(10 << 30)
	for _, start := range []int64{0, 4 << 30} {
		for read, want := range map[int64]int64{0: 1, 1024: 1 << 20, 1 << 20: 4 << 20, 2 << 20: 12 << 20, 100 << 20: 64 << 20} {
			got := window(torrent.ReadaheadContext{ContiguousReadStartPos: start, CurrentPos: start + read})
			if got != want {
				t.Errorf("read %d after %d: got %d, want %d", read, start, got, want)
			}
		}
	}
}

// Simulate one slow piece followed by a complete stall at a nonzero offset.
type stalledReader struct {
	torrent.Reader
	attempts int
	cursor   int64
	resets   int
}

func (s *stalledReader) SetContext(context.Context) {}
func (s *stalledReader) Seek(p int64, whence int) (int64, error) {
	if whence == io.SeekEnd {
		s.resets++
		p = 512
	}
	s.cursor = p
	return p, nil
}
func (s *stalledReader) Read(b []byte) (int, error) {
	s.attempts++
	if s.attempts <= 3 {
		return 0, context.DeadlineExceeded
	}
	b[0] = byte(s.cursor)
	return 1, nil
}
func TestStalledRange(t *testing.T) {
	stream := &stalledReader{}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	r := &rangeReader{Reader: stream, ctx: ctx, interval: time.Second, missing: func(int64) int64 { return max(1, 3-int64(stream.attempts)) }}
	_, err := r.Seek(47, io.SeekStart)
	checked(t, err)
	var b [1]byte
	_, err = r.Read(b[:])
	checked(t, err)
	if stream.resets != 1 || b[0] != 47 {
		t.Fatalf("retries %d at %d", stream.resets, b[0])
	}
	cancel()
	if _, err = r.Read(b[:]); err != context.Canceled {
		t.Fatal("reader ignored cancellation")
	}
}

// The first retry of a completely idle new range must be quick. Once it
// recovers, use the same cursor and back off on repeated stalls.
type timedStall struct {
	stalledReader
	ctx context.Context
}

func (s *timedStall) SetContext(ctx context.Context) { s.ctx = ctx }
func (s *timedStall) Read(b []byte) (int, error) {
	if s.resets == 0 {
		<-s.ctx.Done()
		return 0, s.ctx.Err()
	}
	b[0] = byte(s.cursor)
	return 1, nil
}
func TestIdleRangeRecovery(t *testing.T) {
	s := &timedStall{}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	r := &rangeReader{Reader: s, ctx: ctx, interval: initialProbe, missing: func(int64) int64 { return 1024 }}
	_, err := r.Seek(78, io.SeekStart)
	checked(t, err)
	var b [1]byte
	start := time.Now()
	_, err = r.Read(b[:])
	checked(t, err)
	t.Log("idle range recovered in", time.Since(start))
	if r.interval <= initialProbe || s.resets != 1 || b[0] != 78 {
		t.Fatal("stall recovery failed")
	}
}

func TestIndexBeforePlayback(t *testing.T) {
	data := make([]byte, 3<<20)
	_, err := rand.Read(data)
	checked(t, err)
	f := localVideo(t, data, 32<<20, nil)
	prime(f)
	defer primeIndex(f)()
	tr := f.Torrent()
	first, last := f.BeginPieceIndex(), f.EndPieceIndex()-1
	deadline := time.Now().Add(5 * time.Second)
	for tr.PieceBytesMissing(first) != 0 || tr.PieceBytesMissing(last) != 0 {
		if time.Now().After(deadline) {
			t.Fatal("header and index did not arrive before playback")
		}
		time.Sleep(10 * time.Millisecond)
	}
	if tr.PieceBytesMissing(first+1) == 0 {
		t.Fatal("startup downloaded an unrelated piece before the player requested it")
	}
}
