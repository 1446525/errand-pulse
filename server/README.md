# Errand Pulse push server

Cloudflare Worker and D1 backend for Errand Pulse Live Activity push updates.

- Stores Live Activity push tokens in D1 (`live_activity_tokens`).
- Caches the APNs provider JWT in D1 (`apns_provider_tokens`).
- Sends APNs Live Activity `start`, `update`, and `end` pushes with token-based authentication.
- Runs in mock mode when no APNs credentials exist. Mock mode returns the request it would send and calls no Apple endpoint.

The full API reference, payload details, mock-mode guide, APNs setup, and deploy steps are in [docs/apns-setup.md](../docs/apns-setup.md).

## Quick start

No npm install step is needed. The tests use only Node.js built-ins, and the npm scripts run Wrangler 4.177.0 through `npx`.

```sh
cd server
npm run db:migrate:local
npm test
npm run dev
```

`npm run dev` serves the Worker on `http://localhost:8787` with a local D1 database. With no `.dev.vars` file, the Worker runs in mock mode.

`npm run check` bundles the Worker without deploying (`wrangler deploy --dry-run`).

## Deploy outline

1. Create the D1 database: `npm run db:create`.
2. Put its `database_id` into `wrangler.toml`.
3. Set the real `APNS_BUNDLE_ID` and `APNS_ENVIRONMENT` in `wrangler.toml`.
4. Apply remote migrations: `npm run db:migrate:remote`.
5. Set secrets: `npx wrangler secret put PUSH_API_KEY`, `APNS_KEY_ID`, `APNS_TEAM_ID`, and `APNS_PRIVATE_KEY`.
6. Deploy: `npm run deploy`.

Do not commit `.dev.vars`, `.p8` keys, or Cloudflare API tokens.
