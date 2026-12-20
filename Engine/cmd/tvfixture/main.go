// Local-only test source for AndroidTV/tools/device_test.py. Nothing is announced.
package main

import (
	"fmt"
	"github.com/anacrolix/torrent"
	"github.com/anacrolix/torrent/bencode"
	"github.com/anacrolix/torrent/metainfo"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
)

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func main() {
	root, e := os.MkdirTemp("", "shelf-tv-test-")
	check(e)
	defer os.RemoveAll(root)
	dir := filepath.Join(root, "sample")
	check(os.Mkdir(dir, 0700))
	check(os.WriteFile(filepath.Join(dir, "a.txt"), []byte("fixture"), 0600))
	data, e := os.ReadFile(os.Args[1])
	check(e)
	check(os.WriteFile(filepath.Join(dir, "b.mkv"), data, 0600))
	check(os.WriteFile(filepath.Join(dir, "c.bin"), make([]byte, len(data)+1), 0600))
	info := metainfo.Info{PieceLength: 256 << 10}
	check(info.BuildFromFilePath(dir))
	raw, e := bencode.Marshal(info)
	check(e)
	mi := &metainfo.MetaInfo{InfoBytes: raw}
	cfg := torrent.NewDefaultClientConfig()
	cfg.NoDHT = true
	cfg.DisableTrackers = true
	cfg.DisableIPv6 = true
	cfg.DisableUTP = true
	cfg.ListenHost = func(string) string { return "127.0.0.1" }
	cfg.NoDefaultPortForwarding = true
	cfg.ListenPort = 0
	cfg.DataDir = root
	cfg.Seed = true
	seed, e := torrent.NewClient(cfg)
	check(e)
	defer seed.Close()
	_, e = seed.AddTorrent(mi)
	check(e)
	mux := http.NewServeMux()
	mux.HandleFunc("/manifest.json", func(w http.ResponseWriter, _ *http.Request) {
		fmt.Fprint(w, `{"id":"fixture","name":"Fixture","resources":[{"name":"stream","types":["series"],"idPrefixes":["tt"]}]}`)
	})
	mux.HandleFunc("/meta/series/tt0000001.json", func(w http.ResponseWriter, _ *http.Request) {
		fmt.Fprint(w, `{"meta":{"id":"tt0000001","name":"Shelf test","videos":[{"season":2,"episode":3,"title":"Studio"},{"season":3,"episode":1,"title":"Finale"},{"season":2,"episode":4,"title":"Encore"},{"season":3,"episode":2,"title":"Later","released":"2999-01-01T00:00:00Z"},{"season":0,"episode":1,"title":"Special"}]}}`)
	})
	streams := func(w http.ResponseWriter, _ *http.Request) {
		fmt.Fprintf(w, `{"streams":[{"name":"Fixture 1080p","title":"Studio\\n👤 12 💾 30 MB","infoHash":"%s","fileIdx":1},{"infoHash":"invalid","fileIdx":-1}]}`, mi.HashInfoBytes().HexString())
	}
	for _, id := range []string{"2:3", "2:4", "3:1"} {
		mux.HandleFunc("/stream/series/tt0000001:"+id+".json", streams)
	}
	ln, e := net.Listen("tcp4", "127.0.0.1:0")
	check(e)
	defer ln.Close()
	go http.Serve(ln, mux)
	fmt.Println(ln.Addr().(*net.TCPAddr).Port, seed.ListenAddrs()[0].(*net.TCPAddr).Port)
	io.Copy(io.Discard, os.Stdin)
}
