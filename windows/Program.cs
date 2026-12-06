using System.Drawing;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Speech.Synthesis;
using System.Text.Json;
using Microsoft.Win32;

namespace ScreenShart;

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        // 검증용: th-shot.exe --ocr <이미지> <결과.txt> [--flow] [--paragraph] [--engine windows|ppocr|ppocr-winbox] [--lang ko]
        //                           [--pre scale=3,gray,pad=16,contrast=1.5,bin] [--stats <시간.txt>]
        //         th-shot.exe --table <이미지> <결과.tsv> [--html <결과.html>] [--cfhtml <클립보드용.bin>] [--engine auto|windows|ppocr] [--stats …]
        //         th-shot.exe --barcode <이미지> <결과.txt> / --languages <결과.txt>
        //   --pre 키: scale=1~6(0=자동), gray, pad=px, contrast=배수, bin(Otsu 이진화). OCR 소요 시간은 stdout에 ms=N.
        if (args.Length >= 1 && args[0].StartsWith("--")) return Cli.Run(args);

        using var mutex = new Mutex(true, "ScreenShart.SingleInstance", out var first);
        if (!first) return 0;
        Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new TrayApp());
        return 0;
    }
}

static class Cli
{
    public static int Run(string[] a)
    {
        try
        {
            string output;
            var pi = Array.IndexOf(a, "--pre");
            var pre = pi > 0 ? ParsePre(pi + 1 < a.Length ? a[pi + 1] : "") : OcrOptions.Default;
            if (a[0] == "--languages")
            {
                output = string.Join("\r\n", Recognizer.AvailableLanguages.Select(l => $"{l.LanguageTag}\t{l.DisplayName}"));
                File.WriteAllText(a[1], output);
                return 0;
            }
            using var img = new Bitmap(a[1]);
            if (a[0] == "--barcode")
                output = string.Join("\r\n", Recognizer.Barcodes(img));
            else if (a[0] is "--ocr" or "--table")
            {
                var lang = Arg(a, "--lang") ?? "ko";
                // --engine 을 안 주면 앱 기본과 같다: 글자는 윈도우 OCR, 표는 auto(한국어·영어면 PP-OCR)
                var engine = Arg(a, "--engine") ?? (a[0] == "--table" ? Recognizer.Auto : Recognizer.WinOcr);
                var sw = System.Diagnostics.Stopwatch.StartNew();
                string stats;
                if (a[0] == "--table")
                {
                    var t = Recognizer.TableAsync(img, lang, pre, engine).GetAwaiter().GetResult();
                    output = t.Table.Tsv;
                    if (Arg(a, "--html") is { } html) File.WriteAllText(html, t.Table.Html);
                    if (Arg(a, "--cfhtml") is { } cf) File.WriteAllBytes(cf, Layout.CfHtml(t.Table.Html));
                    stats = $"rows={t.Table.Rows};cols={t.Table.Cols};engine={t.Engine};fallback={t.Fallback != null}";
                }
                else
                {
                    var r = Recognizer.ReadAsync(img, lang, !a.Contains("--flow"), pre, a.Contains("--paragraph"), engine).GetAwaiter().GetResult();
                    output = r.Text;
                    stats = $"lines={r.LineCount};engine={r.Engine};fallback={r.Fallback != null}";
                }
                // ms는 모델 로드를 뺀 인식 시간, load는 고정밀 모델을 올린 시간(안 썼으면 -1)
                stats = $"ms={sw.ElapsedMilliseconds - Math.Max(0, PpOcrHost.LoadMs)};load={PpOcrHost.LoadMs};{stats}";
                try { Console.WriteLine(stats); } catch { /* 콘솔이 없으면 무시 */ }
                if (Arg(a, "--stats") is { } path) File.WriteAllText(path, stats);
            }
            else throw new ArgumentException("모르는 명령: " + a[0]);
            File.WriteAllText(a[2], output);
            return 0;
        }
        catch (Exception e)
        {
            if (a.Length >= 3) File.WriteAllText(a[2], "ERROR: " + e);
            return 1;
        }
    }

