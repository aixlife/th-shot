using System.Drawing;
using Microsoft.ML.OnnxRuntime;
using Microsoft.ML.OnnxRuntime.Tensors;

namespace ScreenShart;

/// PP-OCRv5 글줄 검출 + 한국어 인식 (ONNX Runtime, CPU). 전부 PC 안에서 돈다.
/// 화면 캡처용이라 글줄은 수평이라고 보고, 검출 상자는 기울기 없는 사각형으로 만든다.
/// 입력은 32비트 BGRA 바이트 배열 (System.Drawing 없이 동작 — 맥에서도 같은 코드를 시험할 수 있다).
sealed class PpOcrEngine : IDisposable
{
    // 검출(DB) 후처리 값은 PaddleOCR·RapidOCR 기본값
    const float BinThresh = 0.3f, BoxThresh = 0.5f, UnclipRatio = 1.6f, TextScore = 0.5f;
    const int RecHeight = 48, RecMinWidth = 320, RecMaxWidth = 3200;

    readonly InferenceSession _det, _rec;
    readonly string _detIn, _recIn;
    readonly string[] _chars; // 0 = CTC blank, 1..N = 사전, N+1 = 공백

    public PpOcrEngine(byte[] detModel, byte[] recModel, string dictText)
    {
        using var so = new SessionOptions { LogSeverityLevel = OrtLoggingLevel.ORT_LOGGING_LEVEL_ERROR };
        _det = new InferenceSession(detModel, so);
        _rec = new InferenceSession(recModel, so);
        _detIn = _det.InputMetadata.Keys.First();
        _recIn = _rec.InputMetadata.Keys.First();
        var dict = dictText.Split('\n').Select(l => l.TrimEnd('\r')).ToList();
        while (dict.Count > 0 && dict[^1].Length == 0) dict.RemoveAt(dict.Count - 1);
        _chars = ["", .. dict, " "];
        // 사전과 모델의 글자 수가 어긋나면 엉뚱한 글자가 나오므로 여기서 막는다
        var classes = _rec.OutputMetadata.Values.First().Dimensions[^1];
        if (classes > 0 && classes != _chars.Length)
            throw new InvalidDataException($"인식 모델 글자 수({classes})와 사전({_chars.Length})이 다릅니다.");
    }

    public void Dispose() { _det.Dispose(); _rec.Dispose(); }

    /// 검출 → 인식. 글 조각(검출 상자)마다 위치와 글자를 돌려준다. 순서는 정하지 않는다.
    public List<TextSeg> Read(byte[] bgra, int w, int h, int stride)
    {
        var segs = new List<TextSeg>();
        foreach (var box in Detect(bgra, w, h, stride))
        {
            var text = Recognize(bgra, w, h, stride, box, out var score);
            if (score >= TextScore && !string.IsNullOrWhiteSpace(text)) segs.Add(new TextSeg(box, Tidy(text.Trim())));
        }
        return segs;
    }

    /// 이 인식 모델은 쉼표·물음표 뒤 띄어쓰기를 자주 빠뜨린다. 바로 뒤가 한글일 때만 한 칸 넣는다 (12,500 이나 v2.1 은 그대로).
    public static string Tidy(string text) => MissingSpace.Replace(text, " ");

    static readonly System.Text.RegularExpressions.Regex MissingSpace =
        new(@"(?<=[,?!]|[가-힣]\.)(?=[가-힣])", System.Text.RegularExpressions.RegexOptions.Compiled);

    // ── 검출

    /// 검출 배율. 작은 화면 글씨는 키워서 넣어야 상자가 정확하다. 큰 그림은 계산 시간을 위해 줄인다.
    static float DetRatio(int w, int h, float want)
    {
        var longSide = Math.Max(w, h) * want;
        return longSide > 1920 ? want * 1920 / longSide : want;
    }

