#!/usr/bin/env python3
"""TodayNote Sync Worker 스모크 테스트 (배포 후 확인용).

환경변수:
  TODAY_NOTE_SYNC_TOKEN — 동기화 코드 (필수)
  TODAY_NOTE_SYNC_URL   — 기본 https://today-note-sync.chltmddn752.workers.dev

테스트 데이터를 잠시 올렸다가 지우고, 이전에 저장된 값이 있으면 그대로 복원한다.
"""
import json
import os
import sys
import urllib.error
import urllib.request

BASE = os.environ.get("TODAY_NOTE_SYNC_URL", "https://today-note-sync.chltmddn752.workers.dev").rstrip("/")
TOKEN = os.environ["TODAY_NOTE_SYNC_TOKEN"]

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


def call(method, path, body=None, token=None):
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Accept": "application/json", "User-Agent": "TodayNote-Sync-Test/1.0"}
    if data is not None:
        headers["Content-Type"] = "application/json"
    if token is not None:
        headers["Authorization"] = "Bearer " + token
    req = urllib.request.Request(BASE + path, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.status, json.loads(resp.read().decode())
    except urllib.error.HTTPError as err:
        raw = err.read().decode()
        try:
            return err.code, json.loads(raw)
        except Exception:
            return err.code, {"raw": raw[:200]}


def payload_a():
    return {
        "schemaVersion": 1,
        "categories": [{"id": "test_cat", "name": "테스트", "color": "#0075de", "order": 99, "updatedAt": 1000, "deleted": False}],
        "todos": [{
            "id": "test_t1", "catId": "test_cat", "date": "2026-12-24", "title": "테스트 할 일",
            "memo": "", "time": "", "done": False, "createdAt": 1000, "updatedAt": 1000, "deleted": False,
        }],
        "routines": [],
        "routineChecks": [],
        "diaries": [{"id": "2026-12-24", "date": "2026-12-24", "text": "테스트 일기", "mood": "good", "updatedAt": 1000}],
        "settings": {"font": "jua", "updatedAt": 1000},
        "updatedAt": 1000,
    }


def payload_b():
    return {
        "schemaVersion": 1,
        "categories": [],
        "todos": [
            {"id": "test_t1", "catId": "test_cat", "date": "2026-12-24", "title": "테스트 할 일", "memo": "",
             "time": "", "done": True, "createdAt": 1000, "updatedAt": 2000, "deleted": False},
            {"id": "test_t2", "catId": "test_cat", "date": "2026-12-25", "title": "다른 기기에서 추가", "memo": "",
             "time": "", "done": False, "createdAt": 1500, "updatedAt": 1500, "deleted": False},
        ],
        "routines": [],
        "routineChecks": [],
        "diaries": [{"id": "2026-12-24", "date": "2026-12-24", "text": "오래된 값", "mood": "bad", "updatedAt": 500}],
        "settings": {"font": "system", "updatedAt": 1500},
        "updatedAt": 1500,
    }


def main():
    status, health = call("GET", "/health")
    check("GET /health 200", status == 200 and health.get("ok") is True, str((status, health)))
    check("service name", health.get("service") == "today-note-sync", str(health))

    status, body = call("GET", "/api/data")
    check("GET /api/data without auth -> 401", status == 401, str(status))

    status, body = call("GET", "/api/data", token="wrong-token-0000000000000000")
    check("GET /api/data wrong token -> 401", status == 401, str(status))

    status, existing = call("GET", "/api/data", token=TOKEN)
    check("GET /api/data with token -> 200", status == 200 and existing.get("ok") is True, str((status, existing))[:200])
    previous = existing.get("data") if existing.get("exists") else None

    try:
        status, post_a = call("POST", "/api/data", payload_a(), token=TOKEN)
        check("POST A -> 200", status == 200 and post_a.get("ok") is True, str((status, post_a))[:200])

        status, post_b = call("POST", "/api/data", payload_b(), token=TOKEN)
        merged = post_b.get("data") or {}
        todos = {t["id"]: t for t in merged.get("todos", [])}
        diary = next((d for d in merged.get("diaries", []) if d.get("id") == "2026-12-24"), {})
        check("POST B merges newer todo (done=True)", todos.get("test_t1", {}).get("done") is True, str(todos.get("test_t1")))
        check("POST B keeps new todo from other device", "test_t2" in todos, str(list(todos)))
        check("POST B keeps newer category from A", any(c["id"] == "test_cat" for c in merged.get("categories", [])))
        check("POST B ignores older diary update", diary.get("text") == "테스트 일기", str(diary))
        check("POST B takes newer settings", (merged.get("settings") or {}).get("font") == "system", str(merged.get("settings")))

        status, pulled = call("GET", "/api/data", token=TOKEN)
        pulled_data = pulled.get("data") or {}
        check("GET after push returns merged state", len(pulled_data.get("todos", [])) == 2, str(len(pulled_data.get("todos", []))))
        check("GET updatedAt matches", pulled.get("updatedAt") == 1500 or pulled_data.get("updatedAt") == 1500, str(pulled.get("updatedAt")))
    finally:
        if previous is not None:
            call("POST", "/api/data", previous, token=TOKEN)
            print("restored previous server data")
        else:
            status, deleted = call("DELETE", "/api/data", token=TOKEN)
            check("DELETE test data -> 200", status == 200 and deleted.get("deleted") is True, str((status, deleted)))
            status, after = call("GET", "/api/data", token=TOKEN)
            check("GET after DELETE -> empty", after.get("exists") is False, str(after)[:200])

    print(f"\n{passed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
