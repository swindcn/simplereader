# Large TXT And EPUB Chapter Index Regression

## Root-Cause Evidence

The supplied local UTF-8 TXT is about 67 MB and contains about 13,000 chapter headings. TXT conversion produces a normal chapter-per-resource EPUB. The shared chapter-index change introduced all-remaining-entry duplicate searches and a full TOC filter for every reading-order resource on the main actor. The existing scrolling reference builder also flattened/searched the whole TOC per resource. These quadratic paths become substantial main-thread stalls for long TXT publications and large EPUBs.

The 1,200-resource regression test failed against the old implementation at 2.6667 seconds. This confirms the scaling regression, not the exact physical-device termination cause; no watchdog/jetsam crash report was supplied.

## Fix

- Reverse Set-based target deduplication preserving the final duplicate's title and distinct parent targets.
- Normalized resource groups and a path lookup shared by chapter preparation, current-position lookup, target locator construction and scrolling titles.
- Preserve exact paths, actual relative/full suffix relationships and fragments. Reject ambiguous aliases rather than choosing another folder's same-named file. Merge relative and canonical references through the reading-order map. Navigation exclusion checks for any matching body without excluding shared-body resources on ambiguous aliases.
- No TXT decoder/parser/build-format changes, book migration, source-file rewriting, new reader engine or additional supported format.

## Verification

- Updated 1,200-resource preparation: approximately 0.0220 seconds.
- 13,100-chapter synthetic fixture covers index setup, first/middle/last resolution and scrolling references within a bounded time.
- Real local TXT: 12,999 generated chapters, conversion 7.1408 seconds, publication opening 0.9805 seconds on iPhone 17 Pro / iOS 26.5 simulator. First/middle/last content extraction and reading-position round trip passed; scrolling reference preparation passed. User-provided contents were not committed, uploaded or included in test attachments. Only local timing/count diagnostics were exported.
- Full Debug unit suite: 332 passed, 1 opt-in real EPUB diagnostic skipped, 0 failures. Afterwards the existing real single-resource/91-anchor EPUB diagnostic was enabled and passed separately. Both diagnostic switches were removed and the temporary TXT inbox copy was deleted.
- Release simulator build and test-environment/system-speech-only product validation passed. Existing EPUB UTI/QoS runtime warnings are unchanged. Physical-device opening and crash acceptance remain pending; this fix has not been uploaded to Connect.
