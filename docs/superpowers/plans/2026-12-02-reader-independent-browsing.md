# Independent Reading While Listening

## Behavior

Manual page turns, drags, TOC selection and chapter commands suspend speech-follow navigation without pausing the audio. New speech locations continue updating a transient checkpoint, not the browsed view. The overlay exposes Original Position / Listen Here actions using the supplied template SVG assets, with Chinese/English and full VoiceOver labels.

Original Position resumes following the latest speech word. Listen Here restarts the same session from the visible locator, preserving voice/rate and the existing purchase gate without opening the listening screen. Ending audio clears follow ownership without moving the browsed page.

## State And Persistence

`ReaderViewModel.currentLocator` may temporarily represent visual browsing; `latestListeningLocator` represents the live audio checkpoint. These are not two persisted bookmarks. While audio owns the book, reader navigation callbacks do not write `ReadingPosition`; the speech session remains the persistence owner. Existing pending reader saves are canceled when speech ownership attaches.

Readium scroll-pan and user-link callbacks suspend follow before another speech-driven go request. Old navigation tasks are canceled, and programmatic navigation does not imply a manual detachment. TOC/chapter commands suspend follow explicitly. A paused/current session can be restarted through `restartFromPage`, rather than the old same-book toggle path that ignores new starting locators.

For continuous scrolling, visible paragraph geometry and XML-derived structural CSS replace chapter-onAppear progress. Preloaded neighboring chapters must never become the selected page. Paragraph content is lazy; follow highlighting preserves fixed padding. Continuous restart begins at the first partially visible paragraph, not a guessed audio sample or pixel-exact word within that paragraph.

## UI And Verification

Controls overlay the reader above the existing mini player without changing text viewport height. They remain outside hidden reading-content accessibility and exclude custom non-VoiceOver gestures. Both provided SVGs are compiled template assets, not newly drawn approximations.

Unit coverage includes detached browsing under later speech updates, latest-position return, no competing reader progress writes, listening dismissal/restart behavior, same-session restart without presenting the listening screen, paragraph-to-Readium content targeting, SVG availability and localized labels. Physical-device page gestures, scroll geometry and VoiceOver acceptance remain with the user. No App Store Connect upload is part of this change.

Verification on 2026-12-02: Debug unit suite passed 337 tests with 2 opt-in diagnostics skipped and 0 failures on iPhone 17 Pro / iOS 26.5. Release simulator build exited successfully. Product validation confirmed `environment: test` and `systemSpeechOnly: true`; `git diff --check` passed. Existing EPUB UTI declaration and QoS runtime warnings remain outside this change.
