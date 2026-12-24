#!/usr/bin/env python3
"""Deploy the TodayNote Sync Worker to Cloudflare via the REST API.

Secrets come from the environment by name (CF_API_TOKEN, TODAY_NOTE_SYNC_TOKEN);
this script reads them by name and never prints them.
Optional: GOOGLE_CLIENT_ID (for Google-login sync).

Usage:
    CF_API_TOKEN="$CF_API_TOKEN" TODAY_NOTE_SYNC_TOKEN="$TODAY_NOTE_SYNC_TOKEN" python3 deploy.py
"""
import json
import os
import sys
import urllib.error
import urllib.request
import uuid

API = "https://api.cloudflare.com/client/v4"
ACCOUNT_ID = os.environ.get("CF_ACCOUNT_ID", "34c99297cd73776d884bdb6ebd5b42cc")
SCRIPT_NAME = "today-note-sync"
KV_TITLE = "TODAY_NOTE_KV"
WORKER_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "worker.js")
SECRET_NAMES = ("CF_API_TOKEN", "TODAY_NOTE_SYNC_TOKEN")


def call(method, path, body=None, content_type="application/json", raw=False):
    token = os.environ["CF_API_TOKEN"]
    url = API + path
    headers = {"Authorization": f"Bearer {token}"}
    data = None
    if body is not None:
        if isinstance(body, (bytes, bytearray)):
            data = bytes(body)
        elif isinstance(body, str):
            data = body.encode()
        else:
            data = json.dumps(body).encode()
        headers["Content-Type"] = content_type
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            payload = resp.read().decode()
    except urllib.error.HTTPError as err:
        payload = err.read().decode()
        print(f"[{method} {path}] HTTP {err.code}", file=sys.stderr)
        print(redact(payload)[:2000], file=sys.stderr)
        return None
    if raw:
        return payload
    parsed = json.loads(payload)
    if not parsed.get("success", False):
        print(f"[{method} {path}] failed: {redact(payload)[:2000]}", file=sys.stderr)
        return None
    return parsed


def redact(text):
    for key in SECRET_NAMES:
        value = os.environ.get(key)
        if value:
            text = text.replace(value, "[secret]")
    return text


def ensure_kv():
    listed = call("GET", f"/accounts/{ACCOUNT_ID}/storage/kv/namespaces?per_page=100")
    namespaces = listed["result"] if listed else []
    for ns in namespaces:
        if ns.get("title") == KV_TITLE:
            print(f"KV namespace exists: {ns['title']} ({ns['id']})")
            return ns["id"]
    created = call("POST", f"/accounts/{ACCOUNT_ID}/storage/kv/namespaces", {"title": KV_TITLE})
    ns_id = created["result"]["id"]
    print(f"KV namespace created: {KV_TITLE} ({ns_id})")
    return ns_id


def ensure_subdomain():
    sub = call("GET", f"/accounts/{ACCOUNT_ID}/workers/subdomain")
    domain = (sub or {}).get("result", {}).get("subdomain")
    if not domain:
        created = call("PUT", f"/accounts/{ACCOUNT_ID}/workers/subdomain", {"subdomain": "chltmddn752"})
        domain = (created or {}).get("result", {}).get("subdomain")
    print(f"workers.dev subdomain: {domain}")
    return domain


def upload_worker(kv_id, sync_token):
    script = open(WORKER_FILE, "rb").read()
    bindings = [
        {"type": "kv_namespace", "name": "TODAY_NOTE_KV", "namespace_id": kv_id},
        {"type": "secret_text", "name": "SYNC_TOKEN", "text": sync_token},
    ]
    google_client_id = os.environ.get("GOOGLE_CLIENT_ID", "").strip()
    if google_client_id:
        bindings.append({"type": "secret_text", "name": "GOOGLE_CLIENT_ID", "text": google_client_id})
    metadata = {
        "main_module": "worker.js",
        "compatibility_date": "2026-12-01",
        "bindings": bindings,
        "observability": {"enabled": True},
    }
    boundary = "----todaynotesync" + uuid.uuid4().hex
    parts = []
    parts.append(
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"metadata\"\r\n"
        f"Content-Type: application/json\r\n\r\n".encode()
    )
    parts.append(json.dumps(metadata).encode())
    parts.append(b"\r\n")
    parts.append(
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"worker.js\"; filename=\"worker.js\"\r\n"
        f"Content-Type: application/javascript+module\r\n\r\n".encode()
    )
    parts.append(script)
    parts.append(f"\r\n--{boundary}--\r\n".encode())
    body = b"".join(parts)
    result = call(
        "PUT",
        f"/accounts/{ACCOUNT_ID}/workers/scripts/{SCRIPT_NAME}",
        body,
        content_type=f"multipart/form-data; boundary={boundary}",
    )
    if result:
        print(f"Worker uploaded: {SCRIPT_NAME} (etag {result['result'].get('etag')})")


def enable_workers_dev():
    result = call(
        "POST",
        f"/accounts/{ACCOUNT_ID}/workers/scripts/{SCRIPT_NAME}/subdomain",
        {"enabled": True, "previews_enabled": False},
    )
    if result:
        print("workers.dev route enabled")


def main():
    kv_id = ensure_kv()
    domain = ensure_subdomain()
    upload_worker(kv_id, os.environ["TODAY_NOTE_SYNC_TOKEN"])
    enable_workers_dev()
    print(f"URL: https://{SCRIPT_NAME}.{domain}.workers.dev")


if __name__ == "__main__":
    main()