    static string? Arg(string[] a, string name)
    {
        var i = Array.IndexOf(a, name);
        return i > 0 && i + 1 < a.Length ? a[i + 1] : null;
    }

    /// "scale=3,gray,pad=16,contrast=1.5,bin" → OcrOptions. 모르는 키나 잘못된 값이면 FormatException.
    static OcrOptions ParsePre(string spec)
    {
        if (string.IsNullOrWhiteSpace(spec) || spec.StartsWith("--")) throw new FormatException("--pre 값이 없습니다.");
        var o = OcrOptions.Default;
        foreach (var part in spec.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            var kv = part.Split('=', 2);
            var key = kv[0].ToLowerInvariant();
            var val = kv.Length > 1 ? kv[1] : null;
            int Int(int min, int max) =>
                int.TryParse(val, NumberStyles.Integer, CultureInfo.InvariantCulture, out var n) && n >= min && n <= max
                    ? n : throw new FormatException($"--pre {key} 값이 잘못됐습니다: {val} ({min}~{max})");
            o = key switch
            {
                "scale" => o with { Scale = Int(0, 6) },
                "pad" => o with { Pad = Int(0, 1000) },
                "contrast" => o with
                {
                    Contrast = float.TryParse(val, NumberStyles.Float, CultureInfo.InvariantCulture, out var c) && c > 0 && c <= 10
                        ? c : throw new FormatException($"--pre contrast 값이 잘못됐습니다: {val} (0~10)"),
                },
                "gray" when val == null => o with { Gray = true },
                "bin" when val == null => o with { Binarize = true },
                _ => throw new FormatException($"--pre 알 수 없는 항목: {part}"),
            };
        }
        return o;
    }
}

sealed class Settings
{
    public bool KeepLineBreaks { get; set; } = true;
    public bool Additive { get; set; }
    public bool SpeakAfter { get; set; }
    public bool MergeParagraphs { get; set; }
    public bool HighAccuracy { get; set; }
    public string Language { get; set; } = "ko";
    public int[]? LastRect { get; set; }

    static readonly string Path = System.IO.Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "th-shot", "settings.json");

    public static Settings Load()
    {
        try { return JsonSerializer.Deserialize<Settings>(File.ReadAllText(Path)) ?? new(); }
        catch { return new(); }
    }

    public void Save()
    {
        Directory.CreateDirectory(System.IO.Path.GetDirectoryName(Path)!);
        File.WriteAllText(Path, JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true }));
    }
}

sealed class TrayApp : ApplicationContext
{
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    const string RunName = "th-shot";
    readonly Settings _s = Settings.Load();
    readonly NotifyIcon _tray;
    readonly HotKeyWindow _hotkeys = new();
    readonly SpeechSynthesizer _speech = new();
    bool _busy;
    bool _progressLogged;

