using System.Drawing;
using System.Drawing.Imaging;
using Windows.Globalization;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using ZXing;
using ZXing.Common;

namespace ScreenShart;

/// OCR 전처리 옵션. Scale 0은 자동 배율, Contrast는 128 기준 배수, Pad는 흰 여백(px).
sealed record OcrOptions(int Scale = 0, bool Gray = false, int Pad = 0, float Contrast = 1f, bool Binarize = false)
{
    public static OcrOptions Default { get; } = new();
}

/// Engine은 실제로 쓴 엔진("windows" | "ppocr" | "ppocr-winbox"), Fallback은 고정밀 모델을 못 써서 기본 인식으로 돌아간 이유.
sealed record OcrOutput(string Text, int LineCount, string LanguageTag, string Engine = "windows", string? Fallback = null);

sealed record TableOutput(TableResult Table, string Engine, string? Fallback);

/// 윈도우 내장 OCR(기본)·PP-OCRv5(고정밀)와 ZXing으로 이미지 속 글자·QR/바코드를 읽는다. 전부 PC 안에서 처리된다.
static class Recognizer
{
    public const string WinOcr = "windows", PpOcr = "ppocr", PpOcrWinBox = "ppocr-winbox", Auto = "auto";

    public static IReadOnlyList<Language> AvailableLanguages => OcrEngine.AvailableRecognizerLanguages;

    public static async Task<string> TextAsync(Bitmap image, string languageTag, bool keepLineBreaks, OcrOptions? opts = null) =>
        (await ReadAsync(image, languageTag, keepLineBreaks, opts)).Text;

    /// 인식 결과와 함께 줄 수·실제 사용한 언어를 돌려준다 (로그용).
    /// paragraphs는 줄바꿈을 유지할 때만 쓰인다: 같은 문단의 줄을 잇고 문단 사이에 빈 줄을 둔다.
    public static async Task<OcrOutput> ReadAsync(Bitmap image, string languageTag, bool keepLineBreaks, OcrOptions? opts = null,
                                                  bool paragraphs = false, string engine = WinOcr)
    {
        if (engine == Auto) engine = WinOcr; // 글자 캡처의 기본은 윈도우 OCR
        var s = await ScanAsync(image, languageTag, opts ?? OcrOptions.Default, engine);
        var text = !keepLineBreaks ? Layout.JoinFlowing(s.Lines)
                 : paragraphs ? Layout.Paragraphs(s.Layout)
                 : string.Join("\r\n", s.Lines);
        return new OcrOutput(text, s.Lines.Count, s.LanguageTag, s.Engine, s.Fallback);
    }

    /// 글 조각의 자리로 표를 짠다 (탭 구분 글 + HTML table).
    /// engine이 Auto면 한국어·영어는 PP-OCR로 읽는다 — 윈도우 OCR은 표 칸처럼 따로 떨어진 짧은 낱말을 자주 빠뜨린다
    /// (실측: "품목"·"우유" 칸 누락, 12,500→1기500). 그 밖의 언어는 PP-OCR 한국어 모델이 못 읽으므로 윈도우 OCR.
    public static async Task<TableOutput> TableAsync(Bitmap image, string languageTag, OcrOptions? opts = null, string engine = Auto)
    {
        if (engine == Auto)
            engine = languageTag.StartsWith("ko", StringComparison.OrdinalIgnoreCase) || languageTag.StartsWith("en", StringComparison.OrdinalIgnoreCase)
                ? PpOcr : WinOcr;
        var s = await ScanAsync(image, languageTag, opts ?? OcrOptions.Default, engine);
        return new TableOutput(Layout.Table(s.Segs, s.Joiner), s.Engine, s.Fallback);
    }

    /// Lines는 예전과 같은 줄 글자, Layout은 줄 자리, Segs는 낱말(또는 검출 상자) 자리.
    sealed record Scan(List<string> Lines, List<TextLine> Layout, List<TextSeg> Segs, string Joiner,
                       string LanguageTag, string Engine, string? Fallback);

