import test from "node:test";
import assert from "node:assert/strict";
import { createPublicKey, verify } from "node:crypto";
import { handleRequest } from "../src/app.js";
import {
  TestD1,
  TEST_PRIVATE_KEY,
  TEST_PUBLIC_KEY,
  TEST_TOKEN_A,
  TEST_TOKEN_B,
  TEST_TOKEN_C,
  TEST_TOKEN_D,
  decodeJwt,
  jsonRequest,
  makeEnv,
} from "./helpers.js";

const NOW_ISO = "2026-12-24T12:00:00.000Z";
const NOW_SECONDS = Math.floor(Date.parse(NOW_ISO) / 1000);

const LIVE_ENV = {
  APNS_KEY_ID: "KEY1234567",
  APNS_TEAM_ID: "TEAM123456",
  APNS_PRIVATE_KEY: TEST_PRIVATE_KEY,
  APNS_BUNDLE_ID: "com.example.errandpulse",
  APNS_ENVIRONMENT: "production",
  PUSH_API_KEY: "push-secret",
};

const CONTENT_STATE = {
  currentErrand: { id: "e1", title: "Buy milk", status: "open" },
  nextErrands: [],
};

function createContext(t, envOverrides = {}) {
  const db = new TestD1();
  t.after(() => db.close());
  const env = makeEnv({ DB: db, ...envOverrides });
  const calls = [];
  let nowMs = NOW_SECONDS * 1000;
  let respond = async () => new Response(null, { status: 200 });

  const deps = {
    fetch: async (url, init) => {
      calls.push({ url: String(url), init });
      return respond(String(url), init);
    },
    now: () => nowMs,
    logger: { error() {} },
  };

  return {
    db,
    env,
    calls,
    deps,
    advanceSeconds(seconds) {
      nowMs += seconds * 1000;
    },
    respondWith(handler) {
      respond = handler;
    },
  };
}

function register(ctx, body) {
  return handleRequest(jsonRequest("POST", "/v1/live-activities/tokens", body), ctx.env, ctx.deps);
}

function push(ctx, body, headers = {}) {
  return handleRequest(jsonRequest("POST", "/v1/live-activities/push", body, headers), ctx.env, ctx.deps);
}

function pushUpdate(ctx, headers = {}) {
  return push(ctx, { householdId: "house-1", event: "update", contentState: CONTENT_STATE }, headers);
}

test("GET /health reports mock mode and a working D1 binding", async (t) => {
  const ctx = createContext(t);
  const response = await handleRequest(jsonRequest("GET", "/health"), ctx.env, ctx.deps);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.deepEqual(await response.json(), {
    ok: true,
    service: "errand-pulse-push",
    mode: "mock",
    apnsConfigured: false,
    pushApiKeyConfigured: false,
    database: "ok",
  });
});

test("GET /health reports live mode when all APNs secrets are set", async (t) => {
  const ctx = createContext(t, LIVE_ENV);
  const response = await handleRequest(jsonRequest("GET", "/health"), ctx.env, ctx.deps);
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.ok, true);
  assert.equal(body.mode, "apns");
  assert.equal(body.apnsConfigured, true);
  assert.equal(body.pushApiKeyConfigured, true);
  assert.equal(body.database, "ok");
});

test("GET /health returns 503 for a partial APNs configuration", async (t) => {
  const ctx = createContext(t, { APNS_KEY_ID: "KEY1234567" });
  const response = await handleRequest(jsonRequest("GET", "/health"), ctx.env, ctx.deps);
  assert.equal(response.status, 503);
  const body = await response.json();
  assert.equal(body.ok, false);
  assert.equal(body.mode, "misconfigured");
  assert.equal(body.apnsConfigured, false);
  assert.deepEqual(body.apnsConfig, { missing: ["APNS_TEAM_ID", "APNS_PRIVATE_KEY"], invalid: [] });
});

test("GET /health returns 503 when D1 fails", async (t) => {
  const ctx = createContext(t);
  ctx.env.DB = {
    prepare() {
      return {
        async first() {
          throw new Error("db down");
        },
      };
    },
  };
  const response = await handleRequest(jsonRequest("GET", "/health"), ctx.env, ctx.deps);
  assert.equal(response.status, 503);
  const body = await response.json();
  assert.equal(body.ok, false);
  assert.equal(body.database, "error");
});

