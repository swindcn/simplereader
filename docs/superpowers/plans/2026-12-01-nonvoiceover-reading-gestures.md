# Non-VoiceOver Reading Gestures

## Approved Scope

The user approved four actions on reading/listening pages with VoiceOver off: two-finger double tap toggles playback, two-finger left/right strokes select next/previous logical chapter, and a two-finger normal Z returns to the library using the existing progress-finalization flow. No speed gesture or library gesture is added.

## Integration

- `ReadingGestureControls.swift` installs UIKit recognizers on the owning view controller, scoped to the SwiftUI page marker. No window-global recognizer or transparent input-blocking overlay.
- Observe VoiceOver status and cancel/disable custom recognizers when it turns on; recheck status at touch delivery and action dispatch. System accessibility actions remain unchanged.
- Reject controls/text inputs and explicit exclusion markers around reader toolbars, listening controls and settings. Presented sheets are excluded; their dismissal must not strand recognizers in a disabled state.
- Preserve ordinary one-finger interaction. The stroke recognizer uses exactly two direct touches, bounded path length/sample count/duration, and rejects excessive relative finger movement. Classify only at completion so a Z cannot also select a chapter.
- A normal Z is accepted in either traversal direction, but not a mirrored Z. Existing chapter boundary toasts and haptics remain in use. Help text distinguishes non-VoiceOver actions from the existing VoiceOver illustrations in Chinese/English.

## Verification Scope

Unit coverage includes normal/reverse Z, mirrored Z rejection, horizontal direction, short/vertical/backtracking rejection, and VoiceOver/active-page gating. Full unit suite and simulator build are required. Real two-finger performance, sheet dismissal and VoiceOver switching still require physical-device manual verification; automated trajectory tests are not proof of those interactions.

Final Debug simulator verification: 318 passed, 1 opt-in local EPUB diagnostic skipped, 0 failed on iPhone 17 Pro / iOS 26.5. Result: `/tmp/lucidread-system-only-derived/Logs/Test/Test-PureVoice-2026.12.01_19-07-28-+0800.xcresult`. Product validation confirms test service environment and system-speech-only binaries. Existing EPUB UTI and QoS runtime warnings remain unchanged.
