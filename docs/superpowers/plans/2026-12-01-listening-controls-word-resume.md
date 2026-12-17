# Listening Controls And Word Resume

## Delivered Scope

- Speaking rate: tortoise/hare SF Symbol buttons around the slider; 0.1 increments, existing 0.5-2.0 bounds, localized accessibility labels and limit disabling.
- Listening voice selection: four fixed tile slots per batch with a next-batch button, female pink/male blue palettes in light/dark appearance, scalable system figure glyphs and name initials. Whole tiles expose full names, gender and selected state to VoiceOver; activation announces the current voice in the app language. System default remains selectable. The plus button opens the existing Apple voice download guide, not an app-managed voice downloader. Settings retains its list picker and quality details.
- Resume: retain Apple's speech engine and Readium navigation, but bypass Readium's default sentence-replaying resume path.

## Resume Root Cause And Design

Readium `PublicationSpeechSynthesizer.pause()` cancels the active utterance; its `resume()` calls `play(utterance)` from that utterance's beginning. The AV engine also stops the canceled speech task. This is not native AVSpeechSynthesizer pause/continue.

`SpeechResumeContext` is a one-shot lock-protected checkpoint passed through a nonisolated tokenizer factory. On restart, the normal sentence tokenizer runs first; the word locator's before/highlight/after context uniquely identifies the current word. Earlier segments and the already-spoken prefix of the selected segment are removed. Original context and subsequent sentences remain, including across repeated pauses. Old tasks are canceled before arming a new checkpoint and canceled tokenizers cannot consume it. No engine factory/delegate MainActor isolation changes or dependency-source edits.

The AV callback reports a word before it is spoken, not an exact audio sample. Resume may repeat that current word to avoid dropping unfinished speech. Ambiguous/unmatched context falls back to unchanged content. Exact cross-process word restoration and every malformed EPUB are not claimed. Restart still uses the existing bounded large-HTML fast path; unsupported resources may require native reparsing.

## Verification

Full Debug suite: 323 passed, 1 opt-in local EPUB diagnostic skipped, 0 failed on iPhone 17 Pro / iOS 26.5. Result: `/tmp/lucidread-system-only-derived/Logs/Test/Test-PureVoice-2026.12.01_19-47-32-+0800.xcresult`.

New tests cover repeated words, Chinese, ambiguous-match fallback, repeated pause context, four-item paging/default retention, and real system-engine word-level pause/restart. Existing chapter, voice-change, interruption and persistence tests remain included. Native-engine integration verifies the resumed utterance text, not an audio waveform or physical-device listening experience. Manual VoiceOver, layout and background-audio acceptance remains with the user.
