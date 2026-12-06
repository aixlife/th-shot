import AppKit
import Vision

struct TableResult {
    let rows: [[String]]
    let source: String        // "문서 인식" / "열 정렬"
    var rowCount: Int { rows.count }
    var columnCount: Int { rows.map(\.count).max() ?? 0 }
    var tsv: String { TableMode.tsv(rows) }
    var html: String { TableMode.html(rows) }
}

/// 표 모드: 캡처한 표를 탭 구분 글(TSV)과 HTML 표로 만든다. 모두 기기 안에서 처리된다.
enum TableMode {
    static let languages = ["ko-KR", "en-US"]

    // MARK: 만들기 (순수 함수, 시험 가능)

    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }

    static func tsv(_ rows: [[String]]) -> String {
        rows.map { $0.map(clean).joined(separator: "\t") }.joined(separator: "\n")
    }

    static func html(_ rows: [[String]]) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        let body = rows.map { "<tr>" + $0.map { "<td>\(esc(clean($0)))</td>" }.joined() + "</tr>" }.joined()
        return "<html><head><meta charset=\"utf-8\"></head><body><table>\(body)</table></body></html>"
    }

    /// 글과 HTML 표를 함께 클립보드에 넣는다. 엑셀·넘버스·구글 시트는 HTML(또는 탭 글)로 칸을 나눠 붙인다.
    static func write(_ r: TableResult, to pb: NSPasteboard = .general) {
        pb.clearContents()
        pb.declareTypes([.string, .html], owner: nil)
        pb.setString(r.tsv, forType: .string)
        pb.setString(r.html, forType: .html)
    }

    // MARK: 인식

    /// 1순위: Vision 문서 인식(macOS 26+)의 표. 표가 없거나 쓸 수 없으면 글줄을 x 위치로 열 정렬한다.
    static func recognize(_ image: CGImage, customWords: [String] = [], forceAligned: Bool = false) -> (result: TableResult?, note: String) {
        var note = ""
        if forceAligned {
            note = "열 정렬 강제(시험용)"
        } else if #available(macOS 26, *) {
            let img = Recognizer.normalized(image, scale: 1) ?? image
            let tables: [[[String]]]? = blockingAwait(timeout: 15) { await documentTables(img, customWords: customWords) }
            if let tables, !tables.isEmpty {
                // 여러 표는 빈 줄 하나로 구분한다
                var rows: [[String]] = []
                for (i, t) in tables.enumerated() {
                    if i > 0 { rows.append([""]) }
                    rows += t
                }
                return (TableResult(rows: tables.count == 1 ? tables[0] : rows, source: "문서 인식"), "")
            }
            note = tables == nil ? "문서 인식 시간 초과" : "문서 인식에서 표를 찾지 못함"
        } else {
            note = "macOS 26 미만이라 문서 인식 없음"
        }
        let found = Recognizer.lines(in: image, languages: languages, customWords: customWords)
        guard !found.lines.isEmpty else { return (nil, "글자를 찾지 못함") }
        let rows = alignedRows(found.lines, width: found.width, height: found.height)
        return (TableResult(rows: rows, source: "열 정렬"), note)
    }

    @available(macOS 26, *)
    private static func documentTables(_ image: CGImage, customWords: [String]) async -> [[[String]]] {
        var req = RecognizeDocumentsRequest()
        req.textRecognitionOptions.recognitionLanguages = languages.map { Locale.Language(identifier: $0) }
        req.textRecognitionOptions.useLanguageCorrection = true
        req.textRecognitionOptions.automaticallyDetectLanguage = false
        if !customWords.isEmpty { req.textRecognitionOptions.customWords = customWords }
        guard let obs = try? await req.perform(on: image) else { return [] }
        var out: [[[String]]] = []
        for o in obs {
            for table in o.document.tables {
                var nRows = 0, nCols = 0
                let cells = table.rows.flatMap { $0 }
                for c in cells { nRows = max(nRows, c.rowRange.upperBound + 1); nCols = max(nCols, c.columnRange.upperBound + 1) }
                guard nRows > 0, nCols > 0 else { continue }
                var grid = Array(repeating: Array(repeating: "", count: nCols), count: nRows)
                for c in cells {
                    let text = Recognizer.tidy(clean(c.content.text.transcript))
                    grid[c.rowRange.lowerBound][c.columnRange.lowerBound] = text
                }
                out.append(grid)
            }
        }
        return out
    }

    // MARK: 열 정렬 (표 인식 실패 시)

    private struct Cell { var text: String; var minX: CGFloat; var maxX: CGFloat }

    /// 줄마다 단어 사이 가로 간격이 글자 높이의 1.2배를 넘으면 칸을 나누고, 칸들이 가로로 겹치는 범위를 열로 묶는다.
    static func alignedRows(_ lines: [OCRLine], width: Int, height: Int) -> [[String]] {
        var rowCells: [[Cell]] = []
        for line in lines {
            let lineHpx = line.box.height * CGFloat(height)
            let gapLimit = lineHpx * 1.2 / CGFloat(width)         // 정규화 가로 단위
            var words: [(String, CGFloat, CGFloat)] = []
            for part in line.parts {
                words += wordBoxes(part)
            }
            words.sort { $0.1 < $1.1 }
            var cells: [Cell] = []
            for w in words {
                if var last = cells.last, w.1 - last.maxX <= gapLimit {
                    last.text += " " + w.0
                    last.maxX = max(last.maxX, w.2)
                    cells[cells.count - 1] = last
                } else {
                    cells.append(Cell(text: w.0, minX: w.1, maxX: w.2))
                }
            }
            rowCells.append(cells)
        }
        // 열 구간: 모든 칸의 가로 범위를 합쳐 겹치는 것끼리 묶는다
        let all = rowCells.flatMap { $0 }.sorted { $0.minX < $1.minX }
        var columns: [(CGFloat, CGFloat)] = []
        for c in all {
            if let last = columns.last, c.minX <= last.1 {
                columns[columns.count - 1].1 = max(last.1, c.maxX)
            } else {
                columns.append((c.minX, c.maxX))
            }
        }
        return rowCells.map { cells in
            var row = Array(repeating: "", count: columns.count)
            for c in cells {
                let mid = (c.minX + c.maxX) / 2
                let i = columns.firstIndex { mid >= $0.0 && mid <= $0.1 } ?? 0
                row[i] = row[i].isEmpty ? c.text : row[i] + " " + c.text
            }
            return row.map { Recognizer.tidy(clean($0)) }
        }
    }

    /// 인식 조각을 공백 기준 단어로 쪼개고 단어마다 위치를 얻는다. 위치를 못 얻으면 조각 전체를 한 단어로 본다.
    private static func wordBoxes(_ part: OCRPart) -> [(String, CGFloat, CGFloat)] {
        let s = part.recognized.string
        var out: [(String, CGFloat, CGFloat)] = []
        var i = s.startIndex
        while i < s.endIndex {
            while i < s.endIndex, s[i].isWhitespace { i = s.index(after: i) }
            guard i < s.endIndex else { break }
            var j = i
            while j < s.endIndex, !s[j].isWhitespace { j = s.index(after: j) }
            if let r = try? part.recognized.boundingBox(for: i..<j) {
                out.append((String(s[i..<j]), r.boundingBox.minX, r.boundingBox.maxX))
            } else {
                return [(s, part.box.minX, part.box.maxX)]
            }
            i = j
        }
        return out
    }
}
