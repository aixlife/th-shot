<div align="center">

<img src="macos/AppIcon-1024.png" width="128" alt="스샷 아이콘">

# 스샷 (th-shot)

**화면을 드래그하면, 그 안의 글자가 바로 클립보드로.**<br>
한국어·영어가 섞인 화면을 잘 읽고, 모든 처리는 기기 안에서 끝납니다.

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B%20Apple%20Silicon-black)
![Windows 10/11](https://img.shields.io/badge/Windows-10%202004%2B%20%7C%2011-0078D6)
![Offline](https://img.shields.io/badge/처리-기기%20안에서만-2F6BFF)

[English](README.en.md) · [설치](#설치) · [기능](#기능) · [맥](#맥-apple-silicon-macos-13-이상) · [윈도우](#윈도우-windows-10-2004-이상--11-x64) · [알려진 한계](#알려진-한계)

<img src="docs/demo.gif" width="760" alt="⇧⌘2를 누르고 공지 글을 드래그하면 복사됨 알림이 뜨고, 메모장에 붙여넣으면 글자가 그대로 들어간다">

<sub>⇧⌘2 → 드래그 → "복사됨" → 붙여넣기. 실제 앱을 녹화한 화면입니다.</sub>

</div>

## 이런 분께 맞습니다

| 이런 분 | 스샷이 하는 일 |
|---|---|
| **글자를 옮겨 적는 일이 잦은 분** | 이미지, PDF, 영상 자막, 복사가 막힌 웹페이지의 글자를 바로 가져옵니다 |
| **한국어·영어를 섞어 쓰는 분** | 한영 혼용 문장의 띄어쓰기와 자주 틀리는 글자를 보정합니다 |
| **표를 엑셀로 옮기는 분** | 표 모드로 복사하면 엑셀·넘버스·구글 시트에 칸 단위로 붙습니다 |
| **화면 내용을 밖으로 보내면 안 되는 분** | 인식·AI 다듬기·번역 모두 기기 안에서 처리합니다. 계정·광고·네트워크 통신이 없습니다 |

## 설치

| 운영체제 | 방법 | 필요한 것 |
|---|---|---|
| 맥 (Apple Silicon, macOS 13+) | `cd macos && ./build.sh install` | Xcode Command Line Tools |
| 윈도우 10 2004+ / 11 (x64) | `cd windows && dotnet publish ...` 후 `th-shot.exe` 실행 ([자세히](#윈도우-windows-10-2004-이상--11-x64)) | .NET 8 SDK (빌드할 때만) |

> 아직 미리 빌드한 설치 파일은 없습니다. 위 방법으로 직접 빌드해 주세요.

## 기능

| 맥 | 윈도우 | 동작 |
|---|---|---|
| ⇧⌘2 | Ctrl+Shift+2 | 영역을 골라 글자 복사 |
| ⌥⇧⌘2 | Ctrl+Alt+Shift+2 | 직전 영역 다시 캡처 |
| ⌥⇧⌘T | Ctrl+Alt+Shift+T | 표로 복사 (엑셀·넘버스·구글 시트에 칸 단위로 붙음) |
| ⌥⇧⌘A | - | AI 다듬기: 띄어쓰기·오타를 문맥에 맞게 교정 (macOS 26+, Apple Intelligence) |
| ⌥⇧⌘E | - | 번역: 한국어는 영어로, 그 밖의 언어는 한국어로 (macOS 26+) |
| ⌥⇧⌘B | Ctrl+Alt+Shift+B | QR/바코드 읽기 |
| ⌥⇧⌘S | Ctrl+Alt+Shift+S | 캡처 후 소리 내어 읽기 |

메뉴(맥: 메뉴바 아이콘, 윈도우: 트레이 아이콘)에서 설정할 수 있는 것:
- 줄바꿈 유지
- 문단 합치기: 화면에서 접힌 줄을 문단으로 합침
- 이어붙이기 클립보드
- 인식 언어
- 로그인 시 실행
- 맥: 원문 다시 복사(AI 다듬기·번역 전 글자로 되돌림)
- 윈도우: 고정밀 모드(PP-OCRv5 한국어 모델, 기본 끔)

**AI 다듬기 안전장치:** AI가 고친 결과에서 숫자, URL, 영문 단어, 줄 수가 바뀌거나 너무 많이 달라지면 고친 결과를 버리고 원문을 복사합니다. AI는 맥 안의 모델만 씁니다.

**알림 위치:** "복사됨" 알림은 캡처를 끝낸 모니터의 마우스 포인터 바로 아래에 뜹니다.

## 맥 (Apple Silicon, macOS 13 이상)

Xcode Command Line Tools(`xcode-select --install`)만 있으면 됩니다. AI 다듬기, 번역, 문서 인식 기반 표 모드는 macOS 26 이상에서 동작하고, 그보다 낮은 OS에서는 안내만 뜹니다.

```bash
cd macos
./build.sh            # build/스샷.app 생성
./build.sh install    # ~/Applications 에 설치하고 실행
```

1. 처음 실행하면 화면 기록 권한을 묻습니다. 시스템 설정 > 개인정보 보호 및 보안 > 화면 기록에서 스샷을 켭니다.
2. 메뉴의 "권한 켠 뒤 스샷 다시 시작"을 누릅니다.
3. 재부팅 후에도 자동으로 켜지게 하려면 메뉴에서 "로그인 시 실행"을 켭니다.

**서명과 권한:** 화면 기록 권한은 앱 서명에 묶여 있습니다. 임시(ad-hoc) 서명으로 빌드하면 다시 빌드할 때마다 권한을 새로 켜야 합니다. 키체인 접근 > 인증서 지원 > 인증서 생성(유형: 코드 서명)으로 로컬 인증서를 하나 만들어 두면, 이 인증서로 서명해 권한이 유지됩니다. 인증서 이름에 `Local`을 넣으면 `build.sh`가 자동으로 고르고, 다른 이름이면 `SIGN_ID="인증서 이름" ./build.sh`로 지정합니다.

**번역 언어:** 번역 언어 모델이 없으면 원문을 복사하고, 시스템 설정 > 일반 > 언어 및 지역 > 번역 언어에서 받으라고 안내합니다.

**문제가 생기면:** 동작 기록이 `~/Library/Logs/th-shot.log`에 남습니다. 메뉴의 "기록 파일 보기"로 열 수 있습니다.
- 기록에는 시간, 이미지 크기, 글자 수만 남고 글자 내용은 남지 않습니다.
- 글자를 하나도 찾지 못한 경우에는 원인 확인을 위해 그 캡처 1장을 `~/Library/Logs/th-shot-last-empty.png`에 저장합니다. 이 파일은 매번 덮어써지며, 지워도 됩니다.

검증용 명령줄:
```bash
B=build/스샷.app/Contents/MacOS/th-shot
$B --ocr 이미지.png [--flow] [--paragraph] [--refine]
$B --table 이미지.png [--aligned]
$B --translate 이미지.png [--to en|ko]
$B --barcode 이미지.png
```

## 윈도우 (Windows 10 2004 이상 / 11, x64)

.NET 8 SDK가 필요합니다. 맥이나 윈도우 어디서든 빌드할 수 있습니다.

```bash
cd windows
dotnet publish -c Release --self-contained -p:PublishSingleFile=true \
  -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o dist
```

- 결과물 `dist/th-shot.exe` 하나만 복사해서 실행하면 됩니다(.NET 설치 불필요, 약 104MB).
- 코드 서명이 없어서 첫 실행 때 SmartScreen 경고가 뜰 수 있습니다. "추가 정보 → 실행"을 누르면 됩니다.
- 한글을 인식하려면 Windows에 한국어 언어(OCR 기능 포함)가 설치되어 있어야 합니다. 설정 > 시간 및 언어 > 언어 및 지역에서 설치합니다.
- 설정은 `%APPDATA%\th-shot\settings.json`, 동작 기록은 `%APPDATA%\th-shot\log.txt`에 있습니다.
- 고정밀 모드와 표 모드는 실행 파일에 들어 있는 PP-OCRv5 한국어 모델을 씁니다. 처음 쓸 때 모델을 올리느라 1초쯤 걸립니다. 모델을 불러오지 못하면 윈도우 기본 인식으로 돌아갑니다.

검증:
- 명령줄: `th-shot.exe --ocr 이미지.png 결과.txt [--flow] [--paragraph] [--engine windows|ppocr]`, `--table 이미지.png 결과.tsv`, `--barcode 이미지.png 결과.txt`, `--languages 결과.txt`
- OCR 정확도 측정: `pwsh qa/make-samples.ps1`(샘플 생성) → `pwsh qa/ocr-bench.ps1 -Exe dist\th-shot.exe`
- 표·문단 시험: `pwsh qa/make-layout-samples.ps1` → `pwsh qa/cli-layout.ps1`
- 실제 화면 시나리오(앱을 띄운 같은 데스크톱에서): `pwsh qa/e2e-run.ps1 -Scenario basic|table|paragraph|ppocr`

## 알려진 한계

- 단축키 기호(⇧⌘⌥⌃)처럼 글자가 아닌 기호는 인식하지 못하거나 엉뚱한 숫자로 읽을 수 있습니다.
- AI 다듬기는 일부 인식 오류(예: AI를 A!로 읽음)를 고치지 못하고, 안전장치 때문에 정당한 교정이 거부될 때도 있습니다.
- 번역은 앱 이름 같은 고유명사를 다르게 옮길 수 있습니다.
- 표 모드는 한 칸 안에서 줄이 바뀐 표와 합쳐진 칸을 지원하지 않습니다.
- 윈도우 고정밀 모드는 한글·영문·숫자 전용이라 한자·일본어는 읽지 못합니다.
- 다른 앱이 같은 단축키를 쓰고 있으면 등록에 실패합니다. 맥판은 5초마다 다시 시도하므로, 그 앱을 끄면 자동으로 단축키를 되찾습니다.
- 맥판은 Apple Silicon 전용으로 빌드됩니다. Intel 맥에서 쓰려면 `build.sh`의 `-target`을 `x86_64-apple-macos13.0`으로 바꿉니다.

## 기여

버그 제보와 개선 제안을 환영합니다. [CONTRIBUTING.md](CONTRIBUTING.md)를 참고해 주세요. 보안 문제는 공개 이슈 대신 [SECURITY.md](SECURITY.md)의 방법으로 알려 주세요.

## 라이선스와 고지

- 이 저장소의 코드는 [MIT 라이선스](LICENSE)를 따릅니다.
- 윈도우판에 포함된 PP-OCRv5 모델(Apache-2.0)과 사용하는 패키지의 라이선스는 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)에 있습니다.
- Apple, macOS, Apple Intelligence, Vision은 Apple Inc.의 상표이고 Windows는 Microsoft Corporation의 상표입니다. PaddleOCR는 PaddlePaddle 프로젝트의 것입니다. 이 프로젝트는 이들과 관련이 없습니다.
- 이 소프트웨어는 "있는 그대로" 제공되며, 인식·교정·번역 결과의 정확성을 보장하지 않습니다. 중요한 문서는 결과를 직접 확인해 주세요.
