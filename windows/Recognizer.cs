using System.Drawing;
using System.Drawing.Imaging;
using System.Text;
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

sealed record OcrOutput(string Text, int LineCount, string LanguageTag);

/// 윈도우 내장 OCR과 ZXing으로 이미지 속 글자·QR/바코드를 읽는다. 전부 PC 안에서 처리된다.
static class Recognizer
{
    public static IReadOnlyList<Language> AvailableLanguages => OcrEngine.AvailableRecognizerLanguages;

    public static async Task<string> TextAsync(Bitmap image, string languageTag, bool keepLineBreaks, OcrOptions? opts = null) =>
        (await ReadAsync(image, languageTag, keepLineBreaks, opts)).Text;

    /// 인식 결과와 함께 줄 수·실제 사용한 언어를 돌려준다 (로그용).
    public static async Task<OcrOutput> ReadAsync(Bitmap image, string languageTag, bool keepLineBreaks, OcrOptions? opts = null)
    {
        opts ??= OcrOptions.Default;
        var engine = OcrEngine.TryCreateFromLanguage(new Language(languageTag))
                     ?? OcrEngine.TryCreateFromUserProfileLanguages();
        if (engine == null) throw new InvalidOperationException("이 PC에 OCR 언어가 설치되어 있지 않습니다.");

        using var prepared = Prepare(image, opts, (int)OcrEngine.MaxImageDimension);
        using var bitmap = await ToSoftwareBitmap(prepared);
        var result = await engine.RecognizeAsync(bitmap);

        var cjk = languageTag.StartsWith("ja") || languageTag.StartsWith("zh");
        var lines = result.Lines.Select(l => cjk ? string.Concat(l.Words.Select(w => w.Text)) : l.Text)
                                .Where(t => !string.IsNullOrWhiteSpace(t)).ToList();
        var text = keepLineBreaks ? string.Join("\r\n", lines) : JoinFlowing(lines);
        return new OcrOutput(text, lines.Count, engine.RecognizerLanguage.LanguageTag);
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

    /// 줄바꿈 없이 이을 때 띄어 쓰고, 하이픈으로 끊긴 영단어는 붙인다.
    static string JoinFlowing(List<string> lines)
    {
        var sb = new StringBuilder();
        foreach (var raw in lines)
        {
            var line = raw.Trim();
            if (line.Length == 0) continue;
            if (sb.Length == 0) { sb.Append(line); continue; }
            if (sb[^1] == '-' && char.IsLower(line[0])) { sb.Length--; sb.Append(line); }
            else sb.Append(' ').Append(line);
        }
        return sb.ToString();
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
