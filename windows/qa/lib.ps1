# 스샷 실기 QA 헬퍼 모음 (PowerShell 7). 사용: . "$PSScriptRoot\lib.ps1"; Initialize-Qa
# 실제 데스크톱(세션 1)의 마우스·키보드를 움직인다. 함수는 예외를 그대로 밖으로 던진다.


function Initialize-Qa {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes
    if ('QaNative.Win32' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace QaNative {
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X; public int Y; }
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

  public static class Win32 {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, int dx, int dy, uint data, IntPtr extra);
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, IntPtr extra);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT r);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  }

  // MSAA 로 메뉴 항목의 체크 상태 읽기 (관리형 UIA 클라이언트엔 LegacyIAccessiblePattern 이 없음)
  [ComImport, Guid("618736E0-3C3D-11CF-810C-00AA00389B71"), InterfaceType(ComInterfaceType.InterfaceIsDual)]
  public interface IAccessibleLite {
    [return: MarshalAs(UnmanagedType.IDispatch)] object get_accParent();
    int get_accChildCount();
    [return: MarshalAs(UnmanagedType.IDispatch)] object get_accChild(object varChild);
    [return: MarshalAs(UnmanagedType.BStr)] string get_accName(object varChild);
    [return: MarshalAs(UnmanagedType.BStr)] string get_accValue(object varChild);
    [return: MarshalAs(UnmanagedType.BStr)] string get_accDescription(object varChild);
    object get_accRole(object varChild);
    object get_accState(object varChild);
  }

  public static class Msaa {
    [DllImport("oleacc.dll")]
    static extern int AccessibleObjectFromPoint(POINT pt, [MarshalAs(UnmanagedType.Interface)] out IAccessibleLite acc, out object child);
    public static string NameAt(int x, int y) {
      IAccessibleLite acc; object child;
      Marshal.ThrowExceptionForHR(AccessibleObjectFromPoint(new POINT { X = x, Y = y }, out acc, out child));
      return acc.get_accName(child);
    }
    public static int StateAt(int x, int y) {
      IAccessibleLite acc; object child;
      int hr = AccessibleObjectFromPoint(new POINT { X = x, Y = y }, out acc, out child);
      Marshal.ThrowExceptionForHR(hr);
      return Convert.ToInt32(acc.get_accState(child));
    }
  }

  [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IMMDeviceEnumerator {
    [PreserveSig] int EnumAudioEndpoints(int dataFlow, int stateMask, out IntPtr devices);
    [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice device);
  }
  [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IMMDevice {
    [PreserveSig] int Activate(ref Guid iid, int clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object iface);
  }
  [ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IAudioMeterInformation {
    [PreserveSig] int GetPeakValue(out float peak);
  }
  [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumeratorCo { }

  public class PeakResult { public double Max; public double Avg; public int Samples; public int NonZero; }

  public static class Audio {
    // 기본 출력 장치(eRender=0, eMultimedia=1)의 피크 미터를 seconds 동안 intervalMs 간격으로 샘플링
    public static PeakResult Sample(double seconds, int intervalMs) {
      var en = (IMMDeviceEnumerator)new MMDeviceEnumeratorCo();
      IMMDevice dev;
      Marshal.ThrowExceptionForHR(en.GetDefaultAudioEndpoint(0, 1, out dev));
      Guid iid = typeof(IAudioMeterInformation).GUID;
      object o;
      Marshal.ThrowExceptionForHR(dev.Activate(ref iid, 23 /* CLSCTX_ALL */, IntPtr.Zero, out o));
      var meter = (IAudioMeterInformation)o;
      var r = new PeakResult();
      double sum = 0;
      var until = DateTime.UtcNow.AddSeconds(seconds);
      while (DateTime.UtcNow < until) {
        float p;
        Marshal.ThrowExceptionForHR(meter.GetPeakValue(out p));
        r.Samples++; sum += p;
        if (p > r.Max) r.Max = p;
        if (p > 0) r.NonZero++;
        System.Threading.Thread.Sleep(intervalMs);
      }
      r.Avg = r.Samples > 0 ? sum / r.Samples : 0;
      Marshal.ReleaseComObject(meter); Marshal.ReleaseComObject(dev); Marshal.ReleaseComObject(en);
      return r;
    }
  }
}
'@
    [QaNative.Win32]::SetProcessDPIAware() | Out-Null
}

# ---------------- 입력 ----------------

function Send-Hotkey {
    param([switch]$Ctrl, [switch]$Alt, [switch]$Shift, [Parameter(Mandatory)][string]$Key, [int]$DelayMs = 30)
    $vk = [byte]([int][System.Windows.Forms.Keys]$Key -band 0xFF)
    $mods = @()
    if ($Ctrl) { $mods += [byte]0x11 }
    if ($Alt) { $mods += [byte]0x12 }
    if ($Shift) { $mods += [byte]0x10 }
    foreach ($m in $mods) { [QaNative.Win32]::keybd_event($m, 0, 0, [IntPtr]::Zero); Start-Sleep -Milliseconds $DelayMs }
    [QaNative.Win32]::keybd_event($vk, 0, 0, [IntPtr]::Zero); Start-Sleep -Milliseconds $DelayMs
    [QaNative.Win32]::keybd_event($vk, 0, 2, [IntPtr]::Zero); Start-Sleep -Milliseconds $DelayMs
    [array]::Reverse($mods)
    foreach ($m in $mods) { [QaNative.Win32]::keybd_event($m, 0, 2, [IntPtr]::Zero); Start-Sleep -Milliseconds $DelayMs }
}

function Move-Mouse {
    param([Parameter(Mandatory)][int]$X, [Parameter(Mandatory)][int]$Y)
    [QaNative.Win32]::SetCursorPos($X, $Y) | Out-Null
}

# 실제 WM_MOUSEMOVE 가 가도록 mouse_event(ABSOLUTE|MOVE) 로 움직인다 (WinForms hover 용). 가상 화면 기준 0~65535.
function Move-MouseReal {
    param([Parameter(Mandatory)][int]$X, [Parameter(Mandatory)][int]$Y)
    $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $nx = [int](($X - $vs.X) * 65535 / ($vs.Width - 1)); $ny = [int](($Y - $vs.Y) * 65535 / ($vs.Height - 1))
    [QaNative.Win32]::mouse_event(0x8001, $nx, $ny, 0, [IntPtr]::Zero)
}

function Get-MousePosition {
    $p = New-Object QaNative.POINT
    [QaNative.Win32]::GetCursorPos([ref]$p) | Out-Null
    [pscustomobject]@{ X = $p.X; Y = $p.Y }
}

function Invoke-Click {
    param([Parameter(Mandatory)][int]$X, [Parameter(Mandatory)][int]$Y, [switch]$Right)
    $down, $up = if ($Right) { 8, 16 } else { 2, 4 }
    Move-Mouse $X $Y; Start-Sleep -Milliseconds 80
    [QaNative.Win32]::mouse_event($down, 0, 0, 0, [IntPtr]::Zero); Start-Sleep -Milliseconds 50
    [QaNative.Win32]::mouse_event($up, 0, 0, 0, [IntPtr]::Zero)
}

function Invoke-Drag {
    param([Parameter(Mandatory)][int[]]$From, [Parameter(Mandatory)][int[]]$To, [int]$Steps = 20, [int]$StepMs = 30)
    Move-Mouse $From[0] $From[1]; Start-Sleep -Milliseconds 150
    [QaNative.Win32]::mouse_event(2, 0, 0, 0, [IntPtr]::Zero)
    for ($i = 1; $i -le $Steps; $i++) {
        $x = $From[0] + [int](($To[0] - $From[0]) * $i / $Steps)
        $y = $From[1] + [int](($To[1] - $From[1]) * $i / $Steps)
        Move-Mouse $x $y; Start-Sleep -Milliseconds $StepMs
    }
    [QaNative.Win32]::mouse_event(4, 0, 0, 0, [IntPtr]::Zero)
}

# ---------------- 화면 ----------------

function Save-Screenshot {
    param([Parameter(Mandatory)][string]$Path, [int[]]$Rect)
    if ($Rect) { $r = New-Object System.Drawing.Rectangle $Rect[0], $Rect[1], $Rect[2], $Rect[3] }
    else { $r = [System.Windows.Forms.SystemInformation]::VirtualScreen }
    $dir = Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
    $bmp = New-Object System.Drawing.Bitmap $r.Width, $r.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($r.Location, [System.Drawing.Point]::Empty, $r.Size)
    $bmp.Save([System.IO.Path]::GetFullPath($Path), [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Get-Item $Path
}

# 별도 pwsh 프로세스에서 테두리 없는 TopMost 폼으로 이미지를 1:1 표시 (자체 메시지 루프)
function Start-ImageWindow {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][int]$X, [Parameter(Mandatory)][int]$Y, [int]$TimeoutSec = 10)
    $full = (Resolve-Path $Path).ProviderPath
    $lit = $full.Replace("'", "''")
    # 자식이 폼을 처음 그린 뒤 이 이벤트를 켠다
    $evName = 'Local\qa-imgwin-' + [guid]::NewGuid().ToString('N')
    $ev = New-Object System.Threading.EventWaitHandle($false, 'ManualReset', $evName)
    $child = @"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace QaChild -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);'
[QaChild.Dpi]::SetProcessDPIAware() | Out-Null
`$bytes = [System.IO.File]::ReadAllBytes('$lit')
`$img = [System.Drawing.Image]::FromStream((New-Object System.IO.MemoryStream(,`$bytes)))
`$f = New-Object System.Windows.Forms.Form
`$f.Text = 'QA image'; `$f.FormBorderStyle = 'None'; `$f.StartPosition = 'Manual'; `$f.TopMost = `$true; `$f.ShowInTaskbar = `$false
`$f.AutoScaleMode = 'None'
`$f.Location = New-Object System.Drawing.Point($X, $Y); `$f.ClientSize = `$img.Size
`$pb = New-Object System.Windows.Forms.PictureBox; `$pb.SizeMode = 'Normal'; `$pb.Image = `$img; `$pb.Dock = 'Fill'; `$f.Controls.Add(`$pb)
`$f.add_Shown({
    # 다른 TopMost 창(터미널 등)보다 위로 올린다. HWND_TOPMOST=-1, NOSIZE|NOMOVE|SHOWWINDOW
    [QaChild.Dpi]::SetWindowPos(`$f.Handle, [IntPtr]::new(-1), 0, 0, 0, 0, 0x0043) | Out-Null
    `$f.Refresh(); `$e = [System.Threading.EventWaitHandle]::OpenExisting('$evName'); [void]`$e.Set(); `$e.Dispose() })
[System.Windows.Forms.Application]::Run(`$f)
"@
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($child))
    $pwsh = (Get-Process -Id $PID).Path
    $p = Start-Process -FilePath $pwsh -ArgumentList '-NoLogo', '-NoProfile', '-NonInteractive', '-EncodedCommand', $enc -WindowStyle Hidden -PassThru
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $shown = $false
    while (-not $shown -and (Get-Date) -lt $deadline) {
        if ($p.HasExited) { $ev.Dispose(); throw "Start-ImageWindow: 자식 프로세스가 종료됨 (exit $($p.ExitCode))" }
        $shown = $ev.WaitOne(200)
    }
    $ev.Dispose()
    if (-not $shown) { $p.Kill(); throw "Start-ImageWindow: ${TimeoutSec}초 안에 창이 뜨지 않음" }
    Start-Sleep -Milliseconds 300   # 첫 페인트
    $p
}

function Stop-ImageWindow {
    param([Parameter(Mandatory)][System.Diagnostics.Process]$Process)
    if (-not $Process.HasExited) { $Process.Kill(); $Process.WaitForExit(5000) | Out-Null }
}

# ---------------- 클립보드·로그 ----------------

# 클립보드 텍스트가 NotEqual 과 달라지면 그 텍스트 반환. 시간 초과 시 $null.
function Wait-Clipboard {
    param([AllowEmptyString()][AllowNull()][string]$NotEqual, [double]$TimeoutSec = 10)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    do {
        $t = Get-Clipboard -Raw
        if ($null -ne $t -and $t -ne $NotEqual) { return $t }
        Start-Sleep -Milliseconds 200
    } while ((Get-Date) -lt $deadline)
    Write-Verbose "Wait-Clipboard: ${TimeoutSec}초 동안 변화 없음"
    $null
}

# 클립보드에 든 형식 이름들과 "HTML Format" 내용. 클립보드 API 는 STA 스레드가 필요해 pwsh -STA 를 따로 띄운다.
function Get-ClipboardFormats {
    $tmp = [System.IO.Path]::GetTempFileName()
    $code = "Add-Type -AssemblyName System.Windows.Forms; `$o = [System.Windows.Forms.Clipboard]::GetDataObject(); " +
            "`$r = @{ Formats = @(`$o.GetFormats(`$false)); Html = [string]`$o.GetData('HTML Format') }; " +
            "[System.IO.File]::WriteAllText('$tmp', (`$r | ConvertTo-Json), (New-Object System.Text.UTF8Encoding(`$false)))"
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($code))
    & (Get-Process -Id $PID).Path -NoLogo -NoProfile -NonInteractive -STA -EncodedCommand $enc | Out-Null
    $r = [System.IO.File]::ReadAllText($tmp, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    Remove-Item $tmp -ErrorAction SilentlyContinue
    [pscustomobject]@{ Formats = @($r.Formats); Html = $r.Html }
}

# %APPDATA%\th-shot\log.txt 에서 Since 이후 줄. -AsObject 면 Time/Message 객체.
function Get-AppLog {
    param([datetime]$Since = [datetime]::MinValue, [switch]$AsObject, [string]$Path = (Join-Path $env:APPDATA 'th-shot\log.txt'))
    $path = $Path
    if (-not (Test-Path $path)) { return @() }
    $fs = [System.IO.File]::Open($path, 'Open', 'Read', 'ReadWrite, Delete')
    $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
    $text = $sr.ReadToEnd(); $sr.Dispose()
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    foreach ($line in ($text -split "`r?`n")) {
        if (-not $line) { continue }
        $tab = $line.IndexOf("`t")
        if ($tab -lt 0) { continue }
        $t = [datetime]::MinValue
        if (-not [datetime]::TryParseExact($line.Substring(0, $tab), 'yyyy-MM-dd HH:mm:ss.fff', $inv, 'None', [ref]$t)) { continue }
        if ($t -lt $Since) { continue }
        if ($AsObject) { [pscustomobject]@{ Time = $t; Message = $line.Substring($tab + 1) } } else { $line }
    }
}

# ---------------- 트레이 UI Automation ----------------

function New-UiaCond([System.Windows.Automation.AutomationProperty]$Prop, $Value) {
    New-Object System.Windows.Automation.PropertyCondition($Prop, $Value)
}

function Get-Taskbar {
    $A = [System.Windows.Automation.AutomationElement]
    $tb = $A::RootElement.FindFirst('Children', (New-UiaCond $A::ClassNameProperty 'Shell_TrayWnd'))
    if (-not $tb) { throw '작업표시줄(Shell_TrayWnd)을 찾지 못함' }
    $tb
}

function Get-TrayOverflow {
    $A = [System.Windows.Automation.AutomationElement]
    foreach ($cls in @('TopLevelWindowForOverflowXamlIsland', 'NotifyIconOverflowWindow')) {
        $w = $A::RootElement.FindFirst('Children', (New-UiaCond $A::ClassNameProperty $cls))
        if ($w -and -not $w.Current.IsOffscreen -and $w.Current.BoundingRectangle.Width -gt 0) { return $w }
    }
    $null
}

function Get-UiaButtons($Element) {
    $A = [System.Windows.Automation.AutomationElement]
    @($Element.FindAll('Descendants', (New-UiaCond $A::ControlTypeProperty ([System.Windows.Automation.ControlType]::Button))))
}

function Get-TrayChevron {
    $btns = Get-UiaButtons (Get-Taskbar)
    $c = $btns | Where-Object { $_.Current.Name -match '숨겨진 아이콘|hidden icons' } | Select-Object -First 1
    if (-not $c) {
        $c = $btns | Where-Object { $_.Current.AutomationId -eq 'SystemTrayIcon' -and $_.Current.ClassName -eq 'SystemTray.NormalButton' } | Select-Object -First 1
    }
    $c
}

function Get-ElementCenter($Element) {
    $r = $Element.Current.BoundingRectangle
    [pscustomobject]@{ X = [int]($r.X + $r.Width / 2); Y = [int]($r.Y + $r.Height / 2) }
}

# 오버플로 플라이아웃을 연다. 원래 열려 있었으면 $false, 새로 열었으면 $true.
function Open-TrayOverflow {
    if (Get-TrayOverflow) { return $false }
    $chev = Get-TrayChevron
    if (-not $chev) { throw '"숨겨진 아이콘 표시" 버튼을 찾지 못함' }
    $ip = $null
    if ($chev.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$ip)) { $ip.Invoke() }
    else { $c = Get-ElementCenter $chev; Invoke-Click $c.X $c.Y }
    $deadline = (Get-Date).AddSeconds(3)
    while ((Get-Date) -lt $deadline) {
        if (Get-TrayOverflow) { Start-Sleep -Milliseconds 200; return $true }
        Start-Sleep -Milliseconds 200
    }
    throw '오버플로 플라이아웃이 3초 안에 열리지 않음'
}

function Close-TrayOverflow {
    if (-not (Get-TrayOverflow)) { return }
    $chev = Get-TrayChevron
    $ip = $null
    if ($chev -and $chev.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$ip)) { $ip.Invoke() }
    else { Send-Hotkey -Key Escape }
    $deadline = (Get-Date).AddSeconds(3)
    while ((Get-Date) -lt $deadline -and (Get-TrayOverflow)) { Start-Sleep -Milliseconds 200 }
}

