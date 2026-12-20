package main

import (
	"context"
	"errors"
	"io"
	"time"

	"github.com/anacrolix/torrent"
)

// Check a new range twice before reissuing. Back off on repeated stalls
// so a slow peer does not receive a continuous stream of priority changes.
const initialProbe = 450 * time.Millisecond

// The torrent scheduler is event-driven. A cancelled range followed by a new
// one can leave a connected peer idle. Reissue only the stalled range, without
// reopening mpv, dropping peers, clearing verified pieces or starting at zero.
type rangeReader struct {
	torrent.Reader
	ctx      context.Context
	offset   int64
	interval time.Duration
	missing  func(int64) int64
}

func (r *rangeReader) Seek(off int64, whence int) (int64, error) {
	p, err := r.Reader.Seek(off, whence)
	if err == nil {
		r.offset = p
	}
	return p, err
}
func (r *rangeReader) Read(b []byte) (int, error) {
	previous := int64(-1)
	for {
		if r.ctx.Err() != nil {
			return 0, r.ctx.Err()
		}
		ctx, cancel := context.WithTimeout(r.ctx, r.interval)
		r.Reader.SetContext(ctx)
		n, err := r.Reader.Read(b)
		cancel()
		r.offset += int64(n)
		if n != 0 || !errors.Is(err, context.DeadlineExceeded) || r.ctx.Err() != nil {
			return n, err
		}
		// Leave a slow but progressing transfer alone.
		left := r.missing(r.offset)
		if left != previous {
			previous = left
			continue
		}
		previous = -1
		r.interval = min(1500*time.Millisecond, 2*r.interval)
		// A fresh read at the same byte resets the priority to the one piece
		// we need now. Existing blocks in incomplete pieces are retained.
		if _, err = r.Reader.Seek(0, io.SeekEnd); err != nil {
			return 0, err
		}
		if _, err = r.Reader.Seek(r.offset, io.SeekStart); err != nil {
			return 0, err
		}
	}
}
