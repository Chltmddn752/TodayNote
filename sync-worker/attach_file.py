#!/usr/bin/env python3
"""TodayNote 첨부 파일 업로드 + 할 일 연결 도구 (비공개 서버 today-note-sync).

모든 요청은 `Authorization: Bearer $TODAY_NOTE_SYNC_TOKEN`(동기화 코드)으로 인증한다.
파일은 8 MiB 청크로 나눠 KV에 올라가고, `POST /api/data`로 할 일의 `attachments` 배열에 메타를 붙인다.

사용 예:
  # 1) 파일 하나를 올려서 할 일 하나에 붙이기
  export TODAY_NOTE_SYNC_TOKEN="..."   # 금고의 동기화 코드 (셸 env에 이미 있으면 그대로)
  python3 attach_file.py attach --todo-id ma_hw28_alg_01 --file "../today_hwg_2028_pdfs/대수_01-02.pdf"

  # 2) 매니페스트(JSON 배열)로 여러 개 한 번에 붙이기
  #    [{"todoId": "ma_hw28_alg_01", "file": "대수_01-02.pdf", "dir": "/path/to/pdfs"}, ...]
  python3 attach_file.py attach-many --manifest manifest_links.json

  # 3) 할 일 목록/첨부 상태 확인
  python3 attach_file.py todos --prefix ma_hw28_

  # 4) 붙인 첨부 떼어내기(서버 파일도 삭제)
  python3 attach_file.py detach --todo-id ma_hw28_alg_01 --attachment-id <id>

동작 규칙
  - 할 일의 기존 첨부 목록 뒤에 새 메타를 append 하고 그 할 일의 updatedAt을 현재 시각(ms)으로 올린 뒤
    노트 전체를 POST /api/data로 보낸다(서버는 할 일별 updatedAt이 더 큰 쪽을 채택하므로 병합에서 빠지지 않는다).
  - 같은 할 일에 같은 이름·같은 크기의 첨부가 이미 있으면 다시 올리지 않고 건너뛴다(--force로 강제).
  - 파일 하나 최대 200 MiB, 청크 8 MiB.
"""
import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request

BASE = os.environ.get("TODAY_NOTE_SYNC_URL", "https://today-note-sync.chltmddn752.workers.dev").rstrip("/")
TOKEN = os.environ.get("TODAY_NOTE_SYNC_TOKEN", "")
UA = "TodayNote-Attach-Tool/1.0"

MIME_BY_EXT = {
    "pdf": "application/pdf",
    "png": "image/png",
    "jpg": "image/jpeg",
    "jpeg": "image/jpeg",
    "heic": "image/heic",
    "gif": "image/gif",
    "webp": "image/webp",
    "txt": "text/plain",
    "md": "text/markdown",
    "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    "zip": "application/zip",
}


class ApiError(RuntimeError):
    def __init__(self, status, message):
        super().__init__(f"HTTP {status}: {message}")
        self.status = status
        self.message = message


