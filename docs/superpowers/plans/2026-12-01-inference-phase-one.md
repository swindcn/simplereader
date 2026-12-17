# Offline inference phase one

> 已退役（2026-12-01）：用户最终决定移除 ONNX / Kokoro 及相关音色，仅使用 Apple 系统语音。本文仅保留历史，不是当前实施或构建指令。以 AGENTS.md 的系统语音唯一方案为准。

User approved CPU thread tuning and XNNPACK evaluation, not a new model, quantization, GPU/Core ML or a production default change.

- [x] Confirm current bundled model and native versions; keep CPU 2 as baseline.
- [x] Add bounded experiment construction for Debug or the explicit `LUCIDREAD_INFERENCE_BENCHMARK` compilation condition: CPU 1/2/3/4; XNNPACK with ORT fallback threads 1/2/3/4 and thread-pool spinning disabled. XNNPACK's own internal pool remains at the bundled wrapper's default; do not claim these are XNNPACK pool sizes. Normal Release construction remains CPU 2. The separate condition allows optimized device experiments without defining DEBUG or changing normal Connect builds.
- [x] Run native synthesis comparison: cold initialization, three warm long samples, separate short sentences, repeated baseline to expose run-order drift. Two opt-in runs passed; the expanded run exposes 12.6% baseline drift and does not establish a stable winner.
- [x] Verify actual XNNPACK graph execution with a separate untimed ORT trace; never count silent CPU fallback as acceleration. Observed 148 XNNPACK and 2,363 CPU provider events, not a compute-time ratio.
- [x] Run unit tests and Debug/Release simulator builds, record results and any remaining device gate.
- [x] Do not adopt a new default on simulator results alone. Default remains CPU 2; true-device Release latency, 30-minute background playback, VoiceOver interruption and energy/thermal acceptance are still required.

The benchmark is opt-in via `com.lucidread.inference-benchmark` suite `enabled`; no real books, identifiers or measurements are uploaded. Profile tracing is excluded from timed runs. No multiple retained model instances, no extra model downloads, no UI/StoreKit/backend contract changes.

## Verification and decision

- Full Debug app unit suite: 319 passed, 2 opt-in tests skipped, 0 failed. Result: `/tmp/lucidread-v110-main-derived/Logs/Test/Test-PureVoice-2026.12.01_14-13-52-+0800.xcresult`.
- OfflineVoiceKit: 19 passed, 0 failed. The bounded configuration test first failed before implementation.
- Both opt-in benchmark runs: 1 passed each, no skip/failure. Latest raw attachment: `Phase one inference benchmark` in `Test-PureVoice-2026.12.01_14-08-27-+0800.xcresult`.
- Normal Debug and Release simulator builds passed. Both Info.plists remain test. Normal Release symbol inspection found no benchmark factory/initializer; benchmark opt-in has been disabled again. Final benchmark metadata/opt-in update recompiled with a targeted expected-skip test.
- CPU 4 measured 3.18 seconds per 10 seconds audio in round one, 4.58 in round two; expanded XNNPACK best was 4.12. Round-two CPU 2 baseline drift was 12.6%, so these do not justify a production default change or any energy claim. Full table in `docs/version-planning/V1.1.0-speech-engine-evaluation.md`.
- No physical iPhone is connected. Device Release timing, sound quality, interruption/VoiceOver, 30-minute background and energy gates remain unverified. No Connect upload, merge or commit.
