/**
 * TodayNote Sync — Cloudflare Worker (KV backed)
 *
 * TodayNote iOS 앱(아이폰·아이패드)과 피클이 오늘의 노트 데이터를 주고받는 동기화 서버.
 *
 * 인증
 *  - /api/data        : Authorization: Bearer <SYNC_TOKEN>   (동기화 코드, Worker 시크릿)
 *  - /api/google/data : Authorization: Bearer <Google ID 토큰> (선택: 같은 Google 계정끼리 자동 매칭)
 *  - /health          : 공개 상태 확인
 *
 * 저장소: KV 바인딩 TODAY_NOTE_KV
 *  - "data"          : 동기화 코드 사용자의 TodayNoteData JSON
 *  - "google:<sub>"  : Google 계정(sub)별 TodayNoteData JSON
 *
 * 병합: 항목별 id + updatedAt(마지막 수정 시각, ms) 기준. 삭제는 deleted=true 표시로 남겨
 * 두 기기 중 하나가 지운 항목이 다른 기기에서 되살아나지 않게 한다.
 */

const MAX_BODY_BYTES = 1024 * 1024; // 1MB
const KV_DATA_KEY = "data";
const GOOGLE_KEY_PREFIX = "google:";

export default {
  async fetch(request, env) {
    try {
      const url = new URL(request.url);
      const path = url.pathname.replace(/\/+$/, "") || "/";

      if (request.method === "OPTIONS") {
        return new Response(null, { status: 204, headers: corsHeaders() });
      }

      if (path === "/" && request.method === "GET") {
        return json({
          ok: true,
          service: "today-note-sync",
          version: "2026-12-24.2",
          time: new Date().toISOString(),
          endpoints: ["/health", "/api/data", "/api/google/data"],
        });
      }

      if (path === "/health" && request.method === "GET") {
        const stored = await env.TODAY_NOTE_KV.get(KV_DATA_KEY, "json");
        return json({
          ok: true,
          service: "today-note-sync",
          version: "2026-12-24.2",
          time: new Date().toISOString(),
          hasData: !!stored,
          updatedAt: stored?.updatedAt ?? null,
          todoCount: Array.isArray(stored?.todos) ? stored.todos.filter((t) => !t.deleted).length : 0,
        });
      }

      if (path === "/api/data") {
        const authError = await checkTokenAuth(request, env);
        if (authError) return authError;
        if (request.method === "GET") return await handleGet(env, KV_DATA_KEY);
        if (request.method === "POST") return await handlePost(request, env, KV_DATA_KEY);
        if (request.method === "DELETE") return await handleDelete(env, KV_DATA_KEY);
        return methodNotAllowed();
      }

      if (path === "/api/google/data") {
        const identity = await checkGoogleAuth(request, env);
        if (identity instanceof Response) return identity;
        const key = GOOGLE_KEY_PREFIX + identity.sub;
        if (request.method === "GET") return await handleGet(env, key);
        if (request.method === "POST") return await handlePost(request, env, key);
        if (request.method === "DELETE") return await handleDelete(env, key);
        return methodNotAllowed();
      }

      return json({ ok: false, error: "not_found" }, 404);
    } catch (error) {
      return json({ ok: false, error: "internal_error", message: String(error?.message ?? error) }, 500);
    }
  },
};

// ---------------------------------------------------------------------------
// 인증
// ---------------------------------------------------------------------------

async function checkTokenAuth(request, env) {
  const expected = typeof env.SYNC_TOKEN === "string" ? env.SYNC_TOKEN : "";
  if (expected.length < 16) {
    return json({ ok: false, error: "server_not_configured", message: "SYNC_TOKEN secret is missing" }, 503);
  }
  const header = request.headers.get("Authorization") || "";
  const match = /^Bearer\s+(.+)$/i.exec(header.trim());
  if (!match) {
    return json({ ok: false, error: "unauthorized", message: "Authorization: Bearer <token> required" }, 401);
  }
  const same = await constantTimeEqual(match[1].trim(), expected);
  if (!same) {
    return json({ ok: false, error: "unauthorized", message: "Invalid sync code" }, 401);
  }
  return null;
}

async function checkGoogleAuth(request, env) {
  const header = request.headers.get("Authorization") || "";
  const match = /^Bearer\s+(.+)$/i.exec(header.trim());
  if (!match) {
    return json({ ok: false, error: "unauthorized", message: "Authorization: Bearer <google id token> required" }, 401);
  }
  const configuredClientId = typeof env.GOOGLE_CLIENT_ID === "string" ? env.GOOGLE_CLIENT_ID.trim() : "";
  if (!configuredClientId) {
    return json({
      ok: false,
      error: "google_not_configured",
      message: "Google login sync is not configured on this server (GOOGLE_CLIENT_ID secret is missing).",
    }, 503);
  }

  const token = match[1].trim();
  let info;
  try {
    const resp = await fetch("https://oauth2.googleapis.com/tokeninfo?id_token=" + encodeURIComponent(token));
    if (!resp.ok) {
      return json({ ok: false, error: "unauthorized", message: "Google token is invalid or expired" }, 401);
    }
    info = await resp.json();
  } catch (error) {
    return json({ ok: false, error: "google_verification_failed", message: String(error?.message ?? error) }, 502);
  }

  const issOk = info.iss === "https://accounts.google.com" || info.iss === "accounts.google.com";
  const expired = !info.exp || Number(info.exp) * 1000 < Date.now();
  const emailVerified = info.email_verified === true || info.email_verified === "true";
  if (!issOk || expired || !info.sub || info.aud !== configuredClientId || !emailVerified) {
    return json({ ok: false, error: "unauthorized", message: "Google token did not pass verification" }, 401);
  }
  return { sub: String(info.sub), email: String(info.email || "") };
}

