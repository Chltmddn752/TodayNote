#!/usr/bin/env python3
"""TodayNote Sync Worker 첨부 파일 API 스모크 테스트 (배포 후 확인용).

환경변수:
  TODAY_NOTE_SYNC_TOKEN — 동기화 코드 (필수)
  TODAY_NOTE_SYNC_URL   — 기본 https://today-note-sync.chltmddn752.workers.dev

확인 내용:
  - 무인증/잘못된 토큰 요청 401 (목록·init·chunk·complete·meta·content·delete, Google 경로 포함)
  - 작은 이미지(PNG) 업로드 → 다운로드 바이트 일치 → 삭제
  - 25 MiB 파일(>20MB, >25MB KV 단일 값 제한) 청크 업로드 → 스트리밍 다운로드 바이트 일치 → 삭제
  - 잘못된 청크 크기·미완료 업로드 오류 처리
  - /api/data 노트 데이터가 그대로인지 (개수 비교)
테스트 파일은 전부 삭제한다.
"""
import hashlib
import io
import json
import os
import sys
import urllib.error
import urllib.request

BASE = os.environ.get("TODAY_NOTE_SYNC_URL", "https://today-note-sync.chltmddn752.workers.dev").rstrip("/")
TOKEN = os.environ["TODAY_NOTE_SYNC_TOKEN"]
UA = "TodayNote-Files-Test/1.0"

passed = 0
failed = 0


def check(name, condition, detail=""):
    global passed, failed
    if condition:
        passed += 1
        print(f"PASS  {name}")
    else:
        failed += 1
        print(f"FAIL  {name} {detail}")


