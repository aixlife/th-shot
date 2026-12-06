#!/bin/bash
# 스샷.app 빌드: ./build.sh          (결과: build/스샷.app)
#                     ./build.sh install  (~/Applications/스샷.app 로 설치 후 실행)
set -euo pipefail
cd "$(dirname "$0")"

APP="build/스샷.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Apple Silicon 전용
# FoundationModels·Translation 은 macOS 26/15 이상에만 있다. 약하게 연결해 구형 macOS 에서도 앱이 뜨게 한다 (쓰는 곳은 #available 로 막는다).
swiftc -O -target arm64-apple-macos13.0 -Xlinker -weak_framework -Xlinker FoundationModels -Xlinker -weak_framework -Xlinker Translation -o "$APP/Contents/MacOS/th-shot" Sources/*.swift

cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# 화면 기록 권한은 서명 기준으로 기억된다. 임시(ad-hoc) 서명은 빌드할 때마다 바뀌어 권한이 풀리므로,
# 키체인에 로컬 서명 인증서가 있으면 그것으로 서명한다. SIGN_ID 로 직접 지정할 수도 있다.
SIGN_ID="${SIGN_ID:-$(security find-identity -p codesigning -v 2>/dev/null | sed -n 's/.*"\(.*Local.*\)"/\1/p' | head -1)}"
codesign --force --sign "${SIGN_ID:--}" -i com.aixlife.screenshart "$APP"
echo "서명: ${SIGN_ID:-ad-hoc}"
echo "빌드 완료: $(pwd)/$APP"

if [ "${1:-}" = "install" ]; then
    DEST="$HOME/Applications/스샷.app"
    pkill -x th-shot 2>/dev/null || true; pkill -x ScreenShart 2>/dev/null || true
    sleep 1
    mkdir -p "$HOME/Applications"
    rm -rf "$DEST"
    cp -R "$APP" "$DEST"
    open "$DEST"
    echo "설치·실행: $DEST"
fi
