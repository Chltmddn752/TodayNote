# TodayNote Sync Worker (Cloudflare)

TodayNote iOS 앱(아이폰·아이패드)과 피클이 오늘의 노트 데이터와 **비공개 첨부 파일**을 주고받는 Cloudflare Worker + KV.

- Worker 이름: `today-note-sync`
- 주소: `https://today-note-sync.chltmddn752.workers.dev` (version `2027-01-02.1`)
- KV 바인딩: `TODAY_NOTE_KV` (`58941361217348b1b8732ebb09862861`)
  - `data` — 동기화 코드 사용자·소유자 Google 계정이 함께 쓰는 TodayNoteData JSON
  - `google:<sub>` — (다른 Google 계정용) Google 계정별 TodayNoteData JSON
  - `f:shared:<id>:meta` / `f:shared:<id>:c:00000…` — 첨부 파일 메타·8 MiB 청크 (소유자 공용)
  - `f:g-<sub>:<id>:…` — 다른 Google 계정 전용 첨부
- Worker 시크릿
  - `SYNC_TOKEN` — 동기화 코드(앱 설정에 붙여넣는 값)
  - `GOOGLE_CLIENT_ID` — Google 로그인 연동용 iOS OAuth Client ID

## 인증

- `/api/data`, `/api/files...`: `Authorization: Bearer <SYNC_TOKEN>` (동기화 코드)
- `/api/google/data`, `/api/google/files...`: `Authorization: Bearer <Google ID 토큰>` (Google OAuth Client ID가 서버에 설정된 경우)
- `/health`, `/`: 공개 (데이터 개수·버전만, 파일 내용·목록 없음)
- **모든 첨부 파일 엔드포인트는 인증 필수** — 무인증·잘못된 토큰은 `401`. 공개 URL 없음.

## 노트 엔드포인트

| 메서드 | 경로 | 하는 일 |
|---|---|---|
| GET | `/health` | 공개 상태 확인 (`hasData`, `updatedAt`, `todoCount`) |
| GET | `/api/data` | 저장된 노트 조회 (`{ok, exists, updatedAt, data}`) |
| POST | `/api/data` | 보낸 노트를 기존 저장값과 `updatedAt` 기준으로 병합해 저장하고 병합 결과를 돌려줌 |
| DELETE | `/api/data` | 저장된 노트 지우기 (초기화) |
| GET/POST/DELETE | `/api/google/data` | Google 계정(sub)별 노트 조회/병합 저장/초기화 (소유자 이메일은 공용 `data` 사용) |

POST 본문은 TodayNoteData JSON 그대로이거나 `{ "data": { ... } }` 형태 모두 가능하다.
`TodoItem.attachments` 배열은 항목 JSON의 일부라 `updatedAt`이 더 큰 쪽을 통째로 채택하는 병합에서 그대로 보존된다.

## 첨부 파일 API (KV 자동 청크 분할)

Cloudflare R2가 이 계정에서 열려 있지 않아(대시보드에서 R2 활성화 필요) **기존 `TODAY_NOTE_KV`에 8 MiB 청크로 나눠 저장**한다. KV 단일 값 25 MiB 제한과 무관하게 최대 **200 MiB** 파일까지 올리고 내려받을 수 있다(전체 용량은 KV 무료 한도 1 GB 안).

`/api/google/files...` 는 아래 경로와 동작이 같다(인증만 Google ID 토큰).

| 메서드 | 경로 | 하는 일 |
|---|---|---|
| GET | `/api/files` | 올린 파일 목록 `{ok, files:[{id,filename,mimeType,size,chunkSize,chunkCount,uploadedAt}], count}` (KV 목록 결과적 일관성 ~60초) |
| POST | `/api/files/init` | 본문 `{filename, mimeType, size, todoId?}` → `{ok, id, chunkSize(8388608), chunkCount}`. `id`는 서버가 만든 32자리 hex |
| PUT | `/api/files/:id/chunk/:index` | 0…chunkCount-1 순서로 원본 바이트를 그대로 보냄 (`Content-Type: application/octet-stream`). 마지막 청크만 짧을 수 있음, 크기 불일치 `400 chunk_size_mismatch` |
| POST | `/api/files/:id/complete` | 모든 청크가 있는지 확인 후 `ready` 처리 → `{ok, file}`. 빠진 청크가 있으면 `400 incomplete_upload`(잠깐 뒤 재시도) |
| GET | `/api/files/:id` | 메타 `{ok, file}` (준비 전이면 404) |
| GET | `/api/files/:id/content` | 원본 전체를 청크 순서대로 스트리밍. 헤더 `Content-Type`, `Content-Disposition: inline; filename*=UTF-8''…`, `Cache-Control: private, no-store`. `?download=1` 이면 `attachment` |
| HEAD | `/api/files/:id/content` | 헤더만 확인 (`Content-Length`) |
| GET | `/api/files/:id/chunk/:index` | 청크 하나 (`application/octet-stream`) |
| DELETE | `/api/files/:id` | 청크·메타 모두 삭제 → `{ok, deleted, deletedChunks}` (없어도 200) |

