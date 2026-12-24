import { buildApnsHeaders, buildApnsPayload, getCachedProviderToken, readApnsConfig } from "./apns.js";
import {
  TOKEN_TYPES,
  deleteToken,
  listTokens,
  normalizeHouseholdId,
  normalizeToken,
  upsertToken,
} from "./tokens.js";

const MAX_BODY_BYTES = 16 * 1024;
const MAX_APNS_PAYLOAD_BYTES = 4096;
const PUSH_EVENTS = Object.freeze(["start", "update", "end"]);
const PUSH_FIELDS = new Set([
  "householdId",
  "event",
  "contentState",
  "alert",
  "staleDate",
  "dismissalDate",
  "attributesType",
  "attributes",
]);
const ALERT_FIELDS = new Set(["title", "body", "sound"]);

function json(body, status = 200, headers = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      ...headers,
    },
  });
}

function errorJson(status, code, message, details) {
  const error = { code, message };
  if (details !== undefined) error.details = details;
  return json({ error }, status);
}

function methodNotAllowed(allowed) {
  return json(
    { error: { code: "method_not_allowed", message: `Use ${allowed.join(" or ")} for this path.` } },
    405,
    { allow: allowed.join(", ") },
  );
}

function isPlainObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

async function readJsonBody(request) {
  const text = await request.text();
  const bytes = new TextEncoder().encode(text).length;
  if (bytes > MAX_BODY_BYTES) {
    return { error: errorJson(413, "request_too_large", `Request body must be at most ${MAX_BODY_BYTES} bytes.`) };
  }
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    return { error: errorJson(400, "invalid_json", "Request body must be valid JSON.") };
  }
  if (!isPlainObject(body)) {
    return { error: errorJson(400, "invalid_request", "Request body must be a JSON object.") };
  }
  return { body };
}

async function timingSafeEqual(a, b) {
  const encoder = new TextEncoder();
  const [hashA, hashB] = await Promise.all([
    crypto.subtle.digest("SHA-256", encoder.encode(a)),
    crypto.subtle.digest("SHA-256", encoder.encode(b)),
  ]);
  const bytesA = new Uint8Array(hashA);
  const bytesB = new Uint8Array(hashB);
  let difference = 0;
  for (let index = 0; index < bytesA.length; index += 1) {
    difference |= bytesA[index] ^ bytesB[index];
  }
  return difference === 0;
}

async function checkPushAuth(request, env) {
  const configured = typeof env.PUSH_API_KEY === "string" ? env.PUSH_API_KEY.trim() : "";
  if (!configured) return "not_configured";
  const header = request.headers.get("authorization") ?? "";
  const match = /^Bearer\s+(.+)$/i.exec(header.trim());
  if (!match) return "unauthorized";
  return (await timingSafeEqual(match[1].trim(), configured)) ? "authorized" : "unauthorized";
}

async function handleHealth(env) {
  const apnsConfig = readApnsConfig(env);
  let database = "ok";
  try {
    await env.DB.prepare("SELECT 1 AS ok").first();
  } catch {
    database = "error";
  }
  const ok = database === "ok" && apnsConfig.mode !== "misconfigured";
  const body = {
    ok,
    service: "errand-pulse-push",
    mode: apnsConfig.mode,
    apnsConfigured: apnsConfig.mode === "apns",
    pushApiKeyConfigured: Boolean(typeof env.PUSH_API_KEY === "string" && env.PUSH_API_KEY.trim()),
    database,
  };
  if (apnsConfig.mode === "misconfigured") {
    body.apnsConfig = { missing: apnsConfig.missing, invalid: apnsConfig.invalid };
  }
  return json(body, ok ? 200 : 503);
}

async function handleRegisterToken(request, env, nowIso) {
  const parsed = await readJsonBody(request);
  if (parsed.error) return parsed.error;

  const { token, type, householdId } = parsed.body;
  const normalizedToken = normalizeToken(token);
  if (!normalizedToken) {
    return errorJson(
      400,
      "invalid_token",
      "token must be a hexadecimal APNs token with an even number of digits (64 to 512 characters).",
    );
  }
  if (!TOKEN_TYPES.includes(type)) {
    return errorJson(400, "invalid_type", 'type must be "activity" or "push_to_start".');
  }
  const normalizedHouseholdId = normalizeHouseholdId(householdId);
  if (!normalizedHouseholdId) {
    return errorJson(400, "invalid_household_id", "householdId must be a non-empty string of at most 128 characters.");
  }

  await upsertToken(env.DB, {
    token: normalizedToken,
    type,
    householdId: normalizedHouseholdId,
    nowIso,
  });
  return json({
    ok: true,
    token: {
      suffix: normalizedToken.slice(-8),
      type,
      householdId: normalizedHouseholdId,
      updatedAt: nowIso,
    },
  });
}