def http(method, path, data=None, headers=None, token=TOKEN, timeout=180):
    h = {"User-Agent": UA}
    if token is not None:
        h["Authorization"] = "Bearer " + token
    if headers:
        h.update(headers)
    req = urllib.request.Request(BASE + path, data=data, headers=h, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, dict(resp.headers), resp.read()
    except urllib.error.HTTPError as err:
        return err.code, dict(err.headers), err.read()


def http_json(method, path, body=None, token=TOKEN):
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Content-Type": "application/json", "Accept": "application/json"} if data is not None else {"Accept": "application/json"}
    status, _, raw = http(method, path, data=data, headers=headers, token=token)
    try:
        return status, json.loads(raw.decode())
    except Exception:
        return status, {"raw": raw[:200].decode(errors="replace")}


def make_png(width=240, height=240):
    from PIL import Image
    import random
    rnd = random.Random(7)
    img = Image.new("RGB", (width, height))
    px = img.load()
    for y in range(height):
        for x in range(width):
            px[x, y] = ((x * 7 + rnd.randrange(40)) % 256, (y * 5 + rnd.randrange(40)) % 256, (x + y + rnd.randrange(40)) % 256)
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


def upload_file(filename, mime, data):
    status, init = http_json("POST", "/api/files/init", {"filename": filename, "mimeType": mime, "size": len(data)})
    check(f"init {filename} -> 200", status == 200 and init.get("ok") is True, str((status, init))[:300])
    if status != 200:
        return None
    file_id = init["id"]
    chunk_size = init["chunkSize"]
    chunk_count = init["chunkCount"]
    check(f"chunk plan {filename} ({chunk_count} chunks)", chunk_count == max(1, -(-len(data) // chunk_size)), str(init))
    for i in range(chunk_count):
        chunk = data[i * chunk_size:(i + 1) * chunk_size]
        st, _, raw = http("PUT", f"/api/files/{file_id}/chunk/{i}", data=chunk,
                          headers={"Content-Type": "application/octet-stream"})
        if st != 200:
            check(f"PUT chunk {i}/{chunk_count} {filename}", False, f"HTTP {st} {raw[:200]!r}")
            return file_id
    check(f"PUT all chunks {filename}", True)

    # complete는 KV 목록 반영이 늦을 수 있어 잠시 재시도
    import time
    final = None
    for attempt in range(4):
        st, comp = http_json("POST", f"/api/files/{file_id}/complete")
        if st == 200 and comp.get("ok") is True:
            final = comp
            break
        time.sleep(1.0)
    check(f"complete {filename} -> 200", final is not None, str(comp)[:300] if final is None else "")
    return file_id


def main():
    before_todos = None
    st, health = http_json("GET", "/health", token=None)
    check("GET /health 200", st == 200 and health.get("ok") is True, str((st, health))[:200])
    before_todos = health.get("todoCount")

    st, root = http_json("GET", "/", token=None)
    check("GET / 200 with files endpoints", st == 200 and "/api/files" in (root.get("endpoints") or []), str(root)[:200])

    # ---- 무인증/잘못된 토큰은 반드시 401 ----
    unauth_paths = [
        ("GET", "/api/files"),
        ("POST", "/api/files/init"),
        ("PUT", "/api/files/abcdef1234567890/chunk/0"),
        ("GET", "/api/files/abcdef1234567890/chunk/0"),
        ("POST", "/api/files/abcdef1234567890/complete"),
        ("GET", "/api/files/abcdef1234567890"),
        ("GET", "/api/files/abcdef1234567890/content"),
        ("HEAD", "/api/files/abcdef1234567890/content"),
        ("DELETE", "/api/files/abcdef1234567890"),
        ("GET", "/api/google/files"),
        ("POST", "/api/google/files/init"),
        ("GET", "/api/google/files/abcdef1234567890/content"),
        ("DELETE", "/api/google/files/abcdef1234567890"),
    ]
    for method, path in unauth_paths:
        st, _, _ = http(method, path, data=b"{}" if method in ("POST", "PUT") else None,
                        headers={"Content-Type": "application/json"}, token=None)
        check(f"no auth {method} {path} -> 401", st == 401, f"got {st}")
        st, _, _ = http(method, path, data=b"{}" if method in ("POST", "PUT") else None,
                        headers={"Content-Type": "application/json"}, token="wrong-token-000000000000000000")
        check(f"bad token {method} {path} -> 401", st == 401, f"got {st}")

    st, _, raw = http("GET", "/api/google/files", token=None)
    check("no auth google files returns JSON 401", st == 401 and b"unauthorized" in raw, raw[:120].decode(errors="replace"))
    st, _, _ = http("GET", "/api/google/files", token="not-a-real-google-id-token")
    check("bogus google token -> 401", st == 401, f"got {st}")

    # ---- 작은 이미지 왕복 ----
    import time
    deleted_ids = []
    png = make_png()
    fname = "테스트 사진 (한글).png"
    file_id = upload_file(fname, "image/png", png)
    if file_id:
        deleted_ids.append(file_id)
    if file_id:
        st, meta = http_json("GET", f"/api/files/{file_id}")
        f = (meta or {}).get("file") or {}
        check("GET meta -> 200 & fields", st == 200 and f.get("filename") == fname and f.get("mimeType") == "image/png"
              and f.get("size") == len(png), str((st, meta))[:300])
        st, headers, body = http("GET", f"/api/files/{file_id}/content")
        hlower = {k.lower(): v for k, v in headers.items()}
        check("GET content -> 200 bytes match", st == 200 and hashlib.sha256(body).hexdigest() == hashlib.sha256(png).hexdigest(),
              f"st={st} len={len(body)} vs {len(png)}")
        ctype_ok = hlower.get("content-type") == "image/png"
        cdisp_ok = "filename*" in hlower.get("content-disposition", "")
        # 스트리밍 응답은 Cloudflare가 Content-Length를 떼고 chunked로 보낸다(바이트 수는 응답 길이로 확인).
        clen_ok = hlower.get("content-length") in (None, str(len(png))) and hlower.get("transfer-encoding") in (None, "chunked")
        check("content headers (type/disposition/legal length)", ctype_ok and cdisp_ok and clen_ok, str(hlower)[:300])
        st, headers, body = http("HEAD", f"/api/files/{file_id}/content")
        hlower = {k.lower(): v for k, v in headers.items()}
        check("HEAD content -> 200 Content-Length", st == 200 and hlower.get("content-length") == str(len(png)), str(hlower)[:200])
        st, headers, body = http("GET", f"/api/files/{file_id}/content?download=1")
        check("content?download=1 attachment", st == 200 and "attachment" in
              {k.lower(): v for k, v in dict(headers).items()}.get("content-disposition", ""), "")
        st, _, chunk0 = http("GET", f"/api/files/{file_id}/chunk/0")
        check("GET chunk/0 matches", st == 200 and chunk0 == png, f"st={st} len={len(chunk0)}")
        st, lst = http_json("GET", "/api/files")
        check("list contains file", st == 200 and any(x.get("id") == file_id for x in lst.get("files", [])), str(st))
        st, dele = http_json("DELETE", f"/api/files/{file_id}")
        check("DELETE -> ok", st == 200 and dele.get("ok") is True and dele.get("deleted") is True and dele.get("deletedChunks") == 1, str((st, dele)))
        st, _, _ = http("GET", f"/api/files/{file_id}/content")
        check("after DELETE content -> 404", st == 404, f"got {st}")
        st, _ = http_json("GET", f"/api/files/{file_id}")
        check("after DELETE meta -> 404", st == 404, f"got {st}")
        # KV 목록은 결과적 일관성(최대 ~60초)이라 목록 반영을 잠시 기다린다.
        excluded = False
        for _ in range(12):
            st, lst = http_json("GET", "/api/files")
            if st == 200 and all(x.get("id") != file_id for x in lst.get("files", [])):
                excluded = True
                break
            time.sleep(5)
        check("list after DELETE excludes file", excluded, str(lst)[:200])

    # ---- 25 MiB 대용량 왕복 (>20MB, KV 단일 값 25MB 제한 초과) ----
    big = os.urandom(25 * 1024 * 1024 + 123)
    big_id = upload_file("큰 파일 25MB.bin", "application/octet-stream", big)
    if big_id:
        st, headers, body = http("GET", f"/api/files/{big_id}/content", timeout=300)
        check("25MiB content -> 200 & sha256 match", st == 200 and len(body) == len(big)
              and hashlib.sha256(body).hexdigest() == hashlib.sha256(big).hexdigest(),
              f"st={st} len={len(body)} vs {len(big)}")
        st, _, chunk1 = http("GET", f"/api/files/{big_id}/chunk/1")
        expect1 = big[8 * 1024 * 1024:16 * 1024 * 1024]
        check("25MiB chunk/1 matches", st == 200 and chunk1 == expect1, f"st={st} len={len(chunk1)}")
        st, dele = http_json("DELETE", f"/api/files/{big_id}")
        check("25MiB DELETE -> ok & 4 chunks", st == 200 and dele.get("deletedChunks") == 4, str((st, dele)))
        st, _, _ = http("GET", f"/api/files/{big_id}/content")
        check("25MiB after DELETE -> 404", st == 404, f"got {st}")
        deleted_ids.append(big_id)

    # ---- 오류 처리 ----
    status, init = http_json("POST", "/api/files/init", {"filename": "tiny.bin", "mimeType": "application/octet-stream", "size": 4})
    if status == 200:
        tid = init["id"]
        st, _, raw = http("PUT", f"/api/files/{tid}/chunk/0", data=b"12345", headers={"Content-Type": "application/octet-stream"})
        check("wrong chunk size -> 400", st == 400 and b"chunk_size_mismatch" in raw, f"{st} {raw[:120]!r}")
        st, comp = http_json("POST", f"/api/files/{tid}/complete")
        check("complete before chunk -> 400 incomplete_upload", st == 400 and comp.get("error") == "incomplete_upload", str((st, comp)))
        st, notready, _ = http("GET", f"/api/files/{tid}/content")
        check("content before ready -> 409", st == 409, f"got {st}")
        st, dele = http_json("DELETE", f"/api/files/{tid}")
        check("cleanup pending upload -> ok", st == 200, str((st, dele)))

    status, too = http_json("POST", "/api/files/init", {"filename": "a.bin", "mimeType": "application/octet-stream", "size": 50 * 1024 * 1024 * 1024})
    check("too large -> 413", status == 413 and too.get("error") == "file_too_large", str((status, too)))
    status, bad = http_json("POST", "/api/files/init", {"filename": "", "mimeType": "text/plain", "size": 10})
    check("missing filename -> 400", status == 400, str((status, bad)))

    # ---- 노트 데이터는 그대로 ----
    st, after_health = http_json("GET", "/health", token=None)
    check("todoCount unchanged", st == 200 and after_health.get("todoCount") == before_todos,
          f"{before_todos} -> {after_health.get('todoCount')}")
    for fid in deleted_ids:
        st, _ = http_json("GET", f"/api/files/{fid}")
        check(f"deleted file meta gone ({fid[:8]}…)", st == 404, f"got {st}")
    cleaned = False
    for _ in range(12):
        st, lst = http_json("GET", "/api/files")
        if st == 200 and lst.get("count") == 0:
            cleaned = True
            break
        time.sleep(5)
    check("test files all cleaned (list)", cleaned, str(lst)[:200])

    print(f"\n{passed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
