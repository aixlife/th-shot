import Foundation
import NaturalLanguage
import Translation

enum TranslateOutcome {
    case translated(String, from: String, to: String)
    case notInstalled(from: String, to: String)   // 번역 언어 모델이 설치되지 않음
    case unsupported(from: String, to: String)
    case failed(String)
}

/// Apple Translation 프레임워크(기기 안 번역). 언어 모델이 없으면 내려받기를 시도하지 않고 바로 알린다.
enum Translator {
    static let timeout: TimeInterval = 20
    /// 시험용(CLI --simulate-missing): 언어 모델이 설치되지 않은 상황을 흉내 낸다. 앱 실행 경로에서는 항상 false.
    nonisolated(unsafe) static var simulateMissing = false
    static let installHint = "시스템 설정 > 일반 > 언어 및 지역 > 번역 언어에서 해당 언어를 내려받으세요"

    /// text는 문단을 빈 줄로 나눈 글(Recognizer.text의 paragraphs: true)을 권장한다.
    /// 한글이 영문보다 많으면 영어로, 아니면 한국어로. to로 직접 지정할 수 있다 ("en" / "ko").
    static func direction(for text: String, to override: String?) -> (source: String, target: String) {
        let hangul = text.unicodeScalars.filter { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }.count
        let latin = text.unicodeScalars.filter { ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122) }.count
        let mostlyHangul = hangul > latin
        let target = override ?? (mostlyHangul ? "en" : "ko")
        if mostlyHangul { return ("ko", target) }
        // 한글이 아닌 글은 기기 안 언어 감지로 원어를 정한다 (일본어·중국어 등). 못 정하면 영어로 본다.
        let r = NLLanguageRecognizer()
        r.processString(text)
        let detected = r.dominantLanguage?.rawValue ?? "en"
        return (detected, target)
    }

    /// 백그라운드에서 부를 것. 메인 스레드 금지.
    static func translate(_ text: String, to override: String? = nil) -> TranslateOutcome {
        guard #available(macOS 26, *) else { return .failed("macOS 26 이상 필요") }
        let (src, dst) = direction(for: text, to: override)
        if src == dst { return .failed("원문이 이미 같은 언어입니다 (\(dst))") }
        let from = Locale.Language(identifier: src), to = Locale.Language(identifier: dst)
        let result: TranslateOutcome? = blockingAwait(timeout: timeout) {
            var status = await LanguageAvailability().status(from: from, to: to)
            if Translator.simulateMissing, status == .installed { status = .supported }
            switch status {
            case .installed: break
            case .supported: return .notInstalled(from: src, to: dst)
            case .unsupported: return .unsupported(from: src, to: dst)
            @unknown default: return .failed("번역 가능 여부를 알 수 없습니다")
            }
            do {
                // 이미 설치된 언어만 쓰는 초기화: 내려받기 창을 띄우지 않는다
                let session = TranslationSession(installedSource: from, target: to)
                // 문단(빈 줄 기준)마다 따로 번역해 문단 수를 지킨다. 줄 단위가 아니라 문단 단위라야 문장이 끊기지 않는다.
                let paras = text.components(separatedBy: "\n\n")
                let reqs = paras.enumerated().map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset)) }
                let res = try await session.translations(from: reqs)
                let ordered = res.sorted { (Int($0.clientIdentifier ?? "") ?? 0) < (Int($1.clientIdentifier ?? "") ?? 0) }
                return .translated(ordered.map(\.targetText).joined(separator: "\n\n"), from: src, to: dst)
            } catch {
                return .failed("번역 오류: \(type(of: error))")
            }
        }
        return result ?? .failed("시간 초과 (\(Int(timeout))초)")
    }
}
