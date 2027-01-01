/**
 * TodayNote Sync — Cloudflare Worker (KV backed)
 *
 * TodayNote iOS 앱(아이폰·아이패드)과 피클이 오늘의 노트 데이터를 주고받는 동기화 서버.
 *
 * 인증
 *  - /api/data          : Authorization: Bearer <SYNC_TOKEN>       (동기화 코드, Worker 시크릿)
 *  - /api/google/data   : Authorization: Bearer <Google ID 토큰>   (Google 계정별 노트)
 *  - /api/files...      : Authorization: Bearer <SYNC_TOKEN>       (비공개 첨부 파일)
 *  - /api/google/files..: Authorization: Bearer <Google ID 토큰>   (비공개 첨부 파일)
 *  - /health            : 공개 상태 확인 (데이터 개수만)
 *
 * 저장소: KV 바인딩 TODAY_NOTE_KV
 *  - "data"                  : 동기화 코드 사용자의 TodayNoteData JSON
 *  - "google:<sub>"          : (다른 Google 계정용) Google 계정(sub)별 TodayNoteData JSON
 *                              (소유자 이메일은 공용 "data" 하나로 합쳐 쓴다)
 *  - "f:<scope>:<id>:meta"   : 첨부 파일 메타데이터 JSON ({id, filename, mimeType, size, chunkSize,
 *                              chunkCount, uploadedAt, status: "uploading"|"ready"})
 *  - "f:<scope>:<id>:c:NNNNN": 첨부 파일 8 MiB 청크 (원본 바이트 그대로, KV 단일 값 25 MiB 제한 회피)
 *      scope = "shared" (동기화 코드·소유자 Google 계정 공용) 또는 "g-<sub>" (다른 Google 계정 전용)
 *
 * 첨부 파일 API (모두 인증 필수, 무인증은 401)
 *  - GET    /api/files                     : 올린 파일 목록
 *  - POST   /api/files/init                : {filename, mimeType, size} → {id, chunkSize, chunkCount} 업로드 시작
 *  - PUT    /api/files/:id/chunk/:index    : 0번부터 chunkCount-1까지 원본 바이트 업로드(Content-Type: application/octet-stream)
 *  - POST   /api/files/:id/complete        : 모든 청크 확인 후 ready 처리 → {file}
 *  - GET    /api/files/:id                 : 메타데이터
 *  - GET    /api/files/:id/content         : 원본 전체 스트리밍 (?download=1 이면 attachment)
 *  - GET    /api/files/:id/chunk/:index    : 청크 하나
 *  - DELETE /api/files/:id                 : 청크·메타 모두 삭제
 *  (/api/google/files... 는 위와 같은 경로·동작)
 *
 * 병합: 항목별 id + updatedAt(마지막 수정 시각, ms) 기준. 삭제는 deleted=true 표시로 남겨
 * 두 기기 중 하나가 지운 항목이 다른 기기에서 되살아나지 않게 한다.
 * TodoItem.attachments 배열은 항목 JSON의 일부로 함께 저장·병합되므로 따로 손대지 않아도 유실되지 않는다.
 */

const MAX_BODY_BYTES = 1024 * 1024; // 1MB (노트 JSON 본문)
const KV_DATA_KEY = "data";
const GOOGLE_KEY_PREFIX = "google:";
const OWNER_GOOGLE_EMAIL = "chltmddn000752@gmail.com";

