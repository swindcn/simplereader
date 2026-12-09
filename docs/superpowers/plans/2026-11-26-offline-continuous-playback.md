# Offline Continuous Playback Implementation Plan

> 已退役（2026-12-01）：用户最终决定移除 ONNX / Kokoro 及相关音色，仅使用 Apple 系统语音。本文仅保留历史，不是当前实施或构建指令。以 AGENTS.md 的系统语音唯一方案为准。

**Goal:** Overlap bounded offline synthesis with playback, including paragraph and chapter boundaries, without changing system speech or advancing saved progress during prefetch.

**Architecture:** Keep Readium as the sole playback/locator authority. A separate read-only Readium content iterator discovers at most two future 240-character chunks. Exact text, voice and rate keys identify speculative audio; cancellation invalidates an entire generation. Replace per-fragment CAF files with one AVAudioEngine/AVAudioPlayerNode per engine.

**Tech Stack:** Swift Concurrency, Readium Content/TTSEngine, AVFoundation, XCTest.

## Tasks
- [x] Add deterministic tests for bounded reuse, parameter isolation and cancellation of speculative audio; run red, then implement a generic two-entry buffer in OfflineVoiceKit.
- [x] Replace OfflineAudioPlayer file/polling implementation with PCM scheduling and dataPlayedBack completion; retain explicit cancellation and nonisolated audio callbacks.
- [x] Add read-only bounded publication lookahead using Readium's default sentence tokenizer and existing navigation filter. No independent progress writes, no dependency checkout edits.
- [x] Connect shared buffer to the hybrid engine only. Start lookahead on actual audio range, cancel on pause/stop/start/voice/rate changes, preserve system branch.
- [x] Run package tests, focused speech/navigation/analytics tests, full application tests and Debug simulator build from ASCII checkout. Record actual counts and outstanding real-device gates.

## Acceptance Gates
- Prefetch never changes ReadingPosition or publishes actual playback.
- Cache holds no more than two speculative chunks; each chunk is at most 240 characters. One model instance remains shared.
- Text/voice/rate mismatch never consumes another request's audio; canceled generations cannot return audio even when native work finishes late.
- TOC/navigation resources are excluded across chapter boundaries.
- Loading is shown only for an actual cache miss, not unconditionally at every Readium utterance boundary.
- Lock-screen controls, interruptions, VoiceOver, system speech, and accurate progress remain mandatory regressions.
- Simulator results do not replace 30-minute real-device locked-screen tests, lower-end-device RTF, thermal/memory/battery measurements.

## Verification Results

- OfflineVoiceKit: 14 tests passed, including five new lookahead tests. Observed red for absent buffer/provider and a concrete failing demand-miss assertion before fixing priority cancellation.
- Main application unit suite: 303 passed, 1 opt-in live-network test skipped, 0 failed (`Test-PureVoice-2026.11.26_23-00-20-+0800.xcresult`).
- Final focused speech suite after adding real continuous playback: 61 passed, 1 live-network test skipped, 0 failed (`Test-PureVoice-2026.11.26_23-01-07-+0800.xcresult`). This adds one new test beyond the full unit count above.
- Real generated EPUB fixture validates read-only lookahead across reading-order resources; fake fixture validates skipping TOC and the 16-element exploration cap.
- Real bundled Bella synthesis/playback fixture: six correctly ordered utterances across two chapters; two buffering notifications. Observation is not a measured silence-duration benchmark or real-device background acceptance.
- Full scheme including UI tests: 310 passed, 1 skipped, 7 failed (`Test-PureVoice-2026.11.26_22-56-25-+0800.xcresult`). Failures include stale Web Transfer title, sentence-control/old voice sheet assertions, settings navigation and a large-text layout assertion. Unrelated UI was not changed to mask these failures. Full UI acceptance remains open.
- Final explicit Debug simulator build: exit 0; `git diff --check`: clean. Test logs retain EPUB UTI and QoS priority-inversion warnings for separate investigation.
- No Git commit, main merge, backend deployment, or App Store Connect upload performed for this change.
