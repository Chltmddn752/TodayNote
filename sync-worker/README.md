# TodayNote Sync Worker (Cloudflare)

TodayNote iOS 앱(아이폰·아이패드)과 피클이 오늘의 노트 데이터를 주고받는 Cloudflare Worker + KV.

- Worker 이름: `today-note-sync`
- 주소: `https://today-note-sync.chltmddn752.workers.dev`
- KV 바인딩: `TODAY_NOTE_KV`
  - `data` — 동기화 코드 사용자의 TodayNoteData JSON
  - `google:<sub>` — (선택) Google 계정별 TodayNoteData JSON
- Worker 시크릿
  - `SYNC_TOKEN` — 동기화 코드(앱 설정에 붙여넣는 값)
  - `GOOGLE_CLIENT_ID` — (선택) Google 로그인 연동을 켤 때

## 인증

- `/api/data`: `Authorization: Bearer <SYNC_TOKEN>` (동기화 코드)
- `/api/google/data`: `Authorization: Bearer <Google ID 토큰>` (Google OAuth Client ID가 서버에 설정된 경우)
- `/health`: 공개

## 엔드포인트

| 메서드 | 경로 | 하는 일 |
|---|---|---|
| GET | `/health` | 공개 상태 확인 (`hasData`, `updatedAt`, `todoCount`) |
| GET | `/api/data` | 저장된 노트 조회 (`{ok, exists, updatedAt, data}`) |
| POST | `/api/data` | 보낸 노트를 기존 저장값과 `updatedAt` 기준으로 병합해 저장하고 병합 결과를 돌려줌 |
| DELETE | `/api/data` | 저장된 노트 지우기 (초기화) |
| GET/POST/DELETE | `/api/google/data` | Google 계정(sub)별 노트 조회/병합 저장/초기화 |

POST 본문은 TodayNoteData JSON 그대로이거나 `{ "data": { ... } }` 형태 모두 가능하다.

## 예시

```bash
curl -sS https://today-note-sync.chltmddn752.workers.dev/health

curl -sS -H "Authorization: Bearer $TODAY_NOTE_SYNC_TOKEN" \
  https://today-note-sync.chltmddn752.workers.dev/api/data | python3 -m json.tool
```

## 스모크 테스트

```bash
TODAY_NOTE_SYNC_TOKEN="$TODAY_NOTE_SYNC_TOKEN" python3 smoke_test.py
```

헬스 체크, 인증(401), push/pull 병합(최신 `updatedAt` 승리)을 확인하고 테스트 데이터를 지운 뒤 이전 값이 있으면 복원한다.

## 다시 배포하기

```bash
cd sync-worker
CF_API_TOKEN="$CF_API_TOKEN" TODAY_NOTE_SYNC_TOKEN="$TODAY_NOTE_SYNC_TOKEN" python3 deploy.py
```

Google 로그인 연동을 켤 때는 Google Cloud에서 iOS OAuth Client ID를 만든 뒤:

```bash
CF_API_TOKEN="$CF_API_TOKEN" TODAY_NOTE_SYNC_TOKEN="$TODAY_NOTE_SYNC_TOKEN" GOOGLE_CLIENT_ID="xxxx.apps.googleusercontent.com" python3 deploy.py
```