test("POST /v1/live-activities/tokens registers a token and hides its full value", async (t) => {
  const ctx = createContext(t);
  const response = await register(ctx, {
    token: TEST_TOKEN_A.toUpperCase(),
    type: "activity",
    householdId: " house-1 ",
  });
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.deepEqual(body, {
    ok: true,
    token: {
      suffix: TEST_TOKEN_A.slice(-8),
      type: "activity",
      householdId: "house-1",
      updatedAt: NOW_ISO,
    },
  });
  assert.equal(JSON.stringify(body).includes(TEST_TOKEN_A), false);

  const row = await ctx.db.prepare("SELECT * FROM live_activity_tokens WHERE token = ?").bind(TEST_TOKEN_A).first();
  assert.equal(row.token_type, "activity");
  assert.equal(row.household_id, "house-1");
  assert.equal(row.created_at, NOW_ISO);
  assert.equal(row.updated_at, NOW_ISO);
});

test("POST /v1/live-activities/tokens updates an existing token", async (t) => {
  const ctx = createContext(t);
  await register(ctx, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1" });
  ctx.advanceSeconds(60);
  const response = await register(ctx, { token: TEST_TOKEN_A, type: "push_to_start", householdId: "house-2" });
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.token.type, "push_to_start");
  assert.equal(body.token.householdId, "house-2");
  assert.equal(body.token.updatedAt, new Date((NOW_SECONDS + 60) * 1000).toISOString());

  const rows = await ctx.db.prepare("SELECT * FROM live_activity_tokens").all();
  assert.equal(rows.results.length, 1);
  assert.equal(rows.results[0].token_type, "push_to_start");
  assert.equal(rows.results[0].household_id, "house-2");
});

test("POST /v1/live-activities/tokens validates the body", async (t) => {
  const ctx = createContext(t);
  const cases = [
    [{ type: "activity", householdId: "house-1" }, "invalid_token"],
    [{ token: "xyz", type: "activity", householdId: "house-1" }, "invalid_token"],
    [{ token: TEST_TOKEN_A, type: "other", householdId: "house-1" }, "invalid_type"],
    [{ token: TEST_TOKEN_A, type: "activity", householdId: "" }, "invalid_household_id"],
    [{ token: TEST_TOKEN_A, type: "activity", householdId: "x".repeat(129) }, "invalid_household_id"],
  ];
  for (const [body, code] of cases) {
    const response = await register(ctx, body);
    assert.equal(response.status, 400);
    const payload = await response.json();
    assert.equal(payload.error.code, code);
  }

  const invalidJson = await handleRequest(
    jsonRequest("POST", "/v1/live-activities/tokens", "{not json"),
    ctx.env,
    ctx.deps,
  );
  assert.equal(invalidJson.status, 400);
  assert.equal((await invalidJson.json()).error.code, "invalid_json");

  const arrayBody = await handleRequest(jsonRequest("POST", "/v1/live-activities/tokens", []), ctx.env, ctx.deps);
  assert.equal(arrayBody.status, 400);
  assert.equal((await arrayBody.json()).error.code, "invalid_request");

  const oversized = await register(ctx, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1", blob: "x".repeat(17000) });
  assert.equal(oversized.status, 413);
  assert.equal((await oversized.json()).error.code, "request_too_large");

  const rows = await ctx.db.prepare("SELECT COUNT(*) AS count FROM live_activity_tokens").first();
  assert.equal(rows.count, 0);
});

test("DELETE /v1/live-activities/tokens/{token} removes a token", async (t) => {
  const ctx = createContext(t);
  await register(ctx, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1" });

  const response = await handleRequest(
    jsonRequest("DELETE", `/v1/live-activities/tokens/${TEST_TOKEN_A.toUpperCase()}`),
    ctx.env,
    ctx.deps,
  );
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    ok: true,
    deleted: true,
    token: { suffix: TEST_TOKEN_A.slice(-8) },
  });

  const second = await handleRequest(
    jsonRequest("DELETE", `/v1/live-activities/tokens/${TEST_TOKEN_A}`),
    ctx.env,
    ctx.deps,
  );
  assert.equal(second.status, 404);
  assert.equal((await second.json()).error.code, "token_not_found");

  const invalid = await handleRequest(
    jsonRequest("DELETE", "/v1/live-activities/tokens/not-a-token"),
    ctx.env,
    ctx.deps,
  );
  assert.equal(invalid.status, 400);
  assert.equal((await invalid.json()).error.code, "invalid_token");
});