function Get-NotifyButtons($Element) {
    Get-UiaButtons $Element | Where-Object { $_.Current.AutomationId -in 'NotifyItemIcon', 'SystemTrayIcon' -or $_.Current.ClassName -like 'SystemTray.*' }
}

# 보이는 트레이 버튼 + 오버플로 버튼 Name 목록 (오버플로는 잠깐 열었다가 원래대로 닫음)
function Get-TrayIconNames {
    foreach ($b in Get-NotifyButtons (Get-Taskbar)) { [pscustomobject]@{ Area = 'Taskbar'; Name = $b.Current.Name; AutomationId = $b.Current.AutomationId } }
    $opened = Open-TrayOverflow
    $ov = Get-TrayOverflow
    if ($ov) { foreach ($b in Get-UiaButtons $ov) { [pscustomobject]@{ Area = 'Overflow'; Name = $b.Current.Name; AutomationId = $b.Current.AutomationId } } }
    if ($opened) { Close-TrayOverflow }
}

# Name 에 해당 문자열이 포함된 트레이 아이콘 중심 좌표. 오버플로에 있으면 플라이아웃을 열어 둔 채 반환.
function Find-TrayIcon {
    [CmdletBinding()]
    param([string]$Name = '스샷')
    $match = { param($e) $e.Current.Name -and $e.Current.Name.Contains($Name) -and $e.Current.BoundingRectangle.Width -gt 0 }
    $hit = Get-NotifyButtons (Get-Taskbar) | Where-Object { & $match $_ } | Select-Object -First 1
    if ($hit) { $c = Get-ElementCenter $hit; return [pscustomobject]@{ X = $c.X; Y = $c.Y; Name = $hit.Current.Name; Overflow = $false } }
    $opened = Open-TrayOverflow
    $ov = Get-TrayOverflow
    $hit = if ($ov) { Get-UiaButtons $ov | Where-Object { & $match $_ } | Select-Object -First 1 }
    if ($hit) { $c = Get-ElementCenter $hit; return [pscustomobject]@{ X = $c.X; Y = $c.Y; Name = $hit.Current.Name; Overflow = $true } }
    $names = @(Get-NotifyButtons (Get-Taskbar)) + @(if ($ov) { Get-UiaButtons $ov }) | ForEach-Object { $_.Current.Name -replace '\s+', ' ' }
    Write-Verbose ("Find-TrayIcon: '$Name' 없음. 트레이 버튼: " + ($names -join ' | '))
    if ($opened) { Close-TrayOverflow }
    $null
}