def request_raw(method, path, data=None, headers=None, timeout=300):
    h = {"User-Agent": UA}
    if TOKEN:
        h["Authorization"] = "Bearer " + TOKEN
    if headers:
        h.update(headers)
    req = urllib.request.Request(BASE + path, data=data, headers=h, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as err:
        raw = err.read()
        try:
            obj = json.loads(raw.decode())
            msg = obj.get("message") or obj.get("error") or raw[:200].decode(errors="replace")
        except Exception:
            msg = raw[:200].decode(errors="replace")
        raise ApiError(err.code, msg)


def request_json(method, path, body=None, timeout=120):
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Accept": "application/json"}
    if data is not None:
        headers["Content-Type"] = "application/json"
    status, raw = request_raw(method, path, data=data, headers=headers, timeout=timeout)
    return json.loads(raw.decode())


def mime_for(filename, override=None):
    if override:
        return override
    ext = filename.rsplit(".", 1)[-1].lower() if "." in filename else ""
    return MIME_BY_EXT.get(ext, "application/octet-stream")


def upload_file(path, filename=None, mime=None):
    """파일을 청크로 올리고 서버가 돌려준 file 메타(dict)를 반환한다."""
    filename = filename or os.path.basename(path)
    mime = mime_for(filename, mime)
    with open(path, "rb") as f:
        blob = f.read()
    size = len(blob)
    if size == 0:
        raise SystemExit(f"빈 파일은 올릴 수 없어요: {path}")

    init = request_json("POST", "/api/files/init", {"filename": filename, "mimeType": mime, "size": size, "todoId": ""})
    file_id = init["id"]
    chunk_size = int(init["chunkSize"])
    chunk_count = int(init["chunkCount"])
    try:
        for i in range(chunk_count):
            chunk = blob[i * chunk_size:(i + 1) * chunk_size]
            request_raw("PUT", f"/api/files/{file_id}/chunk/{i}", data=chunk,
                        headers={"Content-Type": "application/octet-stream"})
        file_meta = None
        last_err = None
        for _ in range(5):
            try:
                comp = request_json("POST", f"/api/files/{file_id}/complete")
                file_meta = comp["file"]
                break
            except ApiError as err:
                last_err = err
                if err.status != 400:
                    raise
                time.sleep(1.2)
        if file_meta is None:
            raise last_err or RuntimeError("complete 실패")
    except Exception:
        # 반쪽 업로드 정리
        try:
            request_json("DELETE", f"/api/files/{file_id}")
        except Exception:
            pass
        raise
    print(f"  uploaded {filename} -> id={file_meta['id']} bytes={file_meta['size']} chunks={file_meta['chunkCount']}")
    return file_meta


def attachment_from_file_meta(file_meta):
    return {
        "id": file_meta["id"],
        "filename": file_meta["filename"],
        "mimeType": file_meta.get("mimeType", "application/octet-stream"),
        "size": file_meta["size"],
        "uploadedAt": file_meta.get("uploadedAt", int(time.time() * 1000)),
        "chunkCount": file_meta.get("chunkCount"),
    }


def get_data():
    res = request_json("GET", "/api/data")
    if not res.get("exists") or not res.get("data"):
        raise SystemExit("서버에 노트 데이터가 없어요 (/api/data exists=false)")
    return res["data"]


def post_data(data):
    res = request_json("POST", "/api/data", data)
    if not res.get("ok"):
        raise SystemExit(f"POST /api/data 실패: {res}")
    return res["data"]


def find_todo(data, todo_id):
    for t in data.get("todos", []):
        if t.get("id") == todo_id:
            return t
    return None


def attach_one(todo_id, path, filename=None, mime=None, force=False, data=None):
    """파일을 올리고 할 일에 붙인 뒤 최신 노트 데이터를 반환한다."""
    if data is None:
        data = get_data()
    todo = find_todo(data, todo_id)
    if todo is None:
        raise SystemExit(f"할 일을 찾지 못했어요: {todo_id}")
    if todo.get("deleted"):
        raise SystemExit(f"삭제된 할 일이에요: {todo_id}")

    filename = filename or os.path.basename(path)
    size = os.path.getsize(path)
    existing = todo.get("attachments") or []
    if not force and any(a.get("filename") == filename and int(a.get("size", -1)) == size for a in existing):
        print(f"  skip {todo_id}: '{filename}' 같은 첨부가 이미 있어요")
        return data

    file_meta = upload_file(path, filename=filename, mime=mime)
    todo["attachments"] = existing + [attachment_from_file_meta(file_meta)]
    todo["updatedAt"] = max(int(time.time() * 1000), int(todo.get("updatedAt") or 0) + 1)
    data["updatedAt"] = max(int(time.time() * 1000), int(data.get("updatedAt") or 0) + 1)
    saved = post_data(data)
    check = find_todo(saved, todo_id) or {}
    ids = [a.get("id") for a in (check.get("attachments") or [])]
    if file_meta["id"] not in ids:
        raise SystemExit(f"연결 확인 실패: {todo_id} 에 {file_meta['id']} 가 없어요")
    print(f"  attached {todo_id} += {filename} ({len(ids)} attachments)")
    return saved


def cmd_attach(args):
    attach_one(args.todo_id, args.file, filename=args.filename, mime=args.mime, force=args.force)
    print("done")


def cmd_attach_many(args):
    with open(args.manifest, "r", encoding="utf-8") as f:
        links = json.load(f)
    if isinstance(links, dict):
        links = links.get("links") or links.get("items") or []
    data = get_data()
    for i, link in enumerate(links):
        todo_id = link.get("todoId") or link.get("todo_id")
        name = link.get("file") or link.get("path")
        if not todo_id or not name:
            print(f"[{i}] todoId/file 누락, 건너뜀: {link}")
            continue
        path = name if os.path.isabs(name) else os.path.join(link.get("dir") or args.dir or ".", name)
        if not os.path.exists(path):
            print(f"[{i}] 파일 없음: {path}")
            continue
        try:
            data = attach_one(todo_id, path, filename=link.get("filename"), mime=link.get("mime"), force=args.force, data=data)
        except SystemExit as err:
            print(f"[{i}] 실패 {todo_id} {name}: {err}")
        except Exception as err:
            print(f"[{i}] 실패 {todo_id} {name}: {err}")
    print("attach-many done")


def cmd_todos(args):
    data = get_data()
    for t in data.get("todos", []):
        if t.get("deleted"):
            continue
        if args.prefix and not t.get("id", "").startswith(args.prefix):
            continue
        atts = t.get("attachments") or []
        names = ", ".join(f"{a.get('filename')} ({a.get('size')}B)" for a in atts)
        print(f"{t.get('id')} | {t.get('date')} | {t.get('title')} | attachments={len(atts)}{' [' + names + ']' if names else ''}")


def cmd_detach(args):
    data = get_data()
    todo = find_todo(data, args.todo_id)
    if todo is None:
        raise SystemExit(f"할 일을 찾지 못했어요: {args.todo_id}")
    atts = todo.get("attachments") or []
    remaining = [a for a in atts if a.get("id") != args.attachment_id]
    if len(remaining) == len(atts):
        raise SystemExit(f"첨부가 없어요: {args.attachment_id}")
    todo["attachments"] = remaining or None
    if todo.get("attachments") is None:
        todo.pop("attachments", None)
    todo["updatedAt"] = max(int(time.time() * 1000), int(todo.get("updatedAt") or 0) + 1)
    data["updatedAt"] = max(int(time.time() * 1000), int(data.get("updatedAt") or 0) + 1)
    post_data(data)
    request_json("DELETE", f"/api/files/{args.attachment_id}")
    print(f"detached {args.attachment_id} from {args.todo_id}")


def cmd_files(args):
    res = request_json("GET", "/api/files")
    for f in res.get("files", []):
        print(f"{f['id']} | {f['filename']} | {f['size']}B | {f['mimeType']} | chunks={f['chunkCount']}")
    print(f"total {res.get('count', 0)} files")


def main():
    if not TOKEN:
        raise SystemExit("TODAY_NOTE_SYNC_TOKEN 환경변수가 필요해요 (금고의 TodayNote 동기화 코드)")
    ap = argparse.ArgumentParser(description="TodayNote 첨부 업로드·연결 도구")
    sub = ap.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("attach", help="파일 하나를 올려 할 일 하나에 붙이기")
    p.add_argument("--todo-id", required=True)
    p.add_argument("--file", required=True)
    p.add_argument("--filename")
    p.add_argument("--mime")
    p.add_argument("--force", action="store_true")
    p.set_defaults(func=cmd_attach)

    p = sub.add_parser("attach-many", help="매니페스트 JSON으로 여러 개 붙이기")
    p.add_argument("--manifest", required=True)
    p.add_argument("--dir", help="매니페스트의 상대 file 경로 기준 폴더")
    p.add_argument("--force", action="store_true")
    p.set_defaults(func=cmd_attach_many)

    p = sub.add_parser("todos", help="할 일과 첨부 상태 보기")
    p.add_argument("--prefix", help="할 일 id 접두사 필터 (예: ma_hw28_)")
    p.set_defaults(func=cmd_todos)

    p = sub.add_parser("detach", help="할 일에서 첨부를 떼고 서버 파일 삭제")
    p.add_argument("--todo-id", required=True)
    p.add_argument("--attachment-id", required=True)
    p.set_defaults(func=cmd_detach)

    p = sub.add_parser("files", help="서버에 올라간 파일 목록")
    p.set_defaults(func=cmd_files)

    args = ap.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
