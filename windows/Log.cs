using System.Diagnostics;

namespace ScreenShart;

/// %APPDATA%\ScreenShart\log.txt 에 시각과 함께 한 줄씩 남긴다. 실패해도 앱 동작엔 영향 없음.
static class Log
{
    const long MaxBytes = 2 * 1024 * 1024;
    static readonly object Gate = new();
    static readonly string Path = System.IO.Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "ScreenShart", "log.txt");

    // 단축키·트레이 클릭을 받은 순간 (Stopwatch 타임스탬프, 0이면 없음)
    static long _startAt;

    public static void Write(string message)
    {
        var line = $"{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff}\t{message}\r\n";
        lock (Gate)
        {
            try
            {
                Directory.CreateDirectory(System.IO.Path.GetDirectoryName(Path)!);
                var fi = new FileInfo(Path);
                if (fi.Exists && fi.Length > MaxBytes) File.WriteAllText(Path, line); // 너무 커지면 새로 시작
                else File.AppendAllText(Path, line);
            }
            catch { /* 로그 실패는 무시 */ }
        }
    }

    /// 선택 화면까지 걸린 시간을 재기 위한 시작점 기록.
    public static void MarkStart() => Interlocked.Exchange(ref _startAt, Stopwatch.GetTimestamp());

    /// 시작점을 꺼내고 지운다. 없거나 10초 넘게 지난 값이면 0.
    public static long TakeStart()
    {
        var t = Interlocked.Exchange(ref _startAt, 0);
        return t != 0 && Stopwatch.GetElapsedTime(t).TotalSeconds < 10 ? t : 0;
    }

    public static double Ms(long from, long to) => (to - from) * 1000.0 / Stopwatch.Frequency;
}
