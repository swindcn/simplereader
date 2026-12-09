# Listening Speed Rotor Implementation Plan

**Goal:** Add the approved VoiceOver Listening Speed rotor to reader/listening screens, without changing VoiceOver's own speech rate or vertical scrolling.

**Architecture:** A scoped UIKit custom rotor bridge in `ReadingGestureControls.swift` preserves existing host rotors and returns the current accessibility focus. Previous/up increases by 0.1; next/down decreases by 0.1. Both screens route to the current listening model, retaining the existing rate clamp, persistence and playback intent. No touch recognizers or global window overrides are added.

**Tech Stack:** SwiftUI, UIKit accessibility, existing system speech session.

- [x] Add a failing help-contract assertion for the new localized rotor entry.
- [x] Implement host-scoped rotor registration/removal, direction routing and disabled/modal guards; test current-target preservation and coexistence with other rotors.
- [x] Add localized listening-model adjustment feedback and tests for bounds, persistence and playback state.
- [x] Attach to reader while its book owns the listening session, and to listening view; update help and AGENTS baseline.
- [x] Run targeted unit tests and simulator build. Physical VoiceOver rotor discovery and gesture acceptance remain a manual-device gate; do not upload Connect or claim that manual acceptance passed.

## Limits

The UIKit rotor API is a context-sensitive next/previous target search. This bridge retains the current focus while applying one speed step per request. Actual VoiceOver behavior must be checked on device, including rapid repeated swipes and modal dismissal. If iOS does not expose this consistently, retain adjustable controls rather than introducing conflicting raw gestures.

## Verification

2026-12-02: the new help assertion failed before implementation. Final Debug unit suite: 340 passed, 2 opt-in diagnostics skipped, 0 failed on iPhone 17 Pro / iOS 26.5. Product validation confirmed test environment and system speech only. Existing QoS and EPUB UTI runtime warnings remain. No manual VoiceOver acceptance, simulator installation, Git commit or Connect upload was performed for this change.

API references: [custom rotor search](https://developer.apple.com/documentation/uikit/uiaccessibilitycustomrotor/itemsearchblock), [rotor target result](https://developer.apple.com/documentation/uikit/uiaccessibilitycustomrotoritemresult).

## Connect Delivery

At the user's subsequent request, test-environment build `1.1.0 (2026120201)` was archived, validated and uploaded on 2026-12-02 at 14:51 Asia/Shanghai. Xcode returned `Upload succeeded` and `EXPORT SUCCEEDED`. Archive: `build/LucidRead-1.1.0-test-2026120201.xcarchive`. No later processing monitoring or review submission was performed; physical VoiceOver acceptance remains pending.
