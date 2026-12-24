#!/usr/bin/env bash
# 저장소 Chltmddn752/TodayNote 가 생긴 뒤 실행: push → GitHub Actions 빌드 대기 → 릴리스·IPA 검증
set -euo pipefail
REPO="Chltmddn752/TodayNote"
SHA=$(git rev-parse HEAD)

git push -u origin main

echo "워크플로 실행을 찾는 중..."
RUN_ID=""
for i in $(seq 1 30); do
  RUN_ID=$(gh run list -R "$REPO" --workflow build.yml --limit 5 --json databaseId,headSha,status \
    | python3 -c "import sys,json; sha='$SHA'; runs=json.load(sys.stdin); print(next((str(r['databaseId']) for r in runs if r.get('headSha')==sha), ''))")
  [ -n "$RUN_ID" ] && break
  sleep 5
done
if [ -z "$RUN_ID" ]; then echo "워크플로 실행을 찾지 못했습니다"; exit 1; fi
echo "RUN_ID=$RUN_ID"

gh run watch "$RUN_ID" -R "$REPO" --exit-status || true
gh run view "$RUN_ID" -R "$REPO" --json status,conclusion,url,displayTitle

TAG=$(gh release list -R "$REPO" --limit 1 --json tagName --jq '.[0].tagName')
echo "TAG=$TAG"
gh release view "$TAG" -R "$REPO" --json tagName,url,assets --jq '{tag:.tagName, url:.url, assets:[.assets[]|{name,size,url: .url}]}'

mkdir -p /tmp/todaynote-verify && cd /tmp/todaynote-verify
curl -sSL -o TodayNote.ipa "https://github.com/$REPO/releases/download/$TAG/TodayNote.ipa"
ls -lh TodayNote.ipa
unzip -l TodayNote.ipa | grep -E "Payload/TodayNote.app/(PlugIns/TodayNoteWidgetExtension.appex/TodayNoteWidgetExtension|TodayNote$|Jua-Regular.ttf|Info.plist)" || true
rm -rf Payload && unzip -q TodayNote.ipa
echo "--- appex 정보 ---"
/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" Payload/TodayNote.app/PlugIns/TodayNoteWidgetExtension.appex/Info.plist 2>/dev/null || python3 -c "import plistlib;print(plistlib.load(open('Payload/TodayNote.app/PlugIns/TodayNoteWidgetExtension.appex/Info.plist','rb')).get('CFBundleIdentifier'))"
echo "다운로드 URL: https://github.com/$REPO/releases/download/$TAG/TodayNote.ipa"
