# TodayNote

투두메이트 구조를 따른 오프라인 투두·루틴·일기·통계 iOS 앱(SwiftUI, iOS 17+)과 **인터랙티브 WidgetKit 위젯**.
`main`에 푸시하면 GitHub Actions(macOS 26)가 XcodeGen으로 프로젝트를 만들고 서명 없는 `TodayNote.ipa`를 빌드해 Releases에 올린다. SideStore로 설치한다.

## 기능

- **투두**: 월/주 달력(날짜 위 투두메이트식 완료 네모 아이콘: 점·남은 개수·부분 완료·✓), `[목표 +]` 알약 + 인라인 입력, 체크 줄(스프링 애니메이션·햅틱), 항목 수정 시트(제목·목표·날짜·내일로 미루기·시간·메모·삭제), 검색
- **루틴**: 요일별 반복 루틴(오늘 목록에 자동으로 나타남), 루틴 편집
- **일기**: 날짜별 기분 이모지 5종 + 글 + 최근 기록
- **통계**: 7일/이번 달/전체 달성률, 완료 수, 연속 달성, 목표별 막대, 최근 28일 히트맵
- **글꼴**: 둥근체(Jua, 번들 포함) / 시스템 기본
- **인터랙티브 위젯** (iOS 17+): 홈 화면 Small/Medium/Large + 잠금화면 Rectangular. 오늘 할 일(완료 포함)을 앱과 같은 순서로 보여 주고, **항목을 탭하면 완료/완료 해제가 토글된다**(`AppIntent` + `Button(intent:)`, App Group `group.com.seungwoo.todaynote` 공유). 완료한 항목은 목록에서 지워지지 않고 앱처럼 체크·빗금·흐린 글씨로 남으며, 다시 탭하면 완료가 풀린다. 상단에는 남은 개수를 표시하고 모두 끝나면 "완료" 배지가 된다.
- **파일·사진 첨부 (build-7)**: 모든 할 일의 편집 시트에 **파일·사진 첨부** 영역이 있다. **사진 선택**(`PhotosPicker`, 여러 장 가능)과 **파일 선택**(`fileImporter`, PDF·문서 등 모든 파일). 파일은 8 MiB 청크로 비공개 `today-note-sync`에 올라가고(인증 필수, 20MB 같은 제한 없음·최대 200 MiB) 업로드 진행률이 표시된다. 첨부 삭제 시 서버 파일·로컬 캐시·할 일 항목에서 함께 지워지고 동기화된다. 할 일 줄 아래에는 **사진은 작은 둥근 썸네일(40pt)**, PDF 등은 **`📄 파일명` 칩**으로 보이며, 탭하면 캐시 우선으로 인증 다운로드 후 **`QLPreviewController` 전체 화면 프리뷰**(사진 핀치 확대, PDF 스크롤, 오른쪽 위 공유로 공유/굿노트로 열기)가 뜬다.
- **동기화 (아이폰 ↔ 아이패드)**: Cloudflare Worker `today-note-sync` + KV. 설정에 서버 주소가 미리 채워져 있고 동기화 코드만 붙여넣으면 앱 실행/변경/백그라운드 진입 시 `updatedAt` 기준으로 자동 병합·동기화.
- **로딩 화면 동기화**: 동기화가 설정된 기기에서는 앱을 열 때(콜드 스타트)와 백그라운드에서 돌아올 때 로딩 화면(체크 아이콘 + “동기화 중...”)을 먼저 띄우고, 그동안 서버 동기화를 마친 뒤 최신 목록으로 메인 화면을 연다. 미설정 기기에서는 바로 메인 화면이 열린다. 타임아웃(콜드 스타트 7초·복귀 6초)이나 실패 시 저장된 로컬 데이터로 안전하게 열고 짧은 토스트로 알린다. 방금 동기화를 마친 8초 이내 복귀는 다시 깜빡이지 않는다.
- **Google 로그인 (선택)**: 설정의 Google 섹션에 iOS OAuth Client ID를 넣으면 `ASWebAuthenticationSession`(PKCE)로 로그인해 같은 Google 계정의 기기끼리 `/api/google/data`로 동기화. 서버에 `GOOGLE_CLIENT_ID` 시크릿이 있어야 동작.
- Apple 로그인·iCloud(CloudKit)는 무료 Apple 개발자 계정(SideStore)에서 entitlements가 막혀 있어 포함하지 않았다.

## 구조

- `TodayNote/` 앱 (SwiftUI, `@Observable`)
- `TodayNoteWidget/` WidgetKit 익스텐션 (인터랙티브 위젯)
- `Shared/` 앱·위젯 공용 (모델, App Group 저장소, 초기 시드, `CompleteTodoIntent`)
- `sync-worker/` Cloudflare Worker(`today-note-sync`) + `deploy.py`, 첨부 파일 API(8 MiB KV 청크) 문서·`files_smoke_test.py`·`attach_file.py`
- `TodayNote/AttachmentService.swift` 첨부 업로드/다운로드/캐시/썸네일, `AttachmentViews.swift` 썸네일·칩·편집 목록, `AttachmentPreview.swift` QLPreviewController 프리뷰
- `project.yml` XcodeGen 설정 (앱 `com.seungwoo.todaynote`, 위젯 `com.seungwoo.todaynote.widgets`)

## 초기 데이터

미니앱 '오늘의 노트'에 저장된 실제 값(목표 6개, 12/23~12/27 공부 계획 21개와 완료 상태, 루틴 2개, 12/24 루틴 체크, 둥근체)을 최초 1회만 시드로 넣는다. 사용자의 테스트 입력(`나낭`, `ㅌ어ㅓㅌ`, `너엉`)은 넣지 않았다.

## 설치 (SideStore)

1. 최신 릴리스의 `TodayNote.ipa`를 내려받아 SideStore로 설치한다.
2. 설정(톱니바퀴) > **동기화 (iPhone ↔ iPad)**에서 동기화 서버는 미리 채워져 있으니 **동기화 코드**만 붙여넣고 "코드 저장"을 누른다.
3. 아이폰과 아이패드에 같은 코드를 넣으면 자동으로 서로 맞춰진다.
4. 위젯: 홈 화면 길게 누르기 > 위젯 추가 > TodayNote에서 원하는 크기를 고른다. 항목을 탭하면 완료되고 빗금이 채워지며, 다시 탭하면 완료가 풀린다.
5. 설정 > 진단의 **위젯 공유 폴더**가 "연결 안 됨"이면 SideStore에서 TodayNote를 지웠다가 다시 설치하면 대부분 해결된다(무료 개발자 계정 앱 그룹 권한).

무료 Apple 개발자 계정 제한상 동시에 서명할 수 있는 앱은 3개까지이고, SideStore 백그라운드 갱신으로 7일마다 다시 서명한다.

## 동기화 서버

`sync-worker/README.md` 참고. 공개 저장소에 토큰/시크릿은 없다.