async function constantTimeEqual(a, b) {
  const enc = new TextEncoder();
  const [ha, hb] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(a)),
    crypto.subtle.digest("SHA-256", enc.encode(b)),
  ]);
  const ba = new Uint8Array(ha);
  const bb = new Uint8Array(hb);
  let diff = 0;
  for (let i = 0; i < ba.length; i++) diff |= ba[i] ^ bb[i];
  return diff === 0 && a.length === b.length;
}

// ---------------------------------------------------------------------------
// GET / POST
// ---------------------------------------------------------------------------

async function handleGet(env, key) {
  const stored = await env.TODAY_NOTE_KV.get(key, "json");
  if (!stored) {
    return json({ ok: true, exists: false, updatedAt: null, data: null });
  }
  return json({ ok: true, exists: true, updatedAt: stored.updatedAt ?? null, data: stored });
}

async function handleDelete(env, key) {
  await env.TODAY_NOTE_KV.delete(key);
  return json({ ok: true, deleted: true });
}

async function handlePost(request, env, key) {
  const lengthHeader = Number(request.headers.get("content-length") || "0");
  if (lengthHeader > MAX_BODY_BYTES) {
    return json({ ok: false, error: "payload_too_large", message: "Body is too large" }, 413);
  }
  const text = await request.text();
  if (text.length > MAX_BODY_BYTES) {
    return json({ ok: false, error: "payload_too_large", message: "Body is too large" }, 413);
  }
  let parsed;
  try {
    parsed = JSON.parse(text);
  } catch {
    return json({ ok: false, error: "invalid_json", message: "Body must be JSON" }, 400);
  }
  const incoming = normalizeData(parsed);
  if (!incoming) {
    return json({ ok: false, error: "invalid_data", message: "Expected TodayNote data object" }, 400);
  }

  const existing = await env.TODAY_NOTE_KV.get(key, "json");
  const merged = existing ? mergeData(existing, incoming) : incoming;
  await env.TODAY_NOTE_KV.put(key, JSON.stringify(merged));
  return json({ ok: true, updatedAt: merged.updatedAt ?? null, data: merged });
}

function normalizeData(input) {
  if (!input || typeof input !== "object" || Array.isArray(input)) return null;
  const source = input.data && typeof input.data === "object" && !Array.isArray(input.data) ? input.data : input;
  const hasAny = ["categories", "todos", "routines", "routineChecks", "diaries", "settings"].some((k) => k in source);
  if (!hasAny) return null;
  const now = Date.now();
  return {
    schemaVersion: Number(source.schemaVersion) || 1,
    categories: Array.isArray(source.categories) ? source.categories : [],
    todos: Array.isArray(source.todos) ? source.todos : [],
    routines: Array.isArray(source.routines) ? source.routines : [],
    routineChecks: Array.isArray(source.routineChecks) ? source.routineChecks : [],
    diaries: Array.isArray(source.diaries) ? source.diaries : [],
    settings: source.settings && typeof source.settings === "object"
      ? source.settings
      : { font: "jua", updatedAt: 0 },
    updatedAt: Number(source.updatedAt) || now,
  };
}

// ---------------------------------------------------------------------------
// 병합 (항목별 updatedAt 기준)
// ---------------------------------------------------------------------------

function mergeById(a, b) {
  const map = new Map();
  const order = [];
  for (const item of Array.isArray(a) ? a : []) {
    if (!item || item.id === undefined || item.id === null) continue;
    const id = String(item.id);
    if (!map.has(id)) order.push(id);
    map.set(id, item);
  }
  for (const item of Array.isArray(b) ? b : []) {
    if (!item || item.id === undefined || item.id === null) continue;
    const id = String(item.id);
    const current = map.get(id);
    if (!current) {
      order.push(id);
      map.set(id, item);
    } else if ((Number(item.updatedAt) || 0) > (Number(current.updatedAt) || 0)) {
      map.set(id, item);
    }
  }
  return order.map((id) => map.get(id));
}

function mergeData(a, b) {
  if (!a) return b;
  if (!b) return a;
  const aSettings = a.settings || { font: "jua", updatedAt: 0 };
  const bSettings = b.settings || { font: "jua", updatedAt: 0 };
  const settings = (Number(bSettings.updatedAt) || 0) > (Number(aSettings.updatedAt) || 0) ? bSettings : aSettings;
  return {
    schemaVersion: Math.max(Number(a.schemaVersion) || 1, Number(b.schemaVersion) || 1),
    categories: mergeById(a.categories, b.categories),
    todos: mergeById(a.todos, b.todos),
    routines: mergeById(a.routines, b.routines),
    routineChecks: mergeById(a.routineChecks, b.routineChecks),
    diaries: mergeById(a.diaries, b.diaries),
    settings,
    updatedAt: Math.max(Number(a.updatedAt) || 0, Number(b.updatedAt) || 0),
  };
}

// ---------------------------------------------------------------------------
// 응답 도우미
// ---------------------------------------------------------------------------

function corsHeaders() {
  return {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "GET, POST, DELETE, OPTIONS",
    "Access-Control-Allow-Headers": "Authorization, Content-Type",
  };
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store", ...corsHeaders() },
  });
}

function methodNotAllowed() {
  return json({ ok: false, error: "method_not_allowed" }, 405);
}
