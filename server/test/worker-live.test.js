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

const NOW_SECONDS = Math.floor(Date.parse("2026-12-24T12:00:00.000Z") / 1000);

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

test("live push sends signed APNs requests to every activity token", async (t) => {
  const ctx = createContext(t, LIVE_ENV);
  await register(ctx, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1" });
  await register(ctx, { token: TEST_TOKEN_B, type: "activity", householdId: "house-1" });
  await register(ctx, { token: TEST_TOKEN_C, type: "push_to_start", householdId: "house-1" });

  const response = await pushUpdate(ctx, { authorization: "Bearer push-secret" });
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.ok, true);
  assert.equal(body.mode, "apns");
  assert.equal(body.event, "update");
  assert.equal(body.householdId, "house-1");
  assert.equal(body.tokenCount, 2);
  assert.equal(body.sent, 2);
  assert.equal(body.failed, 0);
  assert.equal(body.removed, 0);
  assert.equal(body.results.length, 2);
  assert.deepEqual(
    body.results.map((result) => result.tokenSuffix).sort(),
    [TEST_TOKEN_A.slice(-8), TEST_TOKEN_B.slice(-8)].sort(),
  );

  assert.equal(ctx.calls.length, 2);
  assert.deepEqual(
    ctx.calls.map((call) => call.url).sort(),
    [
      `https://api.push.apple.com/3/device/${TEST_TOKEN_A}`,
      `https://api.push.apple.com/3/device/${TEST_TOKEN_B}`,
    ],
  );

  const publicKey = createPublicKey(TEST_PUBLIC_KEY);
  for (const call of ctx.calls) {
    assert.equal(call.init.method, "POST");
    const { header, claims, signingInput, signature } = decodeJwt(
      call.init.headers.authorization.replace(/^bearer /, ""),
    );
    assert.deepEqual(header, { alg: "ES256", kid: "KEY1234567" });
    assert.equal(claims.iss, "TEAM123456");
    assert.equal(claims.iat, NOW_SECONDS);
    assert.equal(
      verify("sha256", Buffer.from(signingInput), { key: publicKey, dsaEncoding: "ieee-p1363" }, signature),
      true,
    );
    assert.equal(call.init.headers["apns-topic"], "com.example.errandpulse.push-type.liveactivity");
    assert.equal(call.init.headers["apns-push-type"], "liveactivity");
    assert.equal(call.init.headers["apns-priority"], "10");
    assert.equal(call.init.headers["apns-expiration"], "0");
    assert.equal(call.init.headers["content-type"], "application/json");
    assert.deepEqual(JSON.parse(call.init.body), {
      aps: { timestamp: NOW_SECONDS, event: "update", "content-state": CONTENT_STATE },
    });
  }
});

