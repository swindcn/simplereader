# Duration Buffer and Playback Intent

> 已退役（2026-12-01）：用户最终决定移除 ONNX / Kokoro 及相关音色，仅使用 Apple 系统语音。本文仅保留历史，不是当前实施或构建指令。以 AGENTS.md 的系统语音唯一方案为准。

## User-approved changes
Replace the previous two-fragment speculative limit with a duration-governed cache. Preserve the 240-character synthesis bound, one native model, Readium progress and navigation filtering. Restore playback after voice/rate changes only when playback was requested before the setting action. Evaluate short-sentence batching, but do not enable multi-sentence playback without reliable position mapping.

## Tasks
- [x] Test and fix voice-picker pause/resume intent, including cancel/dismiss, pre-paused sessions and explicit interruptions.
- [x] Isolate offline restart/chapter scheduling from canceled Readium instances; test next/previous chapters and rate changes with real offline audio.
- [x] Test a sequential speculative producer governed by measured audio seconds (target 12, startup 3, hard 30), memory (4 MiB) and at most 64 short fragments. Startup waits at most 4 seconds after the first fragment; book text/PCM stays local.
- [x] Feed bounded read-only lookahead before audio starts, without advancing locators. Cache misses prioritize current audio; cancel all old generation tasks on setting/chapter/session changes.
- [x] Measure cold/warm native synthesis, output duration and RTF; compare individual short sentences with a joined sample under 240 characters. Report simulator-only evidence, not phone predictions.
- [x] Run package and app tests plus simulator build; record outstanding true-device and UI gates. Do not upload Connect unless requested.

## Verification
- 2026-11-30 full Debug app unit suite: 319 passed, 1 opt-in network test skipped, 0 failed. Result: `/tmp/lucidread-v110-main-derived/Logs/Test/Test-PureVoice-2026.11.30_21-20-35-+0800.xcresult`.
- OfflineVoiceKit: 18 passed, 0 failed, including duration limits, memory cap, repeated sentences, cancellation and stale generation rejection.
- Explicit Debug simulator build passed in `/tmp/lucidread-v110-main-build-derived`; service environment remains test. No Connect upload.
- Timing and batching findings: `docs/version-planning/V1.1.0-speech-engine-evaluation.md`. Batching remains disabled without reliable per-sentence audio alignment.
- No manual VoiceOver/UI acceptance performed. True-device short-sentence continuity, repeated chapter controls, interruption recovery, 30-minute background playback, memory/thermal/energy acceptance remain required. Existing EPUB UTI and QoS runtime warnings remain outside this fix.
