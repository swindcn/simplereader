# Visible Page Speech And State Safety

## Findings

- User crash at 16:31:46 reports allocator SIGTRAP while comparing Readium `PublicationSpeechSynthesizer.State` against its mutable `state` property. This is not the previous artwork isolation assertion. The checked-in 3.8.0 orchestrator mutates state on generic tasks and AV callbacks while the adapter reads it on MainActor. The stack identifies an unsafe access path, but does not by itself prove where heap corruption first occurred.
- `EPUBNavigator.currentLocation` is a layout-progression locator. Readium TTS resolves progression by content element count; these coordinates are not interchangeable. Even `firstVisibleElementLocator()` starts at the whole block, which may span several pages.

## Implementation

- Resolve a fresh DOM text checkpoint only when Listen Here is pressed, with CSS and nearby text context. Keep Readium navigation and parsing unchanged. Reject stale async results after further browsing.
- Serialize the app's publication-playback orchestration on MainActor with cancellation generations and session-local iteration. Continue using Readium content/tokenizers and Apple system synthesis; do not fork dependencies, add a second parser, or reintroduce offline engines. The public Readium `TTSUtterance` has no accessible initializer in 3.8.0, so the serialized driver uses `NativeSystemSpeechEngine` around AVSpeechSynthesizer rather than constructing private SDK types or using unsafe casts. Factory/tokenizer/audio callback entry points stay explicitly nonisolated.
- Keep exact word checkpoint pause/resume, configured system voice/rate, background audio, shared bookmarks and existing purchase gate.
- Add navigation-position, token-trim and rapid start/stop/stale-callback regressions. Run full tests, Release build and sanitizer checks where supported. Do not claim the allocator's original corruption site is proven without sanitizer evidence. No Connect upload requested.

## Delivery Evidence

- Final Debug suite: 353 passed, 2 opt-in skipped, 0 failed on iPhone 17 Pro / iOS 26.5. Result: `/tmp/lucidread-system-only-derived/Logs/Test/Test-PureVoice-2026.12.02_17-16-48-+0800.xcresult`.
- Address Sanitizer: 5 selected tests passed, 0 skipped/failed, no reported sanitizer issues. Result: `/tmp/lucidread-system-only-asan-derived/Logs/Test/Test-PureVoice-2026.12.02_17-19-14-+0800.xcresult`. This verifies the exercised new paths, not the complete historical origin of the user's heap corruption.
- Release simulator build exited 0; product validator confirmed test environment/system speech only. Existing QoS and EPUB UTI warnings remain.
- Installed and launched the regular Debug product, not the sanitizer product, without uninstall/reset. No Connect upload or Git commit performed.
- User's current simulator preferences were read only to confirm paginated layout with no per-book layout override. Continuous scrolling still starts at its visible paragraph; no pixel-exact in-paragraph scrolling claim is made.
- Native audio queue preserves iOS 15 readiness behavior: wait for start before stopping an initializing utterance, and wait for finish/cancel before submitting the queued replacement. Old request and per-utterance callback generations cannot update a newer checkpoint.
- Manual original-book reproduction, physical VoiceOver, 30-minute background listening and energy acceptance remain pending.

## Subsequent Connect Upload

At the user's explicit request, test build `1.1.0 (2026120202)` was archived and uploaded on 2026-12-02 at 18:02 Asia/Shanghai. Archive validation confirmed test environment, system speech only and compatible framework minimum versions. Xcode returned `Upload succeeded` / `EXPORT SUCCEEDED`. Archive: `build/LucidRead-1.1.0-test-2026120202.xcarchive`. No later processing monitoring or review submission was performed.
