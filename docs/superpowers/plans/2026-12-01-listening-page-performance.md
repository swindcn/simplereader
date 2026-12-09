# Listening Page Performance And Stable Voice Pages

## Report And Findings

The user clarified that scrolling the entire listening page was sluggish, not just changing a voice. Source inspection found full-screen publication for every word, native system-voice enumeration through a computed property on each render, repeated cover file loading, identical lock-screen writes on each word, and gesture installation checks during layout. These are hot-path costs; no physical-device frame-rate claim is made.

Voice selection also automatically followed selected-identifier changes to a page, while slot-index identities reused the same buttons for different voices across pages. Both have been removed from the interaction path.

## Changes

- Keep exact per-word state, locator, persistence and reader-follow callbacks; notify the listening view only when the sentence, paragraph target or playback stage changes. Pause/loading/failure and preference updates remain immediate.
- Cache native voice enumeration in the speech service. Explicit refresh on picker appearance/foreground and voice preference changes preserves discovery of newly installed voices.
- Cache the displayed cover by URL and remove layout-driven gesture installation; only change recognizer enabled flags when necessary.
- Deduplicate identical remote-control flags and Now Playing metadata without suppressing word progress or playback/analytics callbacks.
- Use stable voice IDs and a page-state value that initializes from the selection only once. Selection and catalog refresh retain the browsed page; catalog shrinking only clamps its valid range. Four tile slots and explicit next-page behavior remain unchanged.

## Regression Evidence

Tests assert that 100 word-position events produce one listening-screen invalidation while retaining the last word in both state and locator; 100 voice-list reads enumerate once until explicit refresh; 100 identical remote updates write five control flags and one metadata payload, with pause still updating immediately. Paging tests cover stale and current Moira/Fred selection values on both pages. Existing system voice, word-resume, interruption and persistence tests remain included.

Simulator verification is not physical-device scrolling/VoiceOver acceptance. The previously uploaded `1.1.0 (2026120101)` archive is unchanged; these fixes require a future build/upload request.

Final verification: Debug full unit suite 327 passed, 1 opt-in local EPUB diagnostic skipped, 0 failed; Release simulator build passed on iPhone 17 Pro / iOS 26.5. Existing QoS/EPUB UTI warnings remain. Product validation confirms test service environment and system-speech-only binaries. No new App Store Connect upload was performed.
