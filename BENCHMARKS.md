# Shelf and Stremio on one M2 Mac

Shelf registered a main window in **274 ms** at the median and Stremio in **867.5 ms**. That is 68.4% less time on the tested configurations. The website rounds to whole milliseconds and percentages.

| Pair | First app | Shelf 0.5.0 (ms) | Stremio 4.4.182 (ms) |
|---|---|---:|---:|
| 1 | Shelf | 300 | 902 |
| 2 | Stremio | 251 | 826 |
| 3 | Shelf | 253 | 854 |
| 4 | Stremio | 291 | 907 |
| 5 | Shelf | 324 | 843 |
| 6 | Stremio | 257 | 881 |
| **Median** | | **274** | **867.5** |

## Method and limits

- Apple M2, macOS 27.2.1. Shelf ran natively on arm64. The installed Stremio executable ran under Rosetta on x86_64 code. This compares these specific builds.
- Each launch requested a new process. An existing Stremio session remained open throughout. Shelf had completed player installation. Both apps used normal local profiles. No caches were flushed. One warm-up pair (Shelf 413 ms, Stremio 3281 ms) was excluded.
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
