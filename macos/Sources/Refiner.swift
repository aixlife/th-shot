import Foundation
import FoundationModels

/// AI 다듬기 결과.
struct RefineOutcome {
    let text: String          // 클립보드에 넣을 글 (거부·불가면 원문)
    let applied: Bool         // 다듬은 글을 썼는가
    let reason: String        // 적용 여부 설명 (로그·HUD용, 인식한 글은 들어가지 않는다)
    let seconds: Double
}

/// 다듬은 글이 원문과 너무 달라졌는지 정해진 규칙으로 검사한다. 모델 출력을 믿지 않는 마지막 안전장치.
enum RefineGuard {
    /// 거부 사유를 돌려준다. 통과하면 nil.
    static func rejection(original: String, refined: String) -> String? {
        if refined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "빈 결과" }
        // 1) 숫자열이 하나라도 달라지면 거부 (순서·개수 포함)
        let a = digitRuns(original), b = digitRuns(refined)
        if a != b { return "숫자 변경" }
        // 2) URL은 그대로여야 한다
        if urls(original) != urls(refined) { return "URL 변경" }
        // 3) 공백을 뺀 글자 수가 15%를 넘게 변하면 거부 (띄어쓰기 교정은 허용)
        let la = compactLength(original), lb = compactLength(refined)
        if la > 0, abs(Double(lb - la)) / Double(la) > 0.15 { return "길이 변경 \(la)자 → \(lb)자" }
        // 4) 줄 수 유지
        if lineCount(original) != lineCount(refined) { return "줄 수 변경 \(lineCount(original)) → \(lineCount(refined))" }
        // 5) 영문 단어(3자 이상)는 대소문자·한 글자 차이(OCR 혼동)만 허용. 사라지거나 다른 말로 바뀌면 거부
        let latinB = latinWords(refined)
        for w in latinWords(original) where !latinB.contains(where: { closeLatin($0, w) }) {
            return "영문 단어 변경"
        }
        // 6) 공백을 뺀 글의 편집 거리가 크면 거부: 띄어쓰기만 바뀐 것은 0, 오타 교정은 몇 글자
        let ca = Array(original.filter { !$0.isWhitespace }), cb = Array(refined.filter { !$0.isWhitespace })
        let limit = max(2, Int((Double(ca.count) * 0.04).rounded(.up)))
        let dist = editDistance(ca, cb, cap: limit + 1)
        if dist > limit { return "글자 변경 과다 (\(dist)자 > 허용 \(limit)자)" }
        return nil
    }

    private static func closeLatin(_ a: String, _ b: String) -> Bool {
        if a.lowercased() == b.lowercased() { return true }
        return a.count == b.count && editDistance(Array(a.lowercased()), Array(b.lowercased()), cap: 2) <= 1
    }

    /// 편집 거리. cap을 넘으면 cap을 돌려준다.
    static func editDistance(_ a: [Character], _ b: [Character], cap: Int) -> Int {
        if abs(a.count - b.count) >= cap { return cap }
        if a.isEmpty { return min(b.count, cap) }
        if b.isEmpty { return min(a.count, cap) }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            if cur.min()! >= cap { return cap }
            prev = cur
        }
        return min(prev[b.count], cap)
    }

    private static func digitRuns(_ s: String) -> [String] {
        matches("[0-9]+", in: s)
    }
    private static func urls(_ s: String) -> [String] {
        matches("https?://[^\\s]+", in: s)
    }
    private static func latinWords(_ s: String) -> [String] {
        matches("[A-Za-z][A-Za-z0-9]{2,}", in: s)
    }
    private static func compactLength(_ s: String) -> Int {
        s.filter { !$0.isWhitespace }.count
    }
    private static func lineCount(_ s: String) -> Int {
        s.split(separator: "\n", omittingEmptySubsequences: false).count
    }
    private static func matches(_ pattern: String, in s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }
}

enum Refiner {
    static let timeout: TimeInterval = 10
    static let maxChars = 1500            // 기기 안 모델의 문맥 한도(약 4천 토큰)에 맞춘 상한