메모:
- 업로드 도중 실패하면 `DELETE /api/files/:id`로 반쪽 업로드를 지운다.
- `complete`는 KV 목록으로 청크 개수·길이 합을 검증하므로, 직후 목록 반영이 늦으면 잠시(1.2초 간격) 재시도한다.
- `GET /api/files/:id/content`는 스트리밍이라 Cloudflare가 `Content-Length`를 떼고 `Transfer-Encoding: chunked`로 보낸다(HEAD에는 `Content-Length` 있음). iOS `URLSession.download`은 그대로 처리한다.
- KV 무료 한도: 저장 1 GB, 읽기 10만/일, 쓰기 1,000/일, 삭제 1,000/일, 목록 1,000/일.
- 45개 한완기 PDF(총 81.7 MB)를 붙이면 청크 약 11개 + 파일별 메타 쓰기 → 약 130회 쓰기로 하루 한도 안에 여유롭게 들어온다.

### 할 일에 첨부 연결하는 방법

1. `POST /api/files/init` → 청크 PUT → `POST /api/files/:id/complete` 로 파일을 올리고 `file` 메타(`id, filename, mimeType, size, uploadedAt, chunkCount`)를 받는다.
2. `GET /api/data`로 최신 노트를 받아, 대상 할 일의 `attachments` 배열 끝에
   `{ "id", "filename", "mimeType", "size", "uploadedAt", "chunkCount" }` 를 추가한다.
3. 그 할 일의 `updatedAt`(ms)을 현재 시각으로 올리고 `POST /api/data`로 전체 노트를 보낸다. 서버가 `updatedAt`이 더 큰 항목을 채택하므로 병합에서 빠지지 않는다.
4. 앱은 다음 동기화 때 그 할 일 줄 아래에 사진은 썸네일, PDF는 `📄 파일명` 칩으로 보여 준다. 탭하면 인증 다운로드 후 QLPreviewController로 열린다.

이 과정을 자동화한 스크립트가 **`attach_file.py`** 다.

```bash
# 파일 하나 붙이기
python3 attach_file.py attach --todo-id ma_hw28_alg_01 --file "../today_hwg_2028_pdfs/대수_01-02.pdf"

# 매니페스트로 한꺼번에 (이미 같은 이름·크기의 첨부가 있으면 건너뜀)
#   manifest 예: [{"todoId": "ma_hw28_alg_01", "file": "대수_01-02.pdf"}, ...]
python3 attach_file.py attach-many --manifest manifest_links.json --dir "../today_hwg_2028_pdfs"

# 상태 보기 / 떼어내기 / 서버 파일 목록
python3 attach_file.py todos --prefix ma_hw28_
python3 attach_file.py detach --todo-id ma_hw28_alg_01 --attachment-id <id>
python3 attach_file.py files
```

## 예시

```bash
curl -sS https://today-note-sync.chltmddn752.workers.dev/health

curl -sS -H "Authorization: Bearer $TODAY_NOTE_SYNC_TOKEN" \
  https://today-note-sync.chltmddn752.workers.dev/api/data | python3 -m json.tool

curl -sS -H "Authorization: Bearer $TODAY_NOTE_SYNC_TOKEN" \
  https://today-note-sync.chltmddn752.workers.dev/api/files | python3 -m json.tool
```

## 스모크 테스트

```bash
# 노트 병합 (기존 데이터는 지우고 복원)
TODAY_NOTE_SYNC_TOKEN="$TODAY_NOTE_SYNC_TOKEN" python3 smoke_test.py

# 첨부 파일 (401 차단, 작은 PNG·25 MiB 왕복→삭제, 오류 처리, 노트 개수 유지) — 63개 확인
TODAY_NOTE_SYNC_TOKEN="$TODAY_NOTE_SYNC_TOKEN" python3 files_smoke_test.py
```

## 다시 배포하기

```bash
cd sync-worker
CF_API_TOKEN="$CF_API_TOKEN" TODAY_NOTE_SYNC_TOKEN="$TODAY_NOTE_SYNC_TOKEN" \
  GOOGLE_CLIENT_ID="514225041636-d8uokpptaert4knok6cdk911i27l3emb.apps.googleusercontent.com" \
  python3 deploy.py
```

> `deploy.py`는 스크립트 바인딩 목록을 통째로 교체하므로 **`GOOGLE_CLIENT_ID`를 빼먹으면 Google 로그인 연동이 깨진다.** 배포 후 Cloudflare API로 `SYNC_TOKEN`·`GOOGLE_CLIENT_ID` 시크릿과 `TODAY_NOTE_KV` 바인딩이 그대로인지 확인할 것.
