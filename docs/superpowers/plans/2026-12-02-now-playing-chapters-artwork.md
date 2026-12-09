# Now Playing Artwork And Chapter Progress

**Goal:** Publish a cached local cover, book title and current chapter/percentage to iOS Now Playing, without fabricating audio duration or performing per-word parsing/image decoding.

**Architecture:** Reuse `PublicationChapterIndex` to resolve chapter identity/title. Single-resource chapters use Readium resource progression; anchored chapters use the prepared DOM text-block boundaries. Unknown/invalid progress is omitted. Listening models cache chapter snapshots by locator block. Remote metadata equality plus a three-second progress-only gate avoids frequent system writes; chapter/state/rate/artwork changes bypass the gate. Native artwork is thumbnail-decoded once per book identity, with a generated cover fallback and stale-result cancellation.

**UI:** Book title remains title. Chapter title and optional integer percent become artist/subtitle; author remains metadata. iOS controls final layout. No duration/elapsed-time keys or seeking UI are introduced.

- [x] Add chapter-boundary, metadata-throttle and artwork regression tests.
- [x] Implement shared chapter snapshot and listening-model metadata projection.
- [x] Implement bounded/cached artwork and system field mapping.
- [x] Run Debug tests and Release simulator validation; record evidence and pending physical lock-screen acceptance. No Connect upload is requested in this task.

## Callback Isolation

The first full regression exposed MediaPlayer requesting artwork on `*/accessQueue`. A closure created directly inside the MainActor adapter inherited isolation and triggered `_swift_task_checkIsolatedSwift`; two unrelated in-flight tests were reported as crashed because the shared app process terminated. The fix creates a nonisolated Sendable callback through `NowPlayingArtworkProvider`, retaining an immutable image snapshot. A detached background invocation regression and the final full suite passed. This constraint is independent of UI metadata publication, which remains on MainActor.

## Evidence

2026-12-02: final Debug suite on iPhone 17 Pro / iOS 26.5 passed 349 tests, skipped 2 opt-in diagnostics, failed 0. Result: `/tmp/lucidread-system-only-derived/Logs/Test/Test-PureVoice-2026.12.02_16-19-03-+0800.xcresult`. Release simulator build exited 0. Existing QoS and EPUB UTI warnings remain. No manual device lock-screen, sustained background playback or energy acceptance was performed. No Connect upload is included.
