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

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            keepLineBreaks: true,
            additive: false,
            speakAfter: false,
            languages: ["ko-KR", "en-US"],
            customWords: [String](),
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
            button.image = NSImage(systemSymbolName: "text.viewfinder", accessibilityDescription: "스크린샤트")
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
        ]
        Log.write("시작: \(Bundle.main.bundlePath), 화면기록 권한=\(CGPreflightScreenCaptureAccess())")
        pendingHotKeys = keys
        registerPendingHotKeys(announce: true)

        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }

        // 자동 점검용: 다른 프로세스가 이 알림을 보내면 지정 영역을 찍어 인식 결과를 로그에 남긴다 (클립보드는 건드리지 않음)
        DistributedNotificationCenter.default().addObserver(forName: .init("com.aixlife.screenshart.selftest"),
                                                            object: nil, queue: .main) { note in
            let r = (note.object as? String)?.split(separator: ",").compactMap { Int($0) } ?? [0, 0, 400, 200]
            Log.write("자체점검 요청: \(r), 권한=\(CGPreflightScreenCaptureAccess())")
            Capture.region(r.count == 4 ? r : [0, 0, 400, 200], remember: false) { outcome in
                guard case .image(let img) = outcome else { Log.write("자체점검 결과: 실패 \(outcome)"); return }
                DispatchQueue.global().async {
                    let t = Recognizer.text(in: img, languages: ["ko-KR", "en-US"], keepLineBreaks: true, customWords: [])
                    Log.write("자체점검 결과: \(t.count)자")
                }
            }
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

        menu.addItem(toggle("줄바꿈 유지", Pref.keepLineBreaks))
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
            menu.addItem(item("권한 켠 뒤 스크린샤트 다시 시작", #selector(relaunch)))
        }
        if !pendingHotKeys.isEmpty {
            let off = NSMenuItem(title: "사용 중이라 못 잡은 단축키: " + pendingHotKeys.map(\.0).joined(separator: ", "),
                                 action: nil, keyEquivalent: "")
            off.isEnabled = false
            menu.addItem(off)
        }
        menu.addItem(item("기록 파일 보기", #selector(openLog)))
        menu.addItem(.separator())
        menu.addItem(item("스크린샤트 종료", #selector(NSApplication.terminate(_:)), "q", [.command]))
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
            HUD.show("화면 기록 권한이 필요합니다", detail: "시스템 설정 > 개인정보 보호 및 보안 > 화면 및 시스템 오디오 녹음에서 스크린샤트를 켠 뒤, 메뉴바 아이콘 > 다시 시작을 누르세요.")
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
        DispatchQueue.global(qos: .userInitiated).async {
            let text = Recognizer.text(in: image, languages: langs, keepLineBreaks: keep, customWords: words)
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

    /// 글자를 못 찾은 캡처는 형식을 기록하고 마지막 1장만 로그 폴더에 남긴다 (원인 확인용, 덮어씀).
    private func saveEmptyCapture(_ image: CGImage) {
        Log.write("빈 결과 이미지: \(Recognizer.describe(image))")
        let url = Log.url.deletingLastPathComponent().appendingPathComponent("ScreenShart-last-empty.png")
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

// 검증용: ScreenShart --ocr <이미지> [--flow] / --barcode <이미지>
let args = CommandLine.arguments
if args.count >= 3, args[1] == "--ocr" || args[1] == "--barcode" {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        FileHandle.standardError.write("이미지를 열 수 없음\n".data(using: .utf8)!)
        exit(1)
    }
    if args[1] == "--barcode" {
        print(Recognizer.barcodes(in: img).joined(separator: "\n"))
    } else {
        print(Recognizer.text(in: img, languages: ["ko-KR", "en-US"], keepLineBreaks: !args.contains("--flow"), customWords: []))
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
