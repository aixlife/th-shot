using System.Drawing;
using System.Net;
using System.Text;

namespace ScreenShart;

/// 글 조각 하나: 윈도우 OCR의 단어, 또는 PP-OCR 검출 상자.
sealed record TextSeg(RectangleF Box, string Text);

/// 글줄 하나와 그 자리.
sealed record TextLine(RectangleF Box, string Text);

sealed record TableResult(string Tsv, string Html, int Rows, int Cols);

/// 글자 위치만 보고 줄·문단·표를 짠다 (화면 좌표, 수평 글줄 기준).
static class Layout
{
    /// 세로로 겹치는 조각끼리 같은 줄로 묶는다. 줄은 위→아래, 줄 안은 왼→오른.
    public static List<List<TextSeg>> Rows(IEnumerable<TextSeg> segs)
    {
        var rows = new List<(float Top, float Bottom, List<TextSeg> Items)>();
        foreach (var s in segs.OrderBy(s => s.Box.Top + s.Box.Height / 2))
        {
            var best = -1;
            var bestOverlap = 0f;
            for (var i = Math.Max(0, rows.Count - 4); i < rows.Count; i++)
            {
                var overlap = Math.Min(rows[i].Bottom, s.Box.Bottom) - Math.Max(rows[i].Top, s.Box.Top);
                var ratio = overlap / Math.Max(1f, Math.Min(rows[i].Bottom - rows[i].Top, s.Box.Height));
                if (ratio >= 0.5f && ratio > bestOverlap) { best = i; bestOverlap = ratio; }
            }
            if (best < 0) { rows.Add((s.Box.Top, s.Box.Bottom, [s])); continue; }
            var r = rows[best];
            r.Items.Add(s);
            // 줄 범위는 구성원 평균으로 — 키 큰 조각 하나가 위아래 줄을 잇지 않게
            rows[best] = (r.Items.Average(i => i.Box.Top), r.Items.Average(i => i.Box.Bottom), r.Items);
        }
        return rows.OrderBy(r => r.Top).Select(r => r.Items.OrderBy(i => i.Box.Left).ToList()).ToList();
    }

    /// 조각을 줄로 묶어 글줄로 만든다 (PP-OCR 검출 상자용).
    public static List<TextLine> Lines(IEnumerable<TextSeg> segs, string joiner = " ") =>
        Rows(segs).Select(r => new TextLine(Union(r.Select(s => s.Box)), string.Join(joiner, r.Select(s => s.Text)))).ToList();

    static RectangleF Union(IEnumerable<RectangleF> boxes)
    {
        var u = RectangleF.Empty;
        foreach (var b in boxes) u = u.IsEmpty ? b : RectangleF.Union(u, b);
        return u;
    }

    static float Median(IEnumerable<float> values)
    {
        var v = values.OrderBy(x => x).ToList();
        return v.Count == 0 ? 0 : v[v.Count / 2];
    }

    // ── 표

    /// 줄(세로 겹침) × 칸(모든 줄에 걸쳐 비어 있는 세로 틈)으로 표를 만든다.
    /// 칸 사이는 탭, 줄 사이는 줄바꿈. HTML은 엑셀이 칸에 맞춰 붙이도록 table 조각으로 만든다.
    public static TableResult Table(IReadOnlyList<TextSeg> segs, string joiner = " ")
    {
        var rows = Rows(segs.Where(s => !string.IsNullOrWhiteSpace(s.Text)));
        if (rows.Count == 0) return new TableResult("", "", 0, 0);
        var h = Median(rows.Select(r => Median(r.Select(s => s.Box.Height))));
        // 낱말 사이 띄어쓰기(글자 높이의 약 0.3배)보다 넓어야 칸 경계로 본다. 줄이 적으면 우연히 맞을 수 있어 더 넓게.
        var minGap = h * (rows.Count >= 3 ? 0.55f : 0.8f);

        // 모든 조각의 가로 구간을 합쳐서, 틈이 좁은 구간끼리 붙인 것이 칸
        var cols = new List<(float Left, float Right)>();
        foreach (var s in rows.SelectMany(r => r).OrderBy(s => s.Box.Left))
        {
            if (cols.Count > 0 && s.Box.Left - cols[^1].Right < minGap)
                cols[^1] = (cols[^1].Left, Math.Max(cols[^1].Right, s.Box.Right));
            else cols.Add((s.Box.Left, s.Box.Right));
        }

        var grid = new List<string[]>();
        foreach (var row in rows)
        {
            var cells = new List<string>[cols.Count];
            foreach (var s in row)
            {
                var cx = s.Box.Left + s.Box.Width / 2;
                var c = cols.FindIndex(col => cx >= col.Left && cx <= col.Right);
                if (c < 0) c = cols.FindLastIndex(col => cx >= col.Left);
                (cells[Math.Max(0, c)] ??= []).Add(s.Text.Trim());
            }
            grid.Add(cells.Select(c => c == null ? "" : string.Join(joiner, c)).ToArray());
        }

        var tsv = string.Join("\r\n", grid.Select(r => string.Join("\t", r.Select(c => c.Replace('\t', ' ')))));
        var html = new StringBuilder("<table>");
        foreach (var r in grid)
        {
            html.Append("<tr>");
            foreach (var c in r) html.Append("<td>").Append(WebUtility.HtmlEncode(c)).Append("</td>");
            html.Append("</tr>");
        }
        html.Append("</table>");
        return new TableResult(tsv, html.ToString(), grid.Count, cols.Count);
    }