async function handleDeleteToken(env, rawToken) {
  const token = normalizeToken(rawToken);
  if (!token) {
    return errorJson(
      400,
      "invalid_token",
      "token must be a hexadecimal APNs token with an even number of digits (64 to 512 characters).",
    );
  }
  const deleted = await deleteToken(env.DB, token);
  if (!deleted) {
    return errorJson(404, "token_not_found", "No registered Live Activity token matches this value.");
  }
  return json({ ok: true, deleted: true, token: { suffix: token.slice(-8) } });
}

function validateAlert(alert) {
  if (!isPlainObject(alert)) return "alert must be a JSON object.";
  const keys = Object.keys(alert);
  if (keys.length === 0) return "alert must include at least one of title, body, or sound.";
  for (const key of keys) {
    if (!ALERT_FIELDS.has(key)) return `alert.${key} is not supported.`;
    if (typeof alert[key] !== "string" || alert[key].trim().length === 0) {
      return `alert.${key} must be a non-empty string.`;
    }
  }
  return null;
}

function validatePushRequest(body) {
  for (const key of Object.keys(body)) {
    if (!PUSH_FIELDS.has(key)) return { error: `Unknown field: ${key}.` };
  }

  const householdId = normalizeHouseholdId(body.householdId);
  if (!householdId) return { error: "householdId must be a non-empty string of at most 128 characters." };
  if (!PUSH_EVENTS.includes(body.event)) return { error: 'event must be "start", "update", or "end".' };
  if (!isPlainObject(body.contentState)) return { error: "contentState must be a JSON object." };

  let alert;
  if (body.alert !== undefined) {
    const alertError = validateAlert(body.alert);
    if (alertError) return { error: alertError };
    alert = body.alert;
  }

  let attributesType;
  let attributes;
  if (body.event === "start") {
    if (typeof body.attributesType !== "string" || body.attributesType.trim().length === 0) {
      return { error: "attributesType is required for a start event." };
    }
    attributesType = body.attributesType.trim();
    if (attributesType.length > 128) return { error: "attributesType must be at most 128 characters." };
    if (!isPlainObject(body.attributes)) return { error: "attributes must be a JSON object for a start event." };
    if (!alert) return { error: "alert is required for a start event." };
    attributes = body.attributes;
  } else if (body.attributesType !== undefined || body.attributes !== undefined) {
    return { error: "attributesType and attributes are only allowed for a start event." };
  }

  for (const field of ["staleDate", "dismissalDate"]) {
    if (body[field] !== undefined && (!Number.isInteger(body[field]) || body[field] < 0)) {
      return { error: `${field} must be a non-negative integer Unix timestamp in seconds.` };
    }
  }

  return {
    request: {
      householdId,
      event: body.event,
      contentState: body.contentState,
      alert,
      staleDate: body.staleDate,
      dismissalDate: body.dismissalDate,
      attributesType,
      attributes,
    },
  };
}

