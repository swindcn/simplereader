# Shared Logical Chapter Index

## Scope

Fix visual and speech chapter navigation together, without converting imported EPUBs or changing their bytes. `For the Term of His Natural Life` has one body resource and 91 nested TOC targets; resource-only navigation cannot represent its chapters.

## Implementation

- `OpenedPublication.chapterIndex` owns the common chapter candidates and locator resolution.
- Expand every TOC level, skip navigation entries and deduplicate identical targets. Preserve distinct parent targets, including prologues and volume introductions.
- Resolve multi-chapter resource anchors to structural CSS selectors and DOM order once during publication opening. Compare live reader/speech selectors against those boundaries. An anchor inside a heading belongs to its enclosing text block for progress matching.
- Both adjacent-chapter controls use the same index. Target locators contain fragments plus CSS, because the native HTML speech iterator does not use href fragments alone.
- Do not exclude an entire resource just because it contains a Contents anchor alongside body chapters.

## Bounds And Limitations

DOM indexing accepts UTF-8 resources up to 4 MiB each, at most 16 MiB per publication, 100,000 elements and depth 128. Only resources with multiple logical targets need this index. Structural selectors use dictionary lookup; legacy CSS resolution is cached up to 512 entries per resource. Unsupported/oversized resources retain native ID selectors; precise live chapter inference for such resources without a matching fragment remains limited. No import normalization is included.

## Verification

- Added a nested, same-resource TOC regression which failed against the previous implementation.
- Synthetic coverage includes forward/backward boundaries, exact target CSS and fragment, content-bearing parents, missing anchors, inline heading anchors and shared TOC/body resources.
- Local opt-in EPUB diagnostic checks every logical target and forward/backward mapping, then extracts content from the first six targets to verify speech starts in the selected section. It uses only the existing simulator book, not a committed copyrighted fixture.
- Existing system speech, persistence and reader tests remain part of the full unit suite. This does not replace physical-device VoiceOver or background-audio acceptance.
- Final Debug unit run: 314 passed, 0 failed, 0 skipped (including the opt-in local EPUB diagnostic), iPhone 17 Pro / iOS 26.5. Result: `/tmp/lucidread-system-only-derived/Logs/Test/Test-PureVoice-2026.12.01_17-51-59-+0800.xcresult`. The opt-in diagnostic switch was removed after execution. Existing EPUB UTI declaration and QoS runtime warnings remain outside this change.
- Release simulator build also succeeded. Debug and Release product validation confirms test service environment and system-speech-only binaries.
