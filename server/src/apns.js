export const APNS_TOKEN_CACHE_TTL_SECONDS = 50 * 60;

const APNS_ORIGINS = Object.freeze({
  sandbox: "https://api.sandbox.push.apple.com",
  production: "https://api.push.apple.com",
});
const LIVE_ACTIVITY_TOPIC_SUFFIX = ".push-type.liveactivity";
const START_EXPIRATION_SECONDS = 60 * 60;

function clean(value) {
  return typeof value === "string" ? value.trim() : "";
}

/**
 * Reads APNs settings from Worker variables and secrets.
 *
 * Modes:
 * - "mock" when no APNs secrets are set. Nothing is sent to Apple.
 * - "misconfigured" when only some APNs secrets are set, or the environment is invalid.
 * - "apns" when all APNs secrets and the bundle ID are set.
 */
export function readApnsConfig(env) {
  const keyId = clean(env.APNS_KEY_ID);
  const teamId = clean(env.APNS_TEAM_ID);
  const privateKey = clean(env.APNS_PRIVATE_KEY);
  const bundleId = clean(env.APNS_BUNDLE_ID);
  const environment = (clean(env.APNS_ENVIRONMENT) || "sandbox").toLowerCase();

  const invalid = [];
  if (!Object.hasOwn(APNS_ORIGINS, environment)) invalid.push("APNS_ENVIRONMENT");

  const providedSecrets = [keyId, teamId, privateKey].filter(Boolean);
  if (providedSecrets.length === 0) {
    if (invalid.length > 0) return { mode: "misconfigured", missing: [], invalid };
    return {
      mode: "mock",
      environment,
      origin: APNS_ORIGINS[environment],
      topic: `${bundleId || "<APNS_BUNDLE_ID>"}${LIVE_ACTIVITY_TOPIC_SUFFIX}`,
    };
  }

  const missing = [];
  if (!keyId) missing.push("APNS_KEY_ID");
  if (!teamId) missing.push("APNS_TEAM_ID");
  if (!privateKey) missing.push("APNS_PRIVATE_KEY");
  if (!bundleId) missing.push("APNS_BUNDLE_ID");

  if (missing.length > 0 || invalid.length > 0) {
    return { mode: "misconfigured", missing, invalid };
  }

  return {
    mode: "apns",
    keyId,
    teamId,
    privateKey,
    bundleId,
    environment,
    origin: APNS_ORIGINS[environment],
    topic: `${bundleId}${LIVE_ACTIVITY_TOPIC_SUFFIX}`,
  };
}

function base64UrlEncode(input) {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : input;
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function decodePkcs8Pem(pem) {
  const normalized = typeof pem === "string" ? pem.replace(/\\n/g, "\n") : "";
  const match = normalized.match(/-----BEGIN PRIVATE KEY-----([\s\S]+?)-----END PRIVATE KEY-----/);
  if (!match) {
    throw new Error("APNS_PRIVATE_KEY must be a PKCS#8 PEM private key (.p8) with BEGIN PRIVATE KEY markers.");
  }
  const base64 = match[1].replace(/\s+/g, "");
  let binary;
  try {
    binary = atob(base64);
  } catch {
    throw new Error("APNS_PRIVATE_KEY contains invalid base64 data.");
  }
  const bytes = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index);
  return bytes;
}

/** Creates the ES256 provider JWT that APNs token-based authentication expects. */
export async function createProviderToken({ keyId, teamId, privateKey }, nowSeconds) {
  const header = base64UrlEncode(JSON.stringify({ alg: "ES256", kid: keyId }));
  const claims = base64UrlEncode(JSON.stringify({ iss: teamId, iat: nowSeconds }));
  const signingInput = `${header}.${claims}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    decodePkcs8Pem(privateKey),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(signingInput),
  );
  return `${signingInput}.${base64UrlEncode(new Uint8Array(signature))}`;
}

export function providerTokenCacheKey({ teamId, keyId }) {
  return `${teamId}:${keyId}`;
}

/** Reuses a cached APNs provider token for 50 minutes; refreshes it after that. */
export async function getCachedProviderToken(db, apnsConfig, nowSeconds) {
  const cacheKey = providerTokenCacheKey(apnsConfig);
  const cached = await db
    .prepare("SELECT provider_token, issued_at FROM apns_provider_tokens WHERE cache_key = ?")
    .bind(cacheKey)
    .first();
  if (cached && nowSeconds - cached.issued_at >= 0 && nowSeconds - cached.issued_at < APNS_TOKEN_CACHE_TTL_SECONDS) {
    return cached.provider_token;
  }

  const providerToken = await createProviderToken(apnsConfig, nowSeconds);
  await db
    .prepare(
      `INSERT INTO apns_provider_tokens (cache_key, provider_token, issued_at)
       VALUES (?, ?, ?)
       ON CONFLICT(cache_key) DO UPDATE SET
         provider_token = excluded.provider_token,
         issued_at = excluded.issued_at`,
    )
    .bind(cacheKey, providerToken, nowSeconds)
    .run();
  return providerToken;
}

export function buildApnsPayload(pushRequest, nowSeconds) {
  const aps = {
    timestamp: nowSeconds,
    event: pushRequest.event,
    "content-state": pushRequest.contentState,
  };
  if (pushRequest.event === "start") {
    aps["attributes-type"] = pushRequest.attributesType;
    aps.attributes = pushRequest.attributes;
  }
  if (pushRequest.alert !== undefined) aps.alert = pushRequest.alert;
  if (pushRequest.staleDate !== undefined) aps["stale-date"] = pushRequest.staleDate;
  if (pushRequest.dismissalDate !== undefined) aps["dismissal-date"] = pushRequest.dismissalDate;
  return { aps };
}

export function buildApnsHeaders(apnsConfig, providerToken, pushRequest, nowSeconds) {
  return {
    authorization: `bearer ${providerToken}`,
    "apns-topic": apnsConfig.topic,
    "apns-push-type": "liveactivity",
    "apns-priority": "10",
    "apns-expiration": String(pushRequest.event === "start" ? nowSeconds + START_EXPIRATION_SECONDS : 0),
    "content-type": "application/json",
  };
}