// 첨부 파일 저장 (비공개): Cloudflare R2가 이 계정에서 열려 있지 않아 KV에 자동 청크 분할로 저장한다.
// KV 단일 값 제한 25 MiB보다 작은 8 MiB 단위로 나눠 올리고, 내려줄 때 이어 붙인다.
const FILE_CHUNK_SIZE = 8 * 1024 * 1024; // 8 MiB
const MAX_FILE_BYTES = 200 * 1024 * 1024; // 파일 하나 최대 200 MiB (전체는 KV 무료 한도 1GB 안)
const FILE_KEY_PREFIX = "f:";
const SCOPE_SHARED = "shared";
const WORKER_VERSION = "2027-01-02.1";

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
          version: WORKER_VERSION,
          time: new Date().toISOString(),
          endpoints: [
            "/health", "/api/data", "/api/google/data",
            "/api/files", "/api/google/files",
          ],
        });
      }

      if (path === "/health" && request.method === "GET") {
        const stored = await env.TODAY_NOTE_KV.get(KV_DATA_KEY, "json");
        return json({
          ok: true,
          service: "today-note-sync",
          version: WORKER_VERSION,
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
        const isOwner = identity.email.toLowerCase() === OWNER_GOOGLE_EMAIL;
        const googleKey = GOOGLE_KEY_PREFIX + identity.sub;
        const key = isOwner ? KV_DATA_KEY : googleKey;
        if (isOwner) {
          // One-time merge of any legacy google:<sub> record into shared "data"
          const legacy = await env.TODAY_NOTE_KV.get(googleKey, "json");
          if (legacy) {
            const shared = await env.TODAY_NOTE_KV.get(KV_DATA_KEY, "json");
            const merged = shared ? mergeData(shared, legacy) : legacy;
            await env.TODAY_NOTE_KV.put(KV_DATA_KEY, JSON.stringify(merged));
            await env.TODAY_NOTE_KV.delete(googleKey);
          }
        }
        if (request.method === "GET") return await handleGet(env, key);
        if (request.method === "POST") return await handlePost(request, env, key);
        if (request.method === "DELETE") return await handleDelete(env, key);
        return methodNotAllowed();
      }

      // ---- 첨부 파일: 동기화 코드 인증 → 공용(shared) 저장소 ----
      if (path === "/api/files" || path.startsWith("/api/files/")) {
        const authError = await checkTokenAuth(request, env);
        if (authError) return authError;
        const sub = path.slice("/api/files".length);
        return await handleFiles(request, env, url, sub, SCOPE_SHARED);
      }

      // ---- 첨부 파일: Google ID 토큰 인증 → 소유자는 공용, 다른 계정은 계정별 저장소 ----
      if (path === "/api/google/files" || path.startsWith("/api/google/files/")) {
        const identity = await checkGoogleAuth(request, env);
        if (identity instanceof Response) return identity;
        const isOwner = identity.email.toLowerCase() === OWNER_GOOGLE_EMAIL;
        const scope = isOwner ? SCOPE_SHARED : ("g-" + identity.sub);
        const sub = path.slice("/api/google/files".length);
        return await handleFiles(request, env, url, sub, scope);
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
// 노트 GET / POST / DELETE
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
      // 통째로 최신 항목을 쓴다 — TodoItem.attachments 배열도 항목의 일부라 그대로 보존된다.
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
// 첨부 파일 저장소 (KV 청크 분할)
// ---------------------------------------------------------------------------

function metaKey(scope, id) {
  return `${FILE_KEY_PREFIX}${scope}:${id}:meta`;
}

function chunkPrefix(scope, id) {
  return `${FILE_KEY_PREFIX}${scope}:${id}:c:`;
}

function chunkKey(scope, id, index) {
  return chunkPrefix(scope, id) + String(index).padStart(5, "0");
}

function normalizeFileId(raw) {
  return typeof raw === "string" && /^[a-z0-9]{8,64}$/i.test(raw) ? raw.toLowerCase() : null;
}

function sanitizeFilename(raw) {
  if (typeof raw !== "string") return "";
  // 제어문자 제거 후 앞뒤 공백 정리. KV 메타데이터(1KB)에 들어가므로 120자로 제한.
  const cleaned = raw.replace(/[\u0000-\u001f\u007f]/g, "").trim().slice(0, 120);
  return cleaned;
}

function sanitizeMime(raw) {
  const value = typeof raw === "string" ? raw.trim() : "";
  return /^[A-Za-z0-9!#$&^_.+-]+\/[A-Za-z0-9!#$&^_.+-]+$/.test(value) && value.length <= 120
    ? value
    : "application/octet-stream";
}

function publicFile(meta) {
  return {
    id: meta.id,
    filename: meta.filename,
    mimeType: meta.mimeType,
    size: meta.size,
    chunkSize: meta.chunkSize,
    chunkCount: meta.chunkCount,
    uploadedAt: meta.uploadedAt,
  };
}

function metaSummary(meta) {
  return {
    filename: meta.filename,
    mimeType: meta.mimeType,
    size: meta.size,
    chunkSize: meta.chunkSize,
    chunkCount: meta.chunkCount,
    uploadedAt: meta.uploadedAt,
    status: meta.status,
  };
}

async function handleFiles(request, env, url, sub, scope) {
  const method = request.method;

  if (sub === "" || sub === "/") {
    if (method === "GET") return await listFiles(env, scope);
    return methodNotAllowed();
  }

  if (sub === "/init") {
    if (method !== "POST") return methodNotAllowed();
    return await initFile(request, env, scope);
  }

  const parts = sub.split("/").filter((s) => s.length > 0);
  if (parts.length === 0) return json({ ok: false, error: "not_found" }, 404);
  const id = normalizeFileId(parts[0]);
  if (!id) return json({ ok: false, error: "not_found" }, 404);

  if (parts.length === 1) {
    if (method === "GET") return await getFileMeta(env, scope, id);
    if (method === "DELETE") return await deleteFile(env, scope, id);
    return methodNotAllowed();
  }

  if (parts.length === 2 && parts[1] === "content") {
    if (method === "GET" || method === "HEAD") {
      return await getFileContent(request, env, url, scope, id, method === "HEAD");
    }
    return methodNotAllowed();
  }

  if (parts.length === 2 && parts[1] === "complete") {
    if (method !== "POST") return methodNotAllowed();
    return await completeFile(env, scope, id);
  }

  if (parts.length === 3 && parts[1] === "chunk") {
    if (method === "PUT" || method === "POST") return await putChunk(request, env, scope, id, parts[2]);
    if (method === "GET") return await getChunk(env, scope, id, parts[2]);
    return methodNotAllowed();
  }

  return json({ ok: false, error: "not_found" }, 404);
}

async function listFiles(env, scope) {
  const prefix = `${FILE_KEY_PREFIX}${scope}:`;
  const files = [];
  let cursor;
  for (let page = 0; page < 5; page++) {
    const res = await env.TODAY_NOTE_KV.list({ prefix, cursor, limit: 1000 });
    for (const key of res.keys) {
      if (!key.name.endsWith(":meta")) continue;
      const m = key.metadata;
      if (!m || m.status !== "ready") continue;
      const id = key.name.slice(prefix.length, -":meta".length);
      files.push({
        id,
        filename: m.filename,
        mimeType: m.mimeType,
        size: m.size,
        chunkSize: m.chunkSize,
        chunkCount: m.chunkCount,
        uploadedAt: m.uploadedAt,
      });
    }
    if (res.list_complete || !res.cursor) break;
    cursor = res.cursor;
  }
  files.sort((a, b) => (b.uploadedAt || 0) - (a.uploadedAt || 0));
  return json({ ok: true, files, count: files.length, maxFileBytes: MAX_FILE_BYTES, chunkSize: FILE_CHUNK_SIZE });
}

async function initFile(request, env, scope) {
  const lengthHeader = Number(request.headers.get("content-length") || "0");
  if (lengthHeader > 64 * 1024) {
    return json({ ok: false, error: "payload_too_large", message: "init body is too large" }, 413);
  }
  let body;
  try {
    body = await request.json();
  } catch {
    return json({ ok: false, error: "invalid_json", message: "Body must be JSON" }, 400);
  }
  if (!body || typeof body !== "object" || Array.isArray(body)) {
    return json({ ok: false, error: "invalid_json", message: "Expected JSON object" }, 400);
  }

  const filename = sanitizeFilename(body.filename);
  if (!filename) return json({ ok: false, error: "invalid_filename", message: "filename is required" }, 400);

  const size = Number(body.size);
  if (!Number.isFinite(size) || !Number.isInteger(size) || size <= 0) {
    return json({ ok: false, error: "invalid_size", message: "size must be a positive integer (bytes)" }, 400);
  }
  if (size > MAX_FILE_BYTES) {
    return json({
      ok: false,
      error: "file_too_large",
      message: `파일은 한 개에 최대 ${Math.floor(MAX_FILE_BYTES / (1024 * 1024))}MB까지 올릴 수 있어요`,
      maxBytes: MAX_FILE_BYTES,
    }, 413);
  }

  const mimeType = sanitizeMime(body.mimeType);
  const id = crypto.randomUUID().replace(/-/g, "");
  const chunkCount = Math.ceil(size / FILE_CHUNK_SIZE);
  const now = Date.now();
  const meta = {
    id,
    filename,
    mimeType,
    size,
    chunkSize: FILE_CHUNK_SIZE,
    chunkCount,
    uploadedAt: now,
    status: "uploading",
  };
  await env.TODAY_NOTE_KV.put(metaKey(scope, id), JSON.stringify(meta), { metadata: metaSummary(meta) });
  return json({ ok: true, id, chunkSize: FILE_CHUNK_SIZE, chunkCount, uploadedAt: now });
}

function expectedChunkLength(meta, index) {
  if (index < meta.chunkCount - 1) return meta.chunkSize;
  return meta.size - meta.chunkSize * (meta.chunkCount - 1);
}

async function putChunk(request, env, scope, id, indexRaw) {
  if (!/^\d{1,5}$/.test(indexRaw)) {
    return json({ ok: false, error: "invalid_chunk_index" }, 400);
  }
  const index = Number(indexRaw);
  const meta = await env.TODAY_NOTE_KV.get(metaKey(scope, id), "json");
  if (!meta) return json({ ok: false, error: "not_found" }, 404);
  if (meta.status !== "uploading") {
    return json({ ok: false, error: "already_completed", message: "이미 업로드가 끝난 파일이에요" }, 409);
  }
  if (index < 0 || index >= meta.chunkCount) {
    return json({ ok: false, error: "invalid_chunk_index", chunkCount: meta.chunkCount }, 400);
  }

  const expected = expectedChunkLength(meta, index);
  const declared = Number(request.headers.get("content-length") || "0");
  if (declared && declared !== expected) {
    return json({ ok: false, error: "chunk_size_mismatch", index, expected, received: declared }, 400);
  }
  const buf = await request.arrayBuffer();
  if (buf.byteLength !== expected) {
    return json({ ok: false, error: "chunk_size_mismatch", index, expected, received: buf.byteLength }, 400);
  }

  await env.TODAY_NOTE_KV.put(chunkKey(scope, id, index), buf, { metadata: { len: buf.byteLength } });
  return json({ ok: true, index, received: buf.byteLength, total: meta.size, chunkCount: meta.chunkCount });
}

async function completeFile(env, scope, id) {
  const meta = await env.TODAY_NOTE_KV.get(metaKey(scope, id), "json");
  if (!meta) return json({ ok: false, error: "not_found" }, 404);
  if (meta.status === "ready") return json({ ok: true, file: publicFile(meta) });

  const prefix = chunkPrefix(scope, id);
  let cursor;
  let count = 0;
  let total = 0;
  for (let page = 0; page < 5; page++) {
    const res = await env.TODAY_NOTE_KV.list({ prefix, cursor, limit: 1000 });
    for (const key of res.keys) {
      count += 1;
      total += Number(key.metadata?.len ?? 0);
    }
    if (res.list_complete || !res.cursor) break;
    cursor = res.cursor;
  }
  if (count !== meta.chunkCount || total !== meta.size) {
    return json({
      ok: false,
      error: "incomplete_upload",
      message: "모든 청크가 올라오지 않았어요",
      receivedChunks: count,
      chunkCount: meta.chunkCount,
      receivedBytes: total,
      size: meta.size,
    }, 400);
  }

  const ready = { ...meta, status: "ready", uploadedAt: Date.now() };
  await env.TODAY_NOTE_KV.put(metaKey(scope, id), JSON.stringify(ready), { metadata: metaSummary(ready) });
  return json({ ok: true, file: publicFile(ready) });
}

async function getFileMeta(env, scope, id) {
  const meta = await env.TODAY_NOTE_KV.get(metaKey(scope, id), "json");
  if (!meta || meta.status !== "ready") return json({ ok: false, error: "not_found" }, 404);
  return json({ ok: true, file: publicFile(meta) });
}

function contentDisposition(filename, mode) {
  const safe = String(filename || "file").replace(/[\r\n"\\]/g, "_");
  const ascii = safe.replace(/[^\x20-\x7E]/g, "_");
  let encoded;
  try {
    encoded = encodeURIComponent(safe).replace(/['()*]/g, (c) => "%" + c.charCodeAt(0).toString(16).toUpperCase());
  } catch {
    encoded = ascii;
  }
  return `${mode}; filename="${ascii}"; filename*=UTF-8''${encoded}`;
}

async function getFileContent(request, env, url, scope, id, headOnly) {
  const meta = await env.TODAY_NOTE_KV.get(metaKey(scope, id), "json");
  if (!meta) return json({ ok: false, error: "not_found" }, 404);
  if (meta.status !== "ready") {
    return json({ ok: false, error: "not_ready", message: "업로드가 아직 끝나지 않았어요" }, 409);
  }
  const download = ["1", "true"].includes(String(url.searchParams.get("download") || "").toLowerCase());
  const headers = {
    "Content-Type": meta.mimeType || "application/octet-stream",
    "Content-Length": String(meta.size),
    "Content-Disposition": contentDisposition(meta.filename, download ? "attachment" : "inline"),
    "Cache-Control": "private, no-store",
    "Accept-Ranges": "none",
    "X-Content-Type-Options": "nosniff",
    ...corsHeaders(),
  };
  if (headOnly) return new Response(null, { status: 200, headers });

  let index = 0;
  const stream = new ReadableStream({
    async pull(controller) {
      if (index >= meta.chunkCount) {
        try { controller.close(); } catch (_) {}
        return;
      }
      try {
        const buf = await env.TODAY_NOTE_KV.get(chunkKey(scope, id, index), "arrayBuffer");
        if (!buf) {
          controller.error(new Error("missing_chunk_" + index));
          return;
        }
        controller.enqueue(new Uint8Array(buf));
        index += 1;
        if (index >= meta.chunkCount) controller.close();
      } catch (error) {
        controller.error(error);
      }
    },
  });
  return new Response(stream, { status: 200, headers });
}

async function getChunk(env, scope, id, indexRaw) {
  if (!/^\d{1,5}$/.test(indexRaw)) return json({ ok: false, error: "invalid_chunk_index" }, 400);
  const index = Number(indexRaw);
  const meta = await env.TODAY_NOTE_KV.get(metaKey(scope, id), "json");
  if (!meta || meta.status !== "ready") return json({ ok: false, error: "not_found" }, 404);
  if (index < 0 || index >= meta.chunkCount) return json({ ok: false, error: "invalid_chunk_index" }, 400);
  const buf = await env.TODAY_NOTE_KV.get(chunkKey(scope, id, index), "arrayBuffer");
  if (!buf) return json({ ok: false, error: "not_found" }, 404);
  return new Response(buf, {
    status: 200,
    headers: {
      "Content-Type": "application/octet-stream",
      "Content-Length": String(buf.byteLength),
      "Cache-Control": "private, no-store",
      ...corsHeaders(),
    },
  });
}

async function deleteFile(env, scope, id) {
  let deletedChunks = 0;
  console.log(`[files] delete ${scope}/${id}`);
  let cursor;
  for (let page = 0; page < 5; page++) {
    const res = await env.TODAY_NOTE_KV.list({ prefix: chunkPrefix(scope, id), cursor, limit: 1000 });
    // KV 바인딩의 배열 delete는 이 런타임에서 동작하지 않아(키가 남음) 청크를 하나씩 지운다.
    // 파일 하나 최대 25청크(200MiB/8MiB)라 서브리퀘스트 한도(무료 50) 안에 들어온다.
    for (const key of res.keys) {
      await env.TODAY_NOTE_KV.delete(key.name);
      deletedChunks += 1;
    }
    if (res.list_complete || !res.cursor) break;
    cursor = res.cursor;
  }
  const key = metaKey(scope, id);
  const existing = await env.TODAY_NOTE_KV.get(key);
  await env.TODAY_NOTE_KV.delete(key);
  return json({ ok: true, deleted: !!existing || deletedChunks > 0, deletedChunks });
}

// ---------------------------------------------------------------------------
// 응답 도우미
// ---------------------------------------------------------------------------

function corsHeaders() {
  return {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, HEAD, OPTIONS",
    "Access-Control-Allow-Headers": "Authorization, Content-Type",
    "Access-Control-Expose-Headers": "Content-Length, Content-Disposition, Content-Type",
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
