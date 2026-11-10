using System.Drawing;

namespace ScreenShart;

/// 화면 하단에 잠깐 떴다 사라지는 알림. 포커스를 빼앗지 않는다.
sealed class Hud : Form
{
    static Hud? _current;
    readonly System.Windows.Forms.Timer _timer = new() { Interval = 30 };
    int _ticks;

    public static void Show(string title, string? detail = null)
    {
        _current?.Close();
        _current = new Hud(title, detail);
        _current.Show();
    }

    Hud(string title, string? detail)
    {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        TopMost = true;
        BackColor = Color.FromArgb(32, 32, 32);
        Padding = new Padding(16, 12, 16, 12);

        var panel = new FlowLayoutPanel
        {
            FlowDirection = FlowDirection.TopDown, AutoSize = true, Dock = DockStyle.Fill,
            WrapContents = false, BackColor = Color.Transparent,
        };
        panel.Controls.Add(new Label
        {
            Text = title, AutoSize = true, ForeColor = Color.White,
            Font = new Font("Malgun Gothic", 11, FontStyle.Bold),
        });
        if (!string.IsNullOrWhiteSpace(detail))
        {
            var d = detail.Replace("\r\n", " ").Replace('\n', ' ');
            if (d.Length > 120) d = d[..120] + "…";
            panel.Controls.Add(new Label
            {
                Text = d, AutoSize = true, MaximumSize = new Size(380, 60),
                ForeColor = Color.FromArgb(200, 200, 200), Font = new Font("Malgun Gothic", 9),
            });
        }
        Controls.Add(panel);
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;

        _timer.Tick += (_, _) =>
        {
            _ticks++;
            if (_ticks > 60) Opacity -= 0.1; // 약 1.8초 뒤부터 사라짐
            if (Opacity <= 0.05) Close();
        };
    }

    protected override bool ShowWithoutActivation => true;

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.ExStyle |= 0x08000000 | 0x00000080 | 0x00000020; // NOACTIVATE | TOOLWINDOW | TRANSPARENT
            return cp;
        }
    }

    protected override void OnShown(EventArgs e)
    {
        base.OnShown(e);
        var area = Screen.FromPoint(Cursor.Position).WorkingArea;
        Location = new Point(area.X + (area.Width - Width) / 2, area.Bottom - Height - 80);
        _timer.Start();
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        _timer.Dispose();
        if (_current == this) _current = null;
        base.OnFormClosed(e);
    }
}
