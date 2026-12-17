# Offline Speech Stabilization

> 已退役（2026-12-01）：用户最终决定移除 ONNX / Kokoro 及相关音色，仅使用 Apple 系统语音。本文仅保留历史，不是当前实施或构建指令。以 AGENTS.md 的系统语音唯一方案为准。

## Scope
Keep system speech as the stable default and label Kokoro as experimental. Do not migrate an existing voice preference, change the six-name system whitelist, enlarge the two-fragment cache, add a paid SDK, or send book text to a cloud service.

## Implementation
- [x] Attempt repeated stop/start chapter changes while native synthesis/playback is active; record failure evidence before changing lifecycle handling.
- [x] Separate expected cancellation from missing/corrupt resources and synthesis/audio failures. Ignore stale session failures and state callbacks; retain genuine failure reporting.
- [x] Add a permanent System Default row and localized experimental section title; preserve whole-row VoiceOver and existing voice selections.
- [x] Run speech, progress, interruption, localization and package tests plus simulator build. Document real-device acceptance still outstanding.
- [x] Record a focused commercial-offline evaluation: identical English short/long sentence corpus, chapter navigation, startup, RTF, memory/thermal/battery, VoiceOver/background, licensing and offline activation. No integration or purchase during this change.

## Evidence and Limits

- Pre-fix rapid chapter restart test passed on the simulator. The user's real-device error was NOT reproduced; lifecycle guards are defensive hardening, not proof of the complete root cause.
- Classification/localization tests were red before implementation. Expected CancellationError, URLError.cancelled and VoiceResourceError.cancelled are silent; missing/checksum are resource failures; inference/audio/unavailable and unknown voice are playback failures.
- Hybrid engine errors carry the request token; stale errors cannot invalidate a newer chapter. Delayed state callbacks are checked against current Readium state. A natural paused callback must not invalidate the error token before a genuine failure is delivered.
- Local OSLog category `SpeechPlayback` records only bounded stage/category labels, never text, names, file paths or raw errors. No analytics contract or consent behavior changed.
- Full main unit suite: 308 passed, 1 opt-in live-network test skipped, 0 failed (`Test-PureVoice-2026.11.30_20-32-50-+0800.xcresult`). Includes real synthesis, six rapid restarts, progress and interruption tests.
- Additional real missing-resource delivery test: 1 passed (`Test-PureVoice-2026.11.30_20-34-22-+0800.xcresult`); confirms resource errors are not universally suppressed.
- OfflineVoiceKit: 14 passed. Explicit Debug simulator build passed; diff check clean. Existing UTI/QoS/test-source warnings remain. No full UI regression rerun; previous seven UI failures remain open.
- Commercial evaluation and source links are in `docs/version-planning/V1.1.0-speech-engine-evaluation.md`. No commercial SDK trial, integration, purchase or cloud synthesis occurred.
- Short-sentence stalls remain unresolved. No buffer size/model/engine substitution was made. Real-device chapter failures and 30-minute locked-screen, thermal and battery acceptance remain required.
- This change has not been committed, merged to main or uploaded to App Store Connect; build number remains the last submitted 2026112701 until a new upload is requested.
