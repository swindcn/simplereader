# Voice Picker and Gesture Illustration Refresh

> 已退役（2026-12-01）：用户最终决定移除 ONNX / Kokoro 及相关音色，仅使用 Apple 系统语音。本文仅保留历史，不是当前实施或构建指令。以 AGENTS.md 的系统语音唯一方案为准。

Approved: only Moira, Samantha, Tessa, Daniel, Fred and Rishi in the named system choices; keep the underlying automatic system-language fallback. Offline choices show names only and use one full-row accessibility button. Tapping a missing voice downloads, verifies and selects it; failure never replaces the prior selection. Settings and listening share one sheet. Preserve cancellation, consent-scoped analytics, shared progress and test environment defaults.

The user selected flat high-contrast Style A and requested a slightly longer middle finger. Generate the full matching gesture set, check finger counts and directions, and enlarge illustrations in help cards. Retain textual VoiceOver descriptions and standard system gestures.

- [x] Add regression tests for curated names/deduplication and download-before-selection/failure/cancellation.
- [x] Share the accessible picker between settings/listening and simplify offline rows.
- [x] Complete generated gesture illustrations and wire asset catalog resources.
- [x] Build, run targeted regressions, and update the simulator without uploading Connect.

Validation: full main App suite passed 296 tests with one opt-in live-network test skipped. After the final cancellation adjustment, listening regressions passed 56 tests with the same one skipped test. All seven generated bitmaps load from the compiled asset catalog. Actual device VoiceOver interaction remains to be manually verified; simulator inspection did not constitute a full VoiceOver gesture test.

Only named choices are filtered. The underlying system speech engine retains automatic language fallback so Chinese books do not lose their original system-language reading capability. Installed alternate variants of one allowed name are deduplicated by quality. The default automatic choice is shown only when no named curated voices are available for the current book.

Downloaded voice deletion remains available through the long-press menu and VoiceOver custom action, without adding inline size/status/preview controls. A pending row shows progress; dismissing the sheet cancels its selection download. No App Store Connect upload or Git push was performed for this refresh.
