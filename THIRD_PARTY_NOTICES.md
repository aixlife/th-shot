# 제3자 구성 요소 고지

윈도우판(`windows/`)은 빌드할 때 다음 패키지를 NuGet에서 내려받아 포함합니다. 이 저장소에는 해당 패키지의 소스가 들어 있지 않습니다.

| 패키지 | 버전 | 라이선스 | 출처 |
|---|---|---|---|
| ZXing.Net | 0.16.9 | Apache License 2.0 | https://github.com/micjahn/ZXing.Net |
| System.Speech | 8.0.0 | MIT | https://github.com/dotnet/runtime |

맥판(`macos/`)은 macOS에 내장된 프레임워크(AppKit, Vision, Carbon, AVFoundation)만 사용하고 외부 패키지를 쓰지 않습니다.

`windows/qa/samples/`의 이미지는 이 저장소의 스크립트(`make-samples.ps1`)로 직접 만든 문장을 Windows 기본 글꼴로 렌더링한 시험용 그림입니다. 글꼴 파일 자체는 포함하지 않습니다.
