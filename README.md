# Errand Pulse

[![CI](https://github.com/1446525/errand-pulse/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/1446525/errand-pulse/actions/workflows/ci.yml)

Errand Pulse is a shared household errand board for iPhone. The current errand and the next two errands appear as a Live Activity on the Lock Screen and in the Dynamic Island, with buttons to **Claim**, **On my way**, **Done**, and **Snooze** an errand.

> **Status: Milestone 2 data layer with Cloudflare push server.** This repository contains the XcodeGen project, app and widget shells, the CloudKit data layer with `CKShare` sharing support, the Cloudflare Worker and D1 push server (`server/`), unit tests, CI, README, and an unsigned IPA release workflow. The errand UI, Live Activity, App Intents, and iOS push token registration arrive in later milestones (see [Roadmap](#roadmap)).

## Requirements

- macOS with Xcode 15.0 or later (iOS 17 SDK).
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.38 or later: `brew install xcodegen`.
- Optional: SwiftLint for local linting (`brew install swiftlint`).
- Node.js 22.19 or later for the Cloudflare Worker push server and its tests in `server/`.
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

Unit tests cover models, status transition rules, activity ordering, the in-memory repository, the local cache, and CloudKit record mapping. Real CloudKit and `CKShare` calls need a signed device build and are not part of the simulator test run.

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

### Source layout

```text
ErrandPulse/
  App/                App entry point and root view (M1)
  Models/             Household, Member, Errand, ErrandStatus, ActivityState (M2)
  Repositories/       ErrandRepository, CloudKitErrandRepository, InMemoryErrandRepository, local cache (M2)
  Services/           HouseholdSharingService, LiveActivityManager, PushTokenService (M2, M4, M6)
  Views/              Household setup, errand list, errand editor, sharing UI (M3)
  Intents/            Claim, OnMyWay, Done, Snooze App Intents (M5)
  Support/            Shared configuration constants (M1)
  Resources/          Info.plist, entitlements, asset catalog (M1)
WidgetExtension/      Live Activity attributes, Lock Screen view, Dynamic Island views (M4)
Tests/                Unit tests
server/               Cloudflare Worker + D1 APNs update server with tests (live)
docs/                 APNs setup guide (live); CloudKit, test plan, and known limitations docs (M6-M7)
```

Milestone 1 includes `App/`, `Support/`, `Resources/`, a placeholder `WidgetExtension/`, and `Tests/`. Milestone 2 adds `Models/`, `Repositories/`, and `Services/HouseholdSharingService.swift` with their unit tests. `server/` contains the Cloudflare Worker and D1 schema for push updates, documented in [docs/apns-setup.md](docs/apns-setup.md). Other folders are added by the milestone shown above.

### Target data flow

- **Errands:** SwiftUI views call the `ErrandRepository` protocol. `CloudKitErrandRepository` reads and writes direct `CKRecord` objects in the CloudKit private and shared databases and keeps a simple local cache in the App Group container. SwiftData is not used because it does not support `CKShare` directly.
- **Sharing:** `HouseholdSharingService` creates a `CKShare` for the household. The sharing UI in Milestone 3 presents the share with the system sharing sheet. A second iCloud account accepts the share and reads errands from the shared database.
- **Live Activity:** `LiveActivityManager` owns one aggregate household activity. It passes the current errand plus the next two errands to the widget extension.
- **Live Activity buttons:** App Intents update errand state through the shared repository/cache, refresh the activity, and advance to the next errand when an errand is marked done.
- **Remote updates:** `PushTokenService` registers ActivityKit push tokens with the `server/` Cloudflare Worker. The Worker stores tokens in D1 and sends APNs Live Activity updates. Without APNs credentials, the Worker runs in mock mode and tests use mocked payloads.
- **Fallback alerts:** UserNotifications provides local alerts when an errand needs attention and no Live Activity is active.

Milestone 2 implements the models, repository protocol, CloudKit repository, in-memory repository, App Group cache, record mapping, and `HouseholdSharingService`. The `server/` Cloudflare Worker implements the push API on D1; the iOS `PushTokenService` arrives in Milestone 6. SwiftUI views, Live Activity, App Intents, push token registration, and fallback alerts remain later milestones.

### CloudKit data model

- **Container and zone:** `iCloud.com.example.errandpulse`. Household records live in the custom zone `ErrandPulseHouseholdZone` in the owner's private database. Sharing needs a custom zone.
- **Record types:**
  - `Household` (share root): `name`, `ownerDisplayName`, `createdAt`, `updatedAt`.
  - `Member` (child of the household): `householdID`, `displayName`, `role`, `updatedAt`.
  - `Errand` (child of the household): `householdID`, `title`, `note`, `status`, `assigneeID`, `dueStart`, `dueEnd`, `createdAt`, `updatedAt`.
- **Hierarchy sharing:** `Member` and `Errand` records set `parent` to the household record. A `CKShare` on the household root shares the whole hierarchy with invited participants. The share is invite-only (`publicPermission = .none`); the owner sets participant permissions in the sharing UI.
- **Databases:** the owner reads and writes the private database. An accepted share is read and written through the shared database. `CloudKitErrandRepository` looks in the private database first, then in the shared database zones.
- **Local cache:** `LocalHouseholdCache` stores `household-cache.json` in the App Group container (`group.com.example.errandpulse`). Repository reads fall back to the cache when CloudKit is unavailable. Writes go to CloudKit first, then update the cache.
- **Record mapping:** `CloudKitRecordMapper` converts between models and `CKRecord` objects. It sets stable prefixed record names and parent references. Unit tests cover the mapping without a live iCloud account.
- **Share acceptance:** `HouseholdSharingService` creates or fetches the household share, resolves `CKShare.Metadata` from a share URL, and accepts the share. `CKSharingSupported` is enabled in `Info.plist` so the system can open the app from a share link.

For a real container, add queryable indexes for the `Household`, `Member`, and `Errand` record types in the CloudKit Dashboard, and create the `ErrandPulseHouseholdZone` schema by running the app against the development environment.

## MVP scope

In scope:

- Create a household and share it with family through `CKShare`.
- Errand model with title, note, due start/end, assignee, status, and update time.
- Statuses: `open`, `claimed`, `onMyWay`, `done`, `snoozed`.
- One aggregate household Live Activity per user with the current errand and next two errands.
- Lock Screen UI and Dynamic Island compact, expanded, and minimal layouts.
- App Intents buttons: Claim, On my way, Done, Snooze.
- Live Activity push token registration and a Cloudflare Worker + D1 APNs update server with mocked tests.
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
| 6. Live Activity push tokens, Cloudflare Worker + D1 APNs server, mocked tests | [#7](https://github.com/1446525/errand-pulse/issues/7) |
| 7. Accessibility, test plan, and setup docs | [#4](https://github.com/1446525/errand-pulse/issues/4) |

## Continuous integration

`.github/workflows/ci.yml` runs on `macos-latest` for pull requests and pushes to `main`:

1. Install XcodeGen with Homebrew.
2. Generate `ErrandPulse.xcodeproj` with `xcodegen generate`.
3. Select the iPhone 15 simulator, creating it if the runner has the device type but no device, or falling back to an available iPhone if the runner image is too new.
4. Run `xcodebuild -scheme ErrandPulse -destination 'platform=iOS Simulator,name=iPhone 15' test` (or the fallback destination).
5. Run SwiftLint if installed; style findings are non-blocking.
6. Upload the `xcodebuild` log when the job fails.

A second job, `Server tests`, runs on `ubuntu-latest` for the same events. It runs `npm test` and checks the Worker bundle with `npm run check` (`wrangler deploy --dry-run`) in `server/`. The job needs no npm install step.

CI does not need signing secrets for simulator tests, and the server job does not need Cloudflare or Apple credentials. Do not add credentials to workflow files.

## Releases and unsigned IPA

`.github/workflows/release.yml` builds an unsigned iPhone app and publishes it to GitHub Releases. It runs when you push a `v*` tag or when you start it by hand from **Actions → Release → Run workflow** with a tag such as `v1.0.0-m2`.

1. Merge changes through a pull request with a passing `Build and test` check.
2. Start the Release workflow on `main` with the new tag.
3. The workflow generates the project, builds the Release app for `iphoneos` with `CODE_SIGNING_ALLOWED=NO`, embeds the widget extension, and packages `Payload/ErrandPulse.app` as `ErrandPulse-<version>-unsigned.ipa`.
4. It creates a prerelease with the IPA and a `.sha256` checksum file, or replaces the assets when the release already exists.

The release build does not need secrets. The IPA is unsigned and does not install on an iPhone until you re-sign it with an Apple Developer team and a provisioning profile that matches the bundle ID and entitlements. The build uses the placeholder identifiers, has no app icon, and does not run tests; CI covers the unit tests separately.

## Push server (Cloudflare Worker and D1)

`server/` is a Cloudflare Worker that stores Live Activity push tokens in a Cloudflare D1 database and sends APNs Live Activity pushes. The iOS `PushTokenService` that registers tokens is part of Milestone 6 and depends on Milestone 4.

- **Endpoints:** `GET /health`, `POST /v1/live-activities/tokens`, `DELETE /v1/live-activities/tokens/{token}`, and `POST /v1/live-activities/push` (`start`, `update`, or `end`).
- **D1 tables:** `live_activity_tokens` stores one row per push token with its household and type (`activity` or `push_to_start`). `apns_provider_tokens` caches the APNs provider JWT for 50 minutes.
- **Modes:** With no APNs secrets, the Worker runs in mock mode and returns the APNs request it would have sent. With all APNs secrets set, it signs an ES256 provider token and sends live APNs requests. A partial APNs configuration returns a clear configuration error.
- **Auth:** `POST /v1/live-activities/push` requires `Authorization: Bearer <PUSH_API_KEY>` when `PUSH_API_KEY` is set, and always in live mode. Token registration has no user authentication in the MVP.
- **Local checks:** `cd server && npm test` runs the server tests against a local SQLite stand-in for D1 and mocked APNs responses. No npm install step is needed: tests use Node.js built-ins, and the scripts run Wrangler through `npx`. `npm run check` bundles the Worker without deploying.

The Worker is not deployed yet. `server/wrangler.toml` uses the placeholder bundle ID and a placeholder D1 `database_id`. Setup and deploy steps, the request and response reference, mock-mode instructions, and APNs requirements are in [docs/apns-setup.md](docs/apns-setup.md).

## Privacy and security

- No analytics, ads, trackers, or location access in the MVP.
- Household data lives in the user's CloudKit private database and the shared database for invited members.
- No custom backend authentication.
- The Cloudflare Worker only accepts Live Activity tokens and sends updates. Tokens and the cached APNs provider JWT are stored in D1. APNs credentials and the push API key are Worker secrets, never committed files.

## Contributing workflow

- `main` is protected. Do not push to it directly.
- Create `feat/<short-name>` from `main` and open a pull request that links its issue.
- Use conventional commits: `feat:`, `fix:`, `test:`, `docs:`, `chore:`.
- Include a summary, screenshots for UI changes, test results, and known gaps in each PR.
- Merge only after the `Build and test` CI check passes.

## Known gaps and assumptions

- Milestones 1 and 2 cover the scaffold, models, repository layer, local cache, and sharing service. The Cloudflare Worker push server is in `server/`. UI, Live Activities, App Intents, the iOS `PushTokenService`, and fallback alerts are delivered by later milestones.
- Bundle IDs, the CloudKit container, and the App Group are placeholders. Real CloudKit sharing and push updates need an Apple Developer team and real identifiers.
- The Cloudflare Worker is not deployed: `server/wrangler.toml` has a placeholder D1 `database_id` and the placeholder bundle ID. Deploy it with your Cloudflare account as described in [docs/apns-setup.md](docs/apns-setup.md).
- The push server is tested with mocked APNs requests and a local D1 stand-in. Real APNs delivery and a remote D1 database are not verified, because no APNs credentials or Cloudflare credentials are available.
- Real CloudKit and `CKShare` flows are not verified in CI. They need a signed device build with a real container, two iCloud accounts, and the CloudKit schema and indexes above.
- The system share-link hand-off (scene delegate) and the sharing UI (`UICloudSharingController`) arrive with the errand UI in Milestone 3. Milestone 2 provides `HouseholdSharingService` and shared-database reads for that work.
- CloudKit conflict handling, subscriptions, and offline write queues are not included. The cache is a read fallback; a write fails when CloudKit is unavailable.
- Errand data is fetched on demand. Live updates and push refresh arrive in later milestones.
- The scaffold has no app icon artwork. `ASSETCATALOG_COMPILER_APPICON_NAME` is empty so simulator builds do not look for a missing `AppIcon` set. Add an `AppIcon` set before device or TestFlight distribution.
- Release IPAs are unsigned and built without secrets. They need re-signing with your Apple Developer team before you install them on a device.
- iPhone 15 simulator tests cannot run on Linux. Use macOS with Xcode; CI runs them.
- The APNs and push server guide is in [docs/apns-setup.md](docs/apns-setup.md). Setup guides for CloudKit, TestFlight, manual testing, and known limitations are added in Milestones 6 and 7.
