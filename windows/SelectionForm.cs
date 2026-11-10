using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;

namespace ScreenShart;

/// 화면 전체를 멈춘 사진 위에서 영역을 드래그해 고른다. Esc나 우클릭은 취소.
sealed class SelectionForm : Form
{
    readonly Bitmap _shot;
    readonly Rectangle _virtual;
    Point _start;
    Rectangle _sel;
    bool _dragging;

    /// 선택한 영역(화면 전역 좌표). 취소하면 null.
    public Rectangle? Selected { get; private set; }

    // 표시 시간 측정용 Stopwatch 타임스탬프 (단축키 수신 → 생성자 → 화면캡처 → OnShown → 첫 그리기)
    readonly long _tStart, _tCtor, _tGrab;
    long _tShown;
    bool _painted;

    public SelectionForm()
    {
        _tStart = Log.TakeStart();
        _tCtor = Stopwatch.GetTimestamp();
        _virtual = SystemInformation.VirtualScreen;
        _shot = ScreenGrab.Region(_virtual);
        _tGrab = Stopwatch.GetTimestamp();
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        Bounds = _virtual;
        TopMost = true;
        ShowInTaskbar = false;
        Cursor = Cursors.Cross;
        DoubleBuffered = true;
        KeyPreview = true;
    }

    /// 선택 직후 미리 찍어둔 화면에서 잘라 돌려준다 (오버레이가 찍히지 않게).
    public Bitmap Crop(Rectangle globalRect)
    {
        var local = globalRect with { X = globalRect.X - _virtual.X, Y = globalRect.Y - _virtual.Y };
        return _shot.Clone(local, _shot.PixelFormat);
    }

    protected override void OnShown(EventArgs e)
    {
        if (_tShown == 0) _tShown = Stopwatch.GetTimestamp();
        base.OnShown(e);
        Activate();
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (e.KeyCode == Keys.Escape) { Log.Write("선택 취소(Esc)"); Close(); }
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        if (e.Button == MouseButtons.Right) { Log.Write("선택 취소(우클릭)"); Close(); return; }
        _start = e.Location;
        _dragging = true;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        if (!_dragging) return;
        _sel = Rectangle.FromLTRB(Math.Min(_start.X, e.X), Math.Min(_start.Y, e.Y),
                                  Math.Max(_start.X, e.X), Math.Max(_start.Y, e.Y));
        Invalidate();
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        if (!_dragging) return;
        _dragging = false;
        if (_sel.Width >= 4 && _sel.Height >= 4)
        {
            var r = _sel with { X = _sel.X + _virtual.X, Y = _sel.Y + _virtual.Y };
            Selected = r;
            Log.Write($"선택: {r.X},{r.Y} {r.Width}×{r.Height}");
        }
        else Log.Write("선택 취소(너무 작음)");
        Close();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var tPaint = Stopwatch.GetTimestamp();
        Draw(e.Graphics);
        if (_painted) return;
        _painted = true;
        var end = Stopwatch.GetTimestamp();
        var shown = _tShown != 0 ? _tShown : tPaint; // OnShown보다 먼저 그려지면 그리기 시작 시각을 기준으로
        var total = _tStart != 0 ? $"{Log.Ms(_tStart, end):F0}ms" : "-";
        Log.Write($"선택화면 표시: 단축키→표시 {total} (화면캡처 {Log.Ms(_tCtor, _tGrab):F0}ms, " +
                  $"폼생성·표시 {Log.Ms(_tGrab, shown):F0}ms, 첫그리기 {Log.Ms(shown, end):F0}ms)");
    }

    void Draw(Graphics g)
    {
        g.DrawImageUnscaled(_shot, 0, 0);
        using var dim = new SolidBrush(Color.FromArgb(110, 0, 0, 0));
        using var outside = new Region(ClientRectangle);
        if (_sel.Width > 0) outside.Exclude(_sel);
        g.FillRegion(dim, outside);
        if (_sel.Width > 0)
        {
            using var pen = new Pen(Color.FromArgb(0, 122, 255), 2) { DashStyle = DashStyle.Solid };
            g.DrawRectangle(pen, _sel);
        }
        else
        {
            using var font = new Font("Malgun Gothic", 13);
            var msg = "글자를 읽을 영역을 드래그하세요 (Esc 취소)";
            var size = g.MeasureString(msg, font);
            var screen = Screen.FromPoint(Cursor.Position).Bounds;
            var x = screen.X - _virtual.X + (screen.Width - size.Width) / 2;
            var y = screen.Y - _virtual.Y + 40;
            g.FillRectangle(Brushes.Black, x - 12, y - 8, size.Width + 24, size.Height + 16);
            g.DrawString(msg, font, Brushes.White, x, y);
        }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) _shot.Dispose();
        base.Dispose(disposing);
    }
}

static class ScreenGrab
{
    public static Bitmap Region(Rectangle r)
    {
        var bmp = new Bitmap(r.Width, r.Height, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
        using var g = Graphics.FromImage(bmp);
        g.CopyFromScreen(r.Location, Point.Empty, r.Size, CopyPixelOperation.SourceCopy);
        return bmp;
    }
}
