# Piper Lab

Separate internal experiment. This project is not linked to PureVoice/LucidRead. Bundle ID: `com.simplevoice.piperlab`. No Supabase, purchases, analytics or production configuration.

## Build

```sh
cd prototypes/PiperLab
bash setup.sh
open PiperLab.xcodeproj
```

Select the `PiperLab` scheme and a device. Development team is prefilled for local signing; this is not authorized for Connect distribution. XcodeGen and Node are required for setup; dependencies are pinned in `project.yml` and Package.resolved. Model/token/lexicon hashes are checked by setup. Downloaded model assets and build products are ignored.

CLI builds use `bash build.sh -destination 'platform=iOS Simulator,id=<UDID>' test` or `bash build.sh -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`. The script places both DerivedData and SwiftPM checkouts outside the repository because the parent path contains a colon, which can break Swift dependency-file parsing. Do not place the SwiftPM clone cache back under this project path.

## Controls

- Voice: Kristin (female), John (male), LJSpeech (female). Only one model is retained in memory; changing voices unloads the old model before loading the new one. Stop playback before switching; the next run begins at the start of the selected passage.
- Long Reading: an original English story, `The Light at the River Station`, exactly 2,000 whitespace-separated words including its title. Full single pass, sentence-chunked without removing words. It ignores the timed stress-test duration. The complete text is visible below the controls and measurements.
- Long Reading now has 10 chapters (two original story paragraphs each, original title retained in chapter one). Chapter names are navigation metadata, not extra synthesized words. The chapter menu selects any chapter; the three icon buttons are previous chapter, next chapter, and next sentence, with accessibility labels/tooltips. Boundary buttons disable at the beginning/end. Next sentence crosses to the following chapter at a chapter boundary and stops at book end.
- During Piper playback, navigation stops the old player, clears queued audio, cancels/invalidate old synthesis, and automatically buffers/plays the new position. While idle/stopped, navigation only changes the selected position; Play begins there. Navigation is disabled during synthesis-only throughput tests. Text-corpus changes reset to chapter one/sentence one.
- Reading Now and next-sentence selection follow the player timeline, not synthesis lookahead. A short active-playback monitor updates only when the audible sentence changes; queued spans are bounded by the existing audio buffer. This is sentence-level, not microphone-verified word timing. An ONNX call already running still cannot be forcibly preempted; its late result is discarded before scheduling.
- Each navigation restart creates a separate JSON report with zero-based starting chapter/sentence, navigation action and per-chunk positions (schema version 2). The UI uses one-based chapter/sentence labels. Startup timing after seeking therefore remains visible and is not hidden in the earlier run's throughput average.
- Quality: four passages covering narration, dialogue, punctuation and written-out numbers. One pass; compare against Apple system English at 1x.
- Short Sentences: independent very short synthesis requests. No artificial text merging that could hide per-request overhead.
- Mixed Length: short/long alternation. Run 1, 5 or 30 minutes of production, followed by draining the remaining queue.
- Playback 1x/2x: synthesis is always at 1x; `AVAudioUnitTimePitch` applies playback speed. RTF always uses unaccelerated generated duration.
- Measure Synthesis: no playback or buffer throttling. This is a throughput stress test, not a battery proxy for normal reading.
- Unload Engine: next run records cold initialization. Normal consecutive runs reuse the model.
- Stop: immediately stops playback and invalidates the run. An already executing ONNX call can finish before its output is discarded; it is not guaranteed to be preemptible mid-sentence.
- Export: local JSON and the first chunk's 1x WAV. No report is automatically uploaded.

## Measurements and Limits

JSON includes every chunk's input length, inference+frontend time, unaccelerated audio duration, sampled memory footprint, queue estimate, environment, hardware, thermal state, aggregate/p50/p95/worst RTF and scheduling-underrun count. Cold load and WAV export are not counted in synthesis RTF. The first play measurement is time to `player.play()`, not a microphone measurement of acoustic onset. A scheduling underrun is an estimate based on the player timeline, not an objective audio glitch detector. Natural synthesized pauses must be judged by listening. Memory is sampled after chunks, not instrumented peak allocation.

Startup buffers 3 playable seconds. Producer throttles above 12 playable seconds, plus at most one chunk; long inputs can exceed this soft limit. There is no whole-book synthesis or unbounded audio cache. Calls are serialized off the main actor; one continuous engine queues all PCM buffers. Interruption/headphone removal stops the test and records a partial report; it does not silently resume and corrupt benchmark timing.

Simulator measurements run on the Mac CPU and are explicitly flagged. They are not evidence of iPhone performance. Physical-device tests must use Release builds without debugger, record device/battery/temperature context, and compare matched conditions.

## Decision Gate

1. Blind-listen to Quality against Apple enhanced/premium on a real iPhone. The selected system default comparison is not guaranteed to be a Premium voice.
2. Run Short Sentences and Mixed Length at 1x/2x for 30 minutes on an older and a midrange iPhone. Target p95 RTF <0.25 (1x generation) and no post-start scheduling underruns at 2x. Also listen for natural gaps and pronunciation errors.
3. Repeat locked-screen, headphones, incoming audio interruption and repeated stop/start. Battery and thermal evaluation requires Instruments/physical device; RTF is not a wattmeter.
4. New lexicon frontend must be tested with real names, abbreviations, numbers and out-of-vocabulary words. Empty audio fails explicitly, but nonempty audio does not prove every input word was pronounced.
5. Framework/model/frontend license review and actual memory/package measurements are required before any commercial integration. See Resources/Notices.md. No production voice baseline is changed by this experiment.
