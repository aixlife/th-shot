# 스크린샤트 (ScreenShart)

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B%20Apple%20Silicon-black)
![Windows 10/11](https://img.shields.io/badge/Windows-10%202004%2B%20%7C%2011-0078D6)

화면에서 영역을 드래그하면 그 안의 글자를 읽어 바로 클립보드에 넣어 주는 작은 앱입니다. 한국어와 영어가 섞인 화면을 잘 읽도록 다듬었습니다.

- 글자 인식은 운영체제 내장 엔진(맥: Apple Vision, 윈도우: Windows OCR)으로 **기기 안에서만** 처리합니다. 화면 내용을 외부로 보내지 않습니다.
- 계정, 광고, 네트워크 통신이 없습니다.

## 기능

| 맥 | 윈도우 | 동작 |
|---|---|---|
| ⇧⌘2 | Ctrl+Shift+2 | 영역을 골라 글자 복사 |
| ⌥⇧⌘2 | Ctrl+Alt+Shift+2 | 직전 영역 다시 캡처 |
| ⌥⇧⌘B | Ctrl+Alt+Shift+B | QR/바코드 읽기 |
| ⌥⇧⌘S | Ctrl+Alt+Shift+S | 캡처 후 소리 내어 읽기 |

메뉴(맥: 메뉴바 아이콘, 윈도우: 트레이 아이콘)에서 다음을 설정할 수 있습니다.
- 줄바꿈 유지
- 이어붙이기 클립보드
- 인식 언어
- 로그인 시 실행

맥판은 한영 혼용 문장에서 자주 생기는 인식 실수를 자동으로 보정합니다.
- `OpenAl` → `OpenAI`
- `Swift 로` → `Swift로`
- 같은 줄이 여러 조각으로 쪼개진 것을 한 줄로 합침

## 맥 (Apple Silicon, macOS 13 이상)

Xcode Command Line Tools(`xcode-select --install`)만 있으면 됩니다.

```bash
cd macos
./build.sh            # build/스크린샤트.app 생성
./build.sh install    # ~/Applications 에 설치하고 실행
```

1. 처음 실행하면 화면 기록 권한을 묻습니다. 시스템 설정 > 개인정보 보호 및 보안 > 화면 기록에서 스크린샤트를 켭니다.
2. 메뉴의 "권한 켠 뒤 스크린샤트 다시 시작"을 누릅니다.
3. 재부팅 후에도 자동으로 켜지게 하려면 메뉴에서 "로그인 시 실행"을 켜거나, 시스템 설정 > 일반 > 로그인 항목에 추가합니다.

**서명과 권한:** 화면 기록 권한은 앱 서명에 묶여 있습니다. 임시(ad-hoc) 서명으로 빌드하면 다시 빌드할 때마다 권한을 새로 켜야 합니다. 키체인 접근 > 인증서 지원 > 인증서 생성(유형: 코드 서명)으로 로컬 인증서를 하나 만들어 두면, 이 인증서로 서명해 권한이 유지됩니다. 인증서 이름에 `Local`을 넣으면 `build.sh`가 자동으로 고르고, 다른 이름이면 `SIGN_ID="인증서 이름" ./build.sh`로 지정합니다.

**문제가 생기면:** 동작 기록이 `~/Library/Logs/ScreenShart.log`에 남습니다. 메뉴의 "기록 파일 보기"로 열 수 있습니다.
- 기록에는 시간, 이미지 크기, 인식한 글자 수만 남고 글자 내용은 남지 않습니다.
- 글자를 하나도 찾지 못한 경우에는 원인 확인을 위해 그 캡처 1장을 `~/Library/Logs/ScreenShart-last-empty.png`에 저장합니다. 이 파일은 매번 덮어써지며, 지워도 됩니다.

검증용 명령줄:
```bash
build/스크린샤트.app/Contents/MacOS/ScreenShart --ocr 이미지.png [--flow]
build/스크린샤트.app/Contents/MacOS/ScreenShart --barcode 이미지.png
```

## 윈도우 (Windows 10 2004 이상 / 11, x64)

.NET 8 SDK가 필요합니다. 맥이나 윈도우 어디서든 빌드할 수 있습니다.

```bash
cd windows
dotnet publish -c Release --self-contained -p:PublishSingleFile=true \
  -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o dist
```

- 결과물 `dist/ScreenShart.exe` 하나만 복사해서 실행하면 됩니다(.NET 설치 불필요).
- 코드 서명이 없어서 첫 실행 때 SmartScreen 경고가 뜰 수 있습니다. "추가 정보 → 실행"을 누르면 됩니다.
- 한글을 인식하려면 Windows에 한국어 언어(OCR 기능 포함)가 설치되어 있어야 합니다. 설정 > 시간 및 언어 > 언어 및 지역에서 설치합니다.
- 설정 파일은 `%APPDATA%\ScreenShart\settings.json`, 동작 기록은 `%APPDATA%\ScreenShart\log.txt`에 있습니다.

검증:
- 명령줄: `ScreenShart.exe --ocr 이미지.png 결과.txt [--flow] [--lang ko]`, `--barcode 이미지.png 결과.txt`, `--languages 결과.txt`
- OCR 정확도 측정: `pwsh qa/make-samples.ps1`(샘플 생성) → `pwsh qa/ocr-bench.ps1 -Exe dist\ScreenShart.exe`
- 실제 화면 시나리오(앱을 띄운 같은 데스크톱에서): `pwsh qa/e2e-run.ps1 -Scenario basic`

## 알려진 한계

- 단축키 기호(⇧⌘⌥⌃)처럼 글자가 아닌 기호는 인식하지 못하거나 엉뚱한 숫자로 읽을 수 있습니다.
- 다른 앱이 같은 단축키를 쓰고 있으면 등록에 실패합니다. 맥판은 5초마다 다시 시도하므로, 그 앱을 끄면 자동으로 단축키를 되찾습니다.
- 맥판은 Apple Silicon 전용으로 빌드됩니다. Intel 맥에서 쓰려면 `build.sh`의 `-target`을 `x86_64-apple-macos13.0`으로 바꿉니다.

## 기여

버그 제보와 개선 제안을 환영합니다. [CONTRIBUTING.md](CONTRIBUTING.md)를 참고해 주세요. 보안 문제는 공개 이슈 대신 [SECURITY.md](SECURITY.md)의 방법으로 알려 주세요.

## 라이선스와 고지

- 이 저장소의 코드는 [MIT 라이선스](LICENSE)를 따릅니다.
- 윈도우판은 [ZXing.Net](https://github.com/micjahn/ZXing.Net)(Apache-2.0)을 사용합니다. 자세한 내용은 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)에 있습니다.
- Apple, macOS, Vision은 Apple Inc.의 상표이고 Windows는 Microsoft Corporation의 상표입니다. 이 프로젝트는 두 회사와 관련이 없습니다.
- 이 소프트웨어는 "있는 그대로" 제공되며, 인식 결과의 정확성을 보장하지 않습니다. 중요한 문서는 결과를 직접 확인해 주세요.