# th-shot 프로세스가 띄운 최상위 메뉴(ContextMenuStrip / 서브메뉴 드롭다운) 목록
function Get-OpenMenus {
    $A = [System.Windows.Automation.AutomationElement]
    $pids = @(Get-Process -Name 'th-shot' -ErrorAction SilentlyContinue | ForEach-Object Id)
    $miCond = New-UiaCond $A::ControlTypeProperty ([System.Windows.Automation.ControlType]::MenuItem)
    foreach ($w in $A::RootElement.FindAll('Children', [System.Windows.Automation.Condition]::TrueCondition)) {
        $ct = $w.Current.ControlType
        if ($pids.Count -gt 0 -and $w.Current.ProcessId -notin $pids) { continue }
        if ($pids.Count -eq 0 -and $ct -ne [System.Windows.Automation.ControlType]::Menu) { continue }
        if ($ct -ne [System.Windows.Automation.ControlType]::Menu -and $ct -ne [System.Windows.Automation.ControlType]::Pane -and $ct -ne [System.Windows.Automation.ControlType]::Window) { continue }
        if ($w.Current.IsOffscreen) { continue }
        if ($w.FindFirst('Descendants', $miCond)) { $w }
    }
}

function Open-TrayMenu {
    param([string]$Name = '스샷')
    $icon = Find-TrayIcon -Name $Name
    if (-not $icon) { throw "트레이 아이콘 '$Name' 을 찾지 못함" }
    Invoke-Click $icon.X $icon.Y -Right
    $deadline = (Get-Date).AddSeconds(3)
    while ((Get-Date) -lt $deadline) {
        $m = Get-OpenMenus | Select-Object -First 1
        if ($m) { Start-Sleep -Milliseconds 150; return $m }
        Start-Sleep -Milliseconds 200
    }
    throw '트레이 컨텍스트 메뉴가 3초 안에 뜨지 않음'
}