    /// 두 배율로 찾는다. 한 배율에서만 놓치거나 조각나는 짧은 낱말(예: 표 칸의 "우유")이 있어서다.
    /// 첫 배율 결과가 기준이다. 둘째 배율 상자는 기준이 비워 둔 자리(겹침 10% 이하)를 채우고,
    /// 기준 조각을 품은 더 큰 상자(겹침 40% 이하)면 그 조각을 대신한다. 그보다 많이 겹치면 같은 글줄이므로 버린다.
    public List<RectangleF> Detect(byte[] bgra, int w, int h, int stride)
    {
        static float Area(RectangleF r) => r.Width * r.Height;
        static float Overlap(RectangleF a, RectangleF b) { var i = RectangleF.Intersect(a, b); return i.IsEmpty ? 0 : Area(i); }

        var first = DetRatio(w, h, Math.Min(w, h) < 320 ? 2f : 1.5f);
        var kept = new List<RectangleF>();
        foreach (var b in DetectAt(bgra, w, h, stride, first).OrderByDescending(Area))
            if (kept.Sum(k => Overlap(k, b)) <= Area(b) * 0.3f) kept.Add(b); // 같은 배율 안에서 겹친 조각은 큰 것만
        foreach (var b in DetectAt(bgra, w, h, stride, first * 0.75f).OrderByDescending(Area))
        {
            var covered = kept.Sum(k => Overlap(k, b));
            if (covered > Area(b) * 0.4f) continue;
            if (covered > Area(b) * 0.1f) kept.RemoveAll(k => Overlap(k, b) > Area(k) * 0.5f);
            kept.Add(b);
        }
        return kept;
    }

    List<RectangleF> DetectAt(byte[] bgra, int w, int h, int stride, float ratio)
    {
        int dw = Math.Max(32, (int)MathF.Round(w * ratio / 32) * 32), dh = Math.Max(32, (int)MathF.Round(h * ratio / 32) * 32);
        var data = new float[3 * dh * dw];
        // 검출 모델은 BGR 순서 + ImageNet 평균·표준편차 (PaddleOCR 전처리와 같게)
        Resample(bgra, w, h, stride, new Rectangle(0, 0, w, h), data, dw, dh, dw,
                 [0.485f, 0.456f, 0.406f], [0.229f, 0.224f, 0.225f]);
        using var results = _det.Run([NamedOnnxValue.CreateFromTensor(_detIn, new DenseTensor<float>(data, [1, 3, dh, dw]))]);
        var prob = results.First().AsEnumerable<float>().ToArray();

        // 이진화 후 2×2 팽창
        var bin = new bool[dh * dw];
        for (var y = 0; y < dh; y++)
            for (var x = 0; x < dw; x++)
            {
                if (prob[y * dw + x] <= BinThresh) continue;
                bin[y * dw + x] = true;
                if (x > 0) bin[y * dw + x - 1] = true;
                if (y > 0)
                {
                    bin[(y - 1) * dw + x] = true;
                    if (x > 0) bin[(y - 1) * dw + x - 1] = true;
                }
            }

        // 이어진 덩어리(8방향)마다 바깥 사각형
        var boxes = new List<RectangleF>();
        var seen = new bool[dh * dw];
        var stack = new Stack<int>();
        float sx = (float)w / dw, sy = (float)h / dh;
        for (var start = 0; start < bin.Length; start++)
        {
            if (!bin[start] || seen[start]) continue;
            int minX = int.MaxValue, minY = int.MaxValue, maxX = -1, maxY = -1, count = 0;
            double sum = 0;
            seen[start] = true;
            stack.Push(start);
            while (stack.Count > 0)
            {
                var p = stack.Pop();
                int px = p % dw, py = p / dw;
                count++; sum += prob[p];
                if (px < minX) minX = px;
                if (px > maxX) maxX = px;
                if (py < minY) minY = py;
                if (py > maxY) maxY = py;
                for (var ny = Math.Max(0, py - 1); ny <= Math.Min(dh - 1, py + 1); ny++)
                    for (var nx = Math.Max(0, px - 1); nx <= Math.Min(dw - 1, px + 1); nx++)
                    {
                        var q = ny * dw + nx;
                        if (!bin[q] || seen[q]) continue;
                        seen[q] = true;
                        stack.Push(q);
                    }
            }
            float bw = maxX - minX + 1, bh = maxY - minY + 1;
            if (Math.Min(bw, bh) < 3 || sum / count < BoxThresh) continue;
            // DB는 글줄을 줄여서 학습하므로 다시 넓힌다: 거리 = 넓이 × 비율 / 둘레
            var d = bw * bh * UnclipRatio / (2 * (bw + bh));
            float x0 = Math.Max(0, (minX - d) * sx), y0 = Math.Max(0, (minY - d) * sy);
            float x1 = Math.Min(w, (maxX + 1 + d) * sx), y1 = Math.Min(h, (maxY + 1 + d) * sy);
            if (x1 - x0 >= 4 && y1 - y0 >= 4) boxes.Add(RectangleF.FromLTRB(x0, y0, x1, y1));
        }
        return boxes;
    }

