import test from "node:test";
import assert from "node:assert/strict";
import { createPublicKey, verify } from "node:crypto";
import {
  APNS_TOKEN_CACHE_TTL_SECONDS,
  buildApnsHeaders,
  buildApnsPayload,
  createProviderToken,
  decodePkcs8Pem,
  getCachedProviderToken,
  readApnsConfig,
} from "../src/apns.js";
import { TestD1, TEST_PRIVATE_KEY, TEST_PUBLIC_KEY, decodeJwt } from "./helpers.js";

const APNS_SECRETS = {
  APNS_KEY_ID: "KEY1234567",
  APNS_TEAM_ID: "TEAM123456",
  APNS_PRIVATE_KEY: TEST_PRIVATE_KEY,
  APNS_BUNDLE_ID: "com.example.errandpulse",
};

test("readApnsConfig uses mock mode when no APNs secrets exist", () => {
  const config = readApnsConfig({ APNS_BUNDLE_ID: "com.example.errandpulse" });
  assert.deepEqual(config, {
    mode: "mock",
    environment: "sandbox",
    origin: "https://api.sandbox.push.apple.com",
    topic: "com.example.errandpulse.push-type.liveactivity",
  });
});

test("readApnsConfig uses mock mode with blank values and default environment", () => {
  const config = readApnsConfig({
    APNS_KEY_ID: "  ",
    APNS_TEAM_ID: "",
    APNS_PRIVATE_KEY: "",
    APNS_BUNDLE_ID: "com.real.app",
    APNS_ENVIRONMENT: "",
  });
  assert.equal(config.mode, "mock");
  assert.equal(config.environment, "sandbox");
  assert.equal(config.topic, "com.real.app.push-type.liveactivity");
});

test("readApnsConfig reads a complete production configuration", () => {
  const config = readApnsConfig({ ...APNS_SECRETS, APNS_ENVIRONMENT: "production" });
  assert.equal(config.mode, "apns");
  assert.equal(config.environment, "production");
  assert.equal(config.origin, "https://api.push.apple.com");
  assert.equal(config.topic, "com.example.errandpulse.push-type.liveactivity");
  assert.equal(config.keyId, "KEY1234567");
  assert.equal(config.teamId, "TEAM123456");
});

test("readApnsConfig reports partial APNs secrets as misconfigured", () => {
  const config = readApnsConfig({ APNS_KEY_ID: "KEY1234567", APNS_BUNDLE_ID: "com.example.errandpulse" });
  assert.equal(config.mode, "misconfigured");
  assert.deepEqual(config.missing, ["APNS_TEAM_ID", "APNS_PRIVATE_KEY"]);
  assert.deepEqual(config.invalid, []);
});

test("readApnsConfig reports a missing bundle ID when secrets exist", () => {
  const config = readApnsConfig({ APNS_KEY_ID: "KEY", APNS_TEAM_ID: "TEAM", APNS_PRIVATE_KEY: TEST_PRIVATE_KEY });
  assert.equal(config.mode, "misconfigured");
  assert.deepEqual(config.missing, ["APNS_BUNDLE_ID"]);
});

test("readApnsConfig rejects an unknown APNS_ENVIRONMENT in every mode", () => {
  const mockConfig = readApnsConfig({ APNS_ENVIRONMENT: "staging" });
  assert.deepEqual(mockConfig, { mode: "misconfigured", missing: [], invalid: ["APNS_ENVIRONMENT"] });

  const liveConfig = readApnsConfig({ ...APNS_SECRETS, APNS_ENVIRONMENT: "staging" });
  assert.equal(liveConfig.mode, "misconfigured");
  assert.deepEqual(liveConfig.invalid, ["APNS_ENVIRONMENT"]);
});

test("decodePkcs8Pem accepts escaped newlines from an environment variable", () => {
  const escaped = TEST_PRIVATE_KEY.replace(/\n/g, "\\n");
  const decoded = decodePkcs8Pem(escaped);
  assert.ok(decoded instanceof Uint8Array);
  assert.ok(decoded.length > 0);
  assert.deepEqual(decodePkcs8Pem(TEST_PRIVATE_KEY), decoded);
});

