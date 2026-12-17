# Bundled and Downloadable Offline Voices

> 已退役（2026-12-01）：用户最终决定移除 ONNX / Kokoro 及相关音色，仅使用 Apple 系统语音。本文仅保留历史，不是当前实施或构建指令。以 AGENTS.md 的系统语音唯一方案为准。

**Goal:** Bundle Kokoro shared resources and Bella/Adam/Emma/George, offer the remaining seven small voices as verified persistent downloads, and measure usage through consent-gated anonymous analytics.

**Architecture:** A local OfflineVoiceKit package owns the fixed catalog, resource validation, atomic installation, downloader, bounded CPU synthesis and audio playback. AppDependencies injects the voice controller. Readium remains responsible for text/chapters/shared locators; a nonisolated factory creates a hybrid system/offline TTSEngine. System remains default and the offline engine is release-gated until physical-device and license acceptance.

## Work

- [x] Test resource splitting against original voices.bin, generating four bundled records and seven independently checksummed downloads; no duplicate model files.
- [x] Test catalog, corrupted/missing assets, versioned persistent installation, bundled deletion protection, bounded downloads and cancellation; implement resource package.
- [x] Adapt native engine with one bounded fragment at a time, cancellation, actual-audio state and fragment-range progress; preserve existing system factory/delegate thread safety and chapter filtering.
- [x] Add accessible bilingual voice management and preview; pause book playback before preview, explicit selection, download/retry/delete and system fallback. Keep active voice safe from deletion.
- [x] Add strict client/server/database voice analytics enums, consent/revocation and duration split tests; add aggregate admin table without raw identifiers.
- [x] Build main App, run targeted and regression tests, validate actual single-record voice playback and download in simulator. Document no physical-device approval and no automatic production collection.

Validation: 290 main App tests passed on iPhone 17 Pro / iOS 26.5, including the opt-in live test download. OfflineVoiceKit has 9 passing tests. Physical-device acceptance remains a release gate; see the version delivery document.

## Analytics Contract

`voice_selected`, `voice_preview_result`, `voice_download_started`, `voice_download_result`, `voice_deleted`, `voice_playback_started`, `voice_usage_duration`. Only fixed voice IDs, UUID operation IDs, enumerated results/errors, app state and bounded seconds; no book text, titles, paths, download URLs, user-entered names or device speech identifiers. Voice duration is a breakdown of existing listening duration, not additional total time. No events before consent, and revoked sessions cannot enqueue late events.
