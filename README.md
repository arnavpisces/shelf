# Shelf

**Find a movie, pick a stream and press play.** A native player for Apple silicon Macs and Android TV with movie and series catalogs, user-installed stream add-ons and local watch history.

[Download Shelf 0.6.10 for Mac · 10.1 MB](https://github.com/arnavpisces/shelf/releases/download/v0.6.10/Shelf-0.6.10-arm64.dmg) · [Android TV 0.2.6 · 7.7 MB APK](https://github.com/arnavpisces/shelf/releases/download/tv-v0.2.6/Shelf-TV-0.2.6-armv7.apk) · [Website](https://getshelf-mac.pages.dev/) · [Releases and checksums](https://github.com/arnavpisces/shelf/releases) · [Benchmarks](BENCHMARKS.md)

## Lawful use only

Use Shelf strictly for legal streaming. Choose only sources and subtitles you have permission to access, such as your own works, public domain material in your jurisdiction or content licensed for the way you intend to use it. Do not use Shelf to infringe copyright or bypass access restrictions.

Shelf is an independent player. It supplies no films, shows or stream providers. A listing in the catalog or a result from an add-on does not establish permission. You are responsible for checking the laws where you use Shelf, applicable licences and provider terms before streaming, downloading or sharing anything. If you are unsure you have permission, do not proceed.

Keep scrolling in **Movies** or **TV Shows** on Mac and Android TV. Shelf loads more titles as you approach the bottom, skips repeats and keeps the rows above in place. If a request fails, retry from the grid.

**Recently Watched** sits above recommendations on Mac and Android TV. Resume opens the same movie or episode from your previous source when it’s available. A P2P label means resuming reconnects to peers. Browsing your history never starts playback or contacts stream providers.

On Mac, Shelf can reuse video already buffered for the last P2P stream after you quit. Resume checks the same provider, episode and source before reusing any data. Missing video still needs to download. [Resume timings and limits](BENCHMARKS.md#resuming-a-stream-in-shelf-for-mac-069)

The private disk cache holds up to 512 MiB of video plus metadata and database overhead. It expires 24 hours after the last selection. If Shelf is closed, cleanup runs when it next opens. Starting a different stream replaces the buffer. To disable retention, right-click the video and turn off **Keep last stream buffered for 24 hours**.

History stays on each device, with up to 40 titles and the latest episode per series. Finished titles show **Play again**. Removing a title from the row leaves your bookmarks intact.

![Shelf Discover with Recently Watched and the Local and Global controls](web/assets/discover.webp)

## Android TV preview

[Install guide, compatibility and troubleshooting](AndroidTV/README.md) · [APK and checksum](https://github.com/arnavpisces/shelf/releases/tag/tv-v0.2.6)

1. Use Android TV 8 or later with 32-bit ARM app support. Verify the download, transfer the APK by USB and open it in a trusted file manager. If needed, allow installs for that file manager temporarily, install Shelf and revoke the permission. The guide also covers ADB.
2. Open **Add-ons**, enter a trusted configured manifest link ending in `/manifest.json`, choose **Check link** and confirm the provider. No stream add-ons are included.
3. Pick a movie or episode, filter by size or quality and play a source. OK pauses, Left and Right jump 15 seconds, Up opens subtitles and Down selects audio. During a show, Back opens the current season with the episode you just watched selected. The player runs on the TV without a Mac.

For shows, hold **OK** and release it on **Next episode**, or press the remote’s **Next** button. Shelf opens the next episode’s sources, including across seasons. Choose a stream to start watching.

If playback stalls, Shelf retries the same source once. After 20 seconds of buffering, press OK to retry or Back to leave.

Press **OK** on a recent title to resume. Hold **OK** for Start over, Choose source or Remove.

Press **Up** to choose Small, Medium or Large text, switch languages or try another match. Shelf checks for embedded English first. If the preferred track is missing, the OpenSubtitles v3 add-on receives the movie or episode ID and your IP. Disable **Find missing subtitles online** in **Add-ons** to keep selection local.

Catalog and provider requests reveal your IP and the requested title or episode. Selecting a peer-to-peer stream shares your IP with peers. Use authorized sources only.

![Movie discovery on Android TV](web/assets/tv.webp)

## Install on Mac

Shelf requires an Apple silicon Mac running macOS 15 or later. The **10.1 MB DMG includes the player**. Allow about 32 MB for Shelf plus temporary playback data.

1. Download the DMG and checksum from the [0.6.10 release](https://github.com/arnavpisces/shelf/releases/tag/v0.6.10). In the download folder, run `shasum -a 256 -c Shelf-0.6.10-arm64.dmg.sha256`.
2. Open the image and drag Shelf into Applications. The app is ad hoc signed and has no Apple notarization. If macOS blocks it, check the source and checksum and review [Apple’s instructions](https://support.apple.com/en-us/102445).
3. Launch Shelf from Applications. Choose **Connect add-on** or browse the catalog first. Upgrading preserves your library and saved add-ons. Shelf 0.6 leaves any previous standalone player installation in place.

## Add a stream provider on Mac

Shelf starts with **no stream add-ons installed**. Browsing, searching and saving titles work before setup. To play a title, install a trusted [Stremio-compatible stream add-on](https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/api/responses/manifest.md).

1. Click **Add-ons** in the toolbar or press **⌘,**. You can also open Add-ons from a movie or episode.
2. Paste an HTTPS or `stremio://` install link ending in `/manifest.json`. Check the host before selecting **Add**. If the provider requires configuration, use its configured link.
3. Use the switch to disable an add-on or the trash icon to remove it. Add-ons work independently. The first playable results appear while other services are still responding.

Links with a configuration path default to session-only use. **Remember after quitting** saves the full URL in an unencrypted file restricted to your account in `~/Library/Application Support/Shelf/Addons/`. Leave it off for credentials and keep install links private. Enabled add-ons receive the requested IMDb movie or episode ID and your IP address.

Shelf supports movie and series stream add-ons for IMDb titles. Paste the link in Shelf. It does not take over system-wide install links.

**Privacy.** Catalog and artwork services see requests and your IP address. With peer-to-peer sources, discovery can expose your IP to other devices. Selecting a source can also reveal the file identifier to peers and trackers. Your watch history and saved titles stay on your Mac.

## Watch on Mac in 0.6.10

Shelf sends compatible hardware-decoded video frames directly to macOS and draws subtitles separately. This reduces memory use during playback while keeping the original resolution and bit depth. HDR, rotated video and other formats that need extra processing still use the existing player renderer. [Playback measurements](BENCHMARKS.md#mac-playback-in-shelf-068)

- Choose **Movies** or **TV Shows**. Search by name or IMDb ID with **⌘F**. Adjust Local–Global, change your region or shuffle. Ranking uses ratings, genre variety, daily rotation, Saved and Continue Watching.
- Open a title for the synopsis, cast, IMDb link, seasons and episodes. Combine quality and size filters. Each size band includes its lower limit. Sources without a size appear under **All sizes** and **Unknown size**. Choose **Smallest first** or **Largest first** to sort known sizes and leave unknown ones at the end. **Fast start** balances reported seeders and file size and puts direct HTTPS options first. The MiB/s number estimates the average speed a release needs. Hover to see the provider’s full text.
- During a show, click the right edge or press **E** to browse seasons and episodes. Click **Next episode** beside the 15-second forward button or press **N** to see the next episode’s sources, even across seasons. Playback continues until you choose a source. **Esc** goes back. Shelf marks episodes watched at 97%.
- Playback opens inside Shelf. Move the pointer to see buffered ranges and playback controls. Drag the timeline and release to seek once. Use **Space / K** to pause or play, **← / →** to skip five seconds, **J / L** to skip ten seconds and **0–9** to jump to a percentage of the video. The on-screen buttons jump 15 seconds. **F** toggles fullscreen and **Q** closes the player.
- Click the speaker to set playback volume from 0–150%. Click the percentage to reset to 100%. **↑ / ↓** change volume by five points and **M** toggles mute. Boosting above 100% may distort loud audio. Right-click for audio, speed, chapters and other controls.
- Shelf selects English subtitles by default. Choose another language or **Off** in **Add-ons** or **CC → Auto-load**. Shelf checks the video first. If a track is missing, the OpenSubtitles v3 add-on receives the IMDb ID, episode details when applicable and your IP address. Release matching happens locally. Turn off **Find missing subtitles online** in **Add-ons** to use only local tracks. Availability and timing vary by release.
- **CC** or **C** opens a panel attached to the bottom bar. Switch tracks, change colour, size or delay, or drop a subtitle file on the video. Click the numeric values to reset them. Manual delay disables auto-sync for that player session until switched back on.
- After 15 minutes paused without interaction, Shelf can put a seekable video to sleep. It saves your place, releases the decoder and disconnects from peers. Click the paused frame or press **Space** to reopen the same source. Cached data can speed this up. A slow or expired source may take longer or need to be selected again. To keep the player ready indefinitely, right-click the video and turn off **Sleep after 15 minutes paused**.
- When you go back, Shelf saves your source and position together. Click **Resume** to continue at the saved time. If Shelf can’t find the original source or an older entry only has a time, confirm the suggestion or click **Choose another**. Use **…** to start over, change sources or remove the title.

| Episodes and source selection | Playback and subtitles |
|---|---|
| ![Episode controls with illustrative source entries](web/assets/episodes.webp) | ![Shelf subtitle and playback controls](web/assets/player.webp) |

Mac screenshots are rendered from the app with a curated demo catalog and illustrative source entries. Film artwork belongs to its respective owners. The playback screenshot uses Shelf’s own title card.

## Speed and scope

Shelf 0.6.0 opened a window in **347.5 ms** at the median of six launches on an Apple M2. Stremio 4.4.182 took **1108 ms** using Rosetta on the same Mac. In a separate local H.264 MP4 test, median playback startup fell from **666 ms** in Shelf 0.5 to **228 ms** in 0.6. The playback test excludes network buffering. [Read the methodology and limitations](BENCHMARKS.md).

## Build and test on Mac

Use macOS on Apple silicon, Xcode command line tools, pkg-config and Go with automatic toolchain selection enabled. The Go module pins the toolchain version. The first build uses Python 3 with venv and pip to set up Meson and Ninja, downloads the archives in [media.lock](Tools/media.lock), verifies their SHA-256 digests and builds a cached libmpv dylib under `.build/media`. Subsequent builds reuse it until the recipe, renderer patch or lock file changes. The local playback tests also use the FFmpeg CLI with libx264.

~~~sh
./build.sh                         # Shelf.app, ad hoc signed
./test.sh                          # add-ons, metadata, formatting and loopback tests
./test.sh --network                # also checks live catalogs, episodes and artwork
./test.sh --play                   # embedded playback and controls with local peers
SHELF_TEST_ONLINE=1 ./test.sh --play  # also verify an online cue and cancellation on a test clip
./Tests/subtitles.sh               # synthetic audio and three known sync offsets
./release.sh                       # DMG, separate media source archive and checksums in .build/
~~~

Keep the matching media source ZIP with any redistributed release. It contains the input archives, renderer patch, lockfile and build script for the replaceable library. For local timing measurements after `./test.sh --play`, run `python3 Tests/benchmark.py` with optional local H.264 or HEVC paths. See [playback measurements](BENCHMARKS.md#embedded-playback).

For an optional live stream lookup, supply a non-secret manifest URL in the `SHELF_TEST_MANIFEST` environment variable when running `./test.sh`. The check requests the movie ID `tt1254207` without starting playback.

Run `python3 Tools/notices.py` after dependency changes. `Tools/capture.sh` renders the first two screenshots and requires `cwebp`. Run `Tools/brand.sh` with Chrome, ffmpeg and cwebp to render the social card and playback panel. The static site is in `web/` and needs no build step.

[Third-party notices](Notices/) · [Instrument Serif license](web/assets/OFL.txt)