    static let instructions = """
    당신은 화면 글자 인식(OCR) 결과를 바로잡는 교정기입니다. 입력은 한국어와 영어가 섞인 글입니다.
    해야 할 일은 두 가지뿐입니다. 한국어 띄어쓰기를 바로잡고, 글자 인식이 잘못 읽은 것이 분명한 오타를 고칩니다.
    규칙:
    - 뜻을 바꾸지 말고, 내용을 더하거나 빼지 마세요. 요약·번역·설명도 하지 마세요.
    - 줄바꿈은 입력과 똑같이 유지하세요. 줄 수를 바꾸지 마세요.
    - 숫자, URL, 코드, 영어 제품명·고유명사는 건드리지 마세요. 단, l과 I, 0과 O처럼 글자 인식이 헷갈린 것이 분명한 경우만 예외입니다.
    - 낯선 단어, 앱·회사·제품·사람 이름처럼 보이는 단어는 그대로 두세요. 한 글자라도 확신이 없으면 고치지 마세요.
    - 고칠 곳이 없으면 입력을 그대로 돌려주세요.
    - 고친 글만 출력하세요. 따옴표, 머리말, 설명을 붙이지 마세요.
    """

    /// 기기 안 모델을 쓸 수 없는 이유. 쓸 수 있으면 nil.
    static func unavailableReason() -> String? {
        guard #available(macOS 26, *) else { return "macOS 26 이상 필요" }
        let model = SystemLanguageModel.default          // 기기 안 모델 (PCC·원격 모델은 쓰지 않는다)
        switch model.availability {
        case .available: break
        case .unavailable(let why):
            switch why {
            case .deviceNotEligible: return "이 Mac은 Apple Intelligence를 쓸 수 없습니다"
            case .appleIntelligenceNotEnabled: return "Apple Intelligence가 꺼져 있습니다 (시스템 설정 > Apple Intelligence)"
            case .modelNotReady: return "Apple Intelligence 모델을 준비 중입니다"
            @unknown default: return "기기 안 언어 모델을 쓸 수 없습니다"
            }
        }
        if !model.supportsLocale(Locale(identifier: "ko_KR")) { return "기기 안 모델이 한국어를 지원하지 않습니다" }
        return nil
    }

    /// 원문을 다듬는다. 어떤 실패든 원문을 돌려주며 reason에 이유를 담는다. 백그라운드에서 부를 것.
    static func refine(_ original: String) -> RefineOutcome {
        let started = Date()
        func done(_ text: String, _ applied: Bool, _ reason: String) -> RefineOutcome {
            RefineOutcome(text: text, applied: applied, reason: reason, seconds: Date().timeIntervalSince(started))
        }
        if let why = unavailableReason() { return done(original, false, why) }
        if original.count > maxChars { return done(original, false, "글이 너무 깁니다 (\(maxChars)자 초과)") }
        guard #available(macOS 26, *) else { return done(original, false, "macOS 26 이상 필요") }

        let out: Result<String, Error>? = blockingAwait(timeout: timeout) {
            do { return .success(try await generate(original)) } catch { return .failure(error) }
        }
        guard let out else { return done(original, false, "시간 초과 (\(Int(timeout))초)") }
        switch out {
        case .failure(let error):
            return done(original, false, "모델 오류: \(type(of: error))")      // 오류 설명에 입력이 섞일 수 있어 타입만 남긴다
        case .success(let raw):
            let refined = clean(raw)
            if let why = RefineGuard.rejection(original: original, refined: refined) {
                return done(original, false, "거부: \(why)")
            }
            return done(refined, true, refined == original ? "변경 없음" : "교정함")
        }
    }

    @available(macOS 26, *)
    private static func generate(_ original: String) async throws -> String {
        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
        let response = try await session.respond(to: original, options: GenerationOptions(temperature: 0))
        return response.content
    }

    /// 모델이 붙이기 쉬운 코드 펜스·앞뒤 공백을 걷어낸다.
    private static func clean(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("```") {
            var lines = t.components(separatedBy: "\n")
            lines.removeFirst()
            if lines.last?.trimmingCharacters(in: .whitespaces) == "```" { lines.removeLast() }
            t = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return t
    }
}