    public TrayApp()
    {
        Log.Write($"시작: v{typeof(TrayApp).Assembly.GetName().Version?.ToString(3)}, exe {Environment.ProcessPath}");
        _speech.SpeakStarted += (_, _) => Log.Write("TTS 시작");
        _speech.SpeakProgress += (_, e) =>
        {
            if (_progressLogged) return;
            _progressLogged = true;
            Log.Write($"TTS 진행(첫 단어): {e.AudioPosition.TotalMilliseconds:F0}ms");
        };
        _speech.SpeakCompleted += (_, e) =>
            Log.Write($"TTS 끝: 취소={e.Cancelled}" + (e.Error != null ? $", 오류 {e.Error.Message}" : ""));
        _tray = new NotifyIcon
        {
            Icon = MakeIcon(),
            Text = "스샷",
            Visible = true,
            ContextMenuStrip = new ContextMenuStrip(),
        };
        _tray.ContextMenuStrip.Opening += (_, _) => BuildMenu(_tray.ContextMenuStrip);
        _tray.MouseClick += (_, e) =>
        {
            if (e.Button != MouseButtons.Left) return;
            Log.MarkStart();
            Log.Write("트레이 클릭");
            CaptureText(false);
        };
        BuildMenu(_tray.ContextMenuStrip);

        const uint Alt = 0x1, Ctrl = 0x2, Shift = 0x4;
        var failed = new List<string>();
        void Reg(string name, uint mods, Keys key, Action act) { if (!_hotkeys.Register(name, mods, key, act)) failed.Add(name); }
        Reg("Ctrl+Shift+2", Ctrl | Shift, Keys.D2, () => CaptureText(false));
        Reg("Ctrl+Alt+Shift+2", Ctrl | Alt | Shift, Keys.D2, CaptureLast);
        Reg("Ctrl+Alt+Shift+B", Ctrl | Alt | Shift, Keys.B, CaptureBarcode);
        Reg("Ctrl+Alt+Shift+S", Ctrl | Alt | Shift, Keys.S, () => CaptureText(true));
        Reg("Ctrl+Alt+Shift+T", Ctrl | Alt | Shift, Keys.T, CaptureTable);
        if (failed.Count > 0) Log.Write("단축키 등록 실패: " + string.Join(", ", failed));

        Hud.Show(failed.Count == 0 ? "스샷 실행됨" : "일부 단축키 등록 실패",
                 failed.Count == 0 ? "Ctrl+Shift+2로 영역을 고르면 글자가 복사됩니다." : string.Join(", ", failed) + " — 다른 앱이 사용 중");
        if (_s.HighAccuracy) WarmUp();
    }

    /// 고정밀 모델을 미리 올려 첫 캡처가 느리지 않게 한다. 실패는 캡처 때 알린다.
    static void WarmUp() => Task.Run(() =>
    {
        try { _ = PpOcrHost.Engine; }
        catch (Exception e) { Log.Write("고정밀 모델 로드 실패: " + e.GetBaseException().Message); }
    });

