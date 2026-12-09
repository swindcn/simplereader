# Large EPUB speech startup and navigation feedback

## Evidence
- User's local EPUB has one approximately 1.5 MB XHTML body; its 90+ TOC entries are fragments in the same resource.
- Readium's default HTML content parser eagerly builds selectors throughout the resource. Its selector construction repeatedly scans many sibling elements; first content extraction measured 45.7466 seconds in Debug simulator. The same local diagnostic after the fast path measured 0.1635 seconds; opening the publication itself was 0.1631 seconds. This is content readiness, not actual AV audio-onset latency or a true-device guarantee.
- Automatic `returnFromListening` incorrectly used `reportsFailure=true`, producing the manual chapter-error alert. Independent navigation tasks could also report old failures after the latest request changed.

## Implementation
- Use Readium's ContentService extension point, retaining PublicationSpeechSynthesizer, AVTTSEngine, shared locators and original EPUB bytes.
- For 256 KiB–4 MiB HTML resources, use the already-resolved SwiftSoup 2.13.6 DOM parser with linear structural selector construction instead of repeated sibling searches. Explicitly link the existing pinned dependency; no dependency/model upgrade.
- Preserve paragraph/heading order, language attributes, CSS restoration and fragment anchors. Readium's tokenizer builds sentence/word context within each paragraph; do not invent a cross-paragraph raw-text prefix from normalized text. At most 20,000 paragraphs / 100,000 visited nodes / depth 64; parsing runs in a cancellable detached task. No whole-book audio pre-generation or additional TTS engine.
- Conservative fallback to Readium's original parser for small/oversized resources, unknown length, unsupported structured markup, text outside supported blocks, inline language changes, inline/accessible images, invalid selectors or parsing failure. Do not silently discard unsupported text. Existing media-specific factory behavior remains fallback-owned.
- Return/follow synchronization is silent; manual chapter selection remains reportable. Async navigation failures are only reported when the request is still current.
- Manifest resource lookup strips an unmatched fragment; chapter navigation now copies the requested full HREF back onto the validated resource link, so same-document TOC anchors are not collapsed to the book start. A regression test verifies fragment and media type preservation.

## Verification
- Baseline regression: local startup diagnostic and automatic-return feedback assertions both failed before fixes. Fast-path parser tests failed to compile before implementation.
- Targeted tests: 16 passed, including real local EPUB diagnostic, 8,000 sibling paragraphs, legacy CSS, fragments, unsupported-content fallback and automatic return behavior.
- Evidence: `/tmp/lucidread-system-only-derived/Logs/Test/Test-PureVoice-2026.12.01_17-14-00-+0800.xcresult` (baseline) and `Test-PureVoice-2026.12.01_17-18-02-+0800.xcresult` (fast path). Timing attachment contains only durations, no book contents or identifiers, and is not uploaded to analytics.
- Final full Debug unit suite: 308 passed, 1 local opt-in diagnostic skipped, 0 failed. The diagnostic was separately executed successfully, including locator/paragraph restoration. Final result: `/tmp/lucidread-system-only-derived/Logs/Test/Test-PureVoice-2026.12.01_17-27-41-+0800.xcresult`.
- Explicit Debug/Release simulator builds passed; system-only product check passed and Release environment remains test. Existing EPUB UTI/QoS runtime warnings remain. No manual UI/VoiceOver or true-device first-audio/background acceptance claimed.
- Local diagnostic is opt-in via `com.lucidread.speech-diagnostics` suite `fileName`, resolving only a filename inside Documents/Inbox; disable it after execution. No user book is added to the app or repository. No Connect upload requested.