test("live push reuses the cached provider token and refreshes it after 50 minutes", async (t) => {
  const ctx = createContext(t, LIVE_ENV);
  await register(ctx, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1" });
  const headers = { authorization: "Bearer push-secret" };

  await (await pushUpdate(ctx, headers)).json();
  const firstAuthorization = ctx.calls[0].init.headers.authorization;

  ctx.advanceSeconds(60);
  await (await pushUpdate(ctx, headers)).json();
  assert.equal(ctx.calls[1].init.headers.authorization, firstAuthorization);
  const cached = await ctx.db.prepare("SELECT COUNT(*) AS count FROM apns_provider_tokens").first();
  assert.equal(cached.count, 1);

  ctx.advanceSeconds(3000);
  await (await pushUpdate(ctx, headers)).json();
  const refreshedAuthorization = ctx.calls[2].init.headers.authorization;
  assert.notEqual(refreshedAuthorization, firstAuthorization);
  assert.equal(
    decodeJwt(refreshedAuthorization.replace(/^bearer /, "")).claims.iat,
    NOW_SECONDS + 60 + 3000,
  );
});

test("live push fails closed without PUSH_API_KEY and rejects a wrong bearer key", async (t) => {
  const withoutKey = createContext(t, { ...LIVE_ENV, PUSH_API_KEY: "" });
  await register(withoutKey, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1" });
  const noKeyResponse = await pushUpdate(withoutKey, { authorization: "Bearer anything" });
  assert.equal(noKeyResponse.status, 503);
  assert.equal((await noKeyResponse.json()).error.code, "push_api_key_missing");
  assert.equal(withoutKey.calls.length, 0);
  const cached = await withoutKey.db.prepare("SELECT COUNT(*) AS count FROM apns_provider_tokens").first();
  assert.equal(cached.count, 0);

  const withKey = createContext(t, LIVE_ENV);
  await register(withKey, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1" });
  const missing = await pushUpdate(withKey);
  assert.equal(missing.status, 401);
  assert.equal((await missing.json()).error.code, "unauthorized");

  const wrong = await pushUpdate(withKey, { authorization: "Bearer nope" });
  assert.equal(wrong.status, 401);
  assert.equal(withKey.calls.length, 0);
});

test("live push with no tokens calls no APNs endpoint and creates no provider token", async (t) => {
  const ctx = createContext(t, LIVE_ENV);
  const response = await pushUpdate(ctx, { authorization: "Bearer push-secret" });
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.ok, true);
  assert.equal(body.mode, "apns");
  assert.equal(body.tokenCount, 0);
  assert.equal(body.sent, 0);
  assert.equal(body.failed, 0);
  assert.equal(body.removed, 0);
  assert.deepEqual(body.results, []);
  assert.equal(ctx.calls.length, 0);
  const cached = await ctx.db.prepare("SELECT COUNT(*) AS count FROM apns_provider_tokens").first();
  assert.equal(cached.count, 0);
});

test("live push start uses push-to-start tokens", async (t) => {
  const ctx = createContext(t, LIVE_ENV);
  await register(ctx, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1" });
  await register(ctx, { token: TEST_TOKEN_B, type: "push_to_start", householdId: "house-1" });

  const response = await push(
    ctx,
    {
      householdId: "house-1",
      event: "start",
      contentState: CONTENT_STATE,
      attributesType: "ErrandActivityAttributes",
      attributes: { householdName: "Home" },
      alert: { title: "New errand", body: "Buy milk" },
    },
    { authorization: "Bearer push-secret" },
  );
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.tokenCount, 1);
  assert.equal(body.sent, 1);
  assert.equal(body.results[0].tokenSuffix, TEST_TOKEN_B.slice(-8));
  assert.equal(ctx.calls.length, 1);
  assert.equal(ctx.calls[0].url, `https://api.push.apple.com/3/device/${TEST_TOKEN_B}`);
  assert.equal(ctx.calls[0].init.headers["apns-expiration"], String(NOW_SECONDS + 3600));
  assert.deepEqual(JSON.parse(ctx.calls[0].init.body).aps.attributes, { householdName: "Home" });
});

test("live push removes tokens that APNs reports as invalid", async (t) => {
  const ctx = createContext(t, LIVE_ENV);
  await register(ctx, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1" });
  await register(ctx, { token: TEST_TOKEN_B, type: "activity", householdId: "house-1" });
  await register(ctx, { token: TEST_TOKEN_C, type: "activity", householdId: "house-1" });

  ctx.respondWith(async (url) => {
    if (url.endsWith(TEST_TOKEN_A)) return new Response(null, { status: 200 });
    if (url.endsWith(TEST_TOKEN_B)) return new Response(JSON.stringify({ reason: "Unregistered" }), { status: 410 });
    return new Response(JSON.stringify({ reason: "BadDeviceToken" }), { status: 400 });
  });

  const response = await pushUpdate(ctx, { authorization: "Bearer push-secret" });
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.ok, false);
  assert.equal(body.tokenCount, 3);
  assert.equal(body.sent, 1);
  assert.equal(body.failed, 2);
  assert.equal(body.removed, 2);
  assert.deepEqual(body.results, [
    { tokenSuffix: TEST_TOKEN_A.slice(-8), ok: true, status: 200 },
    {
      tokenSuffix: TEST_TOKEN_B.slice(-8),
      ok: false,
      status: 410,
      reason: "Unregistered",
      tokenRemoved: true,
    },
    {
      tokenSuffix: TEST_TOKEN_C.slice(-8),
      ok: false,
      status: 400,
      reason: "BadDeviceToken",
      tokenRemoved: true,
    },
  ]);

  const rows = await ctx.db.prepare("SELECT token FROM live_activity_tokens ORDER BY token").all();
  assert.deepEqual(rows.results.map((row) => row.token), [TEST_TOKEN_A]);

  ctx.advanceSeconds(60);
  const second = await pushUpdate(ctx, { authorization: "Bearer push-secret" });
  const secondBody = await second.json();
  assert.equal(secondBody.tokenCount, 1);
  assert.equal(secondBody.sent, 1);
  assert.equal(ctx.calls.length, 4);
  assert.equal(ctx.calls[3].url, `https://api.push.apple.com/3/device/${TEST_TOKEN_A}`);
});

test("live push keeps a token when APNs returns another error", async (t) => {
  const ctx = createContext(t, LIVE_ENV);
  await register(ctx, { token: TEST_TOKEN_D, type: "activity", householdId: "house-1" });
  ctx.respondWith(async () => new Response(JSON.stringify({ reason: "InternalServerError" }), { status: 500 }));

  const response = await pushUpdate(ctx, { authorization: "Bearer push-secret" });
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.ok, false);
  assert.equal(body.sent, 0);
  assert.equal(body.failed, 1);
  assert.equal(body.removed, 0);
  assert.deepEqual(body.results, [
    { tokenSuffix: TEST_TOKEN_D.slice(-8), ok: false, status: 500, reason: "InternalServerError" },
  ]);

  const rows = await ctx.db.prepare("SELECT COUNT(*) AS count FROM live_activity_tokens").first();
  assert.equal(rows.count, 1);
});

test("live push reports network errors and keeps the token", async (t) => {
  const ctx = createContext(t, LIVE_ENV);
  await register(ctx, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1" });
  ctx.deps.fetch = async () => {
    throw new TypeError("network down");
  };

  const response = await pushUpdate(ctx, { authorization: "Bearer push-secret" });
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.ok, false);
  assert.equal(body.sent, 0);
  assert.equal(body.failed, 1);
  assert.equal(body.removed, 0);
  assert.deepEqual(body.results, [
    { tokenSuffix: TEST_TOKEN_A.slice(-8), ok: false, status: 0, error: "network_error" },
  ]);

  const rows = await ctx.db.prepare("SELECT COUNT(*) AS count FROM live_activity_tokens").first();
  assert.equal(rows.count, 1);
});

test("unexpected errors return a generic 500 response", async (t) => {
  const ctx = createContext(t);
  ctx.env.DB = {
    prepare() {
      throw new Error("secret database detail");
    },
  };
  const response = await register(ctx, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1" });
  assert.equal(response.status, 500);
  const body = await response.json();
  assert.equal(body.error.code, "internal_error");
  assert.equal(JSON.stringify(body).includes("secret database detail"), false);
});
