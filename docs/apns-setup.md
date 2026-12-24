# APNs and Cloudflare D1 push server setup

Errand Pulse sends Live Activity updates through a small Cloudflare Worker in `server/`. The Worker stores Live Activity push tokens in a Cloudflare D1 database and sends APNs requests with token-based (JWT) authentication. When APNs credentials are missing, the Worker runs in mock mode so the API and payloads can be tested without Apple credentials.

The iOS `PushTokenService` that registers tokens arrives in Milestone 6 and depends on the Live Activity work in Milestone 4. The API in this document is the contract for that work.

## What lives where

| Part | Location |
| --- | --- |
| Worker entry point | `server/src/index.js` |
| Routes, validation, and request handlers | `server/src/app.js` |
| APNs JWT, headers, and payload | `server/src/apns.js` |
| Token validation and D1 queries | `server/src/tokens.js` |
| D1 schema | `server/migrations/0001_create_push_tables.sql` |
| Worker configuration | `server/wrangler.toml` |
| Tests (Node test runner, local SQLite stand-in for D1, mocked APNs) | `server/test/` |

D1 tables:

- `live_activity_tokens`: one row per push token (`token`, `token_type` = `activity` or `push_to_start`, `household_id`, `created_at`, `updated_at`).
- `apns_provider_tokens`: cached APNs provider JWT (`cache_key`, `provider_token`, `issued_at`). The Worker reuses a token for 50 minutes to stay inside the APNs refresh window.

## API

Base URL: your Worker URL, such as `https://errand-pulse-push.<your-subdomain>.workers.dev`. For local development, use `http://localhost:8787`.

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/health` | Returns the mode (`mock` or `apns`), APNs configuration state, and D1 check. |
| `POST` | `/v1/live-activities/tokens` | Register or update a Live Activity push token. |
| `DELETE` | `/v1/live-activities/tokens/{token}` | Remove a token, for example when a Live Activity ends. |
| `POST` | `/v1/live-activities/push` | Send `start`, `update`, or `end` pushes to the tokens of one household. |

### Register a token

```sh
curl -X POST http://localhost:8787/v1/live-activities/tokens \
  -H 'content-type: application/json' \
  -d '{"token":"<hex token from Activity.pushTokenUpdates>","type":"activity","householdId":"house-1"}'
```

- `token` must be 64 to 512 hexadecimal characters with an even length (32 to 256 bytes). Uppercase input is stored as lowercase.
- `type` is `activity` for a running Live Activity token or `push_to_start` for a push-to-start token.
- `householdId` is a non-empty string of at most 128 characters.
- Registering the same token again updates its type and household.

Response: `{"ok":true,"token":{"suffix":"aaaaaaaa","type":"activity","householdId":"house-1","updatedAt":"..."}}`. The API returns only the token suffix, never the full token.

### Send a push

`POST /v1/live-activities/push` sends to every token of one household:

- `start` sends to tokens where `type = "push_to_start"`.
- `update` and `end` send to tokens where `type = "activity"`.

Update request:

```sh
curl -X POST http://localhost:8787/v1/live-activities/push \
  -H 'content-type: application/json' \
  -H 'authorization: Bearer <PUSH_API_KEY>' \
  -d '{"householdId":"house-1","event":"update","contentState":{"currentErrand":{"id":"e1","title":"Buy milk"},"nextErrands":[]}}'
