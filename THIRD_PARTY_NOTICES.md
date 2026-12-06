# 제3자 구성 요소 고지

## 윈도우판 (`windows/`)

### 저장소에 포함된 모델 (`windows/models/`, 실행 파일에 내장)

| 파일 | 출처 | SHA-256 | 라이선스 |
|---|---|---|---|
| `ch_PP-OCRv5_det_mobile.onnx` | RapidOCR 모델 허브 v3.10.0 (PaddleOCR PP-OCRv5 글자 위치 검출 모델의 ONNX 변환본) | `4d97c44a20d30a81aad087d6a396b08f786c4635742afc391f6621f5c6ae78ae` | Apache License 2.0 |
| `korean_PP-OCRv5_rec_mobile.onnx` | RapidOCR 모델 허브 v3.10.0 (PaddleOCR PP-OCRv5 한국어 인식 모델의 ONNX 변환본) | `cd6e2ea50f6943ca7271eb8c56a877a5a90720b7047fe9c41a2e541a25773c9b` | Apache License 2.0 |
| `ppocrv5_korean_dict.txt` | PaddleOCR `ppocr/utils/dict/ppocrv5_korean_dict.txt` | `a88071c68c01707489baa79ebe0405b7beb5cca229f4fc94cc3ef992328802d7` | Apache License 2.0 |

- PaddleOCR: https://github.com/PaddlePaddle/PaddleOCR (Copyright PaddlePaddle Authors, Apache License 2.0)
- RapidOCR: https://github.com/RapidAI/RapidOCR (Apache License 2.0)
- Apache License 2.0 전문: https://www.apache.org/licenses/LICENSE-2.0
- 위 모델 파일은 원본을 수정하지 않고 그대로 포함했습니다.

### 빌드할 때 NuGet에서 내려받는 패키지 (저장소에 소스 없음)

| 패키지 | 버전 | 라이선스 | 출처 |
|---|---|---|---|
| Microsoft.ML.OnnxRuntime | 1.32.0 | MIT | https://github.com/microsoft/onnxruntime |
| ZXing.Net | 0.16.9 | Apache License 2.0 | https://github.com/micjahn/ZXing.Net |
| System.Speech | 8.0.0 | MIT | https://github.com/dotnet/runtime |

### 시험용 그림

`windows/qa/samples/`의 이미지는 이 저장소의 스크립트(`make-samples.ps1`, `make-layout-samples.ps1`)로 직접 만든 문장과 표를 Windows 기본 글꼴로 렌더링한 시험용 그림입니다. 글꼴 파일 자체는 포함하지 않습니다.

## 맥판 (`macos/`)

macOS에 내장된 프레임워크(AppKit, Vision, Carbon, AVFoundation, FoundationModels, Translation)만 사용하고 외부 패키지를 쓰지 않습니다.
