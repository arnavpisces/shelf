# Shelf and Stremio on one M2 Mac

Shelf 0.6.0 registered a main window in **347.5 ms** at the median and Stremio in **1108 ms**. That is 68.6% less time on the tested configurations. The website rounds the median to 348 ms. See [embedded playback](#embedded-playback) for the separate video tests.

| Pair | First app | Shelf 0.6.0 (ms) | Stremio 4.4.182 (ms) |
|---|---|---:|---:|
| 1 | Shelf | 343 | 1117 |
| 2 | Stremio | 339 | 1081 |
| 3 | Shelf | 352 | 1074 |
| 4 | Stremio | 354 | 1108 |
| 5 | Shelf | 304 | 1110 |
| 6 | Stremio | 388 | 1108 |
| **Median** | | **347.5** | **1108** |

## Method and limits

- MacBook Air with Apple M2, 8-core CPU (4 performance and 4 efficiency cores), 10-core GPU, 16 GB unified memory, internal Apple SSD (500.28 GB reported by macOS) and macOS 27.2.1. Shelf ran natively on arm64. The installed Stremio executable ran under Rosetta on x86_64 code. This compares these specific builds.
- Each launch requested a new process. An existing Stremio session remained open throughout. Both apps used normal local profiles. No caches were flushed. One warm-up pair (Shelf 419 ms, Stremio 3941 ms) was excluded.
- The [Swift harness](Tools/Launch.swift) starts a monotonic timer immediately before asking NSWorkspace to launch the app. It polls the window list about every 10 ms for a new normal, layer-zero window at least 600 × 400 points belonging to that process. Background windows count. The primary metric is the first such registration. The workspace callback time is logged separately.
- This measures the app shell only. It does not measure when the first poster appears, search results arrive, the first frame plays or how quickly a public torrent downloads. Machine load, network conditions, app versions, preexisting processes and CPU translation can affect results. This small sample does not isolate which choices caused the difference.

## Reproduce

Use the same installed versions and launch state, with first-run setup complete. The tool requests termination of only the fresh instances it starts. It stops if Launch Services reuses an existing process or a sample cannot be collected.

~~~sh
mkdir -p .build
swiftc -O -parse-as-library Tools/Launch.swift -o .build/launch
RUNS=1 .build/launch "$PWD/Shelf.app" /Applications/Stremio.app
RUNS=6 .build/launch "$PWD/Shelf.app" /Applications/Stremio.app
~~~

For local playback tests, run `cd Engine && go test -run 'TestLatency|TestIdleRangeRecovery' -v -count=3` to measure verified byte delivery and simulated stall recovery on loopback. Those tests do not compare public swarms or Stremio playback.

## Embedded playback

Shelf 0.6.0 opens videos inside its SwiftUI window. The following local test on an Apple M2 uses four seven-second 1280 × 720, 24 fps clips with AAC audio. Each row gives the median of five fresh player sessions after one warm-up. VideoToolbox was active for all four formats.

| Video | 0.5 external mpv start | 0.6 embedded start | 0.6 first frame submitted | 0.6 exact seek | 0.6 test process RSS |
|---|---:|---:|---:|---:|---:|
| H.264 MP4 | 666 ms | 228 ms | 222 ms | 169 ms | 126 MiB |
| H.264 MKV | 688 ms | 208 ms | 208 ms | 165 ms | 125 MiB |
| HEVC MP4 | 659 ms | 219 ms | 214 ms | 154 ms | 118 MiB |
| HEVC MKV | 677 ms | 215 ms | 207 ms | 118 ms | 117 MiB |

The starting point is the request for a new player from an already-running app. The old player measurement includes launching the separate mpv executable with the 0.5 controls and a local clip. The new measurement starts before creating a player session and its rendering surface in the Swift test client. Both stop at mpv's playback-restart event. The tests ran separately and used different window sizes. First frame measures submitting a new video frame to the graphics buffer, which precedes physical display. Seek measures a request from near the start to second four through playback restart. RSS is sampled after that seek, includes the test window and excludes the catalog and torrent helper.

These numbers isolate player startup. A torrent can overlap player startup with metadata lookup, and network time may dominate. There was no public swarm in this test. In a separate 12-open test alternating H.264 MP4 and HEVC MKV in the same process, the subsequent 11 starts took 98–117 ms. In a single additional 4K HEVC check, the MP4 and MKV seeks took 48 and 446 ms respectively. Codec, keyframe spacing, local cache and stream availability affect seek latency.

To time a new build, run `./test.sh --play` and then `python3 Tests/benchmark.py` with absolute or relative paths to compatible local clips. The harness mutes audio, starts a fresh client per sample, renders real frames, verifies hardware decoding and seeks. Without arguments it tests the generated 1080p clip.

## Android TV streaming preview

On a OnePlus C00 with Android 11, the optimized 0.2.0 benchmark build played a generated 1080p H.264 MKV from one local peer. The [fixture](AndroidTV/tools/peer_test.py) uses a simulated provider and a private peer over ADB. The episode occupies the second file in a pack with a larger decoy. The test begins with a populated source list.

In the final run, sending OK to observing the first frame took **2.52 s** including ADB and log polling. Media3 initialization to first frame accounted for 943 ms. The forward and backward seeks took 1,337 ms and 430 ms. One post-seek sample measured **85.5 MiB process PSS**. The test checked embedded captions and audio clock advancement with sound muted. These are single-run observations. Public discovery, network conditions and provider response times can change the result substantially. See the [earlier playback-only measurements](AndroidTV/README.md#measurements-on-the-c00-in-the-01-playback-preview).

### Startup recovery on Android TV 0.2.3

On the same TV model and OS, the [buffering test](AndroidTV/tools/buffering_test.py) sent one byte every 200 ms from a generated HEVC video. This kept the connection open while withholding playable video. Shelf retried once after 12 seconds without buffer growth. The first frame appeared **13.45 seconds** after the player started, including the deliberate stall. This measures recovery from a simulated failure. Normal startup times depend on the source.

With two consecutive stalled reads, the test pressed OK to retry at the saved 15-second position, then repeated the test with Left to start at zero. Video and the muted audio clock advanced in all three cases.

In a separate [private peer test](AndroidTV/tools/peer_test.py), the provider supplied an episode and the peer delivered metadata. A local relay held back the first video piece until the automatic retry. From selecting the source to observing the first frame took **14.69 seconds** including the deliberate stall, ADB and log polling. Shelf stayed on the selected source. No public peers were involved.

## Long pauses in Shelf for Mac 0.6.7

We compared the same two clips in Shelf 0.6.6 and 0.6.7 on the M2 MacBook Air described above. After 15 minutes of inactivity on a paused, seekable video, Shelf 0.6.7 saves a small still, closes the decoder and disconnects its streaming helper. Play reopens the same source at the saved position. Short pauses keep the decoder running.

| Clip | Version | First frame | Short resume | Memory during short pause | Memory after long pause | Resume after long pause |
|---|---|---:|---:|---:|---:|---:|
| 1080p H.264 | 0.6.6 | 228 ms | 33 ms | 277.2 MiB | 255.3 MiB | 38 ms |
| 1080p H.264 | 0.6.7 | 223 ms | 41 ms | 246.1 MiB | 58.0 MiB | 224 ms |
| 4K HEVC | 0.6.6 | 279 ms | 28 ms | 512.5 MiB | 480.7 MiB | 50 ms |
| 4K HEVC | 0.6.7 | 256 ms | 32 ms | 492.0 MiB | 58.1 MiB | 205 ms |

Long-pause memory fell by 77% at 1080p and 88% at 4K. Waking from sleep added 186 ms and 155 ms respectively. To keep instant playback available through long pauses, right-click the video and disable **Sleep after 15 minutes paused**. Direct links can expire and missing data may take longer to fetch over a real network.

A separate test varied the pause interval for 20 quick resumes in one 1080p session per build. Time to the next frame ranged from 6 to 37 ms in 0.6.6 (median 14 ms) and 6 to 46 ms in 0.6.7 (median 15.5 ms). A single 24 fps frame lasts about 42 ms, so short-resume timings vary with the point in the frame cycle.

- Each cell is a median after one discarded warm-up per build and clip. We ran five 1080p and three 4K measurements per build. The test app uses an isolated profile, a 1120 × 790 point window, a synthetic catalog without artwork and a private peer on the same Mac. Both clips use hardware decoding at 24 fps without audio. These are small, controlled samples. Expect different results with other window sizes, catalogs, codecs and sources.
- Memory is the sum of the app and its child processes using macOS physical footprint in MiB. The seed is a separate fixture. We measured 350 ms into a short pause and again after the second pause. For the sleep test only, the 900-second timer was shortened to 0.8 seconds. The second measurement follows 1.8 seconds of settling after sleep or a normal pause in the older build. This exercises teardown and wake without simulating days of memory growth.
- Timings run from the playback or resume call to the first newly rendered video frame. Cached wake includes rebuilding the player and restarting the helper. In separate checks, the seed stopped before wake. The player restored the position and selected captions using the local cache alone. This does not establish offline playback for uncached sections.
- We built the comparison from the v0.6.6 tag with the same frame timestamps and loopback test peer. Its second pause stayed warm. The current app launches through macOS Launch Services so it uses the bundle’s process-specific memory settings.

### Run the Mac pause benchmark

From the project root on an Apple silicon Mac with the build dependencies, Python 3 and FFmpeg installed, run the following. The harness opens its own test window and checks that the video surface was released, the helper exited and playback continued from the saved position.

```sh
./test.sh --play
Tests/idle.sh
python3 Tests/idle.py 5
ffmpeg -v error -f lavfi -i testsrc2=size=3840x2160:rate=24:duration=9 -c:v hevc_videotoolbox -b:v 8M -tag:v hvc1 -pix_fmt yuv420p -movflags +faststart -an -y .build/idle/check4k.mp4
python3 Tests/idle.py 3 .build/idle/check4k.mp4
IDLE_BURST=1 python3 Tests/idle.py 0
IDLE_TRACK=download IDLE_OFFLINE=1 IDLE_HOLD=1200 IDLE_REPEAT=3 IDLE_DISABLE=1 python3 Tests/idle.py 0
IDLE_TRACK=embedded IDLE_OFFLINE=1 IDLE_HOLD=1000 python3 Tests/idle.py 0 .build/embedded.mp4
IDLE_BACK=1 python3 Tests/idle.py 0
```