test("decodePkcs8Pem rejects values that are not PKCS#8 PEM keys", () => {
  assert.throws(() => decodePkcs8Pem("not a key"), /PKCS#8 PEM/);
  assert.throws(() => decodePkcs8Pem(""), /PKCS#8 PEM/);
  assert.throws(
    () => decodePkcs8Pem("-----BEGIN PRIVATE KEY-----\n!!!\n-----END PRIVATE KEY-----"),
    /invalid base64/,
  );
});

test("createProviderToken signs an ES256 JWT that verifies with the public key", async () => {
  const token = await createProviderToken(
    { keyId: "KEY1234567", teamId: "TEAM123456", privateKey: TEST_PRIVATE_KEY },
    1798113600,
  );
  assert.equal(token.split(".").length, 3);
  assert.doesNotMatch(token, /[+/=]/);

  const { header, claims, signingInput, signature } = decodeJwt(token);
  assert.deepEqual(header, { alg: "ES256", kid: "KEY1234567" });
  assert.deepEqual(claims, { iss: "TEAM123456", iat: 1798113600 });
  assert.equal(signature.length, 64);

  const publicKey = createPublicKey(TEST_PUBLIC_KEY);
  assert.equal(
    verify("sha256", Buffer.from(signingInput), { key: publicKey, dsaEncoding: "ieee-p1363" }, signature),
    true,
  );
  assert.equal(
    verify("sha256", Buffer.from(`${signingInput}x`), { key: publicKey, dsaEncoding: "ieee-p1363" }, signature),
    false,
  );
});

test("createProviderToken accepts a PEM with escaped newlines", async () => {
  const token = await createProviderToken(
    { keyId: "KEY1234567", teamId: "TEAM123456", privateKey: TEST_PRIVATE_KEY.replace(/\n/g, "\\n") },
    1798113600,
  );
  const { signingInput, signature } = decodeJwt(token);
  assert.equal(
    verify(
      "sha256",
      Buffer.from(signingInput),
      { key: createPublicKey(TEST_PUBLIC_KEY), dsaEncoding: "ieee-p1363" },
      signature,
    ),
    true,
  );
});

test("getCachedProviderToken reuses a token for 50 minutes and then refreshes", async (t) => {
  const db = new TestD1();
  t.after(() => db.close());
  const config = { keyId: "KEY1234567", teamId: "TEAM123456", privateKey: TEST_PRIVATE_KEY };
  const start = 1798113600;

  const first = await getCachedProviderToken(db, config, start);
  const reused = await getCachedProviderToken(db, config, start + 2999);
  assert.equal(reused, first);
  assert.equal(APNS_TOKEN_CACHE_TTL_SECONDS, 3000);

  const rows = await db.prepare("SELECT COUNT(*) AS count FROM apns_provider_tokens").first();
  assert.equal(rows.count, 1);

  const refreshed = await getCachedProviderToken(db, config, start + 3000);
  assert.notEqual(refreshed, first);
  assert.equal(decodeJwt(refreshed).claims.iat, start + 3000);

  const row = await db
    .prepare("SELECT issued_at FROM apns_provider_tokens WHERE cache_key = ?")
    .bind("TEAM123456:KEY1234567")
    .first();
  assert.equal(row.issued_at, start + 3000);

  const reusedAgain = await getCachedProviderToken(db, config, start + 3010);
  assert.equal(reusedAgain, refreshed);
});

test("buildApnsPayload builds update, start, and end payloads", () => {
  const contentState = { currentErrand: { id: "e1", title: "Buy milk" }, nextErrands: [] };

  const update = buildApnsPayload(
    { event: "update", contentState, staleDate: 1798117200, alert: { title: "Errand updated", body: "Buy milk" } },
    1798113600,
  );
  assert.deepEqual(update, {
    aps: {
      timestamp: 1798113600,
      event: "update",
      "content-state": contentState,
      "stale-date": 1798117200,
      alert: { title: "Errand updated", body: "Buy milk" },
    },
  });

  const start = buildApnsPayload(
    {
      event: "start",
      contentState,
      attributesType: "ErrandActivityAttributes",
      attributes: { householdName: "Home" },
      alert: { title: "New errand", body: "Buy milk" },
    },
    1798113600,
  );
  assert.equal(start.aps.event, "start");
  assert.equal(start.aps["attributes-type"], "ErrandActivityAttributes");
  assert.deepEqual(start.aps.attributes, { householdName: "Home" });
  assert.deepEqual(start.aps.alert, { title: "New errand", body: "Buy milk" });

  const end = buildApnsPayload({ event: "end", contentState, dismissalDate: 1798114200 }, 1798113600);
  assert.equal(end.aps.event, "end");
  assert.equal(end.aps["dismissal-date"], 1798114200);
  assert.equal("attributes" in end.aps, false);
  assert.equal("attributes-type" in end.aps, false);
});

test("buildApnsHeaders sets the Live Activity topic, push type, priority, and provider token", () => {
  const config = { topic: "com.example.errandpulse.push-type.liveactivity" };

  const updateHeaders = buildApnsHeaders(config, "jwt-token", { event: "update" }, 1798113600);
  assert.equal(updateHeaders.authorization, "bearer jwt-token");
  assert.equal(updateHeaders["apns-topic"], "com.example.errandpulse.push-type.liveactivity");
  assert.equal(updateHeaders["apns-push-type"], "liveactivity");
  assert.equal(updateHeaders["apns-priority"], "10");
  assert.equal(updateHeaders["apns-expiration"], "0");
  assert.equal(updateHeaders["content-type"], "application/json");

  const startHeaders = buildApnsHeaders(config, "jwt-token", { event: "start" }, 1798113600);
  assert.equal(startHeaders["apns-expiration"], String(1798113600 + 3600));
});