test("unknown routes and wrong methods return JSON errors", async (t) => {
  const ctx = createContext(t);
  const cases = [
    ["GET", "/v1/live-activities/tokens", 405, "method_not_allowed"],
    ["GET", "/v1/live-activities/push", 405, "method_not_allowed"],
    ["POST", "/health", 405, "method_not_allowed"],
    ["GET", `/v1/live-activities/tokens/${TEST_TOKEN_A}`, 405, "method_not_allowed"],
    ["GET", "/v1/unknown", 404, "not_found"],
    ["POST", "/", 404, "not_found"],
    ["DELETE", "/v1/live-activities/tokens/a/b", 404, "not_found"],
  ];
  for (const [method, path, status, code] of cases) {
    const response = await handleRequest(jsonRequest(method, path), ctx.env, ctx.deps);
    assert.equal(response.status, status, `${method} ${path}`);
    assert.equal((await response.json()).error.code, code, `${method} ${path}`);
  }

  const methodResponse = await handleRequest(jsonRequest("GET", "/v1/live-activities/tokens"), ctx.env, ctx.deps);
  assert.equal(methodResponse.headers.get("allow"), "POST");
});

test("mock push previews the APNs request for activity tokens in the household", async (t) => {
  const ctx = createContext(t);
  await register(ctx, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1" });
  await register(ctx, { token: TEST_TOKEN_B, type: "push_to_start", householdId: "house-1" });
  await register(ctx, { token: TEST_TOKEN_C, type: "activity", householdId: "house-2" });

  const response = await pushUpdate(ctx);
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.ok, true);
  assert.equal(body.mode, "mock");
  assert.equal(body.event, "update");
  assert.equal(body.householdId, "house-1");
  assert.equal(body.tokenCount, 1);
  assert.equal(body.sent, 0);
  assert.equal(body.failed, 0);
  assert.equal(body.results.length, 1);
  assert.equal(body.results[0].tokenSuffix, TEST_TOKEN_A.slice(-8));
  assert.equal(body.results[0].ok, true);
  assert.equal(body.results[0].mock, true);
  assert.equal(body.results[0].request.method, "POST");
  assert.equal(body.results[0].request.url, "https://api.sandbox.push.apple.com/3/device/<token>");
  assert.equal(
    body.results[0].request.headers["apns-topic"],
    "com.example.errandpulse.push-type.liveactivity",
  );
  assert.equal(body.results[0].request.headers["apns-push-type"], "liveactivity");
  assert.equal(body.results[0].request.headers.authorization, "bearer <mock-provider-token>");
  assert.deepEqual(body.results[0].request.body, {
    aps: { timestamp: NOW_SECONDS, event: "update", "content-state": CONTENT_STATE },
  });
  assert.equal(JSON.stringify(body).includes(TEST_TOKEN_A), false);
  assert.equal(ctx.calls.length, 0);
});

test("mock push start uses push-to-start tokens, attributes, and alert", async (t) => {
  const ctx = createContext(t);
  await register(ctx, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1" });
  await register(ctx, { token: TEST_TOKEN_B, type: "push_to_start", householdId: "house-1" });

  const response = await push(ctx, {
    householdId: "house-1",
    event: "start",
    contentState: CONTENT_STATE,
    attributesType: "ErrandActivityAttributes",
    attributes: { householdName: "Home" },
    alert: { title: "New errand", body: "Buy milk" },
  });
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.mode, "mock");
  assert.equal(body.event, "start");
  assert.equal(body.tokenCount, 1);
  assert.equal(body.results[0].tokenSuffix, TEST_TOKEN_B.slice(-8));
  assert.equal(
    body.results[0].request.headers["apns-expiration"],
    String(NOW_SECONDS + 3600),
  );
  assert.deepEqual(body.results[0].request.body, {
    aps: {
      timestamp: NOW_SECONDS,
      event: "start",
      "content-state": CONTENT_STATE,
      "attributes-type": "ErrandActivityAttributes",
      attributes: { householdName: "Home" },
      alert: { title: "New errand", body: "Buy milk" },
    },
  });
  assert.equal(ctx.calls.length, 0);
});

