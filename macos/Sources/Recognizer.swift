import Foundation
import Vision

/// Apple Vision으로 이미지 속 글자와 QR/바코드를 읽는다. 전부 기기 안에서 처리된다.
/// 한 줄(같은 높이에 있는 인식 조각들을 묶은 것). box는 0~1로 정규화된 좌표(원점 왼쪽 아래).
struct OCRLine {
    let text: String
    let box: CGRect
    let parts: [OCRPart]
}

struct OCRPart {
    let recognized: VNRecognizedText
    let box: CGRect
}

enum Recognizer {
    static func text(in image: CGImage, languages: [String], keepLineBreaks: Bool, customWords: [String],
                     paragraphs: Bool = false) -> String {
        // 캡처 이미지 형식(색공간·비트수·알파)이 바뀌면 Vision이 빈 결과를 낼 때가 있어 8비트 sRGB로 다시 그려 넣는다.
        // 그래도 비면 2배로 키워 한 번 더 시도한다.
        for scale in [1, 2] {
            let img = normalized(image, scale: scale) ?? image
            let t = recognize(img, languages: languages, keepLineBreaks: keepLineBreaks, customWords: customWords,
                              paragraphs: paragraphs)
            if !t.isEmpty { return t }
        }
        return ""
    }

    /// 줄 단위 결과(글자·위치)를 돌려준다. 문단 합치기·표 만들기가 쓴다. text()와 같은 순서(1배 → 2배)로 시도한다.
    static func lines(in image: CGImage, languages: [String], customWords: [String]) -> (lines: [OCRLine], width: Int, height: Int) {
        for scale in [1, 2] {
            let img = normalized(image, scale: scale) ?? image
            let l = recognizeLines(img, languages: languages, customWords: customWords)
            if !l.isEmpty { return (l, img.width, img.height) }
        }
        return ([], image.width, image.height)
    }

    /// 이미지 형식 요약 (빈 결과 원인 확인용)
    static func describe(_ image: CGImage) -> String {
        "\(image.width)×\(image.height) bpc=\(image.bitsPerComponent) bpp=\(image.bitsPerPixel) alpha=\(image.alphaInfo.rawValue) " +
        "info=\(image.bitmapInfo.rawValue) cs=\(image.colorSpace?.name as String? ?? "nil")"
    }

    static func normalized(_ image: CGImage, scale: Int) -> CGImage? {
        let w = image.width * scale, h = image.height * scale
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))   // 투명 부분(창 그림자 등)은 흰 바탕으로
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    private static func recognize(_ image: CGImage, languages: [String], keepLineBreaks: Bool, customWords: [String],
                                  paragraphs: Bool) -> String {
        let found = recognizeLines(image, languages: languages, customWords: customWords)
        if keepLineBreaks && paragraphs { return joinParagraphs(found, width: image.width, height: image.height) }
        let lines = found.map(\.text)
        return keepLineBreaks ? lines.joined(separator: "\n") : joinFlowing(lines)
    }

    private static func recognizeLines(_ image: CGImage, languages: [String], customWords: [String]) -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = languages
        if !customWords.isEmpty { request.customWords = customWords }
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            Log.write("글자 인식 오류: \(error)")
            return []
        }
        // Vision은 굵기·색이 다른 부분을 같은 줄이라도 따로 돌려준다. 세로로 절반 이상 겹치면 한 줄로 묶는다.
        let observations = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        var rows: [[VNRecognizedTextObservation]] = []
        for o in observations {
            if let i = rows.indices.last(where: { idx in
                rows[idx].contains { r in
                    let overlap = min(r.boundingBox.maxY, o.boundingBox.maxY) - max(r.boundingBox.minY, o.boundingBox.minY)
                    return overlap > min(r.boundingBox.height, o.boundingBox.height) / 2
                }
            }) {
                rows[i].append(o)
            } else {
                rows.append([o])
            }
        }
        return rows.map { row in
            var parts: [OCRPart] = []
            for o in row.sorted(by: { $0.boundingBox.minX < $1.boundingBox.minX }) {
                if let c = o.topCandidates(1).first { parts.append(OCRPart(recognized: c, box: o.boundingBox)) }
            }
            let box = row.map(\.boundingBox).reduce(CGRect.null) { $0.union($1) }
            return OCRLine(text: tidy(parts.map { $0.recognized.string }.joined(separator: " ")), box: box, parts: parts)
        }
    }

    /// 한글·영문이 섞인 줄에서 Vision이 자주 내는 실수를 고친다.
    /// - 영문 대문자 옆 소문자 l → I (AI→Al, API→APl, OpenAI→OpenAl)
    /// - 영문 단어 첫머리 2 → Z, 글자 사이 0 → o (Zoom→2oom, Z0om)
    /// - 영문·숫자 뒤 조사 앞에 끼어든 공백 제거 (Swift 로 → Swift로)
    static func tidy(_ line: String) -> String {
        var s = line
        for (pattern, with) in [("(?<=[A-Z])l(?![a-z])", "I"),
                                ("(?<![A-Za-z0-9])2(?=[0o][a-z])", "Z"),
                                ("(?<=[A-Za-z])0(?=[a-z])", "o")] {
            s = s.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        // 괄호 안쪽 공백, 닫는 괄호 뒤 콜론 앞 공백: "(2분 ) :" → "(2분):"
        for (pattern, with) in [("(?<=\\() +", ""), (" +(?=\\))", ""), ("(?<=\\)) +(?=:)", "")] {
            s = s.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        let josa = "은|는|이|가|을|를|에|에서|에게|의|도|만|로|으로|와|과|랑|이랑|처럼|까지|부터|보다|한테|이나|나|라고|이라고|에는|에서는|로는|으로는"
        return s.replacingOccurrences(of: "(?<=[A-Za-z0-9]) (\(josa))(?=$|[\\s.,!?)\\]\"'])",
                                      with: "$1", options: .regularExpression)
    }

    /// 줄바꿈 없이 이을 때 한글·영문은 띄어 쓰고, 하이픈으로 끊긴 영단어는 붙인다.
    private static func joinFlowing(_ lines: [String]) -> String {
        var out = ""
        for line in lines.map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if out.isEmpty { out = line; continue }
            if out.hasSuffix("-"), let f = line.first, f.isLowercase {
                out.removeLast()
                out += line
            } else {
                out += " " + line
            }
        }
        return out
    }

    static func barcodes(in image: CGImage) -> [String] {
        let request = VNDetectBarcodesRequest()
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            NSLog("바코드 인식 실패: \(error)")
            return []
        }
        var seen = Set<String>()
        return (request.results ?? []).compactMap(\.payloadStringValue).filter { seen.insert($0).inserted }
    }
}