    // ── 인식

    /// 상자 하나를 높이 48로 맞춰 읽는다 (CTC: 같은 글자 연속은 하나로, blank는 버림).
    public string Recognize(byte[] bgra, int w, int h, int stride, RectangleF box, out float score)
    {
        score = 0;
        var crop = Rectangle.Intersect(Rectangle.FromLTRB((int)MathF.Floor(box.Left), (int)MathF.Floor(box.Top),
                                                          (int)MathF.Ceiling(box.Right), (int)MathF.Ceiling(box.Bottom)),
                                       new Rectangle(0, 0, w, h));
        if (crop.Width < 2 || crop.Height < 2) return "";
        var textW = Math.Min(RecMaxWidth, (int)MathF.Ceiling(RecHeight * (float)crop.Width / crop.Height));
        var tensorW = Math.Max(RecMinWidth, textW);
        var data = new float[3 * RecHeight * tensorW]; // 오른쪽 남는 곳은 0
        Resample(bgra, w, h, stride, crop, data, textW, RecHeight, tensorW, [0.5f, 0.5f, 0.5f], [0.5f, 0.5f, 0.5f]);
        using var results = _rec.Run([NamedOnnxValue.CreateFromTensor(_recIn, new DenseTensor<float>(data, [1, 3, RecHeight, tensorW]))]);
        var t = results.First().AsTensor<float>();
        int steps = t.Dimensions[1], classes = t.Dimensions[2];
        if (classes != _chars.Length) throw new InvalidDataException($"인식 모델 글자 수({classes})와 사전({_chars.Length})이 다릅니다.");
        var o = t is DenseTensor<float> dt ? dt.Buffer.Span : t.ToArray().AsSpan();

        var sb = new System.Text.StringBuilder();
        var prev = 0;
        var n = 0;
        for (var s = 0; s < steps; s++)
        {
            var row = o.Slice(s * classes, classes);
            var best = 0;
            for (var c = 1; c < classes; c++) if (row[c] > row[best]) best = c;
            if (best != 0 && best != prev) { sb.Append(_chars[best]); score += row[best]; n++; }
            prev = best;
        }
        if (n > 0) score /= n;
        return sb.ToString();
    }

    /// src의 crop 영역을 dstW×dstH로 쌍선형 보간해 (값/255 − 평균) / 표준편차 로 채운다. 채널 순서는 B, G, R.
    static void Resample(byte[] src, int w, int h, int stride, Rectangle crop, float[] dst, int dstW, int dstH, int tensorW,
                         float[] mean, float[] std)
    {
        var plane = dstH * tensorW;
        float fx = (float)crop.Width / dstW, fy = (float)crop.Height / dstH;
        var xs0 = new int[dstW]; var xs1 = new int[dstW]; var xw = new float[dstW];
        for (var x = 0; x < dstW; x++)
        {
            var f = Math.Clamp((x + 0.5f) * fx - 0.5f, 0, crop.Width - 1);
            var i = (int)f;
            xs0[x] = (crop.X + i) * 4; xs1[x] = (crop.X + Math.Min(i + 1, crop.Width - 1)) * 4; xw[x] = f - i;
        }
        for (var y = 0; y < dstH; y++)
        {
            var f = Math.Clamp((y + 0.5f) * fy - 0.5f, 0, crop.Height - 1);
            var i = (int)f;
            var wy = f - i;
            int r0 = (crop.Y + i) * stride, r1 = (crop.Y + Math.Min(i + 1, crop.Height - 1)) * stride;
            for (var x = 0; x < dstW; x++)
            {
                int a = r0 + xs0[x], b = r0 + xs1[x], c = r1 + xs0[x], d = r1 + xs1[x];
                var wx = xw[x];
                for (var ch = 0; ch < 3; ch++)
                {
                    var top = src[a + ch] + (src[b + ch] - src[a + ch]) * wx;
                    var bot = src[c + ch] + (src[d + ch] - src[c + ch]) * wx;
                    dst[ch * plane + y * tensorW + x] = ((top + (bot - top) * wy) / 255f - mean[ch]) / std[ch];
                }
            }
        }
    }
}