    static async Task<Scan> ScanAsync(Bitmap image, string languageTag, OcrOptions opts, string engine)
    {
        string? fallback = null;
        if (engine == PpOcr)
        {
            try { return await Task.Run(() => ScanPp(image)); }
            catch (Exception e) when (e is not OutOfMemoryException) { fallback = e.GetBaseException().Message; }
        }
        else if (engine != WinOcr && engine != PpOcrWinBox) throw new ArgumentException("모르는 인식 엔진: " + engine);

        var ocr = OcrEngine.TryCreateFromLanguage(new Language(languageTag))
                  ?? OcrEngine.TryCreateFromUserProfileLanguages();
        if (ocr == null) throw new InvalidOperationException("이 PC에 OCR 언어가 설치되어 있지 않습니다.");

        using var prepared = Prepare(image, opts, (int)OcrEngine.MaxImageDimension);
        using var bitmap = await ToSoftwareBitmap(prepared);
        var result = await ocr.RecognizeAsync(bitmap);

        var cjk = languageTag.StartsWith("ja") || languageTag.StartsWith("zh");
        var tag = ocr.RecognizerLanguage.LanguageTag;
        var lines = new List<string>();
        var layout = new List<TextLine>();
        var segs = new List<TextSeg>();
        foreach (var l in result.Lines)
        {
            var t = cjk ? string.Concat(l.Words.Select(w => w.Text)) : l.Text;
            if (string.IsNullOrWhiteSpace(t)) continue;
            lines.Add(t);
            var words = l.Words.Select(w => new TextSeg(
                new RectangleF((float)w.BoundingRect.X, (float)w.BoundingRect.Y, (float)w.BoundingRect.Width, (float)w.BoundingRect.Height), w.Text)).ToList();
            if (words.Count == 0) continue;
            segs.AddRange(words);
            var box = words[0].Box;
            foreach (var w in words) box = RectangleF.Union(box, w.Box);
            layout.Add(new TextLine(box, t));
        }
        if (engine != PpOcrWinBox) return new Scan(lines, layout, segs, cjk ? "" : " ", tag, WinOcr, fallback);

        // 실험용(CLI): 윈도우 OCR이 찾은 줄 자리만 쓰고 글자는 PP-OCR 인식 모델로 다시 읽는다
        return await Task.Run(() =>
        {
            var pp = PpOcrHost.Engine;
            var px = Pixels(prepared, out var stride);
            var reread = layout.Select(l =>
            {
                var b = RectangleF.Inflate(l.Box, l.Box.Height * 0.15f, l.Box.Height * 0.15f);
                return new TextLine(l.Box, PpOcrEngine.Tidy(pp.Recognize(px, prepared.Width, prepared.Height, stride, b, out _).Trim()));
            }).Where(l => l.Text.Length > 0).ToList();
            return new Scan(reread.Select(l => l.Text).ToList(), reread, reread.Select(l => new TextSeg(l.Box, l.Text)).ToList(),
                            " ", tag, PpOcrWinBox, null);
        });
    }

    /// PP-OCRv5: 원본 그림에서 글줄을 찾고(검출) 한국어 인식 모델로 읽는다.
    static Scan ScanPp(Bitmap image)
    {
        var pp = PpOcrHost.Engine;
        var px = Pixels(image, out var stride);
        var segs = pp.Read(px, image.Width, image.Height, stride);
        var layout = Layout.Lines(segs);
        return new Scan(layout.Select(l => l.Text).ToList(), layout, segs, " ", "ko", PpOcr, null);
    }

