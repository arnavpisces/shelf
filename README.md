# Shelf

**Find a movie, pick a stream and press play.** A small native player for Apple silicon Macs with a focused TV and movie catalog, Torrentio support and local watch history.

[Download the Mac DMG](https://github.com/arnavpisces/shelf/releases/download/v0.4.0/Shelf-0.4.0-arm64.dmg) · [Website](https://getshelf-mac.pages.dev/) · [Releases and checksums](https://github.com/arnavpisces/shelf/releases) · [Benchmarks](BENCHMARKS.md)

![Shelf Discover with the Local and Global controls](web/assets/discover.webp)

## Install

1. Use an Apple silicon Mac running macOS 15 or newer. Download the DMG and its SHA-256 file from the [release](https://github.com/arnavpisces/shelf/releases/tag/v0.4.0). In the download folder, run `shasum -a 256 -c Shelf-0.4.0-arm64.dmg.sha256`.
2. Open the image and drag Shelf into Applications. This preview is ad hoc signed and has no Apple notarization. macOS may block the first launch. Check the source and checksum, then review [Apple’s instructions](https://support.apple.com/en-us/102445) if needed.
3. Browse while the player installs. The 6.7 MB DMG includes the interface, networking helper and playback controls. On first launch Shelf downloads [mpv 0.42.0](https://github.com/mpv-player/mpv/releases/tag/v0.42.0) from GitHub once (48.8 MB), checks the pinned SHA-256 and app signature, and installs it under `~/Library/Application Support/Shelf/`. Allow roughly 135 MB for the app and player together, plus temporary setup and playback space.

## Watch

- Choose **Movies** or **TV Shows**. Search by name or IMDb ID with **⌘F**. Adjust Local–Global, change your region or shuffle. Ranking uses ratings, genre variety, daily rotation, Saved and Continue Watching.
- Open a title for the synopsis, cast, IMDb link, seasons and episodes. Filter by quality. **Fast start** balances reported seeders and file size and puts direct HTTPS options first. The MiB/s number estimates the average speed a release needs. Hover to see the provider’s full text.
- Open **⌘,** to paste an optional [Torrentio configuration](https://torrentio.strem.fun/configure). Custom links stay in memory until you quit. Keep them private, since they can include credentials.
- Move the pointer to see buffered ranges and playback controls. Drag the timeline and release to seek once. Use **Space** to pause, **← / →** to seek, **F** for fullscreen or **Q** to close. Right-click for audio, speed, chapters and other controls.
- **CC** opens a panel attached to the bottom bar. Switch tracks, change colour, size or delay, or drop a subtitle file on the video. Click the numeric values to reset them. Manual delay disables auto-sync for that player session until switched back on.
- Reopen a saved title or resume the latest in-progress episode. Right-click a poster to remove progress or a bookmark.

| Episodes and source selection | Playback and subtitles |
|---|---|
| ![Episode controls with illustrative source entries](web/assets/episodes.webp) | ![Shelf subtitle settings during Big Buck Bunny](web/assets/player.webp) |

Screenshots are rendered from the app with a curated demo catalog and illustrative source entries. Film artwork belongs to its respective owners. Player still from *Big Buck Bunny*, © 2008 [Blender Foundation](https://peach.blender.org/about/), [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/), shown with Shelf controls.

## Speed and scope

Shelf registered a main window in a median **293 ms**, compared with **831 ms** for Stremio on one M2 Mac. Six measured launches per app, alternating order. Shelf was native, Stremio was the Intel build under Rosetta with an existing instance open. This is a window launch test only. [Read the methodology, limitations and raw numbers](BENCHMARKS.md).

Shelf intentionally leaves out cross-device accounts, general add-on management, live TV guides and subtitle search. Stream availability, startup time and playback quality depend on external services, file characteristics and reachable peers.

## How it works

- SwiftUI renders the library. Artwork is downsampled. Normalized public catalog pages are cached on disk for 30 minutes with stale fallback. Recent episode and default torrent-only lists are reused in memory for 90 seconds.
- [Cinemeta](https://v3-cinemeta.strem.io/manifest.json) supplies the global catalog. India also uses [IndiaStreams](https://indiastreams.rdata.in/configure/) trends. Other regions use production country matches when available. Region defaults to the Mac locale. There is no GPS or IP lookup. Requests for metadata, artwork and source lists reach third parties and reveal your IP and the requested data.
- The Go helper uses [anacrolix/torrent](https://github.com/anacrolix/torrent). Opening a source list can bootstrap the general DHT, where nodes can see your IP. Only selecting a torrent sends the helper its hash and joins that swarm. Peers and trackers can see your IP and torrent identifier. File uploads and automatic port forwarding are disabled. A tokenized loopback server handles ranges. The rolling piece cache targets 512 MiB on disk plus storage overhead and is removed on normal exit.
- mpv and FFmpeg use VideoToolbox when available. The local subtitle timing algorithm compares text cue activity and speech-band energy for consistent offsets within about four seconds. It needs multiple cues and typically 25 seconds or more of playback. Music, sparse dialogue and different edits can confuse it. Temporary timing and level data are local. Image subtitles cannot be recoloured or automatically aligned.
- Shelf supplies no media. Only play content you have permission to access. Shelf is independent of Stremio, Torrentio and IMDb.

## Build and test

Use macOS on Apple silicon, Xcode command line tools and Go with automatic toolchain selection enabled. The Go module pins the toolchain version. Python 3 is used for notices and synthetic captions. The local playback tests also use the FFmpeg CLI with libx264.

~~~sh
./build.sh                         # Shelf.app, ad hoc signed
./test.sh                          # metadata, formatting and loopback engine tests
./test.sh --network                # also checks live catalogs, artwork and source lists
./test.sh --play                   # local peer playback using the installed player
./Tests/subtitles.sh               # synthetic audio and three known sync offsets
./release.sh                       # local compressed DMG and SHA-256 in .build/
~~~

Run `python3 Tools/notices.py` after dependency changes. `Tools/capture.sh` renders the first two screenshots and requires `cwebp`. Run `Tools/player-capture.sh /absolute/path/to/movie.mov 72` with the [720p Blender movie](https://peach.blender.org/download/) to capture the playback panel. The static site is in `web/` and needs no build step.

[Third-party notices](Notices/) · [Instrument Serif license](web/assets/OFL.txt)
