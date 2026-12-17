# Piper Local Reader Integration

## Main reader (1.2.1)

The main `PureVoice.xcodeproj` now links the pinned Sherpa/ORT static products and copies only the verified `.piper-local/PiperEnglish/` directory. Run `node tools/prepare-piper-local-development.mjs --reader` from the repository root before building on a new machine (Node, uv, curl and network for missing dependencies). Models and generated files stay outside Git. Regeneration validates the upstream files, dictionary, converted weights and all packaged resources. Do not point Xcode at the entire cache or the Lab directory.

For the test service, pass `LUCIDREAD_SERVICE_ENVIRONMENT=test` explicitly to Release archive. Validate with `node tools/validate-archive.mjs <archive> test piper-fp16`, followed by codesign verification. The default validator still enforces the historical system-only policy. Neither the local simulator markers nor the external weights environment variable belong in a device archive.

Fresh profiles and resets now prefer Kristin for English books in the main reader. The existing v1 preferences payload and per-book overrides take precedence, including a saved nil system default. Existing installs may need to select Kristin, John or LJSpeech manually. The two simulator-only variants below remain available for comparison; do not upload them.

## Bundled FP16 audition (2026-12-13)

For the separate **LucidRead FP16** simulator app, run from the repository root:

```sh
node tools/prepare-piper-local-development.mjs --simulator-only
uv run --python 3.12 tools/piper/compact_models.py
node tools/prepare-piper-local-development.mjs --simulator-only --bundle-fp16
xcodebuild -project PureVoice-PiperFP16.xcodeproj -scheme PureVoice -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' -derivedDataPath /tmp/LucidRead-FP16 \
  -only-testing:PureVoiceTests/PiperSpeechServiceTests test
node tools/validate-system-speech-app.mjs /tmp/LucidRead-FP16/Build/Products/Debug-iphonesimulator/PureVoice.app test piper-fp16-simulator
```

The last preparation command generates a separate simulator project from the same 1.2.1 reader sources. Use its Debug scheme to run. No environment variable or asset downloads are needed at launch. Bundle ID: `com.simplevoice.reader.piperfp16`. The normal system-only build and original local project below are separate. Never distribute either simulator variant.

The converter reads verified originals without modifying them and writes to `.piper-local/English-fp16/`. Only eligible large multidimensional float weights are stored as binary16; each is cast back to float for the original graph. This is lossy. Check `weights.json` for per-voice error, size and hashes. The packaging tool verifies pinned outputs, tokenizer, dictionary, model cards and notices. Investigate a hash mismatch before changing pins. Test attachments from `testVoiceAuditionSamples` are identical-text WAVs for comparing the two builds, not a guarantee of perceptual equivalence.

In bundled builds, Kristin is preferred for English. Existing stored voices (including a stored system default) take precedence. EPUB uses declared language; TXT uses a bounded local UTF-8 sample. Unsupported or unknown book languages use Apple's engine. There is no mid-sentence provider substitution.

## Prepare the original external-weight comparison

The first run needs network access for missing pinned resources. Model candidates in the ignored Lab directory are used only when their original or converted SHA matches the fixed upstream manifest. No legacy Lab lexicon is used. CMUdict, license, model cards, three models and their token maps are verified; generated resources remain outside the app in `.piper-local/English-v1/`. Run `node tools/piper/source-kit.mjs` separately for the local license review kit.

```sh
node tools/prepare-piper-local-development.mjs --simulator-only
```

The generated, ignored sibling `PureVoice-PiperLocal.xcodeproj` uses the same app source, a separate `com.simplevoice.reader.piperlocal` bundle, only the simulator platform, and exact Sherpa 2.0.4 / ONNX Runtime 1.28.2 resolved pins. Its Debug scheme supplies the external resource directory. Its copied Info.plist is marked local-development. Never archive/upload this project. Regenerate after changes to the formal project graph.

```sh
xcodebuild -project PureVoice-PiperLocal.xcodeproj -scheme PureVoice \
  -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -derivedDataPath /tmp/LucidRead-PiperLocal \
  -clonedSourcePackagesDirPath /tmp/LucidRead-PiperLocal-Packages \
  -only-testing:PureVoiceTests/PiperSpeechServiceTests test
```

Keep DerivedData and SwiftPM checkouts outside this colon-containing repository path. Run no builds concurrently against the same simulator. The local test suite includes real three-voice synthesis plus full four-book frontend coverage, English TXT normalization and native 2x playback with pause/resume. An optional third preparation argument selects another local model cache; it cannot override the fixed hashes. Run the generated Debug scheme to load external voices. Launching the icon alone without the scheme environment uses system voices.

## Behavior

- In this original comparison build, the default remains the Apple system service. Piper choices require the external directory.
- `ProviderRoutingSpeechService` is created by the existing session coordinator. Audio activation, interruptions, route changes, remote commands, reading progress and chapter navigation remain owned by existing code.
- `ReadiumPiperSentenceSource` uses the original Readium iterator/tokenizer and Locators, including the existing resume-context trimming and navigation-resource filtering. It does not create an index or persisted progress store.
- `PiperSpeechService` serially synthesizes ahead into one continuous AVAudioPlayerNode queue. Startup buffers three playable seconds or the remaining publication; the soft buffer limit is twelve playable seconds plus one sentence. Sentence-level state is published from the playback clock, never from inference lookahead. Pause keeps the existing node, PCM and sample position; rate changes use TimePitch without resynthesis. A restart/voice change invalidates the generation and late output.
- Switching provider/voice resumes at the original audible sentence Locator. This is intentionally sentence-level on process/session restart, not phoneme timing or a new durable audio position. In-process pause/resume keeps the sample position.
- A pinned CMUdict primary pronunciation table, our editorial names, number and abbreviation expansion, morphology, letter group rules and letter spelling produce IPA codepoints directly. The old Sherpa lexicon is not loaded. Unsupported scripts or invalid audio still stop explicitly; no system voice is silently substituted. Short French/Latin quotations in English metadata use approximate English readings. Canonical TXT uses the original book format to bypass synthetic zh-CN metadata and generated heading placeholders only for Piper. Actual non-Latin text is still rejected. Very long text uses bounded phrases without overwriting the original sentence Locator.

## Artifact Gate

The existing validator defaults to `system` and continues rejecting offline model/framework assets. The explicit `piper-local-simulator` capability additionally requires `DTPlatformName=iphonesimulator` and the local-development plist marker. It only permits named native runtime frameworks; models and both legacy and generated dictionary files are rejected even for local builds because resources are external.

```sh
node tools/validate-system-speech-app.mjs \
  /tmp/LucidRead-PiperLocal/Build/Products/Debug-iphonesimulator/PureVoice.app \
  test piper-local-simulator
```

## Remaining Gates

See [license evidence](V1.2.1-piper-license-audit.md). The obsolete lexicon is not part of this route. Device binary dependency reconciliation, actual distribution of notices and corresponding sources, regional review, human pronunciation checks, older/midrange iPhone locked-screen 30-60 minute 1x/2x playback, interruptions, VoiceOver, thermal load and battery acceptance remain outstanding.
