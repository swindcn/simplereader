# English Offline Speech Prototype

> 已退役（2026-12-01）：用户最终决定移除 ONNX / Kokoro 及相关音色，仅使用 Apple 系统语音。本文仅保留历史，不是当前实施或构建指令。以 AGENTS.md 的系统语音唯一方案为准。

> Execute inline using the executing-plans workflow. The approved V1.1.0 design requires a device prototype gate before modifying production playback.

**Goal:** Deliver an independently buildable iOS Kokoro CPU speech lab, without changing LucidRead's stable Readium speech pipeline.

**Architecture:** An isolated XcodeGen application injects a serial synthesis actor and bounded text policy. Model preparation runs on the developer machine with pinned SHA-256 checks. The lab plays one bounded fragment at a time and records synthesis and actual playback separately; no book text is uploaded.

**Tech Stack:** Swift 6, SwiftUI, AVFoundation, sherpa-onnx 2.0.3, Kokoro English v0.19.

## Tasks

- [x] Add pure Swift tests for bounded Unicode text splitting, rate validation, speaker whitelist and benchmark calculations; observe failure before implementing.
- [x] Add core policy and metrics; run `swift test` from an ASCII-path copy because the repository path contains a colon.
- [x] Add pinned model-preparation script and tests for hashes, download allowlist and archive traversal. Download only model, tokens, voices, license and English lexicon; omit espeak data.
- [x] Add separate XcodeGen app, CPU synthesis actor, cancellable serial playback, pause/resume, background mode, remote controls, accessible native controls and report export.
- [x] Resolve fixed dependency, build lab for simulator, and build existing PureVoice scheme without changing its project or dependencies.
- [x] Record actual results and the device-only acceptance checklist. Do not claim device performance, power, lock-screen continuity or redistribution-license clearance without evidence.

## Acceptance Gate

Formal Readium integration, downloadable end-user resource management and default voice changes are deferred until the lab demonstrates fast-enough synthesis on the target physical device and all resource/dependency distribution licenses are reviewed. Existing system voices remain the default and fallback. The lab is not an App Store submission target.