function Get-TrayMenuItems {
    param([System.Windows.Automation.AutomationElement]$Menu)
    if (-not $Menu) { $Menu = Get-OpenMenus | Select-Object -First 1 }
    if (-not $Menu) { throw '열린 트레이 메뉴가 없음' }
    $A = [System.Windows.Automation.AutomationElement]
    $items = $Menu.FindAll('Descendants', (New-UiaCond $A::ControlTypeProperty ([System.Windows.Automation.ControlType]::MenuItem)))
    foreach ($it in $items) {
        $r = $it.Current.BoundingRectangle
        $checked = $null
        $tp = $null
        if ($it.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern, [ref]$tp)) {
            $checked = $tp.Current.ToggleState -eq [System.Windows.Automation.ToggleState]::On
        } elseif ($r.Width -gt 0) {
            $c = Get-ElementCenter $it
            $checked = ([QaNative.Msaa]::StateAt($c.X, $c.Y) -band 0x10) -ne 0
        }
        [pscustomobject]@{
            Name = $it.Current.Name; Enabled = $it.Current.IsEnabled; Checked = $checked
            BoundingRectangle = $r; Element = $it
        }
    }
}

function Find-MenuItemByPrefix($Menu, [string]$Prefix) {
    Get-TrayMenuItems -Menu $Menu | Where-Object { $_.Name -and ($_.Name.StartsWith($Prefix, [StringComparison]::OrdinalIgnoreCase) -or $_.Name -like "$Prefix*") } | Select-Object -First 1
}