```

Start request:

```json
{
  "householdId": "house-1",
  "event": "start",
  "contentState": { "currentErrand": { "id": "e1", "title": "Buy milk" }, "nextErrands": [] },
  "attributesType": "ErrandActivityAttributes",
  "attributes": { "householdName": "Home" },
  "alert": { "title": "New errand", "body": "Buy milk" }
}
```

End request:

```json
{
  "householdId": "house-1",
  "event": "end",
  "contentState": { "currentErrand": null, "nextErrands": [] },
  "dismissalDate": 1798114200
}
```

Fields:

| Field | Required | Notes |
| --- | --- | --- |
| `householdId` | Yes | Non-empty string of at most 128 characters. |
| `event` | Yes | `start`, `update`, or `end`. |
| `contentState` | Yes | JSON object that must decode into the Live Activity `ContentState` type. |
| `alert` | For `start` | JSON object with `title`, `body`, and/or `sound`. Other keys are rejected. |
| `attributesType` | For `start` | Name of the `ActivityAttributes` struct in the widget extension. |
| `attributes` | For `start` | JSON object with the static attributes of the Live Activity. |
| `staleDate` | No | Non-negative integer Unix timestamp in seconds. |
| `dismissalDate` | No | Non-negative integer Unix timestamp in seconds. |

`attributesType` and `attributes` are not allowed for `update` or `end`. The combined APNs payload must be at most 4096 bytes. The request body must be at most 16 KB.

Mock-mode response:

```json
{
  "ok": true,
  "mode": "mock",
  "event": "update",
  "householdId": "house-1",
  "tokenCount": 1,
  "sent": 0,
  "failed": 0,
  "results": [
    {
      "tokenSuffix": "aaaaaaaa",
      "ok": true,
      "mock": true,
      "request": {
        "method": "POST",
        "url": "https://api.sandbox.push.apple.com/3/device/<token>",
        "headers": {
          "authorization": "bearer <mock-provider-token>",
          "apns-topic": "com.example.errandpulse.push-type.liveactivity",
          "apns-push-type": "liveactivity",
          "apns-priority": "10",
          "apns-expiration": "0",
          "content-type": "application/json"
        },
        "body": { "aps": { "timestamp": 1798113600, "event": "update", "content-state": {} } }
      }
    }
  ]
}
```

In mock mode the Worker does not call APNs. It returns the request it would send for each token.

Live-mode response:

```json
{
  "ok": true,
  "mode": "apns",
  "event": "update",
  "householdId": "house-1",
  "tokenCount": 2,
  "sent": 2,
  "failed": 0,
  "removed": 0,
  "results": [
    { "tokenSuffix": "aaaaaaaa", "ok": true, "status": 200 },
    { "tokenSuffix": "bbbbbbbb", "ok": true, "status": 200 }
  ]
}
```

`ok` is true only when every token was accepted by APNs. Failed results include `status` and, when APNs returns one, `reason`. Tokens that APNs reports as invalid (`410` or `BadDeviceToken`) are removed from D1 and marked `tokenRemoved: true`. Other failures keep the token. A network failure returns `status: 0` and `error: "network_error"`.

### Delete a token

```sh
curl -X DELETE http://localhost:8787/v1/live-activities/tokens/<token>
```

Returns `{"ok":true,"deleted":true,"token":{"suffix":"aaaaaaaa"}}`, or `404` with `token_not_found`.

### Health

```sh
curl http://localhost:8787/health
```

```json
{
  "ok": true,
  "service": "errand-pulse-push",
  "mode": "mock",
  "apnsConfigured": false,
  "pushApiKeyConfigured": false,
  "database": "ok"
}
```

### Errors

Errors use the shape `{"error":{"code":"...","message":"..."}}`. Codes: `invalid_json`, `invalid_request`, `invalid_token`, `invalid_type`, `invalid_household_id`, `token_not_found`, `payload_too_large`, `request_too_large`, `unauthorized`, `apns_config_incomplete` (with `details.missing` and `details.invalid`), `push_api_key_missing`, `method_not_allowed`, `not_found`, and `internal_error`.

## Mock mode and live mode

| State | When | Push endpoint behavior |
| --- | --- | --- |
| Mock | `APNS_KEY_ID`, `APNS_TEAM_ID`, and `APNS_PRIVATE_KEY` are all unset | Builds the payload and returns a preview request for each token. Calls no Apple endpoint. |
| Misconfigured | Some APNs secrets are set but not all, or `APNS_ENVIRONMENT` is not `sandbox` or `production` | Returns `503 apns_config_incomplete` with the missing or invalid names. Calls no Apple endpoint. |
| Live | All APNs secrets and `APNS_BUNDLE_ID` are set | Signs an ES256 provider JWT and sends APNs requests. Requires the `PUSH_API_KEY` secret and a matching bearer token. |

Secrets are never invented. If credentials are missing, the Worker uses mock mode, or returns a clear configuration error when the set is incomplete.

## Local development (mock mode)

Requirements: Node.js 22.19 or later. No `npm install` step is needed: the tests use only Node.js built-ins, and the npm scripts run Wrangler 4.177.0 through `npx`.

```sh
cd server
npm run db:migrate:local   # applies migrations to the local D1 database
npm test                   # Node tests: local SQLite D1 stand-in + mocked APNs
npm run dev                # http://localhost:8787
```

With no `.dev.vars` file, the Worker runs in mock mode. The `npm test` command uses a real local SQLite database with the migration SQL and a mocked `fetch` for APNs. It needs no Cloudflare account and no Apple credentials.

To test a custom key locally, copy `server/.dev.vars.example` to `server/.dev.vars` (ignored by git) and fill the values. Leave the `APNS_*` values empty for mock mode.

Try it:

```sh
curl http://localhost:8787/health

curl -X POST http://localhost:8787/v1/live-activities/tokens \
  -H 'content-type: application/json' \
  -d '{"token":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","type":"activity","householdId":"house-1"}'

curl -X POST http://localhost:8787/v1/live-activities/push \
  -H 'content-type: application/json' \
  -d '{"householdId":"house-1","event":"update","contentState":{"currentErrand":null,"nextErrands":[]}}'
