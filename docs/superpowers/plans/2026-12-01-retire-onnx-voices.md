# Retire ONNX voices

The user explicitly supersedes all earlier decisions to bundle Kokoro/ONNX. Keep only Apple system speech. Do not remove books, progress, subscriptions, analytics consent, language/appearance settings or historical server data.

- [x] Test migration of global/book offline voice preferences to system default and scoped cleanup of downloaded voices.
- [x] Remove hybrid synthesis, offline selection/download/preview, model resources and native package dependencies. Preserve shared system voice picker, Apple quality labels/guide, playback intent and nonisolated AV delegate/factory.
- [x] Remove obsolete offline tests, prototype and resource preparation scripts. Keep historical delivery/benchmark documents clearly retired; retain backward-compatible analytics decoding/server contracts for older clients.
- [x] Build and test system-only client, inspect final product for no models/native ONNX frameworks or package linkage, verify test environment and update AGENTS.
- [x] No Connect upload or production/backend changes unless explicitly requested.

## Verification

- Full Debug app unit suite: 304 passed, 0 skipped, 0 failed. Result: `/tmp/lucidread-system-only-derived/Logs/Test/Test-PureVoice-2026.12.01_16-53-03-+0800.xcresult`.
- New migration tests cover persisted global/per-book selection, unchanged system identifiers/rate/font, idempotent scoped downloaded/temporary voice cleanup and preservation of books/unrelated temporary files. New system-only controls test covers chapters, voice picker continuation and rate without introducing pauses. Existing thread-boundary, interruption and progress tests remain.
- Explicit Debug and Release simulator builds passed from new source/derived directories, without copying retired Packages/resources. Node product validation passed for both; both remain test. Release `nm`/demangled-symbol inspection found no Sherpa/ONNX/Kokoro/OfflineVoiceKit symbols. Product-validator unit test passed.
- Installed and launched Debug on the existing iPhone 17 Pro / iOS 26.5 simulator without uninstalling or resetting its data. Did not manually test UI/VoiceOver or claim true-device/background acceptance.
- Experimental directories moved to `/Users/swindcn/.Trash/LucidRead-retired-offline-20261201`; historical built archives and backend resources/data untouched. Historical plans/delivery notes marked retired.
- Existing EPUB UTI and QoS runtime warnings remain. App Store download size and energy have not been measured. Simulator disk usage is not App Store compressed size.