test("mock push end carries the dismissal date, and an empty household has no results", async (t) => {
  const ctx = createContext(t);
  await register(ctx, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1" });

  const response = await push(ctx, {
    householdId: "house-1",
    event: "end",
    contentState: CONTENT_STATE,
    dismissalDate: NOW_SECONDS + 600,
  });
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.tokenCount, 1);
  assert.equal(body.results[0].request.body.aps.event, "end");
  assert.equal(body.results[0].request.body.aps["dismissal-date"], NOW_SECONDS + 600);

  const emptyResponse = await push(
    ctx,
    { householdId: "house-missing", event: "update", contentState: CONTENT_STATE },
  );
  assert.equal(emptyResponse.status, 200);
  const emptyBody = await emptyResponse.json();
  assert.equal(emptyBody.ok, true);
  assert.equal(emptyBody.tokenCount, 0);
  assert.deepEqual(emptyBody.results, []);
});

test("mock push validates included fields and the payload size", async (t) => {
  const ctx = createContext(t);
  const cases = [
    { contentState: CONTENT_STATE, event: "update" },
    { householdId: "house-1", event: "later", contentState: CONTENT_STATE },
    { householdId: "house-1", event: "update", contentState: [] },
    { householdId: "house-1", event: "update", contentState: CONTENT_STATE, extra: true },
    { householdId: "house-1", event: "start", contentState: CONTENT_STATE, attributesType: "A", attributes: {} },
    { householdId: "house-1", event: "update", contentState: CONTENT_STATE, attributesType: "A" },
    { householdId: "house-1", event: "update", contentState: CONTENT_STATE, attributes: {} },
    { householdId: "house-1", event: "update", contentState: CONTENT_STATE, alert: { title: "Hi", badge: 1 } },
    { householdId: "house-1", event: "update", contentState: CONTENT_STATE, alert: {} },
    { householdId: "house-1", event: "update", contentState: CONTENT_STATE, alert: { title: "Hi", body: "" } },
    { householdId: "house-1", event: "update", contentState: CONTENT_STATE, staleDate: 1.5 },
    { householdId: "house-1", event: "update", contentState: CONTENT_STATE, dismissalDate: "soon" },
    { householdId: "", event: "update", contentState: CONTENT_STATE },
  ];
  for (const body of cases) {
    const response = await push(ctx, body);
    assert.equal(response.status, 400, JSON.stringify(body));
    assert.equal((await response.json()).error.code, "invalid_request");
  }

  const startWithoutAlert = await push(ctx, {
    householdId: "house-1",
    event: "start",
    contentState: CONTENT_STATE,
    attributesType: "ErrandActivityAttributes",
    attributes: {},
  });
  assert.equal(startWithoutAlert.status, 400);

  const tooLarge = await push(ctx, {
    householdId: "house-1",
    event: "update",
    contentState: { blob: "x".repeat(5000) },
  });
  assert.equal(tooLarge.status, 400);
  assert.equal((await tooLarge.json()).error.code, "payload_too_large");
  assert.equal(ctx.calls.length, 0);
});

test("mock push requires the bearer key when PUSH_API_KEY is set", async (t) => {
  const ctx = createContext(t, { PUSH_API_KEY: "mock-secret" });
  await register(ctx, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1" });

  const missing = await pushUpdate(ctx);
  assert.equal(missing.status, 401);
  assert.equal((await missing.json()).error.code, "unauthorized");

  const wrong = await pushUpdate(ctx, { authorization: "Bearer nope" });
  assert.equal(wrong.status, 401);

  const good = await pushUpdate(ctx, { authorization: "Bearer mock-secret" });
  assert.equal(good.status, 200);
  assert.equal((await good.json()).mode, "mock");
  assert.equal(ctx.calls.length, 0);
});

test("push returns a clear error when the APNs configuration is incomplete", async (t) => {
  const ctx = createContext(t, { APNS_KEY_ID: "KEY1234567", APNS_ENVIRONMENT: "production" });
  const response = await pushUpdate(ctx, { authorization: "Bearer anything" });
  assert.equal(response.status, 503);
  const body = await response.json();
  assert.equal(body.error.code, "apns_config_incomplete");
  assert.deepEqual(body.error.details, { missing: ["APNS_TEAM_ID", "APNS_PRIVATE_KEY"], invalid: [] });
  assert.equal(JSON.stringify(body).includes("KEY1234567"), false);
  assert.equal(ctx.calls.length, 0);
});