```

`npm run check` bundles the Worker without deploying (`wrangler deploy --dry-run`).

## Deploy to your Cloudflare account

Prerequisites: a Cloudflare account with Workers and D1 enabled. Use `npx wrangler login` on your machine or a Cloudflare API token. In Freebuff, save `CLOUDFLARE_API_TOKEN` in **Settings → Project settings → Secrets**. Never put a token or key in a file or commit it.

1. Create the D1 database and copy its `database_id`:

   ```sh
   cd server
   npm run db:create
   ```

   Put the ID into `server/wrangler.toml`, replacing `00000000-0000-0000-0000-000000000000`.

2. Set the real values in `server/wrangler.toml`:
   - `APNS_BUNDLE_ID`: the real app bundle ID, not `com.example.errandpulse`. It must match the app and the App ID that allows push notifications.
   - `APNS_ENVIRONMENT`: `sandbox` for debug builds, `production` for TestFlight and App Store builds.

3. Apply the migrations to the remote D1 database:

   ```sh
   npm run db:migrate:remote
   ```

4. Set the Worker secrets:

   ```sh
   npx wrangler secret put PUSH_API_KEY
   npx wrangler secret put APNS_KEY_ID
   npx wrangler secret put APNS_TEAM_ID
   npx wrangler secret put APNS_PRIVATE_KEY < AuthKey_XXXXXXXXXX.p8
   ```

   `PUSH_API_KEY` is a random key you generate, for example with `openssl rand -hex 32`. Clients send it as `Authorization: Bearer <key>` on push requests.

5. Deploy, then check health:

   ```sh
   npm run deploy
   curl https://errand-pulse-push.<your-subdomain>.workers.dev/health
   ```

   A healthy live server returns `"ok": true` and `"mode": "apns"`.

## Apple Developer setup

1. In the Apple Developer portal, create an App ID for the real bundle ID with the Push Notifications capability, plus the CloudKit container and App Group from the app entitlements (placeholder values today).
2. Create an APNs Auth Key (`.p8`) under **Certificates, Identifiers & Profiles → Keys** with APNs enabled. Note the Key ID and your Team ID. Keep the `.p8` file private and never commit it.
3. Use the `.p8` file content for `APNS_PRIVATE_KEY`, with `APNS_KEY_ID` and `APNS_TEAM_ID`. The Worker reads the key as a PKCS#8 PEM. Escaped `\n` newlines in a secret value are accepted.
4. APNs host: `https://api.sandbox.push.apple.com` for sandbox, `https://api.push.apple.com` for production.
5. The Worker sends `apns-topic: <APNS_BUNDLE_ID>.push-type.liveactivity`, `apns-push-type: liveactivity`, and `apns-priority: 10`.
6. The app needs `NSSupportsLiveActivities` (already in `Info.plist`) and the Push Notifications capability on a signed build. The iOS token registration code arrives in Milestone 6.

## Payload shape

- `update`: `aps.timestamp`, `aps.event = "update"`, `aps.content-state`, optional `aps.alert`, optional `aps.stale-date`.
- `start`: adds `aps.attributes-type` and `aps.attributes` and requires `aps.alert`.
- `end`: optional `aps.dismissal-date` and final `aps.content-state`.

`content-state` must decode into the Live Activity's `ContentState` type. `attributes-type` must equal the name of the `ActivityAttributes` struct in the widget extension, for example `ErrandActivityAttributes`, which is added with the Live Activity in Milestone 4. Combined static and dynamic data must be at most 4 KB.

## Security notes

- Never commit `.p8` keys, API tokens, or `.dev.vars`.
- `PUSH_API_KEY` protects the push trigger endpoint in live mode. Send it as `Authorization: Bearer <key>`. Live mode fails closed when `PUSH_API_KEY` is not set.
- Token registration and deletion have no user authentication in the MVP (no custom backend authentication). Tokens are random APNs identifiers. The API never returns full tokens or household data. Rate limiting and per-user authentication are out of scope.
- Responses use `Cache-Control: no-store`. D1 stores only push tokens and the cached provider JWT. Request payloads are not stored.

## Known limitations

- Real APNs delivery is not verified in CI or in this repository. Tests use mocked APNs responses and a local SQLite database in place of D1.
- The Worker is not deployed yet: `server/wrangler.toml` has a placeholder D1 `database_id` and the placeholder bundle ID.
- The iOS `PushTokenService` that registers tokens is part of Milestone 6 and needs the Live Activity from Milestone 4.
- Failed APNs sends are not retried and there is no queue. The caller sees per-token results and can send again.
- Your Cloudflare account's Workers and D1 limits apply.
