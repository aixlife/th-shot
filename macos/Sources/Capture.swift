import Foundation
import CoreGraphics
import ImageIO

/// macOS 기본 screencapture 도구로 영역을 고르게 하고, 결과 PNG와 선택 영역을 돌려준다.
enum Capture {
    static let lastRectKey = "lastCaptureRect"

    enum Outcome {
        case image(CGImage)
        case cancelled           // 사용자가 Esc 등으로 취소
        case failed(String)      // screencapture 오류·권한 문제
    }

    /// 사용자가 영역을 드래그해 고른다.
    static func interactive(completion: @escaping (Outcome) -> Void) {
        run(arguments: ["-i", "-x"], remember: true, completion: completion)
    }

    /// 직전에 고른 영역을 다시 찍는다.
    static func lastArea(completion: @escaping (Outcome) -> Void) {
        guard let r = UserDefaults.standard.array(forKey: lastRectKey) as? [Double], r.count == 4 else {
            completion(.failed("저장된 영역 없음"))
            return
        }
        region(r.map { Int($0.rounded()) }, completion: completion)
    }

    /// 지정 영역(전역 좌표 x,y,w,h)을 찍는다.
    static func region(_ r: [Int], remember: Bool = true, completion: @escaping (Outcome) -> Void) {
        run(arguments: ["-x", "-R", r.map(String.init).joined(separator: ",")], remember: remember, completion: completion)
    }

    static var hasLastArea: Bool {
        (UserDefaults.standard.array(forKey: lastRectKey) as? [Double])?.count == 4
    }

    private static func run(arguments: [String], remember: Bool, completion: @escaping (Outcome) -> Void) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("screenshart-\(UUID().uuidString).png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = arguments + [url.path]
        let err = Pipe()
        p.standardError = err
        let started = Date()
        p.terminationHandler = { proc in
            defer { try? FileManager.default.removeItem(at: url) }
            let stderr = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let exists = FileManager.default.fileExists(atPath: url.path)
            if remember { saveRect(from: url) }
            var image: CGImage?
            // 파일을 곧 지우므로 내용을 메모리로 먼저 읽고 바로 디코딩한다 (지연 디코딩이면 빈 이미지가 된다)
            if exists, let data = try? Data(contentsOf: url),
               let src = CGImageSourceCreateWithData(data as CFData, nil) {
                image = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            }
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            let outcome: Outcome
            if let image {
                outcome = .image(image)
                Log.write("캡처 성공 \(arguments.joined(separator: " ")): \(image.width)×\(image.height), \(ms)ms")
            } else if !exists && arguments.contains("-i") && CGPreflightScreenCaptureAccess() {
                // 대화형 선택에서 파일이 없으면 사용자가 취소한 것 (종료코드는 macOS 버전마다 0 또는 1)
                outcome = .cancelled
                Log.write("캡처 취소(사용자), 종료코드 \(proc.terminationStatus), \(ms)ms")
            } else {
                let why = "종료코드 \(proc.terminationStatus), 파일 \(exists ? "있음" : "없음")" + (stderr.isEmpty ? "" : ", \(stderr)")
                outcome = .failed(why)
                Log.write("캡처 실패 \(arguments.joined(separator: " ")): \(why)")
            }
            DispatchQueue.main.async { completion(outcome) }
        }
        do {
            try p.run()
        } catch {
            Log.write("screencapture 실행 실패: \(error)")
            completion(.failed(error.localizedDescription))
        }
    }

    /// screencapture가 PNG 확장 속성에 남기는 전역 좌표(kMDItemScreenCaptureGlobalRect)를 저장한다.
    private static func saveRect(from url: URL) {
        let name = "com.apple.metadata:kMDItemScreenCaptureGlobalRect"
        let size = getxattr(url.path, name, nil, 0, 0, 0)
        guard size > 0 else { return }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(url.path, name, $0.baseAddress, size, 0, 0) }
        guard read == size,
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [NSNumber],
              plist.count == 4,
              plist[2].doubleValue >= 1, plist[3].doubleValue >= 1 else { return }
        UserDefaults.standard.set(plist.map(\.doubleValue), forKey: lastRectKey)
    }
}
