# Performance benchmarks

Use these workloads to check how changes affect large folders, file previews, and upload queues.
Run both revisions on the same host with the same input.

## Measurements

The baseline uses build 7 (commit `4b4eb86`). The comparison uses the build 8 source.
Both runs use Flutter 3.44.4, Dart 3.12.2, and the Linux Flutter test runner on an Intel Core i7-7700T.
The runner exercises Flutter widgets, application code, and simulated file and network operations. Phone performance can differ.

| Workload | Build 7 | Build 8 | Speedup |
| --- | ---: | ---: | ---: |
| Parse and sort 10,000 entries | 113.7 ms | 16.0 ms | 7.1× |
| Toggle one file 20 times after **Select all** | 2,835 ms | 335 ms | 8.5× |
| Open the destination picker with the same listing | 214 ms | 77 ms | 2.8× |
| Track 1,000 one-byte uploads in **Files** | 351 ms | 273 ms | 1.3× |
| Handle 6,400 progress callbacks with 1,000 previous uploads | 389 ms | 77 ms | 5.1× |
| Reject a growing log when the server ignores the range | 187 ms | 45 ms | 4.2× |
| Prepare parent directories for 10,000 files | 35.0 ms | 13.8 ms | 2.5× |

The table reports medians from three processes per revision. Each pair runs build 8 first, followed by build 7.
Parsing and directory preparation each use five samples per process after warmup.
The final series includes progress callbacks. An earlier series without those callbacks measured 11.1× for selection and 9.0× for parsing.
Shared host load affects elapsed time. Use the measurements to identify large changes and rerun borderline results.

The folder fixture comes from Quantum 1.4.0 serving 10,000 generated files.
Parsing starts with decoded JSON. The picker receives the listing in memory. Selection includes simulated taps and frame updates.
The progress test simulates 100 uploads of 1 MiB each with 16 KiB writes.
The directory test checks that both versions create the same four paths in order.

## Resource use

- **CPU**. The 20 selection changes take 3.31 CPU seconds in build 7 and 0.55 in build 8, an 83% reduction.
  The progress workload drops from 0.57 to 0.10 CPU seconds.
  The runner reads user and system ticks from `/proc/self/stat` at 100 ticks per second on this host.
- **Memory**. At the stalled queue checkpoint, median process peak RSS drops from 513.5 to 310.4 MiB (39.5%).
  This high-water mark includes Flutter and all preceding workloads.
  With 16 stalled videos, the upload code holds 20 MiB of chunk payloads instead of 160 MiB.
  The test releases the connection and checks delivery of all bytes.
  The queue allows two concurrent chunked uploads. This limit can affect throughput on fast connections.
- **Storage**. The ARM64 test APK shrinks from 26,027,914 to 24,790,649 bytes (4.8%) with the same build flags.
  Moving the debug symbols out of the APK reduces it to 23,676,537 bytes, 9.0% smaller than build 7.
  APK size excludes app data and caches.
  The app bundles a 512-pixel avatar and keeps the full-resolution source for icon generation.
- **Network**. Both local Quantum servers return 1,048,577 bytes for a 64 MiB log that outgrows its listing, a 98.4% reduction.
  The extra byte detects overflow at the 1 MiB limit. A server that ignores ranges delivers 1,114,112 bytes in the 64 KiB block simulation.
  A listing that already shows an oversized file requires no preview request.

For a conflict check on the camera folder, Quantum 1.4.0 returns a 34,692-byte gzip body with `GET` and zero body bytes with `HEAD`.
Quantum 2.0.2 returns about 27 KiB and zero body bytes, respectively.
These figures exclude headers, transport overhead, and server work. Browsing still downloads the listing.
If a server rejects `HEAD` or returns an ambiguous first 404, the app checks with `GET`.

## Reproduce the workloads

From the project root, run the opt-in [workload suite](../test/performance/workloads.dart).
The default fixture generates a similar folder with camera filenames locally. You don't need a server or an account.

```bash
flutter pub get
flutter test --no-pub -r expanded test/performance/workloads.dart
```

To compare with build 7, export its source into a temporary directory. Copy the same workload suite and dependency lockfile into it.

```bash
base=$(mktemp -d)
git archive 4b4eb86 lib test/support assets pubspec.yaml l10n.yaml dart_test.yaml | tar -x -C "$base"
mkdir -p "$base/test/performance"
cp test/performance/workloads.dart "$base/test/performance/"
cp pubspec.lock "$base/"
(cd "$base" && flutter pub get)
for pass in 1 2 3; do
  flutter test --no-pub -r expanded test/performance/workloads.dart
  (cd "$base" && flutter test --no-pub -r expanded test/performance/workloads.dart)
done
```

To use a Quantum response, set `FB_BENCH_LISTING` to the absolute path of the JSON file before you run both versions.
Use a disposable folder with the filenames from `_listing()` in the workload suite. Keep server responses private because they can contain access tokens.

To compare APK sizes, build each revision with its build number and the same ARM64 target.

```bash
flutter build apk --release --target-platform android-arm64 --build-number=8 --no-pub
```

To reproduce the smaller build 8 APK, keep the matching debug symbols for crash reports.

```bash
flutter build apk --release --target-platform android-arm64 --build-number=8 --no-pub \
  --split-debug-info="$PWD/build/outputs/symbols-android-8"
```

## Check regressions

Run `flutter analyze` and `flutter test --exclude-tags integration`.
The tests check sorted list reuse, selection refresh, bounded reads, upload order, retry sessions, cancellation, and preview limits.
They also check that concurrent requests share one token renewal and that progress updates skip unnecessary list copies.

To check server behavior, use [the integration test instructions](../README.md#development-and-testing) with a disposable server.
The integration suite passes all 29 tests on both Quantum 1.4.0 and 2.0.2.
The tests cover search scope, interrupted uploads, conflict handling, and the byte ranges that video seeking requires.
