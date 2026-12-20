package main

import (
	"context"
	"crypto/sha256"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"time"
)

const playerURL = "https://github.com/mpv-player/mpv/releases/download/v0.42.0/mpv-v0.42.0-macos-15-arm.zip"
const playerDigest = "be1b8d2445e6880860869c080b8710dee189721f1fa4689840db6a2c10d7be69"

func playerPath() string {
	home, err := os.UserHomeDir()
	if err != nil {
		return ""
	}
	return filepath.Join(home, "Library", "Application Support", "Shelf", "mpv-0.42.0.app", "Contents", "MacOS", "mpv")
}

// The upstream release is installed once, independently of any torrent.
// Only expand the pinned archive. Publish the finished app by atomic rename.
func setupPlayer(ctx context.Context) error {
	player := playerPath()
	if player == "" {
		return fmt.Errorf("missing home directory")
	}
	app := filepath.Clean(filepath.Join(player, "../../.."))
	if _, err := os.Stat(player); err == nil {
		return nil
	}
	root := filepath.Dir(app)
	if err := os.MkdirAll(root, 0700); err != nil {
		return err
	}
	tmp, err := os.MkdirTemp(root, "setup-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmp)
	ctx, cancel := context.WithTimeout(ctx, 5*time.Minute)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, "GET", playerURL, nil)
	if err != nil {
		return err
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return fmt.Errorf("mpv download: %s", res.Status)
	}
	file, err := os.Create(filepath.Join(tmp, "mpv.zip"))
	if err != nil {
		return err
	}
	h := sha256.New()
	_, err = io.Copy(io.MultiWriter(file, h), io.LimitReader(res.Body, 52<<20))
	closeErr := file.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	if fmt.Sprintf("%x", h.Sum(nil)) != playerDigest {
		return fmt.Errorf("mpv checksum mismatch")
	}
	for _, args := range [][]string{{"/usr/bin/unzip", "-q", "mpv.zip"}, {"/usr/bin/tar", "xzf", "mpv.tar.gz"}, {"/usr/bin/codesign", "--verify", "--deep", "--strict", "mpv.app"}} {
		cmd := exec.CommandContext(ctx, args[0], args[1:]...)
		cmd.Dir = tmp
		if err := cmd.Run(); err != nil {
			return fmt.Errorf("mpv setup %s: %w", args[0], err)
		}
	}
	if err := os.Rename(filepath.Join(tmp, "mpv.app"), app); err != nil {
		if _, e := os.Stat(player); e != nil {
			return err
		}
	}
	return nil
}
