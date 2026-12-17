# Analytics Client Implementation Plan

> **For agentic workers:** Use executing-plans to implement this plan inline, task by task. Do not merge the version branch.

**Goal:** Deliver the consent-gated client foundation before deploying analytics services or integrating a new speech engine.

**Architecture:** AppDependencies injects an observable analytics service. A dedicated actor owns the persistent queue and upload lifecycle; a pure timeline produces duration segments without touching reader progress or speech engines.

**Tech Stack:** Swift 6, SwiftUI, Foundation, Security, XCTest.

## Task 1: Consent, event schema and bounded queue

Files: `PureVoice/Features/Analytics/AnalyticsModels.swift`, `AnalyticsClient.swift`, `AnalyticsIdentityStore.swift`; tests: `PureVoiceTests/AnalyticsTests.swift`.

- [x] Add tests for default disabled, no identity before consent, revoke clears queue, stable event IDs, limits and restart persistence.
- [x] Run the focused test build and observe missing-feature failure. Use `/tmp/LucidRead-v110-DerivedData` to avoid dependency-file parsing failures caused by the repository path's colon.
- [x] Implement typed event payloads; queue uses atomic writes, 2,000 events / 2 MiB / 7 days; distinct Keychain identity is lazy.
- [x] Re-run the focused tests. Ensure queued data cannot contain arbitrary business strings.

## Task 2: Timeline and transport

Files: `AnalyticsTimeline.swift`, `AnalyticsTransport.swift`; tests remain in `AnalyticsTests.swift`.

- [x] Add assertions for foreground / background, repeated screen state, pause, Shanghai midnight and monotonic elapsed time.
- [x] Implement timeline `update`, `checkpoint` and typed duration segments. Count listening only from actual speech playback state.
- [x] Implement cancellable uploads with stable IDs, per-event results and persisted exponential retry (30 seconds to 1 hour). Do not configure a production endpoint before deployment.
- [x] Test partial acknowledgement, retry backoff, stable IDs and withdrawal during a suspended request; terminal receipt statuses share the same removal path.

## Task 3: Accessible consent and privacy settings

Files: `AnalyticsService.swift`, `AnalyticsPrivacyView.swift`, `AppDependencies.swift`, `PureVoiceApp.swift`, `RootTabView.swift`, `SettingsView.swift`.

- [x] Persist unknown / granted / declined consent independently of reading preferences and reset defaults.
- [x] Implement modal consent screen with equal continue choices, policy links, title focus, explicit refusal and no interactive dismissal. Manual VoiceOver verification remains outstanding.
- [x] Add Privacy secondary page and opt-in setting. Turning on presents the explanation; turning off cancels uploads and clears local queued data.
- [x] Inject through AppDependencies. Defer launch presentations until consent is resolved and its cover has dismissed; refusal never gates paid or core access.

## Task 4: Navigation and actual listening integration

Files: `RootTabView.swift`, `LibraryView.swift`, `ReaderView.swift`, `SpeechSessionCoordinator.swift`.

- [x] Track selected tab and modal/navigation overlays with typed screen state, no book identity.
- [x] Observe actual playback through existing coordinator notification; keep all Readium factories and delegates unchanged.
- [x] Run a 30-second checkpoint task and save on lifecycle transitions. Use no background polling entitlement.
- [x] Build simulator and run AnalyticsTests plus the complete unit-test suite.

## Follow-on Plans

The service/backend/admin, feature-funnel events and offline TTS are separate subprojects in the approved execution design. They are not marked delivered by completion of this client plan. Until analytics deployment and legal disclosure are verified, the production endpoint remains unconfigured and no network analytics are sent.

## Progress

- Client foundation implemented. Simulator build passed; complete unit-test suite: 273 tests, zero failures, including 21 analytics tests.
- Static code review completed. Queue IO moved out of synchronous initialization; launch restoration deferred past consent dismissal.
- Periodic checkpoints are owned by the analytics service, not a root-view task; they continue while listening is actually playing and stop when consent is withdrawn or no foreground/playback work remains.
- Backend, administrator UI, feature funnel events and offline TTS are not implemented in this client milestone.
