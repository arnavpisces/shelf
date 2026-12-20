# Shelf for Android TV

This playback preview runs on the OnePlus C00 with Android 11. It opens direct HTTPS video links and playlists, videos Android indexes on the TV or a USB drive, and video content shared with Shelf by other apps. Only open media you are allowed to watch.

The player uses AndroidX Media3 with a SurfaceView, hardware video decoding and a small FFmpeg audio extension built for armeabi-v7a. Shelf handles errors in the player and never hands a link to an external player. Unsupported formats, broken sources and protected video can still fail. The Mac catalog, stream add-ons, peer engine and online subtitle lookup are outside this preview.

## Use the remote

| Button | During playback |
| --- | --- |
| OK | Pause or resume. Retry if a source fails. |
| Left or right | Skip 15 seconds in seekable videos. Hold to move further. |
| Up | Choose an embedded subtitle track or Off. English is preferred. |
| Down | Choose an audio track. |
| Back | Close a menu or exit playback. |

Choose **Browse videos** to request access to the Android video library. **Open video link** works without library access. Shelf stores playback positions on the device using a digest of the URI. A changed link can have a different resume point. Opening an online source sends a request to its host.

## Build

Use JDK 17, Android SDK platform 36, build tools 35.0.0, NDK 27.2.12479018 and an up-to-date adb. Set ANDROID_HOME and JAVA_HOME. The native recipe uses Bash, make, curl, tar, shasum and the NDK on macOS or Linux. From this directory run the following commands.

```sh
tools/build.sh
adb -s "$SERIAL" install -r app/build/outputs/apk/debug/app-debug.apk
```

The build verifies the Media3 audio extension source files against [their hashes](tools/media3.sha256) and builds FFmpeg from the archive in [media.lock](../Tools/media.lock). Run `tools/audio.sh` again after changing native inputs. Use `tools/build.sh assembleRelease` for an unsigned, optimized APK. Release builds enforce HTTPS for network media and exclude the local test mode. Keep app signing keys private and use the same signing identity for upgrades.

## Test on a dedicated TV

These commands install the optimized test build and take the foreground. Use an authorized TV that is free for testing. Host tools include Python 3.10+ and FFmpeg with x264 and x265. The fixtures are generated locally. The test uses an adb reverse tunnel to a loopback server and sets the test player's volume to zero. TV volume settings are left alone.

```sh
tools/build.sh assembleBenchmark
adb -s "$SERIAL" install -r app/build/outputs/apk/benchmark/app-benchmark.apk
tools/fixtures.sh
python3 tools/device_test.py --serial "$SERIAL" --quick
python3 tools/device_test.py --serial "$SERIAL" --runs 3 avc.mkv
python3 tools/device_test.py --serial "$SERIAL" dual.mkv
```

### Measurements on the C00

A 45-second synthetic 1080p24 H.264 MKV with AAC audio and an embedded subtitle track was opened three times using the optimized benchmark build. Timing starts inside the playback engine and stops on the first rendered frame. It excludes launching the Android activity. Seeking measures the remote command in the player to the first rendered frame after seeking, including a 55 ms delay to combine repeat key presses.

| Measurement | Samples | Median |
| --- | --- | --- |
| Start, ms | 2,605 · 991 · 1,292 | 1,292 |
| Seek ±15 seconds, ms | 452 · 641 · 516 · 712 · 358 · 144 | 484 |
| Process PSS, KiB | 73,720 · 72,703 · 72,704 | 72,704 |

PSS was sampled once per session after seeking. It is not a peak memory measurement. Startup varies with decoder initialization, device load and source speed. These tests do not estimate public internet performance.

Additional checks covered MP4, HEVC 10-bit MKV, AC-3, E-AC-3, TrueHD, HLS, DASH, track switching, a transient HTTP 503 and an unavailable URL. Audio tests checked decoder startup and clock advancement. Speaker quality, multichannel passthrough and long playback sessions remain unverified.

[Media3](https://github.com/androidx/media/tree/1.11.1/libraries/decoder_ffmpeg) is licensed under Apache 2.0. This recipe builds a replaceable FFmpeg shared library with LGPL components. See the [build recipe](tools/audio.sh) and [FFmpeg licensing information](https://ffmpeg.org/legal.html). Instrument Serif is distributed under the [SIL Open Font License](app/src/main/assets/Instrument-OFL.txt).