async function handlePush(request, env, runtime) {
  const apnsConfig = readApnsConfig(env);
  if (apnsConfig.mode === "misconfigured") {
    return errorJson(
      503,
      "apns_config_incomplete",
      "APNs settings are incomplete. Set every required APNs secret, or remove them all to run in mock mode.",
      { missing: apnsConfig.missing, invalid: apnsConfig.invalid },
    );
  }

  const parsed = await readJsonBody(request);
  if (parsed.error) return parsed.error;
  const validation = validatePushRequest(parsed.body);
  if (validation.error) return errorJson(400, "invalid_request", validation.error);
  const pushRequest = validation.request;

  const nowSeconds = Math.floor(runtime.now() / 1000);
  const payload = buildApnsPayload(pushRequest, nowSeconds);
  const payloadBytes = new TextEncoder().encode(JSON.stringify(payload)).length;
  if (payloadBytes > MAX_APNS_PAYLOAD_BYTES) {
    return errorJson(
      400,
      "payload_too_large",
      `The APNs Live Activity payload must be at most ${MAX_APNS_PAYLOAD_BYTES} bytes (got ${payloadBytes}).`,
    );
  }

  const auth = await checkPushAuth(request, env);
  if (auth === "unauthorized") {
    return errorJson(401, "unauthorized", "Missing or invalid bearer token in the Authorization header.");
  }
  if (apnsConfig.mode === "apns" && auth === "not_configured") {
    return errorJson(
      503,
      "push_api_key_missing",
      "Set the PUSH_API_KEY secret before sending real APNs pushes. Mock mode works without it.",
    );
  }

  const tokenType = pushRequest.event === "start" ? "push_to_start" : "activity";
  const tokens = await listTokens(env.DB, { householdId: pushRequest.householdId, type: tokenType });
  const base = { event: pushRequest.event, householdId: pushRequest.householdId, tokenCount: tokens.length };

  if (apnsConfig.mode === "mock") {
    const previewHeaders = buildApnsHeaders(apnsConfig, "<mock-provider-token>", pushRequest, nowSeconds);
    const results = tokens.map((token) => ({
      tokenSuffix: token.slice(-8),
      ok: true,
      mock: true,
      request: {
        method: "POST",
        url: `${apnsConfig.origin}/3/device/<token>`,
        headers: previewHeaders,
        body: payload,
      },
    }));
    return json({ ok: true, mode: "mock", ...base, sent: 0, failed: 0, results });
  }

  if (tokens.length === 0) {
    return json({ ok: true, mode: "apns", ...base, sent: 0, failed: 0, removed: 0, results: [] });
  }

  const providerToken = await getCachedProviderToken(env.DB, apnsConfig, nowSeconds);
  const headers = buildApnsHeaders(apnsConfig, providerToken, pushRequest, nowSeconds);
  const body = JSON.stringify(payload);
  const results = [];
  let sent = 0;
  let failed = 0;
  let removed = 0;

  for (const token of tokens) {
    const tokenSuffix = token.slice(-8);
    try {
      const response = await runtime.fetch(`${apnsConfig.origin}/3/device/${token}`, {
        method: "POST",
        headers,
        body,
      });
      if (response.status === 200) {
        sent += 1;
        results.push({ tokenSuffix, ok: true, status: 200 });
        continue;
      }

      failed += 1;
      let reason = null;
      try {
        const errorBody = await response.json();
        if (errorBody && typeof errorBody.reason === "string") reason = errorBody.reason;
      } catch {
        // APNs did not return a JSON error body.
      }

      const invalidToken = response.status === 410 || reason === "BadDeviceToken";
      const result = { tokenSuffix, ok: false, status: response.status };
      if (reason) result.reason = reason;
      if (invalidToken) {
        const deleted = await deleteToken(env.DB, token);
        if (deleted) {
          removed += 1;
          result.tokenRemoved = true;
        }
      }
      results.push(result);
    } catch {
      failed += 1;
      results.push({ tokenSuffix, ok: false, status: 0, error: "network_error" });
    }
  }

  return json({ ok: failed === 0, mode: "apns", ...base, sent, failed, removed, results });
}

async function routeRequest(request, env, runtime) {
  const url = new URL(request.url);
  let pathname = url.pathname;
  if (pathname.length > 1 && pathname.endsWith("/")) pathname = pathname.slice(0, -1);
  const method = request.method.toUpperCase();

  if (pathname === "/health") {
    if (method !== "GET") return methodNotAllowed(["GET"]);
    return handleHealth(env);
  }

  if (pathname === "/v1/live-activities/tokens") {
    if (method !== "POST") return methodNotAllowed(["POST"]);
    return handleRegisterToken(request, env, new Date(runtime.now()).toISOString());
  }

  const tokenPrefix = "/v1/live-activities/tokens/";
  if (pathname.startsWith(tokenPrefix)) {
    if (method !== "DELETE") return methodNotAllowed(["DELETE"]);
    const rawToken = pathname.slice(tokenPrefix.length);
    if (!rawToken || rawToken.includes("/")) return errorJson(404, "not_found", "No route matches this path.");
    let decodedToken;
    try {
      decodedToken = decodeURIComponent(rawToken);
    } catch {
      return errorJson(400, "invalid_token", "The token in the path is not valid URL encoding.");
    }
    return handleDeleteToken(env, decodedToken);
  }

  if (pathname === "/v1/live-activities/push") {
    if (method !== "POST") return methodNotAllowed(["POST"]);
    return handlePush(request, env, runtime);
  }

  return errorJson(404, "not_found", "No route matches this path.");
}

export async function handleRequest(request, env, deps = {}) {
  const runtime = {
    fetch: deps.fetch ?? ((input, init) => fetch(input, init)),
    now: deps.now ?? (() => Date.now()),
    logger: deps.logger ?? console,
  };
  try {
    return await routeRequest(request, env, runtime);
  } catch (error) {
    runtime.logger.error("Unhandled push server error", error);
    return errorJson(500, "internal_error", "The push server could not complete the request.");
  }
}