    static Icon MakeIcon()
    {
        using var bmp = new Bitmap(32, 32);
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            g.Clear(Color.Transparent);
            using var bg = new SolidBrush(Color.FromArgb(0, 102, 255));
            g.FillEllipse(bg, 1, 1, 30, 30);
            using var f = new Font("Malgun Gothic", 15, FontStyle.Bold, GraphicsUnit.Pixel);
            var sz = g.MeasureString("샷", f);
            g.DrawString("샷", f, Brushes.White, (32 - sz.Width) / 2, (32 - sz.Height) / 2);
        }
        return Icon.FromHandle(bmp.GetHicon());
    }

    void BuildMenu(ContextMenuStrip m)
    {
        m.Items.Clear();
        m.Items.Add(Item("텍스트 캡처", "Ctrl+Shift+2", () => CaptureText(false)));
        var last = Item("마지막 영역 다시 캡처", "Ctrl+Alt+Shift+2", CaptureLast);
        last.Enabled = _s.LastRect != null;
        m.Items.Add(last);
        m.Items.Add(Item("표로 복사", "Ctrl+Alt+Shift+T", CaptureTable));
        m.Items.Add(Item("QR/바코드 읽기", "Ctrl+Alt+Shift+B", CaptureBarcode));
        m.Items.Add(Item("캡처 후 소리내어 읽기", "Ctrl+Alt+Shift+S", () => CaptureText(true)));
        if (_speech.State == SynthesizerState.Speaking)
            m.Items.Add(Item("읽기 중지", null, () => _speech.SpeakAsyncCancelAll()));
        m.Items.Add(new ToolStripSeparator());

        m.Items.Add(Toggle("줄바꿈 유지", () => _s.KeepLineBreaks, v => _s.KeepLineBreaks = v));
        m.Items.Add(Toggle("문단 합치기", () => _s.MergeParagraphs, v => _s.MergeParagraphs = v));
        m.Items.Add(Toggle("고정밀 모드", () => _s.HighAccuracy, v => { _s.HighAccuracy = v; if (v) WarmUp(); }));
        m.Items.Add(Toggle("캡처 후 항상 읽어주기", () => _s.SpeakAfter, v => _s.SpeakAfter = v));
        m.Items.Add(Toggle("이어붙이기 클립보드", () => _s.Additive, v => _s.Additive = v));
        if (_s.Additive)
            m.Items.Add(Item("  클립보드 비우기", null, () => { Clipboard.Clear(); Log.Write("클립보드 비우기"); Hud.Show("클립보드를 비웠습니다"); }));
        m.Items.Add(new ToolStripSeparator());

        var lang = new ToolStripMenuItem("인식 언어");
        var available = Recognizer.AvailableLanguages;
        foreach (var l in available)
        {
            var tag = l.LanguageTag;
            var it = new ToolStripMenuItem(l.DisplayName) { Checked = tag.StartsWith(_s.Language, StringComparison.OrdinalIgnoreCase) };
            it.Click += (_, _) =>
            {
                _s.Language = tag;
                _s.Save();
                Log.Write($"인식 언어 변경: {tag} ({l.DisplayName})");
                Hud.Show("인식 언어: " + l.DisplayName);
            };
            lang.DropDownItems.Add(it);
        }
        if (!available.Any(l => l.LanguageTag.StartsWith("ko")))
        {
            lang.DropDownItems.Add(new ToolStripSeparator());
            lang.DropDownItems.Add(Item("한국어 OCR 설치 방법…", null, () =>
                OpenUrl("ms-settings:regionlanguage")));
        }
        m.Items.Add(lang);

        var login = new ToolStripMenuItem("Windows 시작 시 실행") { Checked = IsLoginEnabled() };
        login.Click += (_, _) => ToggleLogin();
        m.Items.Add(login);
        m.Items.Add(new ToolStripSeparator());
        m.Items.Add(Item("스샷 종료", null, ExitThread));
    }

    static ToolStripMenuItem Item(string text, string? keys, Action act)
    {
        var it = new ToolStripMenuItem(text) { ShortcutKeyDisplayString = keys ?? "" };
        it.Click += (_, _) => act();
        return it;
    }

    ToolStripMenuItem Toggle(string text, Func<bool> get, Action<bool> set)
    {
        var it = new ToolStripMenuItem(text) { Checked = get() };
        it.Click += (_, _) =>
        {
            set(!get());
            _s.Save();
            Log.Write($"설정 {text}={get()}");
            Hud.Show($"{text} {(get() ? "켬" : "끔")}");
        };
        return it;
    }

    static bool IsLoginEnabled()
    {
        using var k = Registry.CurrentUser.OpenSubKey(RunKey);
        return k?.GetValue(RunName) is string;
    }

    static void ToggleLogin()
    {
        using var k = Registry.CurrentUser.CreateSubKey(RunKey);
        if (k.GetValue(RunName) is string)
        {
            k.DeleteValue(RunName);
            Log.Write("시작 시 실행 끔: Run 값 삭제");
            Hud.Show("시작 시 실행 끔");
        }
        else
        {
            var value = $"\"{Environment.ProcessPath}\"";
            k.SetValue(RunName, value);
            Log.Write($"시작 시 실행 켬: Run 값 {value}");
            Hud.Show("시작 시 실행 켬");
        }
    }

    static void OpenUrl(string url) =>
        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(url) { UseShellExecute = true });

    // ── 동작

    Bitmap? Select(out Rectangle rect)
    {
        rect = Rectangle.Empty;
        using var f = new SelectionForm();
        f.ShowDialog();
        if (f.Selected is not { } r) return null;
        rect = r;
        _s.LastRect = [r.X, r.Y, r.Width, r.Height];
        _s.Save();
        return f.Crop(r);
    }

    async void CaptureText(bool speak)
    {
        if (_busy) return;
        _busy = true;
        try
        {
            using var img = Select(out _);
            if (img == null) return;
            await Recognize(img, speak);
        }
        finally { _busy = false; }
    }

    async void CaptureLast()
    {
        Log.TakeStart(); // 선택 화면이 없으니 시작점은 버린다
        if (_s.LastRect is not { Length: 4 } r)
        {
            Hud.Show("아직 캡처한 영역이 없습니다", "먼저 Ctrl+Shift+2로 영역을 선택하세요.");
            return;
        }
        if (_busy) return;
        _busy = true;
        try
        {
            Log.Write($"마지막 영역 재캡처: {r[0]},{r[1]} {r[2]}×{r[3]}");
            using var img = ScreenGrab.Region(new Rectangle(r[0], r[1], r[2], r[3]));
            await Recognize(img, false);
        }
        finally { _busy = false; }
    }

    async void CaptureBarcode()
    {
        if (_busy) return;
        _busy = true;
        try
        {
            using var img = Select(out _);
            if (img == null) return;
            var sw = System.Diagnostics.Stopwatch.StartNew();
            var codes = await Task.Run(() => Recognizer.Barcodes(img));
            var joined = string.Join(" | ", codes).Replace("\r", " ").Replace("\n", " ");
            Log.Write($"바코드: {codes.Count}개, {sw.ElapsedMilliseconds}ms, {joined.Length}자");
            if (codes.Count == 0) { Hud.Show("QR/바코드를 찾지 못했습니다"); return; }
            var text = string.Join("\r\n", codes);
            Copy(text);
            Hud.Show($"QR/바코드 {codes.Count}개 복사됨", text);
        }
        finally { _busy = false; }
    }

    string Engine => _s.HighAccuracy ? Recognizer.PpOcr : Recognizer.WinOcr;

    /// 고정밀 모델을 못 써서 기본 인식으로 읽었으면 알림 제목에 덧붙일 말.
    static string FallbackNote(string? reason)
    {
        if (reason == null) return "";
        Log.Write("고정밀 모델 사용 실패 → 기본 인식: " + reason);
        return " · 고정밀 모델을 불러오지 못해 기본 인식 사용";
    }

    async void CaptureTable()
    {
        if (_busy) return;
        _busy = true;
        try
        {
            using var img = Select(out _);
            if (img == null) return;
            var sw = System.Diagnostics.Stopwatch.StartNew();
            TableOutput t;
            try { t = await Recognizer.TableAsync(img, _s.Language, null, _s.HighAccuracy ? Recognizer.PpOcr : Recognizer.Auto); }
            catch (Exception e)
            {
                Log.Write($"표 인식 실패: {sw.ElapsedMilliseconds}ms, {e.Message}");
                Hud.Show("글자 인식 실패", e.Message);
                return;
            }
            Log.Write($"표 완료: {sw.ElapsedMilliseconds}ms, {t.Table.Rows}행×{t.Table.Cols}열, 엔진 {t.Engine}");
            var note = FallbackNote(t.Fallback);
            if (t.Table.Rows == 0) { Hud.Show("글자를 찾지 못했습니다" + note); return; }
            // 이어붙이기 중에는 앞 내용과 섞이므로 글자만 잇고, 아니면 엑셀이 칸에 맞춰 붙이도록 HTML도 함께 넣는다
            if (Copy(t.Table.Tsv, _s.Additive && Clipboard.ContainsText() ? null : t.Table.Html))
                Hud.Show($"표 {t.Table.Rows}행×{t.Table.Cols}열 복사됨" + note, t.Table.Tsv.Replace('\t', ' '));
        }
        finally { _busy = false; }
    }

    async Task Recognize(Bitmap img, bool speak)
    {
        string text, note;
        var sw = System.Diagnostics.Stopwatch.StartNew();
        try
        {
            var r = await Recognizer.ReadAsync(img, _s.Language, _s.KeepLineBreaks, null, _s.MergeParagraphs, Engine);
            text = r.Text;
            Log.Write($"OCR 완료: {sw.ElapsedMilliseconds}ms, {r.LineCount}줄 {text.Length}자, 언어 {r.LanguageTag}" +
                      (r.Engine != Recognizer.WinOcr || _s.MergeParagraphs ? $", 엔진 {r.Engine}, 문단 합치기={_s.MergeParagraphs}" : ""));
            note = FallbackNote(r.Fallback);
        }
        catch (Exception e)
        {
            Log.Write($"OCR 실패: {sw.ElapsedMilliseconds}ms, {e.Message}");
            Hud.Show("글자 인식 실패", e.Message);
            return;
        }
        if (string.IsNullOrWhiteSpace(text)) { Hud.Show("글자를 찾지 못했습니다" + note); return; }
        if (!Copy(text)) return;
        Hud.Show((_s.Additive ? "클립보드에 이어붙임" : "복사됨") + note, text);
        if (speak || _s.SpeakAfter) Say(text);
    }

    /// html을 주면 "HTML Format"도 함께 넣는다 (표). 성공하면 true.
    bool Copy(string text, string? html = null)
    {
        if (_s.Additive && Clipboard.ContainsText())
        {
            var prev = Clipboard.GetText();
            if (prev.Length > 0) text = prev + "\r\n" + text;
        }
        for (var i = 0; i < 5; i++) // 다른 앱이 클립보드를 잡고 있으면 잠깐 재시도
        {
            try
            {
                if (html == null) Clipboard.SetText(text);
                else
                {
                    var data = new DataObject();
                    data.SetData(DataFormats.UnicodeText, text);
                    data.SetData(DataFormats.Html, new MemoryStream(Layout.CfHtml(html)));
                    Clipboard.SetDataObject(data, true);
                }
                Log.Write($"클립보드 복사 ok, {text.Length}자, 이어붙이기={_s.Additive}" + (html != null ? ", HTML 포함" : ""));
                return true;
            }
            catch (ExternalException) { Thread.Sleep(60); }
        }
        Log.Write($"클립보드 복사 실패, {text.Length}자, 이어붙이기={_s.Additive}");
        Hud.Show("클립보드 복사 실패", "다른 프로그램이 클립보드를 사용 중입니다.");
        return false;
    }

    void Say(string text)
    {
        _speech.SpeakAsyncCancelAll();
        var hangul = text.Any(c => c >= 0xAC00 && c <= 0xD7A3);
        try { _speech.SelectVoiceByHints(VoiceGender.NotSet, VoiceAge.NotSet, 0, new CultureInfo(hangul ? "ko-KR" : "en-US")); }
        catch { /* 해당 언어 음성이 없으면 기본 음성 */ }
        Log.Write($"TTS 음성: {_speech.Voice.Name}, {text.Length}자");
        _progressLogged = false;
        _speech.SpeakAsync(text);
    }

    protected override void ExitThreadCore()
    {
        Log.Write("종료");
        _tray.Visible = false;
        _tray.Dispose();
        _hotkeys.Dispose();
        _speech.Dispose();
        base.ExitThreadCore();
    }
}

/// RegisterHotKey 기반 전역 단축키.
sealed class HotKeyWindow : NativeWindow, IDisposable
{
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr hWnd, int id, uint mods, uint vk);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    const uint NoRepeat = 0x4000;
    readonly Dictionary<int, (string Name, Action Act)> _actions = new();
    int _next = 1;

    public HotKeyWindow() => CreateHandle(new CreateParams());

    public bool Register(string name, uint mods, Keys key, Action act)
    {
        var id = _next++;
        if (!RegisterHotKey(Handle, id, mods | NoRepeat, (uint)key)) return false;
        _actions[id] = (name, act);
        return true;
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x0312 && _actions.TryGetValue(m.WParam.ToInt32(), out var h))
        {
            Log.MarkStart();
            Log.Write("단축키 수신: " + h.Name);
            h.Act();
        }
        base.WndProc(ref m);
    }

    public void Dispose()
    {
        foreach (var id in _actions.Keys) UnregisterHotKey(Handle, id);
        DestroyHandle();
    }
}
