import Foundation

/// 문단 합치기: 줄 사이 세로 간격·들여쓰기·목록 기호로 문단 경계를 정하고, 같은 문단의 줄은 이어 붙인다.
extension Recognizer {
    /// 줄 목록(위에서 아래 순서)을 문단으로 묶어 "\n\n"으로 구분한 글을 만든다.
    static func joinParagraphs(_ lines: [OCRLine], width: Int, height: Int) -> String {
        let items = lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !items.isEmpty else { return "" }
        let heights = items.map(\.box.height).sorted()
        let lineHpx = heights[heights.count / 2] * CGFloat(height)   // 가운데 값 = 대표 글자줄 높이(픽셀)
        var paragraphs: [[OCRLine]] = [[items[0]]]
        for i in 1..<items.count {
            let prev = items[i - 1], cur = items[i]
            if startsNewParagraph(prev: prev, cur: cur, lineHpx: lineHpx, width: width, height: height) {
                paragraphs.append([cur])
            } else {
                paragraphs[paragraphs.count - 1].append(cur)
            }
        }
        return paragraphs.map { joinWrapped($0.map(\.text)) }.joined(separator: "\n\n")
    }

    /// 같은 문단의 줄을 잇는다. 한글·영문은 공백으로, 영문 글자 사이에서 하이픈으로 끊긴 줄은 하이픈을 지우고 붙인다.
    static func joinWrapped(_ lines: [String]) -> String {
        var out = ""
        for line in lines.map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if out.isEmpty { out = line; continue }
            let chars = Array(out)
            if chars.count >= 2, chars[chars.count - 1] == "-", isLatinLetter(chars[chars.count - 2]),
               let f = line.first, isLatinLetter(f) {
                out.removeLast()
                out += line
            } else {
                out += " " + line
            }
        }
        return out
    }

    private static func isLatinLetter(_ c: Character) -> Bool { c.isASCII && c.isLetter }

    static func startsNewParagraph(prev: OCRLine, cur: OCRLine, lineHpx: CGFloat, width: Int, height: Int) -> Bool {
        // 위 줄 아래끝과 이 줄 위끝 사이 빈 간격 (픽셀). 보통 줄 간격은 글자 높이의 0.2~0.5배.
        let gap = (prev.box.minY - cur.box.maxY) * CGFloat(height)
        if gap > lineHpx * 0.7 { return true }
        // 첫 줄 들여쓰기: 이 줄이 위 줄보다 글자 높이의 1.5배 넘게 오른쪽에서 시작
        if (cur.box.minX - prev.box.minX) * CGFloat(width) > lineHpx * 1.5 { return true }
        // 목록 기호·번호로 시작하면 새 항목
        return startsWithMarker(cur.text)
    }

    private static func startsWithMarker(_ s: String) -> Bool {
        s.range(of: "^\\s*([-•·●○▪■□▶▷*]\\s|\\d{1,2}[.)]\\s|[①-⑳])", options: .regularExpression) != nil
    }
}
