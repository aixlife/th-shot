import AppKit
import ImageIO
import AVFoundation
import Carbon.HIToolbox
import ServiceManagement

enum Pref {
    static let keepLineBreaks = "keepLineBreaks"
    static let additive = "additiveClipboard"
    static let speakAfter = "speakAfterCapture"
    static let languages = "recognitionLanguages"
    static let customWords = "customWords"
    static let paragraphs = "joinParagraphs"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            keepLineBreaks: true,
            additive: false,
            speakAfter: false,
            languages: ["ko-KR", "en-US"],
            customWords: [String](),
            paragraphs: false,
        ])
    }
    static var d: UserDefaults { .standard }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let hotKeys = HotKeys()
    private let speech = AVSpeechSynthesizer()
    private var busy = false
    private var pendingHotKeys: [(String, Int, Int, () -> Void)] = []
    private var retryTimer: Timer?
    /// 마지막으로 인식한 원문 (AI 다듬기·번역 전). 메뉴 "원문 다시 복사"가 되돌린다. 메모리에만 두고 로그에는 남기지 않는다.
    private var lastOriginal: String?

    private let languagePresets: [(String, [String])] = [
        ("한국어 + 영어", ["ko-KR", "en-US"]),
        ("영어", ["en-US"]),
        ("일본어 + 영어", ["ja-JP", "en-US"]),
        ("중국어(간체) + 영어", ["zh-Hans", "en-US"]),
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        Pref.registerDefaults()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "text.viewfinder", accessibilityDescription: "스샷")
            button.image?.isTemplate = true
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        let cmdShift = cmdKey | shiftKey
        let opt = cmdShift | optionKey
        let keys: [(String, Int, Int, () -> Void)] = [
            ("⇧⌘2 텍스트 캡처", kVK_ANSI_2, cmdShift, { [weak self] in self?.captureText() }),
            ("⌥⇧⌘2 마지막 영역", kVK_ANSI_2, opt, { [weak self] in self?.captureLastArea() }),
            ("⌥⇧⌘B QR/바코드", kVK_ANSI_B, opt, { [weak self] in self?.captureBarcode() }),
            ("⌥⇧⌘S 캡처 후 읽어주기", kVK_ANSI_S, opt, { [weak self] in self?.captureText(speak: true) }),
            ("⌥⇧⌘A AI 다듬기", kVK_ANSI_A, opt, { [weak self] in self?.captureSpecial(.refine) }),
            ("⌥⇧⌘T 표 모드", kVK_ANSI_T, opt, { [weak self] in self?.captureSpecial(.table) }),
            ("⌥⇧⌘E 번역", kVK_ANSI_E, opt, { [weak self] in self?.captureSpecial(.translate) }),
        ]
        Log.write("시작: \(Bundle.main.bundlePath), 화면기록 권한=\(CGPreflightScreenCaptureAccess())")
        pendingHotKeys = keys
        registerPendingHotKeys(announce: true)

        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }

        // 자동 점검용: 다른 프로세스가 이 알림을 보내면 지정 영역을 찍어 인식 결과를 로그에 남긴다 (클립보드는 건드리지 않음)
        // object = "x,y,w,h" 또는 "x,y,w,h,refine|table|translate". 로그에는 글자 수·결과 종류만 남긴다.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.aixlife.screenshart.selftest"),
                                                            object: nil, queue: .main) { note in
            let parts = ((note.object as? String) ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let nums = parts.prefix(4).compactMap { Int($0) }
            let rect = nums.count == 4 ? nums : [0, 0, 400, 200]
            let mode = parts.count >= 5 ? parts[4] : ""
            Log.write("자체점검 요청: \(rect)\(mode.isEmpty ? "" : " 모드=" + mode), 권한=\(CGPreflightScreenCaptureAccess())")
            Capture.region(rect, remember: false) { outcome in
                guard case .image(let img) = outcome else { Log.write("자체점검 결과: 실패 \(outcome)"); return }
                DispatchQueue.global().async { Self.selfTest(img, mode: mode) }
            }
        }
    }

    private static func selfTest(_ img: CGImage, mode: String) {
        let langs = ["ko-KR", "en-US"]
        let paragraphs = Pref.d.bool(forKey: Pref.paragraphs)
        switch mode {
        case "refine":
            let raw = Recognizer.text(in: img, languages: langs, keepLineBreaks: true, customWords: [], paragraphs: paragraphs)
            let r = Refiner.refine(raw)
            Log.write("자체점검 refine: 원문 \(raw.count)자 → \(r.text.count)자, \(r.applied ? "적용" : "원문 유지") (\(r.reason)), \(String(format: "%.1f", r.seconds))초")
        case "table":
            let started = Date()
            let (res, note) = TableMode.recognize(img)
            if let res {
                Log.write("자체점검 table: \(res.rowCount)행×\(res.columnCount)열, 방식=\(res.source)\(note.isEmpty ? "" : " (\(note))"), \(String(format: "%.1f", Date().timeIntervalSince(started)))초")
            } else {
                Log.write("자체점검 table: 표 없음 (\(note))")
            }
        case "translate":
            let raw = Recognizer.text(in: img, languages: langs, keepLineBreaks: true, customWords: [], paragraphs: true)
            let started = Date()
            let res = Translator.translate(raw)
            let sec = String(format: "%.1f", Date().timeIntervalSince(started))
            switch res {
            case .translated(let t, let from, let to): Log.write("자체점검 translate: 원문 \(raw.count)자 → \(t.count)자 (\(from)→\(to)), \(sec)초")
            case .notInstalled(let from, let to): Log.write("자체점검 translate: 번역 언어 미설치 (\(from)→\(to)), 원문 \(raw.count)자 유지")
            case .unsupported(let from, let to): Log.write("자체점검 translate: 지원하지 않는 언어쌍 (\(from)→\(to))")
            case .failed(let why): Log.write("자체점검 translate: 실패 \(why), 원문 \(raw.count)자 유지")
            }
        default:
            let t = Recognizer.text(in: img, languages: langs, keepLineBreaks: true, customWords: [], paragraphs: paragraphs)
            Log.write("자체점검 결과: \(t.count)자")
        }
    }

    /// 다른 앱이 같은 단축키를 잡고 있으면 실패한다. 실패한 것은 5초마다 다시 시도한다.
    private func registerPendingHotKeys(announce: Bool) {
        var failed: [(String, Int, Int, () -> Void)] = []
        for k in pendingHotKeys {
            if hotKeys.register(keyCode: k.1, modifiers: k.2, action: k.3) {
                Log.write("단축키 등록: \(k.0)")
            } else {
                failed.append(k)
            }
        }
        let recovered = pendingHotKeys.count - failed.count
        pendingHotKeys = failed
        if failed.isEmpty {
            retryTimer?.invalidate()
            retryTimer = nil
            if !announce && recovered > 0 { HUD.show("단축키를 다시 쓸 수 있습니다") }
            return
        }
        if announce {
            let names = failed.map(\.0).joined(separator: ", ")
            Log.write("단축키 등록 실패(다른 앱이 사용 중으로 추정): \(names)")
            HUD.show("단축키 사용 중: \(names)", detail: "그 앱을 종료하면 자동으로 다시 잡습니다. 메뉴바 아이콘으로도 캡처할 수 있습니다.")
        }
        if retryTimer == nil {
            retryTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                self?.registerPendingHotKeys(announce: false)
            }
        }
    }

    // MARK: 메뉴

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(item("텍스트 캡처", #selector(menuCaptureText), "2", [.command, .shift]))
        let last = item("마지막 영역 다시 캡처", #selector(menuCaptureLast), "2", [.command, .shift, .option])
        last.isEnabled = Capture.hasLastArea
        menu.addItem(last)
        menu.addItem(item("QR/바코드 읽기", #selector(menuBarcode), "b", [.command, .shift, .option]))
        menu.addItem(item("캡처 후 소리내어 읽기", #selector(menuCaptureSpeak), "s", [.command, .shift, .option]))
        if speech.isSpeaking {
            menu.addItem(item("읽기 중지", #selector(stopSpeaking)))
        }
        menu.addItem(.separator())
        menu.addItem(item("AI 다듬기 (기기 안)", #selector(menuRefine), "a", [.command, .shift, .option]))
        menu.addItem(item("표 모드 (탭 구분 복사)", #selector(menuTable), "t", [.command, .shift, .option]))
        menu.addItem(item("번역 (기기 안)", #selector(menuTranslate), "e", [.command, .shift, .option]))
        let again = item("원문 다시 복사", #selector(copyOriginalAgain))
        again.isEnabled = lastOriginal != nil
        menu.addItem(again)
        menu.addItem(.separator())

        menu.addItem(toggle("줄바꿈 유지", Pref.keepLineBreaks))
        menu.addItem(toggle("문단 합치기 (줄바꿈 유지일 때)", Pref.paragraphs))
        menu.addItem(toggle("캡처 후 항상 읽어주기", Pref.speakAfter))
        menu.addItem(toggle("이어붙이기 클립보드", Pref.additive))
        if Pref.d.bool(forKey: Pref.additive) {
            menu.addItem(item("  클립보드 비우기", #selector(clearClipboard)))
        }
        menu.addItem(.separator())

        let langItem = NSMenuItem(title: "인식 언어", action: nil, keyEquivalent: "")
        let langMenu = NSMenu()
        let current = Pref.d.stringArray(forKey: Pref.languages) ?? []
        for (i, preset) in languagePresets.enumerated() {
            let it = item(preset.0, #selector(selectLanguage(_:)))
            it.tag = i
            it.state = preset.1 == current ? .on : .off
            langMenu.addItem(it)
        }
        langItem.submenu = langMenu
        menu.addItem(langItem)
        menu.addItem(item("사용자 단어 편집…", #selector(editCustomWords)))
        let login = item("로그인 시 실행", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        if !CGPreflightScreenCaptureAccess() {
            menu.addItem(item("화면 기록 권한 열기…", #selector(openScreenPermission)))
            menu.addItem(item("권한 켠 뒤 스샷 다시 시작", #selector(relaunch)))
        }
        if !pendingHotKeys.isEmpty {
            let off = NSMenuItem(title: "사용 중이라 못 잡은 단축키: " + pendingHotKeys.map(\.0).joined(separator: ", "),
                                 action: nil, keyEquivalent: "")
            off.isEnabled = false
            menu.addItem(off)
        }
        menu.addItem(item("기록 파일 보기", #selector(openLog)))
        menu.addItem(.separator())
        menu.addItem(item("스샷 종료", #selector(NSApplication.terminate(_:)), "q", [.command]))
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "",
                      _ mods: NSEvent.ModifierFlags = []) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: key)
        it.keyEquivalentModifierMask = mods
        it.target = action == #selector(NSApplication.terminate(_:)) ? NSApp : self
        return it
    }

    private func toggle(_ title: String, _ key: String) -> NSMenuItem {
        let it = item(title, #selector(togglePref(_:)))
        it.representedObject = key
        it.state = Pref.d.bool(forKey: key) ? .on : .off
        return it
    }

    @objc private func menuCaptureText() { captureText() }
    @objc private func menuCaptureLast() { captureLastArea() }
    @objc private func menuBarcode() { captureBarcode() }
    @objc private func menuCaptureSpeak() { captureText(speak: true) }
    @objc private func menuRefine() { captureSpecial(.refine) }
    @objc private func menuTable() { captureSpecial(.table) }
    @objc private func menuTranslate() { captureSpecial(.translate) }

    @objc private func copyOriginalAgain() {
        guard let t = lastOriginal else { HUD.show("되돌릴 원문이 없습니다"); return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(t, forType: .string)
        HUD.show("원문을 다시 복사했습니다", detail: t)
    }

    @objc private func togglePref(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let on = !Pref.d.bool(forKey: key)
        Pref.d.set(on, forKey: key)
        HUD.show("\(sender.title) \(on ? "켬" : "끔")")
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        let preset = languagePresets[sender.tag]
        Pref.d.set(preset.1, forKey: Pref.languages)
        HUD.show("인식 언어: \(preset.0)")
    }

    @objc private func editCustomWords() {
        let alert = NSAlert()
        alert.messageText = "사용자 단어"
        alert.informativeText = "자주 틀리게 인식되는 고유명사·전문용어를 쉼표로 구분해 적어주세요."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = (Pref.d.stringArray(forKey: Pref.customWords) ?? []).joined(separator: ", ")
        alert.accessoryView = field
        alert.addButton(withTitle: "저장")
        alert.addButton(withTitle: "취소")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let words = field.stringValue.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        Pref.d.set(words, forKey: Pref.customWords)
        HUD.show("사용자 단어 \(words.count)개 저장")
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
                HUD.show("로그인 시 실행 끔")
            } else {
                try SMAppService.mainApp.register()
                HUD.show("로그인 시 실행 켬")
            }
        } catch {
            HUD.show("로그인 항목 변경 실패", detail: error.localizedDescription)
        }
    }

    @objc private func openScreenPermission() {
        CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func relaunch() {
        Log.write("다시 시작")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; open \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }

    @objc private func openLog() {
        NSWorkspace.shared.open(Log.url)
    }

    @objc private func stopSpeaking() {
        speech.stopSpeaking(at: .immediate)
    }

    @objc private func clearClipboard() {
        NSPasteboard.general.clearContents()
        HUD.show("클립보드를 비웠습니다")
    }

    // MARK: 동작

    private func begin() -> Bool {
        guard !busy else { return false }
        if !CGPreflightScreenCaptureAccess() {
            Log.write("캡처 거부: 화면 기록 권한 없음")
            HUD.show("화면 기록 권한이 필요합니다", detail: "시스템 설정 > 개인정보 보호 및 보안 > 화면 및 시스템 오디오 녹음에서 스샷를 켠 뒤, 메뉴바 아이콘 > 다시 시작을 누르세요.")
            openScreenPermission()
            return false
        }
        busy = true
        return true
    }

    func captureText(speak: Bool = false) {
        guard begin() else { return }
        Capture.interactive { [weak self] outcome in self?.handleText(outcome, speak: speak) }
    }

    func captureLastArea() {
        guard Capture.hasLastArea else {
            HUD.show("아직 캡처한 영역이 없습니다", detail: "먼저 ⇧⌘2로 영역을 선택하세요.")
            return
        }
        guard begin() else { return }
        Capture.lastArea { [weak self] outcome in self?.handleText(outcome, speak: false) }
    }

    func captureBarcode() {
        guard begin() else { return }
        Capture.interactive { [weak self] outcome in
            guard let self else { return }
            guard let image = self.image(from: outcome) else { self.busy = false; return }
            DispatchQueue.global(qos: .userInitiated).async {
                let codes = Recognizer.barcodes(in: image)
                DispatchQueue.main.async {
                    self.busy = false
                    guard !codes.isEmpty else { HUD.show("QR/바코드를 찾지 못했습니다"); return }
                    let text = codes.joined(separator: "\n")
                    self.copy(text)
                    HUD.show("QR/바코드 \(codes.count)개 복사됨", detail: text)
                }
            }
        }
    }

    /// 취소는 조용히 넘기고, 실패는 이유를 알린다.
    private func image(from outcome: Capture.Outcome) -> CGImage? {
        switch outcome {
        case .image(let img): return img
        case .cancelled: return nil
        case .failed(let why):
            HUD.show("캡처하지 못했습니다", detail: CGPreflightScreenCaptureAccess()
                     ? why : "화면 기록 권한이 꺼져 있습니다. 메뉴바 아이콘 > 화면 기록 권한 열기")
            return nil
        }
    }

    private func handleText(_ outcome: Capture.Outcome, speak: Bool) {
        guard let image = image(from: outcome) else { busy = false; return }
        let langs = Pref.d.stringArray(forKey: Pref.languages) ?? ["ko-KR", "en-US"]
        let keep = Pref.d.bool(forKey: Pref.keepLineBreaks)
        let words = Pref.d.stringArray(forKey: Pref.customWords) ?? []
        let paragraphs = Pref.d.bool(forKey: Pref.paragraphs)
        DispatchQueue.global(qos: .userInitiated).async {
            let text = Recognizer.text(in: image, languages: langs, keepLineBreaks: keep, customWords: words, paragraphs: paragraphs)
            DispatchQueue.main.async {
                self.busy = false
                Log.write("인식: \(text.count)자")
                if text.isEmpty { self.saveEmptyCapture(image) }
                guard !text.isEmpty else { HUD.show("글자를 찾지 못했습니다"); return }
                let additive = Pref.d.bool(forKey: Pref.additive)
                self.copy(text)
                HUD.show(additive ? "클립보드에 이어붙임" : "복사됨", detail: text)
                if speak || Pref.d.bool(forKey: Pref.speakAfter) { self.say(text) }
            }
        }
    }

    // MARK: AI 다듬기 · 표 모드 · 번역 (macOS 26 이상)

    enum SpecialMode { case refine, table, translate }

    func captureSpecial(_ mode: SpecialMode) {
        guard #available(macOS 26, *) else {
            HUD.show("macOS 26 이상 필요", detail: "이 기능은 macOS 26(Tahoe) 이상에서만 쓸 수 있습니다.")
            return
        }
        guard begin() else { return }
        Capture.interactive { [weak self] outcome in self?.handleSpecial(outcome, mode: mode) }
    }

    private func handleSpecial(_ outcome: Capture.Outcome, mode: SpecialMode) {
        guard let image = image(from: outcome) else { busy = false; return }
        let langs = Pref.d.stringArray(forKey: Pref.languages) ?? ["ko-KR", "en-US"]
        let words = Pref.d.stringArray(forKey: Pref.customWords) ?? []
        let paragraphs = Pref.d.bool(forKey: Pref.paragraphs)
        DispatchQueue.global(qos: .userInitiated).async {
            if mode == .table {
                let started = Date()
                let (res, note) = TableMode.recognize(image, customWords: words)
                DispatchQueue.main.async {
                    self.busy = false
                    guard let res else { HUD.show("글자를 찾지 못했습니다"); return }
                    TableMode.write(res)
                    Log.write("표: \(res.rowCount)행×\(res.columnCount)열, 방식=\(res.source)\(note.isEmpty ? "" : " (\(note))"), \(Int(Date().timeIntervalSince(started) * 1000))ms")
                    let preview = res.rows.prefix(3).map { $0.joined(separator: " | ") }.joined(separator: "\n")
                    HUD.show("표 \(res.rowCount)행×\(res.columnCount)열 복사됨",
                             detail: (res.source == "열 정렬" ? "표 구조를 못 찾아 글줄을 열로 맞췄습니다.\n" : "") + preview)
                }
                return
            }
            let raw = Recognizer.text(in: image, languages: langs, keepLineBreaks: true, customWords: words, paragraphs: paragraphs)
            guard !raw.isEmpty else {
                DispatchQueue.main.async { self.busy = false; Log.write("인식: 0자"); HUD.show("글자를 찾지 못했습니다") }
                return
            }
            if mode == .refine {
                DispatchQueue.main.async { HUD.show("다듬는 중…", detail: "기기 안 모델 (최대 10초)") }
                let r = Refiner.refine(raw)
                DispatchQueue.main.async {
                    self.busy = false
                    self.lastOriginal = raw
                    self.copy(r.text)
                    Log.write("AI 다듬기: 원문 \(raw.count)자 → \(r.text.count)자, \(r.applied ? "적용" : "원문 유지") (\(r.reason)), \(String(format: "%.1f", r.seconds))초")
                    if r.applied {
                        HUD.show("다듬어 복사됨", detail: r.text)
                    } else {
                        HUD.show("원문 복사됨 (다듬기 안 함)", detail: "\(r.reason)\n" + raw)
                    }
                }
            } else {
                let started = Date()
                // 번역은 줄이 아니라 문단 단위로 해야 문장이 끊기지 않는다
                let joined = Recognizer.text(in: image, languages: langs, keepLineBreaks: true, customWords: words, paragraphs: true)
                let res = Translator.translate(joined.isEmpty ? raw : joined)
                let sec = String(format: "%.1f", Date().timeIntervalSince(started))
                DispatchQueue.main.async {
                    self.busy = false
                    self.lastOriginal = raw
                    switch res {
                    case .translated(let t, let from, let to):
                        self.copy(t)
                        Log.write("번역: 원문 \(raw.count)자 → \(t.count)자 (\(from)→\(to)), \(sec)초")
                        HUD.show("번역 복사됨 (\(from)→\(to))", detail: t)
                    case .notInstalled(let from, let to):
                        self.copy(raw)
                        Log.write("번역: 언어 모델 미설치 (\(from)→\(to)), 원문 \(raw.count)자 복사")
                        HUD.show("번역 언어가 설치되지 않았습니다 (\(from)→\(to))", detail: "원문을 복사했습니다. \(Translator.installHint)")
                    case .unsupported(let from, let to):
                        self.copy(raw)
                        Log.write("번역: 지원하지 않는 언어쌍 (\(from)→\(to)), 원문 복사")
                        HUD.show("지원하지 않는 언어입니다 (\(from)→\(to))", detail: "원문을 복사했습니다.")
                    case .failed(let why):
                        self.copy(raw)
                        Log.write("번역 실패: \(why), 원문 \(raw.count)자 복사")
                        HUD.show("번역하지 못했습니다", detail: "원문을 복사했습니다. \(why)")
                    }
                }
            }
        }
    }

    /// 글자를 못 찾은 캡처는 형식을 기록하고 마지막 1장만 로그 폴더에 남긴다 (원인 확인용, 덮어씀).
    private func saveEmptyCapture(_ image: CGImage) {
        Log.write("빈 결과 이미지: \(Recognizer.describe(image))")
        let url = Log.url.deletingLastPathComponent().appendingPathComponent("th-shot-last-empty.png")
        if let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, image, nil)
            CGImageDestinationFinalize(dest)
        }
    }

    private func copy(_ text: String) {
        let pb = NSPasteboard.general
        var value = text
        if Pref.d.bool(forKey: Pref.additive), let prev = pb.string(forType: .string), !prev.isEmpty {
            value = prev + "\n" + text
        }
        pb.clearContents()
        pb.setString(value, forType: .string)
    }

    private func say(_ text: String) {
        speech.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        let hasHangul = text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
        u.voice = AVSpeechSynthesisVoice(language: hasHangul ? "ko-KR" : "en-US")
        speech.speak(u)
    }
}

// 검증용 CLI
//   --ocr 이미지 [--flow] [--paragraph] [--refine]   --barcode 이미지   --table 이미지 [--pasteboard-check]
//   --translate 이미지 [--to en|ko]   --check-guard 원문 다듬은글 (숫자·길이 검사만)
// 결과는 stdout, 대체(원문 유지) 이유는 stderr.
func cliErr(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }
func cliImage(_ path: String) -> CGImage {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { cliErr("이미지를 열 수 없음"); exit(1) }
    return img
}
let args = CommandLine.arguments
if args.count >= 4, args[1] == "--check-guard" {
    if let why = RefineGuard.rejection(original: args[2], refined: args[3]) { print("거부: \(why)") } else { print("통과") }
    exit(0)
}
if args.count >= 3, ["--ocr", "--barcode", "--table", "--translate"].contains(args[1]) {
    let img = cliImage(args[2])
    switch args[1] {
    case "--barcode":
        print(Recognizer.barcodes(in: img).joined(separator: "\n"))
    case "--table":
        let (res, note) = TableMode.recognize(img, forceAligned: args.contains("--aligned"))
        guard let res else { cliErr("표 없음: \(note)"); exit(2) }
        cliErr("표 \(res.rowCount)행×\(res.columnCount)열, 방식=\(res.source)\(note.isEmpty ? "" : " (\(note))")")
        print(res.tsv)
        if args.contains("--pasteboard-check") {
            let pb = NSPasteboard(name: NSPasteboard.Name("com.aixlife.screenshart.test"))
            TableMode.write(res, to: pb)
            let types = (pb.types ?? []).map(\.rawValue)
            let html = pb.string(forType: .html) ?? ""
            cliErr("pasteboard types=\(types) html<table>=\(html.contains("<table>")) tsvMatches=\(pb.string(forType: .string) == res.tsv)")
            pb.clearContents()
        }
    case "--translate":
        let raw = Recognizer.text(in: img, languages: ["ko-KR", "en-US"], keepLineBreaks: true, customWords: [], paragraphs: true)
        Translator.simulateMissing = args.contains("--simulate-missing")
        var to: String?
        if let i = args.firstIndex(of: "--to"), i + 1 < args.count { to = args[i + 1] }
        switch Translator.translate(raw, to: to) {
        case .translated(let t, let from, let dst): cliErr("번역 \(from)→\(dst)"); print(t)
        case .notInstalled(let from, let dst): cliErr("번역 언어 미설치 (\(from)→\(dst)): \(Translator.installHint)"); print(raw)
        case .unsupported(let from, let dst): cliErr("지원하지 않는 언어쌍 (\(from)→\(dst))"); print(raw)
        case .failed(let why): cliErr("번역 실패: \(why)"); print(raw)
        }
    default:
        let text = Recognizer.text(in: img, languages: ["ko-KR", "en-US"], keepLineBreaks: !args.contains("--flow"),
                                   customWords: [], paragraphs: args.contains("--paragraph"))
        if args.contains("--refine") {
            let r = Refiner.refine(text)
            cliErr("다듬기 \(r.applied ? "적용" : "원문 유지") (\(r.reason)), \(String(format: "%.1f", r.seconds))초")
            print(r.text)
        } else {
            print(text)
        }
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
