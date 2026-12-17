# Validation · 2026-12-12

## Ten Chapters / Sentence Navigation Update

- Long Reading is divided into 10 chapters at original paragraph boundaries, preserving all 2,000 words and sentence order. Added chapter menu, previous/next chapter and next sentence. First/last chapter and final-sentence boundaries disable the corresponding commands.
- Navigation while playing invalidates the previous generation, cancels its task, stops/clears PCM playback, then continues from the selected sentence/chapter using the existing warm model. Idle navigation selects without auto-playing. Old non-preemptible ONNX results and old completion callbacks are rejected by run token.
- Reading Now/position and next-sentence targets use the player timeline rather than synthesis lookahead. Active playback samples timeline every 50 ms and publishes only position/text changes; this is sentence-level estimated playback timing, not acoustic/word alignment. Per-chunk and initial positions/navigation action are included in report schema 2.
- 17 tests passed `/tmp/PiperLab-Chapters-Final.xcresult`, including chapter/word preservation, exact sentence targets, cross-chapter/end boundaries, audible vs prefetched next-sentence selection, rapid chapter reversal and late-output rejection. Full passage synthesis and three-voice regression also passed. Existing QoS warnings remain; no claim they are solved.
- Final Release device compile and simulator build passed; updated independent Demo installed/opened in DeviceHub. Physical-device navigation latency, audible leftovers/gaps and longer-session behavior still require listening; simulator functional tests are not an iPhone performance conclusion. LucidRead and backend unchanged.

## Three Voices / Long Reading Update

- Added original 2,000-word English passage (title included), with sentence-tokenization word preservation test. Long Reading runs a single full pass, not a timed one-minute excerpt; full text and chunk progress are available in the UI.
- Added John medium (male, 63,152,970 model bytes) and LJSpeech high (female, 114,199,139 bytes), alongside Kristin. SHA values and model-card references are in voice-manifest.json. Setup verifies all model/token/lexicon files. One model instance is retained; switching voices resets the previous engine before loading the next.
- 12 tests passed in `/tmp/PiperLab-Three-Voices-Long.xcresult`, including full 2,000-word passage synthesis, all three voices, switch-back, and segmentation without word loss. A final immediate-stop guard and UI status assertion were added; both playback tests passed again in `/tmp/PiperLab-Three-Voices-Stop-Final.xcresult`. The existing simulator QoS warning remains; not claimed fixed.
- Final Release device compile and simulator build passed; updated demo installed/opened in DeviceHub. Current unsigned, uncompressed device app is 289,521,777 file bytes. This larger three-model experiment is not an App Store download-size estimate and is not included in LucidRead.
- The single-voice measurements below are historical. Full audio-quality listening and physical-device performance/energy/lock-screen acceptance for the new voices remain pending.

## Completed

- Independent project and bundle (`com.simplevoice.piperlab`), no imports/dependencies from PureVoice and no backend endpoints.
- sherpa-onnx 2.0.4 / ONNX Runtime 1.28.2 pinned. Kristin medium model, token and lexicon SHA-256 checked. Model archive's unused eSpeak data is not extracted into the app.
- 9 tests pass in `/tmp/PiperLab-Final-Tests.xcresult`: generated short/long speech, 2x queue completion, immediate-stop invalidation, source/playable duration, percentiles, serialization, corpus coverage, and player-clock starvation correction.
- Release iOS device compile and Release simulator build passed. Device build is unsigned, not an archive/upload. Device `.app` is 112,107,510 uncompressed file bytes; model 63,531,507 bytes, lexicon 6,305,773 bytes. Not App Store compressed/thinned download size.
- Simulator test playback of 8 independently synthesized short chunks finished at 2x without scheduling underruns. This is a Mac-hosted functional check, not iPhone performance or perceptual audio-quality acceptance.
- Separate Release simulator smoke run completed 12 short chunks at 2x, scheduling underruns 0, p50 RTF 0.0390, p95 RTF 0.0477, start-to-player.play 1.17 s, peak *sampled* footprint 158.55 MiB. These numbers describe the Mac-hosted simulator only. Report remains in the demo's Documents folder (`report-6933ACE2-0B57-4FAA-8CA9-CC409874C91A.json`).
- Release demo installed and opened in DeviceHub's iPhone 17 Pro / iOS 26.5. A launch-only normal text-size argument is used for the demo because prior simulator tests left a very large system accessibility size; no global simulator setting or LucidRead setting was changed.

## Known Limitations / Remaining Acceptance

- Real-device quality vs enhanced/premium Apple voice, 30-minute short/mixed 2x playback, screen lock, energy and thermals are not accepted yet.
- One QoS priority-inversion runtime warning occurred during the playback test. No crash/failure; its root cause is not yet established. Profile audio setup and playback on the physical device before product integration.
- Standard XCTest linker warning: test framework built for iOS 17 while demo deployment target is iOS 16. Device app build is separate from XCTest linkage.
- Lexicon frontend word coverage and normalization may differ from older eSpeak-backed Piper. Nonempty generated audio does not establish every word was pronounced correctly. Numbers in the built-in corpus are spelled out; arbitrary digits/abbreviations have not been accepted.
- Reported underruns are player scheduling estimates, not acoustic gap detection. Startup timing ends at `player.play()`, not speaker output; sampled footprint is not allocation peak. No battery-consumption conclusion is made.
- Model card describes public-domain training recordings. Complete model/frontend/dependency commercial redistribution review remains open. No Connect/TestFlight upload is authorized or performed for this demo.

## Build Issues Resolved

- SwiftPM dependency files failed when checkouts were placed under the parent directory containing `:`. `build.sh` now uses external ASCII-only DerivedData/checkouts. An intermediate moved-cache absolute-path mismatch was corrected in local cache metadata, not upstream source or production settings.
- Initial integration test correctly failed because the XcodeGen resource specification did not copy Voice. Switched to an explicit folder resource build phase; real model synthesis tests then passed. No synthetic audio stub was substituted.
