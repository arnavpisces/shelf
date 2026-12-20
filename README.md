# Shelf

**Find a movie, pick a stream and press play.** A small native player for Apple silicon Macs with a focused TV and movie catalog, user-installed stream add-ons and local watch history.

[Download Shelf 0.6.0 for Mac · 10.9 MB](https://github.com/arnavpisces/shelf/releases/download/v0.6.0/Shelf-0.6.0-arm64.dmg) · [Website](https://getshelf-mac.pages.dev/) · [Releases and checksums](https://github.com/arnavpisces/shelf/releases) · [Benchmarks](BENCHMARKS.md)

![Shelf Discover with the Local and Global controls](web/assets/discover.webp)

## Install

Shelf requires an Apple silicon Mac running macOS 15 or later. The **10.9 MB DMG includes the player**. Allow about 32 MB for Shelf plus temporary playback data.

1. Download the DMG and checksum from the [0.6.0 release](https://github.com/arnavpisces/shelf/releases/tag/v0.6.0). In the download folder, run `shasum -a 256 -c Shelf-0.6.0-arm64.dmg.sha256`.
2. Open the image and drag Shelf into Applications. The app is ad hoc signed and has no Apple notarization. If macOS blocks it, check the source and checksum and review [Apple’s instructions](https://support.apple.com/en-us/102445).
3. Open Shelf and connect a stream provider. Upgrading preserves your library and saved add-ons. Shelf 0.6 leaves any previous standalone player installation in place.

## Add a stream provider

Shelf starts with **no stream add-ons installed**. Browsing, searching and saving titles work before setup. To play a title, install a trusted [Stremio-compatible stream add-on](https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/api/responses/manifest.md).

1. Click **Add-ons** in the toolbar or press **⌘,**. You can also open Add-ons from a movie or episode.
2. Paste an HTTPS or `stremio://` install link ending in `/manifest.json`. Check the host before selecting **Add**. If the provider requires configuration, use its configured link.
3. Use the switch to disable an add-on or the trash icon to remove it. Add-ons work independently. The first playable results appear while other services are still responding.

Links with a configuration path default to session-only use. **Remember after quitting** saves the full URL in an unencrypted file restricted to your account in `~/Library/Application Support/Shelf/Addons/`. Leave it off for credentials and keep install links private. Enabled add-ons receive the requested IMDb movie or episode ID and your IP address.

Shelf supports the **stream** resource for IMDb movies and series, including direct HTTPS media and BitTorrent info hashes. Unsupported resources include external website links, streams requiring custom headers, catalog extensions, metadata extensions and subtitle search. Paste links in Shelf. It does not claim the system-wide Stremio URL handler.

## Watch in 0.6.0

- Choose **Movies** or **TV Shows**. Search by name or IMDb ID with **⌘F**. Adjust Local–Global, change your region or shuffle. Ranking uses ratings, genre variety, daily rotation, Saved and Continue Watching.
- Open a title for the synopsis, cast, IMDb link, seasons and episodes. Combine quality and size filters. Each size band includes its lower limit. Sources without a size appear under **All sizes** and **Unknown size**. Choose **Smallest first** or **Largest first** to sort known sizes and leave unknown ones at the end. **Fast start** balances reported seeders and file size and puts direct HTTPS options first. The MiB/s number estimates the average speed a release needs. Hover to see the provider’s full text.
- Playback opens inside Shelf. Move the pointer to see buffered ranges and playback controls. Drag the timeline and release to seek once. Use **Space** to pause, **← / →** to seek, **F** for fullscreen or **Q** to close. Right-click for audio, speed, chapters and other controls.
- **CC** or **C** opens a panel attached to the bottom bar. Switch tracks, change colour, size or delay, or drop a subtitle file on the video. Click the numeric values to reset them. Manual delay disables auto-sync for that player session until switched back on.
- Reopen a saved title or resume the latest in-progress episode. Right-click a poster to remove progress or a bookmark.

| Episodes and source selection | Playback and subtitles |
|---|---|
| ![Episode controls with illustrative source entries](web/assets/episodes.webp) | ![Shelf subtitle and playback controls](web/assets/player.webp) |

Screenshots are rendered from the app with a curated demo catalog and illustrative source entries. Film artwork belongs to its respective owners. The playback screenshot uses Shelf’s own title card.

## Speed and scope

Shelf 0.6.0 opened a window in **347.5 ms** at the median of six launches on an Apple M2. Stremio 4.4.182 took **1108 ms** using Rosetta on the same Mac. In a separate local H.264 MP4 test, median playback startup fell from **666 ms** in Shelf 0.5 to **228 ms** in 0.6. The playback test excludes network buffering. [Read the methodology and limitations](BENCHMARKS.md).

Shelf intentionally leaves out cross-device accounts, an add-on marketplace, live TV guides and subtitle search. Stream availability, startup time and playback quality depend on external services, file characteristics and reachable peers.

## How it works

- SwiftUI renders the library. Artwork is downsampled. Normalized public catalog pages are cached on disk for 30 minutes with stale fallback. Recent episode and torrent-only lists for each add-on are reused in memory for 90 seconds.
- [Cinemeta](https://v3-cinemeta.strem.io/manifest.json) supplies the global catalog. India also uses [IndiaStreams](https://indiastreams.rdata.in/configure/) trends. Other regions use production country matches when available. Region defaults to the Mac locale. There is no GPS or IP lookup. Requests for metadata, artwork and source lists reach third parties and reveal your IP and the requested data.
- The Go helper uses [anacrolix/torrent](https://github.com/anacrolix/torrent). Opening a source list can bootstrap the general DHT, where nodes can see your IP. Only selecting a torrent sends the helper its hash and joins that swarm. Peers and trackers can see your IP and torrent identifier. File uploads and automatic port forwarding are disabled. A tokenized loopback server handles ranges. The rolling piece cache targets 512 MiB on disk plus storage overhead and is removed on normal exit.
- Shelf initializes libmpv on selection. A native SwiftUI overlay controls a hardware-accelerated video surface via the mpv render API. HTTPS streams go directly to libmpv. The Go helper serves torrents over loopback. FFmpeg uses VideoToolbox when available. The custom codec set covers common movie formats, including H.264, HEVC, AV1 and VP9. See [the build recipe](Tools/build-media.sh) for the exact list. The local subtitle timing algorithm compares text cue activity and speech-band energy for consistent offsets within about four seconds. It needs multiple cues and typically 25 seconds or more of playback. Music, sparse dialogue and different edits can confuse it. Temporary timing and level data are local. Image subtitles cannot be recoloured or automatically aligned.
- Shelf supplies no media. Only play content you have permission to access. Shelf is independent of Stremio and other providers.

## Build and test

Use macOS on Apple silicon, Xcode command line tools, pkg-config and Go with automatic toolchain selection enabled. The Go module pins the toolchain version. The first build uses Python 3 with venv and pip to set up Meson and Ninja, downloads the archives in [media.lock](Tools/media.lock), verifies their SHA-256 digests and builds a cached libmpv dylib under `.build/media`. Subsequent builds reuse it until the recipe or lock file changes. The local playback tests also use the FFmpeg CLI with libx264.

~~~sh
./build.sh                         # Shelf.app, ad hoc signed
./test.sh                          # add-ons, metadata, formatting and loopback tests
./test.sh --network                # also checks live catalogs, episodes and artwork
./test.sh --play                   # embedded playback and controls with local peers
./Tests/subtitles.sh               # synthetic audio and three known sync offsets
./release.sh                       # DMG, separate media source archive and checksums in .build/
~~~

Keep the matching media source ZIP with any redistributed release. It contains the input archives, lockfile and build script for the replaceable library. For local timing measurements after `./test.sh --play`, run `python3 Tests/benchmark.py` with optional local H.264 or HEVC paths. See [playback measurements](BENCHMARKS.md#embedded-playback).

For an optional live stream lookup, supply a non-secret manifest URL in the `SHELF_TEST_MANIFEST` environment variable when running `./test.sh`. The check requests the movie ID `tt1254207` without joining a swarm.

Run `python3 Tools/notices.py` after dependency changes. `Tools/capture.sh` renders the first two screenshots and requires `cwebp`. Run `Tools/brand.sh` with Chrome, ffmpeg and cwebp to render the social card and playback panel. The static site is in `web/` and needs no build step.

[Third-party notices](Notices/) · [Instrument Serif license](web/assets/OFL.txt)