    /// 클립보드 "HTML Format"(CF_HTML) 바이트. 머리말의 위치 값은 UTF-8 바이트 기준이다.
    public static byte[] CfHtml(string fragment)
    {
        const string head = "Version:0.9\r\nStartHTML:{0:D10}\r\nEndHTML:{1:D10}\r\nStartFragment:{2:D10}\r\nEndFragment:{3:D10}\r\n";
        const string pre = "<html><head><meta charset=\"utf-8\"></head><body><!--StartFragment-->";
        const string post = "<!--EndFragment--></body></html>";
        var startHtml = string.Format(head, 0, 0, 0, 0).Length; // 머리말은 ASCII라 글자 수 = 바이트 수
        var startFragment = startHtml + Encoding.UTF8.GetByteCount(pre);
        var endFragment = startFragment + Encoding.UTF8.GetByteCount(fragment);
        var endHtml = endFragment + Encoding.UTF8.GetByteCount(post);
        return Encoding.UTF8.GetBytes(string.Format(head, startHtml, endHtml, startFragment, endFragment) + pre + fragment + post);
    }

    // ── 문단

    /// 같은 문단의 줄은 띄어 써서 잇고, 문단 사이에는 빈 줄을 둔다.
    /// 문단이 바뀌는 곳: 줄 간격이 벌어진 곳, 들여쓴 줄, 폭을 다 채우지 못하고 끝난 줄 다음, 같은 높이·위쪽으로 넘어간 줄(다단).
    public static string Paragraphs(IReadOnlyList<TextLine> lines)
    {
        if (lines.Count == 0) return "";
        var h = Median(lines.Select(l => l.Box.Height));
        var gaps = new List<float>();
        for (var i = 1; i < lines.Count; i++)
        {
            var g = lines[i].Box.Top - lines[i - 1].Box.Bottom;
            if (g > -h * 0.5f) gaps.Add(Math.Max(0, g));
        }
        // 보통 줄 간격의 1.6배를 넘으면 문단 간격. 줄 높이의 0.75~1.4배 사이로 제한한다.
        var gapLimit = gaps.Count >= 2 ? Math.Clamp(gaps.Min() * 1.6f, h * 0.75f, h * 1.4f) : h;
        var fullWidth = lines.Max(l => l.Box.Right) - lines.Min(l => l.Box.Left);

        var paragraphs = new List<List<string>> { new() { lines[0].Text } };
        for (var i = 1; i < lines.Count; i++)
        {
            RectangleF prev = lines[i - 1].Box, cur = lines[i].Box;
            var gap = cur.Top - prev.Bottom;
            var newParagraph = gap <= -h * 0.5f                 // 같은 높이거나 위로 올라감
                               || gap > gapLimit                // 간격이 벌어짐
                               || cur.Left - prev.Left > h * 0.8f // 들여쓰기
                               || prev.Width < fullWidth * 0.6f;  // 앞줄이 짧게 끝남
            if (newParagraph) paragraphs.Add([]);
            paragraphs[^1].Add(lines[i].Text);
        }
        return string.Join("\r\n\r\n", paragraphs.Select(JoinFlowing));
    }

    /// 줄바꿈 없이 이을 때 띄어 쓰고, 하이픈으로 끊긴 영단어는 붙인다.
    public static string JoinFlowing(List<string> lines)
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
}