# -Path '이어붙이기 클립보드' 또는 -Path '인식 언어','한국어'
function Invoke-TrayMenuItem {
    param([Parameter(Mandatory)][string[]]$Path, [string]$Name = '스샷')
    $menu = Open-TrayMenu -Name $Name
    for ($i = 0; $i -lt $Path.Count; $i++) {
        $item = Find-MenuItemByPrefix $menu $Path[$i]
        if (-not $item) {
            $have = (Get-TrayMenuItems -Menu $menu | ForEach-Object Name) -join ' | '
            Close-TrayMenu
            throw "메뉴 항목 '$($Path[$i])' 없음. 있는 항목: $have"
        }
        $c = Get-ElementCenter $item.Element
        if ($i -eq $Path.Count - 1) { Invoke-Click $c.X $c.Y; return $item }
        # 서브메뉴: 합성 마우스 이동(hover)이나 클릭으로는 안 열리고(클릭은 메뉴가 닫힘), 키보드 ↓×(순번+1) → 로 연다.
        # 열린 드롭다운은 UIA 트리에 안 잡히므로 마지막 항목은 ↓×n + Enter 로 고른다 (n 은 Path 다음 요소가 숫자면 그 순번, 아니면 0 = 첫 항목).
        $names = @(Get-TrayMenuItems -Menu $menu | ForEach-Object Name)
        $idx = [array]::IndexOf($names, $item.Name)
        for ($k = 0; $k -le $idx; $k++) { Send-Hotkey -Key Down; Start-Sleep -Milliseconds 60 }
        Send-Hotkey -Key Right; Start-Sleep -Milliseconds 500
        $leaf = $Path[$i + 1]
        $n = 0; if ($leaf -match '^\d+$') { $n = [int]$leaf }
        for ($k = 0; $k -lt $n; $k++) { Send-Hotkey -Key Down; Start-Sleep -Milliseconds 60 }
        Send-Hotkey -Key Enter
        return [pscustomobject]@{ Name = $item.Name; Sub = $leaf; Index = $n }
    }
}

function Close-TrayMenu {
    for ($i = 0; $i -lt 3; $i++) {
        Send-Hotkey -Key Escape
        Start-Sleep -Milliseconds 200
        if (-not (Get-OpenMenus)) { break }
    }
    Close-TrayOverflow
}

# ---------------- 오디오 ----------------

# 기본 재생 장치 피크 미터 샘플링. Max/Avg 는 0~1.
function Get-AudioPeak {
    param([double]$Seconds = 3, [int]$IntervalMs = 50)
    $r = [QaNative.Audio]::Sample($Seconds, $IntervalMs)
    [pscustomobject]@{ Max = [math]::Round($r.Max, 4); Avg = [math]::Round($r.Avg, 4); Samples = $r.Samples; NonZero = $r.NonZero }
}