    /// 32비트 BGRA 바이트 배열로 꺼낸다.
    static byte[] Pixels(Bitmap image, out int stride)
    {
        var data = image.LockBits(new Rectangle(0, 0, image.Width, image.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            stride = data.Stride;
            var px = new byte[data.Stride * image.Height];
            System.Runtime.InteropServices.Marshal.Copy(data.Scan0, px, 0, px.Length);
            return px;
        }
        finally { image.UnlockBits(data); }
    }

    /// 확대 → 회색 → 대비 → 이진화 → 여백 순서로 OCR 입력을 다듬는다.
    static Bitmap Prepare(Bitmap src, OcrOptions o, int maxDim)
    {
        var pad = Math.Max(0, o.Pad);
        // 작은 글씨는 확대해야 인식률이 오른다
        var bmp = Upscale(src, o.Scale, Math.Max(1, maxDim - pad * 2));
        if (o.Gray || o.Binarize || o.Contrast != 1f) AdjustPixels(bmp, o);
        if (pad == 0) return bmp;

        var padded = new Bitmap(bmp.Width + pad * 2, bmp.Height + pad * 2, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(padded))
        {
            g.Clear(Color.White);
            g.DrawImageUnscaled(bmp, pad, pad);
        }
        bmp.Dispose();
        return padded;
    }

    static void AdjustPixels(Bitmap bmp, OcrOptions o)
    {
        var rect = new Rectangle(0, 0, bmp.Width, bmp.Height);
        var data = bmp.LockBits(rect, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
        try
        {
            var px = new byte[data.Stride * bmp.Height];
            System.Runtime.InteropServices.Marshal.Copy(data.Scan0, px, 0, px.Length);
            var w4 = bmp.Width * 4;

            // 대비는 128 기준 선형 변환 — 미리 표로 만들어 둔다
            var lut = new byte[256];
            for (var v = 0; v < 256; v++) lut[v] = Clamp((v - 128) * o.Contrast + 128);

            var hist = o.Binarize ? new int[256] : null;
            for (var y = 0; y < bmp.Height; y++)
            {
                var row = y * data.Stride;
                for (var i = row; i < row + w4; i += 4)
                {
                    byte b = px[i], g = px[i + 1], r = px[i + 2];
                    if (o.Gray) b = g = r = Luma(r, g, b);
                    b = lut[b]; g = lut[g]; r = lut[r];
                    if (hist != null) { b = g = r = Luma(r, g, b); hist[b]++; }
                    px[i] = b; px[i + 1] = g; px[i + 2] = r;
                }
            }

            if (hist != null)
            {
                var t = Otsu(hist, bmp.Width * bmp.Height);
                for (var y = 0; y < bmp.Height; y++)
                {
                    var row = y * data.Stride;
                    for (var i = row; i < row + w4; i += 4)
                    {
                        var v = px[i] > t ? (byte)255 : (byte)0;
                        px[i] = px[i + 1] = px[i + 2] = v;
                    }
                }
            }
            System.Runtime.InteropServices.Marshal.Copy(px, 0, data.Scan0, px.Length);
        }
        finally { bmp.UnlockBits(data); }
    }

    static byte Luma(byte r, byte g, byte b) => Clamp(0.299f * r + 0.587f * g + 0.114f * b);

    static byte Clamp(float v) => (byte)Math.Clamp((int)MathF.Round(v), 0, 255);

    /// 클래스 간 분산이 최대가 되는 임계값. 이 값 이하는 검정.
    static int Otsu(int[] hist, int total)
    {
        double sum = 0;
        for (var i = 0; i < 256; i++) sum += i * (double)hist[i];
        double sumB = 0, best = -1;
        int wB = 0, threshold = 127;
        for (var t = 0; t < 256; t++)
        {
            wB += hist[t];
            if (wB == 0) continue;
            var wF = total - wB;
            if (wF == 0) break;
            sumB += t * (double)hist[t];
            var mB = sumB / wB;
            var mF = (sum - sumB) / wF;
            var between = (double)wB * wF * (mB - mF) * (mB - mF);
            if (between > best) { best = between; threshold = t; }
        }
        return threshold;
    }

    /// scale이 0이면 높이에 따라 자동(3/2/1배), 1~6이면 그 배율. 어느 쪽이든 maxDim을 넘지 않게 줄인다.
    static Bitmap Upscale(Bitmap src, int scale, int maxDim)
    {
        var factor = scale > 0 ? scale : src.Height < 400 ? 3 : src.Height < 900 ? 2 : 1;
        while (factor > 1 && (src.Width * factor > maxDim || src.Height * factor > maxDim)) factor--;
        var dst = new Bitmap(src.Width * factor, src.Height * factor, PixelFormat.Format32bppArgb);
        using var g = Graphics.FromImage(dst);
        g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
        g.DrawImage(src, 0, 0, dst.Width, dst.Height);
        return dst;
    }

    static async Task<SoftwareBitmap> ToSoftwareBitmap(Bitmap bmp)
    {
        using var ms = new MemoryStream();
        bmp.Save(ms, ImageFormat.Png);
        ms.Position = 0;
        var decoder = await BitmapDecoder.CreateAsync(ms.AsRandomAccessStream());
        return await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
    }

    public static List<string> Barcodes(Bitmap image)
    {
        using var bmp = image.Clone(new Rectangle(0, 0, image.Width, image.Height), PixelFormat.Format32bppArgb);
        var data = bmp.LockBits(new Rectangle(0, 0, bmp.Width, bmp.Height), ImageLockMode.ReadOnly, bmp.PixelFormat);
        var bytes = new byte[data.Stride * bmp.Height];
        System.Runtime.InteropServices.Marshal.Copy(data.Scan0, bytes, 0, bytes.Length);
        bmp.UnlockBits(data);

        var source = new RGBLuminanceSource(bytes, bmp.Width, bmp.Height, RGBLuminanceSource.BitmapFormat.BGRA32);
        var reader = new BarcodeReaderGeneric
        {
            AutoRotate = true,
            Options = new DecodingOptions { TryHarder = true, TryInverted = true },
        };
        var results = reader.DecodeMultiple(source) ?? Array.Empty<Result>();
        return results.Select(r => r.Text).Where(t => !string.IsNullOrEmpty(t)).Distinct().ToList();
    }
}

/// 고정밀 모드 모델(exe 안에 들어 있음)을 처음 쓸 때 한 번 올린다. 실패하면 예외 — 부르는 쪽이 기본 인식으로 돌아간다.
static class PpOcrHost
{
    static readonly Lazy<PpOcrEngine> Lazy = new(Load, LazyThreadSafetyMode.ExecutionAndPublication);

    /// 모델을 올리는 데 걸린 시간(ms). 아직 안 올렸으면 -1.
    public static long LoadMs { get; private set; } = -1;

    public static PpOcrEngine Engine => Lazy.Value;

    static PpOcrEngine Load()
    {
        // 검증용: 이 환경 변수가 있으면 모델 실패 상황을 흉내 낸다
        if (Environment.GetEnvironmentVariable("SCREENSHART_PPOCR_FAIL") is { Length: > 0 })
            throw new InvalidOperationException("고정밀 모델 사용 안 함(SCREENSHART_PPOCR_FAIL)");
        var sw = System.Diagnostics.Stopwatch.StartNew();
        var engine = new PpOcrEngine(Resource("ch_PP-OCRv5_det_mobile.onnx"), Resource("korean_PP-OCRv5_rec_mobile.onnx"),
                                     System.Text.Encoding.UTF8.GetString(Resource("ppocrv5_korean_dict.txt")));
        LoadMs = sw.ElapsedMilliseconds;
        Log.Write($"고정밀 모델 로드: {LoadMs}ms");
        return engine;
    }

    static byte[] Resource(string name)
    {
        using var s = typeof(PpOcrHost).Assembly.GetManifestResourceStream("models/" + name)
                      ?? throw new FileNotFoundException("모델 파일이 exe 안에 없습니다: " + name);
        using var ms = new MemoryStream();
        s.CopyTo(ms);
        return ms.ToArray();
    }
}
