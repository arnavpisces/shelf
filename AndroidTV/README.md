# Shelf for Android TV

[Download Shelf TV 0.2.6 · 7.7 MB APK](https://github.com/arnavpisces/shelf/releases/download/tv-v0.2.6/Shelf-TV-0.2.6-armv7.apk) · [Release, checksums and media sources](https://github.com/arnavpisces/shelf/releases/tag/tv-v0.2.6)

Keep pressing Down in Movies or TV shows to load more rows. Shelf keeps your selection in place as new posters appear. You can also search by title or IMDb ID, save favorites and choose a season and episode with the remote. Connect your own stream providers. Shelf plays compatible HTTPS and peer-to-peer sources directly on the TV. No Mac or external player is required.

![Shelf TV movie catalog on a OnePlus TV](../web/assets/tv.webp)

This preview targets **Android TV 8.0 or later with 32-bit ARM support** (`armeabi-v7a`). Tested on the OnePlus C00 running Android 11. A 64-bit processor alone does not establish compatibility. Devices that run only 64-bit apps and Intel devices cannot run this APK. Allow space for installation and temporary data, including a 160 MiB media cache plus database overhead.

## Install from a USB drive

1. Download the APK and its matching `.sha256` file from the release above. Only install a trusted copy. In the download folder run `shasum -a 256 -c Shelf-TV-0.2.6-armv7.apk.sha256` on macOS or `sha256sum -c Shelf-TV-0.2.6-armv7.apk.sha256` on Linux. On Windows compare `Get-FileHash .\\Shelf-TV-0.2.6-armv7.apk` with the checksum. Stop if they differ.
2. Copy the APK to a USB drive, plug it into the TV and open it in a trusted file manager that supports APK installation.
3. If prompted, allow **Install unknown apps** for that file manager alone. Look under **Settings → Apps → Special app access** or **Device Preferences → Security & restrictions → Unknown sources**. Menu names vary. Keep Play Protect enabled. If your device policy or verification requirements block installation, stop.
4. Choose **Install**, then revoke that file manager’s installation permission. Open **Shelf** from Apps. No storage access is needed to browse the catalog.

**Updates.** Install a newer APK from the same release channel over the current app. If you previously installed a development build, its signing key differs. Only uninstall a known Shelf test build if you are ready to lose its local settings, saved titles and progress. If a public update reports a signature mismatch, stop and verify its source.

## Install with a computer instead

Install [Android Platform Tools](https://developer.android.com/tools/releases/platform-tools). On the TV open **Settings → About** (sometimes under System or Device Preferences) and select **Build** seven times. In **Developer options** enable the debugging method supported by the TV. Use a trusted network or a supported USB data connection.

For wireless debugging, use the TV’s pairing screen and `adb pair IP:PAIR_PORT` if offered. Then run `adb connect IP:CONNECT_PORT` with the connection address shown on the TV. Older TVs may expose a vendor network debugging option instead. Accept only your own computer’s prompt. With USB, skip the wireless commands.

Run these commands from the download folder. Replace SERIAL with the TV identifier shown in the first command. Continue only if the TV is authorized and the ABI list includes `armeabi-v7a`.

```sh
adb devices -l
adb -s SERIAL shell getprop ro.product.cpu.abilist
adb -s SERIAL install -r Shelf-TV-0.2.6-armv7.apk
```

If the TV is unauthorized, approve its prompt and check the list again. After installation disconnect with `adb disconnect IP:CONNECT_PORT` for wireless connections or unplug the cable, then turn debugging off if you enabled it for the install. See [Android’s ADB guide](https://developer.android.com/tools/adb).

## Connect a provider and watch

1. Open **Add-ons**. Enter a trusted Stremio-compatible HTTPS or `stremio://` link ending in `/manifest.json`. Use the provider’s configured link if required. A connected keyboard can make long links easier to enter.
2. Choose **Check link**, verify the provider and host, then select **Add provider**. Choose an installed provider to remove it. Shelf ships without providers.
3. Open **Movies**, **TV shows** or **Search**. Pick a movie and **Find streams**, or choose a season and episode. Filter by quality or size. **Fast start** favors direct links and smaller, well-supplied sources. Choose **Smallest first** to sort by file size.
4. Select a source with OK. During a show, press Back to see the current season with your episode selected. Press OK to see its sources again. To continue later, reopen the title and select a source. Progress is saved by title or episode on this TV.

Use only sources you are authorized to access under local law. Catalog and artwork services receive requests. Installed providers receive your IP address and requested title or episode ID when you look for streams. Links are encrypted using Android Keystore. Selecting a peer-to-peer source exposes your IP and the requested file identifier to peers and discovery services. Shelf stops that session when you leave playback or the app goes into the background.

The player uses Media3, hardware video decoding and a built-in FFmpeg audio fallback. It also handles direct video links, supported playlists and indexed videos under **Files**. DRM, sources needing custom request headers, unsupported codecs, unavailable peers and broken URLs can prevent playback. Check the provider’s movie or series support if results are missing.

## Use the remote

| Button | During playback |
| --- | --- |
| OK | Pause or resume. Retry if a source fails. |
| Hold OK and release, or press Next | Open sources for the next episode. |
| Left or right | Skip 15 seconds in seekable videos. Hold to move further. |
| Up | Change subtitle size, choose a track or Off, or change the Auto-load language. |
| Down | Choose an audio track. |
| Back | Close an open menu. During a show, return to the current episode in the season list. |

### Next episode

The playback bar shows the next season and episode number when the catalog lists another episode. Hold **OK** until the button lights up, then release. On remotes with a dedicated **Next** key, press it once. Choose a source to play the next episode. Shelf saves your current position before leaving the player.

The button works when you resume a series from Recently Watched. It skips future releases and keeps specials separate from regular seasons. Movies, standalone files and the last available episode have no Next episode button.

### Recently Watched

After five seconds of playback, the next visit to Movies or TV shows puts recent titles above recommendations. The row remembers up to 40 titles on this TV, with one card per show. Press **OK** to resume the episode at the saved position or play a finished title again. Hold **OK** for more options, including Start over and Remove. Removing a card also clears its resume point.

For catalog titles Shelf asks the original provider for the same source when you press Resume. P2P titles reconnect to peers only after selection. Pick a source if the original is no longer listed. Older positions can appear when matched to saved titles or catalog results. Videos chosen through Browse videos need the original file available. Shelf keeps pasted links out of the row.

### Subtitles

Shelf prefers embedded English by default. Press **Up → Auto-load** to choose another language or Off. For catalog titles without a matching embedded track, Shelf checks the OpenSubtitles v3 add-on in the background. The service sees your IP address and the movie or episode ID. Release matching happens locally. Disable **Find missing subtitles online** under **Add-ons** to skip these requests. Files and pasted links use embedded tracks.

Choose **Small**, **Medium** or **Large** for outlined text on a transparent background. Shelf remembers the size. Burned-in or image-based subtitles may look different. If the timing is off, choose **Try another** when more matches are available.

### If playback stalls

Shelf shows the peer count and download speed when available. The speed includes data the player may need later. A busy connection can still be missing the next part of the video.

If the playable buffer stops growing for 12 seconds during playback or startup, Shelf retries the same source once. It keeps the connection to peers and any verified pieces still in the cache. After 20 seconds of buffering, press **OK** to retry or **Back** to leave. When offered, **Left** starts a saved episode from the beginning or returns to the last position before a jump. If the source stays unavailable, pick another one.

### Seeking

If an indexed MKV has unreadable data after a jump, Shelf retries the range and can skip to a nearby readable section. This may skip a few seconds. If recovery fails and Shelf offers a return point, press **Left** to go back or **OK** to retry. Video availability and file integrity still matter.

Choose **Files → Browse videos** to request access to the Android video library. **Open video link** works without library access. Shelf stores playback positions on the device using a digest of the URI. A changed link can have a different resume point. Opening an online source sends a request to its host.

## Build

Use Go with automatic toolchain selection, JDK 17, Android SDK platform 36, build tools 35.0.0, NDK 27.2.12479018 and an up-to-date adb. Set ANDROID_HOME and JAVA_HOME. The native recipe uses Bash, make, curl, tar, shasum and the NDK on macOS or Linux. From this directory run the following commands.

```sh
tools/build.sh
adb -s "$SERIAL" install -r app/build/outputs/apk/debug/app-debug.apk
```

The build verifies the Media3 audio extension source files against [their hashes](tools/media3.sha256) and builds FFmpeg from the archive in [media.lock](../Tools/media.lock). Run `tools/audio.sh` again after changing native inputs. Use `tools/build.sh assembleRelease` for an unsigned, optimized APK. Release builds use HTTPS for remote media links and a random, token-protected loopback address for local playback and exclude the local test mode. Keep app signing keys private and use the same signing identity for upgrades.

## Test on a dedicated TV

These commands install the optimized test build and take the foreground. Use an authorized TV that is free for testing. Host tools include Python 3.10+ and FFmpeg with x264 and x265. The fixtures are generated locally. The test uses an adb reverse tunnel to a loopback server and sets the test player's volume to zero. TV volume settings are left alone.

```sh
tools/build.sh assembleBenchmark
adb -s "$SERIAL" install -r app/build/outputs/apk/benchmark/app-benchmark.apk
tools/fixtures.sh
python3 tools/device_test.py --serial "$SERIAL" --quick
python3 tools/device_test.py --serial "$SERIAL" --runs 3 avc.mkv
python3 tools/device_test.py --serial "$SERIAL" dual.mkv
python3 tools/peer_test.py --serial "$SERIAL"
python3 tools/peer_test.py --serial "$SERIAL" next
python3 tools/peer_test.py --serial "$SERIAL" stall
python3 tools/buffering_test.py --serial "$SERIAL"
python3 tools/seek_test.py --serial "$SERIAL"
python3 tools/caption_test.py --serial "$SERIAL"
```

The peer test serves a generated video from a private loopback peer over two adb reverse tunnels. It exercises a series manifest, metadata, episode lookup, explicit file selection, playback, captions, seeking, returning to the home screen and resuming the same source from the saved position. Public discovery is disabled in this test. The benchmark package uses its own app ID and storage. Remove it with `adb -s "$SERIAL" uninstall io.shelf.tv.benchmark` after testing.

The peer test checks that Back highlights the current episode after source selection and after resuming from Recently Watched. Its `next` mode also checks Back after changing episodes, short and long OK presses, the Next key, a season change and the last released episode. The `stall` mode holds back the first video piece until Shelf retries. The buffering test simulates a slow response that keeps a connection alive without delivering playable frames. It checks automatic recovery, manual retry at a saved position and starting over.

The seek test injects temporary and persistent damage into an MKV range response. The caption test checks episode matching, embedded preference, size persistence and switching tracks. Append `live` to the caption test command to also check a public movie listing through OpenSubtitles.

### Measurements on the C00 in the 0.1 playback preview

A 45-second synthetic 1080p24 H.264 MKV with AAC audio and an embedded subtitle track was opened three times using the optimized benchmark build. Timing starts inside the playback engine and stops on the first rendered frame. It excludes launching the Android activity. Seeking measures the remote command in the player to the first rendered frame after seeking, including a 55 ms delay to combine repeat key presses.

| Measurement | Samples | Median |
| --- | --- | --- |
| Start, ms | 2,605 · 991 · 1,292 | 1,292 |
| Seek ±15 seconds, ms | 452 · 641 · 516 · 712 · 358 · 144 | 484 |
| Process PSS, KiB | 73,720 · 72,703 · 72,704 | 72,704 |

PSS was sampled once per session after seeking. It is not a peak memory measurement. Startup varies with decoder initialization, device load and source speed. These tests do not estimate public internet performance.

Additional checks covered MP4, HEVC 10-bit MKV, AC-3, E-AC-3, TrueHD, HLS, DASH, track switching, a transient HTTP 503 and an unavailable URL. Audio tests checked decoder startup and clock advancement. Speaker quality, multichannel passthrough and long playback sessions remain unverified.

[Media3](https://github.com/androidx/media/tree/1.11.1/libraries/decoder_ffmpeg) is licensed under Apache 2.0. This recipe builds a replaceable FFmpeg shared library with LGPL components. See the [build recipe](tools/audio.sh) and [FFmpeg licensing information](https://ffmpeg.org/legal.html). Instrument Serif is distributed under the [SIL Open Font License](app/src/main/assets/Instrument-OFL.txt).


### Rebuilding the audio library

The media sources ZIP contains the FFmpeg input archive, Media3 decoder sources, notices and build recipe. Extract it at the matching source checkout root. To change FFmpeg, apply your changes in `tools/audio.sh` after extraction and before configure. Run `tools/audio.sh` and then `tools/build.sh assembleRelease`. Sign your build with your own key and test it separately. The ZIP is for developers and does not need to be installed on the TV.
