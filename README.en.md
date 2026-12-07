<div align="center">

<img src="macos/AppIcon-1024.png" width="128" alt="th-shot icon">

# th-shot (스샷)

**Drag over any part of your screen, and the text inside lands on your clipboard.**<br>
Tuned for screens that mix Korean and English. Everything runs on your device.

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B%20Apple%20Silicon-black)
![Windows 10/11](https://img.shields.io/badge/Windows-10%202004%2B%20%7C%2011-0078D6)
![Offline](https://img.shields.io/badge/processing-on--device%20only-2F6BFF)

[한국어](README.md) · [Install](#install) · [Features](#features) · [macOS](#macos-apple-silicon-macos-13) · [Windows](#windows-windows-10-2004--11-x64) · [Known limitations](#known-limitations)

<img src="docs/demo.gif" width="760" alt="Press Shift-Command-2, drag over a notice, a Copied toast appears, and pasting into a memo inserts the same text">

<sub>⇧⌘2 → drag → "Copied" → paste. Recorded from the real app.</sub>

</div>

## Who it is for

| Who | What th-shot does |
|---|---|
| **People who retype text from the screen** | Grabs text from images, PDFs, video subtitles, and web pages that block copying |
| **People who write in Korean and English** | Fixes spacing and commonly misread characters in mixed Korean-English text |
| **People who move tables into spreadsheets** | Table mode pastes into Excel, Numbers, and Google Sheets cell by cell |
| **People who must keep screen content private** | Recognition, AI cleanup, and translation all run on the device. No account, no ads, no network traffic |

## Install

| OS | How | Requirements |
|---|---|---|
| macOS (Apple Silicon, 13+) | `cd macos && ./build.sh install` | Xcode Command Line Tools |
| Windows 10 2004+ / 11 (x64) | `cd windows && dotnet publish ...`, then run `th-shot.exe` ([details](#windows-windows-10-2004--11-x64)) | .NET 8 SDK (build time only) |

> There are no prebuilt installers yet. Please build from source as shown above.

## Features

| macOS | Windows | Action |
|---|---|---|
| ⇧⌘2 | Ctrl+Shift+2 | Select an area and copy its text |
| ⌥⇧⌘2 | Ctrl+Alt+Shift+2 | Capture the previous area again |
| ⌥⇧⌘T | Ctrl+Alt+Shift+T | Copy as a table (pastes cell by cell into Excel, Numbers, Google Sheets) |
| ⌥⇧⌘A | - | AI cleanup: fixes spacing and typos in context (macOS 26+, Apple Intelligence) |
| ⌥⇧⌘E | - | Translate: Korean to English, any other language to Korean (macOS 26+) |
| ⌥⇧⌘B | Ctrl+Alt+Shift+B | Read QR codes and barcodes |
| ⌥⇧⌘S | Ctrl+Alt+Shift+S | Capture, then read the text aloud |

Settings in the menu (macOS: menu bar icon, Windows: tray icon). The app UI is in Korean; English names are given for reference.
- Keep line breaks (줄바꿈 유지)
- Join paragraphs (문단 합치기): joins lines that were wrapped on screen into paragraphs
- Append to clipboard (이어붙이기 클립보드)
- Recognition languages (인식 언어)
- Launch at login (로그인 시 실행)
- macOS: Copy original again (원문 다시 복사), restores the text from before AI cleanup or translation
- Windows: High-accuracy mode (고정밀 모드), PP-OCRv5 Korean model, off by default

**AI cleanup safeguard:** if the AI's result changes numbers, URLs, English words, or the line count, or differs too much overall, the result is discarded and the original text is copied. Only the on-device model is used.

**Toast position:** the "Copied" toast appears right below the mouse pointer on the monitor where you finished the capture.

## macOS (Apple Silicon, macOS 13+)

You only need the Xcode Command Line Tools (`xcode-select --install`). AI cleanup, translation, and the document-based table mode work on macOS 26 or later; on earlier versions the app shows a notice instead.

```bash
cd macos
./build.sh            # builds build/스샷.app
./build.sh install    # installs to ~/Applications and launches it
```

1. On first launch, macOS asks for Screen Recording permission. Turn on 스샷 in System Settings > Privacy & Security > Screen Recording.
2. Choose "권한 켠 뒤 스샷 다시 시작" (restart after granting permission) in the menu.
3. To start it automatically after a reboot, turn on "로그인 시 실행" (launch at login) in the menu.

**Signing and permissions:** Screen Recording permission is tied to the app's signature. With an ad-hoc signature you have to grant permission again after every rebuild. Create a local certificate once via Keychain Access > Certificate Assistant > Create a Certificate (type: Code Signing) and the permission will persist. If the certificate name contains `Local`, `build.sh` picks it automatically; otherwise set it with `SIGN_ID="certificate name" ./build.sh`.

**Translation languages:** if the translation model for a language is missing, the original text is copied and the app tells you to download it in System Settings > General > Language & Region > Translation Languages.

**Troubleshooting:** a log is written to `~/Library/Logs/th-shot.log`. Open it from the menu item "기록 파일 보기" (view log).
- The log records only time, image size, and character count, never the recognized text.
- When no text is found at all, that one capture is saved to `~/Library/Logs/th-shot-last-empty.png` for diagnosis. It is overwritten each time and safe to delete.

Command line for verification:
```bash
B=build/스샷.app/Contents/MacOS/th-shot
$B --ocr image.png [--flow] [--paragraph] [--refine]
$B --table image.png [--aligned]
$B --translate image.png [--to en|ko]
$B --barcode image.png
```

## Windows (Windows 10 2004+ / 11, x64)

Requires the .NET 8 SDK. You can build on either macOS or Windows.

```bash
cd windows
dotnet publish -c Release --self-contained -p:PublishSingleFile=true \
  -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o dist
```

- Copy and run the single file `dist/th-shot.exe` (no .NET install needed, about 104 MB).
- The exe is not code-signed, so SmartScreen may warn on first run. Click "More info → Run anyway".
- To recognize Korean, Windows needs the Korean language with its OCR feature installed: Settings > Time & language > Language & region.
- Settings are in `%APPDATA%\th-shot\settings.json`, the log in `%APPDATA%\th-shot\log.txt`.
- High-accuracy mode and table mode use the PP-OCRv5 Korean model embedded in the exe. The first use takes about a second to load the model. If the model fails to load, the app falls back to the built-in Windows recognizer.

Verification:
- Command line: `th-shot.exe --ocr image.png out.txt [--flow] [--paragraph] [--engine windows|ppocr]`, `--table image.png out.tsv`, `--barcode image.png out.txt`, `--languages out.txt`
- OCR accuracy: `pwsh qa/make-samples.ps1` (generate samples) → `pwsh qa/ocr-bench.ps1 -Exe dist\th-shot.exe`
- Table and paragraph tests: `pwsh qa/make-layout-samples.ps1` → `pwsh qa/cli-layout.ps1`
- Real-screen scenarios (on the same desktop where the app runs): `pwsh qa/e2e-run.ps1 -Scenario basic|table|paragraph|ppocr`

## Known limitations

- Non-letter symbols such as shortcut glyphs (⇧⌘⌥⌃) may be skipped or read as unrelated digits.
- AI cleanup cannot fix some recognition errors (for example reading "AI" as "A!"), and the safeguard sometimes rejects a valid correction.
- Translation may render proper nouns such as app names differently.
- Table mode does not support line breaks within a cell or merged cells.
- Windows high-accuracy mode reads only Korean, English, and digits; it cannot read Chinese characters or Japanese.
- If another app already uses the same shortcut, registration fails. The macOS version retries every 5 seconds, so it takes the shortcut back once that app quits.
- The macOS version is built for Apple Silicon only. For Intel Macs, change `-target` in `build.sh` to `x86_64-apple-macos13.0`.

## Contributing

Bug reports and suggestions are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) (Korean). Please report security issues privately as described in [SECURITY.md](SECURITY.md) instead of opening a public issue.

## License and notices

- The code in this repository is licensed under the [MIT License](LICENSE).
- Licenses for the PP-OCRv5 models (Apache-2.0) bundled with the Windows version and for the packages it uses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- Apple, macOS, Apple Intelligence, and Vision are trademarks of Apple Inc.; Windows is a trademark of Microsoft Corporation. PaddleOCR belongs to the PaddlePaddle project. This project is not affiliated with any of them.
- This software is provided "as is" with no guarantee that recognition, cleanup, or translation results are accurate. Please check the results yourself for important documents.
