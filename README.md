# Errand Pulse

[![CI](https://github.com/1446525/errand-pulse/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/1446525/errand-pulse/actions/workflows/ci.yml)

Errand Pulse is a shared household errand board for iPhone. The current errand and the next two errands appear as a Live Activity on the Lock Screen and in the Dynamic Island, with buttons to **Claim**, **On my way**, **Done**, and **Snooze** an errand.

> **Status: Milestone 1 scaffold.** This repository currently contains the XcodeGen project, app and widget shells, a smoke test, CI, and README. The data layer, errand UI, Live Activity, App Intents, and push server arrive in later milestones (see [Roadmap](#roadmap)).

## Requirements

- macOS with Xcode 15.0 or later (iOS 17 SDK).
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.38 or later: `brew install xcodegen`.
- Optional: SwiftLint for local linting (`brew install swiftlint`).
- For a signed device build with CloudKit and sharing: an Apple Developer team, a real CloudKit container, and a real App Group. The repository uses placeholders until those values are supplied.

## Generate and run

```sh
xcodegen generate
open ErrandPulse.xcodeproj
```

Select the shared **ErrandPulse** scheme, choose an iPhone simulator with iOS 17 or later, and press Run. The generated `ErrandPulse.xcodeproj` is ignored by git; `project.yml` is the source of truth.

The simulator build works with the placeholder identifiers. Do not enable CloudKit sharing or push on a real device until you replace the placeholders as described in [Configuration placeholders](#configuration-placeholders).

### Tests

```sh
xcodebuild -scheme ErrandPulse -destination 'platform=iOS Simulator,name=iPhone 15' test
```

If the iPhone 15 simulator is not installed, create one in Xcode under **Window → Devices and Simulators**, or use another available iPhone simulator name. CI prefers iPhone 15 and falls back to another available iPhone only when the runner image does not provide an iPhone 15 simulator.

### SwiftLint

```sh
swiftlint lint --reporter xcode
```

CI runs SwiftLint when it is available on the runner. Style findings are warnings and do not fail the build in the MVP.

## Configuration placeholders

| Setting | Placeholder | Where it lives |
| --- | --- | --- |
| App bundle ID | `com.example.errandpulse` | `project.yml`, `ErrandPulse/Support/AppConfiguration.swift` |
| Widget bundle ID | `com.example.errandpulse.widget` | `project.yml` |
| CloudKit container | `iCloud.com.example.errandpulse` | `ErrandPulse/Resources/ErrandPulse.entitlements`, `ErrandPulse/Support/AppConfiguration.swift` |
| App Group | `group.com.example.errandpulse` | Both entitlements files, `ErrandPulse/Support/AppConfiguration.swift` |
| Apple Developer team | Not set | Set `DEVELOPMENT_TEAM` for signed builds; do not commit certificates or profiles |

These values are placeholders. Never put real keys, secrets, or provisioning profiles in the repository.

## Architecture

Errand Pulse uses Apple frameworks only: SwiftUI, ActivityKit, WidgetKit, App Intents, CloudKit with `CKShare`, and UserNotifications. The app target is the source of truth for data access. The widget extension renders the Live Activity and runs App Intents that update shared state.

### Targets

| Target | Type | Sources | Purpose |
| --- | --- | --- | --- |
| `ErrandPulse` | iOS application | `ErrandPulse/` | SwiftUI app, data layer, Live Activity management, push token registration |
| `ErrandPulseWidgetExtension` | WidgetKit app extension | `WidgetExtension/` | Lock Screen Live Activity and Dynamic Island layouts (placeholder widget in M1) |
| `ErrandPulseTests` | Unit test bundle | `Tests/` | Model, repository, content-state, and App Intent tests |

### Planned source layout

```text
ErrandPulse/
  App/                App entry point and root view (M1)
  Models/             Household, Member, Errand, ErrandStatus, ActivityState (M2)
  Repositories/       ErrandRepository protocol, CloudKitErrandRepository, local cache (M2)
  Services/           HouseholdSharingService, LiveActivityManager, PushTokenService (M2, M4, M6)
  Views/              Household setup, errand list, errand editor, sharing UI (M3)
  Intents/            Claim, OnMyWay, Done, Snooze App Intents (M5)
  Support/            Shared configuration constants (M1)
  Resources/          Info.plist, entitlements, asset catalog (M1)
WidgetExtension/      Live Activity attributes, Lock Screen view, Dynamic Island views (M4)
Tests/                Unit tests
server/               Minimal APNs Live Activity sender (M6)
docs/                 CloudKit, APNs, test plan, and known limitations docs (M6-M7)
```

Milestone 1 includes `App/`, `Support/`, `Resources/`, a placeholder `WidgetExtension/`, and `Tests/`. Other folders are added by the milestone shown above.

### Target data flow

- **Errands:** SwiftUI views call the `ErrandRepository` protocol. `CloudKitErrandRepository` reads and writes direct `CKRecord` objects in the CloudKit private and shared databases and keeps a simple local cache in the App Group container. SwiftData is not used because it does not support `CKShare` directly.
- **Sharing:** `HouseholdSharingService` creates a `CKShare` for the household and presents the system sharing UI. A second iCloud account accepts the share and reads errands from the shared database.
- **Live Activity:** `LiveActivityManager` owns one aggregate household activity. It passes the current errand plus the next two errands to the widget extension.
- **Live Activity buttons:** App Intents update errand state through the shared repository/cache, refresh the activity, and advance to the next errand when an errand is marked done.
- **Remote updates:** `PushTokenService` registers ActivityKit push tokens with an optional `server/` endpoint. The server sends APNs Live Activity updates. Without APNs credentials, the server runs in mock mode and tests use mocked payloads.
- **Fallback alerts:** UserNotifications provides local alerts when an errand needs attention and no Live Activity is active.

These layers are the target design. They are not implemented in Milestone 1.

## MVP scope

In scope:

- Create a household and share it with family through `CKShare`.
- Errand model with title, note, due start/end, assignee, status, and update time.
- Statuses: `open`, `claimed`, `onMyWay`, `done`, `snoozed`.
- One aggregate household Live Activity per user with the current errand and next two errands.
- Lock Screen UI and Dynamic Island compact, expanded, and minimal layouts.
- App Intents buttons: Claim, On my way, Done, Snooze.
- Live Activity push token registration and a minimal APNs update server with mocked tests.
- VoiceOver labels, Dynamic Type, sufficient contrast, and no analytics or location tracking.
- Private/shared CloudKit data only.

Out of scope for the MVP:

- Maps or automatic ETA.
- Apple Watch and Android apps.
- App Store submission and App Store metadata.
- Custom backend authentication.
- Multiple households per user.
- Complex recurring errands.
- Location tracking.

## Roadmap

Issues are implemented in order through small feature-branch PRs:

| Milestone | Issue |
| --- | --- |
| 1. Repo scaffold, XcodeGen, CI, README | [#3](https://github.com/1446525/errand-pulse/issues/3) |
| 2. CloudKit data layer and `CKShare` sharing | [#5](https://github.com/1446525/errand-pulse/issues/5) |
| 3. Errand list/editor UI and status transitions | [#1](https://github.com/1446525/errand-pulse/issues/1) |
| 4. Live Activity and Dynamic Island UI | [#2](https://github.com/1446525/errand-pulse/issues/2) |
| 5. Interactive App Intents buttons | [#6](https://github.com/1446525/errand-pulse/issues/6) |
| 6. Live Activity push tokens, minimal APNs server, mocked tests | [#7](https://github.com/1446525/errand-pulse/issues/7) |
| 7. Accessibility, test plan, and setup docs | [#4](https://github.com/1446525/errand-pulse/issues/4) |

## Continuous integration

`.github/workflows/ci.yml` runs on `macos-latest` for pull requests and pushes to `main`:

1. Install XcodeGen with Homebrew.
2. Generate `ErrandPulse.xcodeproj` with `xcodegen generate`.
3. Select the iPhone 15 simulator, creating it if the runner has the device type but no device, or falling back to an available iPhone if the runner image is too new.
4. Run `xcodebuild -scheme ErrandPulse -destination 'platform=iOS Simulator,name=iPhone 15' test` (or the fallback destination).
5. Run SwiftLint if installed; style findings are non-blocking.
6. Upload the `xcodebuild` log when the job fails.

CI does not need signing secrets for simulator tests. Do not add credentials to workflow files.

## Privacy and security

- No analytics, ads, trackers, or location access in the MVP.
- Household data lives in the user's CloudKit private database and the shared database for invited members.
- No custom backend authentication.
- The APNs server only accepts Live Activity tokens and sends updates. Real APNs credentials are supplied through environment variables or GitHub secrets, never committed files.

## Contributing workflow

- `main` is protected. Do not push to it directly.
- Create `feat/<short-name>` from `main` and open a pull request that links its issue.
- Use conventional commits: `feat:`, `fix:`, `test:`, `docs:`, `chore:`.
- Include a summary, screenshots for UI changes, test results, and known gaps in each PR.
- Merge only after the `Build and test` CI check passes.

## Known gaps and assumptions

- This is the Milestone 1 scaffold. The acceptance criteria for sharing, errands, Live Activities, App Intents, and push updates are delivered by later milestones.
- Bundle IDs, the CloudKit container, and the App Group are placeholders. Real CloudKit sharing and push updates need an Apple Developer team and real identifiers.
- iPhone 15 simulator tests cannot run on Linux. Use macOS with Xcode; CI runs them.
- Setup guides for CloudKit, APNs, TestFlight, manual testing, and known limitations are added in Milestones 6 and 7.
