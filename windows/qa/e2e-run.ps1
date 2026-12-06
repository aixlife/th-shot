# 스샷 실기 검증 시나리오 (PowerShell 7, 앱이 떠 있는 상태에서 실행)
# 사용: pwsh qa/e2e-run.ps1 -Scenario basic|last|cancel|qr|speak|linebreak|additive|language|login|timing|table|paragraph|ppocr|ppocr-fallback
#  table·paragraph 는 먼저 qa/make-layout-samples.ps1 로 그림을 만든다. ppocr-fallback 은 앱을 환경 변수 SCREENSHART_PPOCR_FAIL=1 로 띄운 뒤 실행한다.
# 증거는 qa/evidence/<scenario>/ 아래에 남는다.
param([Parameter(Mandatory)][string]$Scenario, [int]$Repeat = 1)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'lib.ps1')
Initialize-Qa
$root = Split-Path $PSScriptRoot
$ev = Join-Path $PSScriptRoot "evidence\$Scenario"
New-Item -ItemType Directory -Force $ev | Out-Null
$textPng = Join-Path $PSScriptRoot 'text.png'   # 1800×520
$qrPng = Join-Path $PSScriptRoot 'qr.png'
$imgX = 300; $imgY = 300

function Note($m) { "$((Get-Date).ToString('HH:mm:ss.fff')) $m"; "$((Get-Date).ToString('HH:mm:ss.fff')) $m" | Out-File (Join-Path $ev 'run.txt') -Append -Encoding UTF8 }
function SaveClip($name) { $c = Get-Clipboard -Raw; $c | Out-File (Join-Path $ev $name) -Encoding UTF8; $c }
function DumpLog($since) { Get-AppLog -Since $since | Tee-Object -FilePath (Join-Path $ev 'app-log.txt') -Append }
function DragOver($img, [int]$Margin = 5) {
    # 이미지 창 바깥 5px 여유를 두고 드래그 (Margin 이 음수면 그만큼 안쪽)
    $sz = [System.Drawing.Image]::FromFile($img).Size
    Invoke-Drag -From ($imgX - $Margin), ($imgY - $Margin) -To ($imgX + $sz.Width + $Margin), ($imgY + $sz.Height + $Margin)
}
$layout = Join-Path $PSScriptRoot 'samples\layout'
function ReadText($path) { [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8) }
# 화면 아래 가운데(알림이 뜨는 자리)만 찍는다
function SaveHud($name) {
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    Save-Screenshot -Path (Join-Path $ev $name) -Rect ([int]($wa.X + $wa.Width / 2 - 350)), ($wa.Bottom - 260), 700, 240 | Out-Null
}
# 그림을 띄우고 단축키 → 안쪽으로 드래그 → 클립보드 글자. 실패하면 $null.
function CaptureImage($img, [scriptblock]$Hotkey, $tag) {
    $w = Start-ImageWindow -Path $img -X $imgX -Y $imgY
    try {
        Set-Clipboard -Value 'BEFORE'
        & $Hotkey; Start-Sleep -Milliseconds 1200
        DragOver $img -Margin -3
        $clip = Wait-Clipboard -NotEqual 'BEFORE' -TimeoutSec 20
        Start-Sleep -Milliseconds 400
        SaveHud "$tag-hud.png"
        if ($null -ne $clip) { [System.IO.File]::WriteAllText((Join-Path $ev "$tag-clipboard.txt"), $clip, (New-Object System.Text.UTF8Encoding($false))) }
        $clip
    } finally { Stop-ImageWindow -Process $w }
}
function Check($what, $got, $want) {
    $ok = $null -ne $got -and $got.TrimEnd("`r", "`n") -ceq $want
    Note "$(if ($ok) { 'PASS' } else { 'FAIL' }) $what"
    if (-not $ok) { Note "  받은 값: $(($got ?? '<없음>') -replace '\r?\n', ' / ' -replace "`t", '<TAB>')" }
}
# 트레이 메뉴가 가끔 한 번에 안 열려서 3번까지 다시 해 본다
function Retry([scriptblock]$Do) {
    for ($i = 1; ; $i++) {
        try { return & $Do } catch { if ($i -ge 3) { throw }; Note "트레이 메뉴 다시 시도($i): $_"; Close-TrayMenu; Start-Sleep 2 }
    }
}
function MenuChecked($prefix) { Retry { $i = Get-TrayMenuItems -Menu (Open-TrayMenu) | Where-Object Name -like "$prefix*"; Close-TrayMenu; $i.Checked } }
function ToggleMenu($name) { Retry { Invoke-TrayMenuItem -Path $name | Out-Null }; Start-Sleep -Milliseconds 2500 }

$t0 = Get-Date
Note "scenario=$Scenario 시작"

switch ($Scenario) {
    'basic' {
        # Ctrl+Shift+2 → 드래그 → 클립보드
        $w = Start-ImageWindow -Path $textPng -X $imgX -Y $imgY
        try {
            Set-Clipboard -Value 'BEFORE'
            Send-Hotkey -Ctrl -Shift -Key D2; Note '단축키 전송'
            Start-Sleep -Milliseconds 1200
            Save-Screenshot -Path (Join-Path $ev 'overlay.png')
            DragOver $textPng; Note '드래그 완료'
            $clip = Wait-Clipboard -NotEqual 'BEFORE' -TimeoutSec 15
            Start-Sleep -Milliseconds 300
            Save-Screenshot -Path (Join-Path $ev 'after.png')
            Note "클립보드: $(($clip ?? '<없음>') -replace '\r?\n',' / ')"
            $clip | Out-File (Join-Path $ev 'clipboard.txt') -Encoding UTF8
        } finally { Stop-ImageWindow -Process $w }
        DumpLog $t0
    }
    'timing' {
        # 단축키 → 선택 화면 표시 시간만 반복 측정 (Esc 로 취소)
        for ($i = 1; $i -le $Repeat; $i++) {
            Send-Hotkey -Ctrl -Shift -Key D2
            Start-Sleep -Milliseconds 1500
            Send-Hotkey -Key Escape
            Start-Sleep -Milliseconds 700
        }
        DumpLog $t0 | Where-Object { $_ -match '선택화면 표시|단축키 수신|취소' }
    }
    'last' {
        # Ctrl+Alt+Shift+2 : 마지막 영역(basic 에서 선택한 곳) 재캡처
        $w = Start-ImageWindow -Path $textPng -X $imgX -Y $imgY
        try {
            Set-Clipboard -Value 'BEFORE'
            Save-Screenshot -Path (Join-Path $ev 'before.png')
            Send-Hotkey -Ctrl -Alt -Shift -Key D2; Note '단축키 전송'
            $clip = Wait-Clipboard -NotEqual 'BEFORE' -TimeoutSec 15
            Start-Sleep -Milliseconds 300
            Save-Screenshot -Path (Join-Path $ev 'after.png')
            Note "클립보드: $(($clip ?? '<없음>') -replace '\r?\n',' / ')"
            $clip | Out-File (Join-Path $ev 'clipboard.txt') -Encoding UTF8
        } finally { Stop-ImageWindow -Process $w }
        DumpLog $t0
    }
    'cancel' {
        # Esc 취소, 우클릭 취소 → 클립보드 그대로, 이후 정상 캡처
        $w = Start-ImageWindow -Path $textPng -X $imgX -Y $imgY
        try {
            Set-Clipboard -Value 'BEFORE'
            Send-Hotkey -Ctrl -Shift -Key D2; Start-Sleep -Milliseconds 1200
            Save-Screenshot -Path (Join-Path $ev 'esc-overlay.png')
            Send-Hotkey -Key Escape; Start-Sleep -Milliseconds 800
            Save-Screenshot -Path (Join-Path $ev 'esc-after.png')
            Note "Esc 후 클립보드: $(Get-Clipboard -Raw)"

            Send-Hotkey -Ctrl -Shift -Key D2; Start-Sleep -Milliseconds 1200
            Invoke-Click -X 1200 -Y 700 -Right; Start-Sleep -Milliseconds 800
            Save-Screenshot -Path (Join-Path $ev 'rclick-after.png')
            Note "우클릭 후 클립보드: $(Get-Clipboard -Raw)"

            Send-Hotkey -Ctrl -Shift -Key D2; Start-Sleep -Milliseconds 1200
            DragOver $textPng
            $clip = Wait-Clipboard -NotEqual 'BEFORE' -TimeoutSec 15
            Note "다음 캡처 클립보드: $(($clip ?? '<없음>') -replace '\r?\n',' / ')"
            $clip | Out-File (Join-Path $ev 'clipboard.txt') -Encoding UTF8
        } finally { Stop-ImageWindow -Process $w }
        DumpLog $t0
    }
    'qr' {
        $w = Start-ImageWindow -Path $qrPng -X $imgX -Y $imgY
        try {
            Set-Clipboard -Value 'BEFORE'
            Send-Hotkey -Ctrl -Alt -Shift -Key B; Note '단축키 전송'
            Start-Sleep -Milliseconds 1200
            Save-Screenshot -Path (Join-Path $ev 'overlay.png')
            DragOver $qrPng
            $clip = Wait-Clipboard -NotEqual 'BEFORE' -TimeoutSec 15
            Start-Sleep -Milliseconds 300
            Save-Screenshot -Path (Join-Path $ev 'after.png')
            Note "클립보드: $(($clip ?? '<없음>') -replace '\r?\n',' / ')"
            $clip | Out-File (Join-Path $ev 'clipboard.txt') -Encoding UTF8
        } finally { Stop-ImageWindow -Process $w }
        DumpLog $t0
    }
    'speak' {
        $w = Start-ImageWindow -Path $textPng -X $imgX -Y $imgY
        try {
            Set-Clipboard -Value 'BEFORE'
            $quiet = Get-AudioPeak -Seconds 1.5
            Note "조용할 때 peak max=$($quiet.Max)"
            Send-Hotkey -Ctrl -Alt -Shift -Key S; Note '단축키 전송'
            Start-Sleep -Milliseconds 1200
            DragOver $textPng
            $clip = Wait-Clipboard -NotEqual 'BEFORE' -TimeoutSec 15
            Note "클립보드: $(($clip ?? '<없음>') -replace '\r?\n',' / ')"
            $peak = Get-AudioPeak -Seconds 6
            Note "읽는 동안 peak max=$($peak.Max) avg=$($peak.Avg) samples=$($peak.Samples) nonzero=$($peak.NonZero)"
            $peak | ConvertTo-Json -Compress | Out-File (Join-Path $ev 'audio-peak.json') -Encoding UTF8
            $clip | Out-File (Join-Path $ev 'clipboard.txt') -Encoding UTF8
        } finally { Stop-ImageWindow -Process $w }
        Start-Sleep 8   # 읽기 끝날 때까지
        DumpLog $t0
    }
    'linebreak' {
        # 줄바꿈 유지 끔 → 캡처 → 줄바꿈 없음 → 다시 켬
        $before = Get-TrayMenuItems -Menu (Open-TrayMenu) | Where-Object Name -like '줄바꿈*'; Close-TrayMenu
        Note "줄바꿈 유지 처음 상태 Checked=$($before.Checked)"
        Invoke-TrayMenuItem -Path '줄바꿈 유지'; Start-Sleep 1
        Save-Screenshot -Path (Join-Path $ev 'toggle-off-hud.png')
        $w = Start-ImageWindow -Path $textPng -X $imgX -Y $imgY
        try {
            Set-Clipboard -Value 'BEFORE'
            Send-Hotkey -Ctrl -Shift -Key D2; Start-Sleep -Milliseconds 1200
            DragOver $textPng
            $clip = Wait-Clipboard -NotEqual 'BEFORE' -TimeoutSec 15
            Note "줄바꿈 끔 클립보드: $(($clip ?? '<없음>') -replace '\r?\n',' / ')  줄바꿈 포함=$($clip -match "`n")"
            $clip | Out-File (Join-Path $ev 'clipboard-flow.txt') -Encoding UTF8
        } finally { Stop-ImageWindow -Process $w }
        Invoke-TrayMenuItem -Path '줄바꿈 유지'; Start-Sleep 1
        $after = Get-TrayMenuItems -Menu (Open-TrayMenu) | Where-Object Name -like '줄바꿈*'; Close-TrayMenu
        Note "줄바꿈 유지 복원 상태 Checked=$($after.Checked)"
        DumpLog $t0
    }
    'additive' {
        # 이어붙이기 켬 → 두 번 캡처 → 이어붙음 → 클립보드 비우기 → 끔
        Invoke-TrayMenuItem -Path '이어붙이기 클립보드'; Start-Sleep 1
        $items = Get-TrayMenuItems -Menu (Open-TrayMenu); Close-TrayMenu
        Note "이어붙이기 Checked=$(($items | Where-Object Name -like '이어붙이기*').Checked), 비우기 항목 있음=$([bool]($items | Where-Object Name -like '*클립보드 비우기*'))"
        $w = Start-ImageWindow -Path $textPng -X $imgX -Y $imgY
        try {
            Set-Clipboard -Value 'BEFORE'
            Send-Hotkey -Ctrl -Shift -Key D2; Start-Sleep -Milliseconds 1200
            DragOver $textPng
            $c1 = Wait-Clipboard -NotEqual 'BEFORE' -TimeoutSec 15
            Note "1회: $(($c1 ?? '<없음>') -replace '\r?\n',' / ')"
            Start-Sleep 2
            Send-Hotkey -Ctrl -Shift -Key D2; Start-Sleep -Milliseconds 1200
            DragOver $textPng
            $c2 = Wait-Clipboard -NotEqual $c1 -TimeoutSec 15
            Note "2회: $(($c2 ?? '<없음>') -replace '\r?\n',' / ')"
            $c2 | Out-File (Join-Path $ev 'clipboard-2nd.txt') -Encoding UTF8
            Note "2회 길이 $($c2.Length) = 1회 $($c1.Length) ×2 + 2 ? $($c2.Length -eq $c1.Length*2+2)"
        } finally { Stop-ImageWindow -Process $w }
        Start-Sleep 2
        Invoke-TrayMenuItem -Path '*클립보드 비우기'; Start-Sleep 1
        Save-Screenshot -Path (Join-Path $ev 'clear-hud.png')
        $c3 = Get-Clipboard -Raw
        Note "비운 뒤 클립보드: '$c3' (ContainsText=$([System.Windows.Forms.Clipboard]::ContainsText()))"
        Invoke-TrayMenuItem -Path '이어붙이기 클립보드'; Start-Sleep 1
        $items = Get-TrayMenuItems -Menu (Open-TrayMenu); Close-TrayMenu
        Note "복원: 이어붙이기 Checked=$(($items | Where-Object Name -like '이어붙이기*').Checked), 비우기 항목 있음=$([bool]($items | Where-Object Name -like '*클립보드 비우기*'))"
        DumpLog $t0
    }
    'language' {
        # 서브메뉴는 키보드로 연다 (↓×8 → ). 드롭다운은 UIA 에 안 잡혀 화면 캡처로 확인.
        $menu = Open-TrayMenu
        $names = @(Get-TrayMenuItems -Menu $menu | ForEach-Object Name)
        $idx = [array]::IndexOf($names, '인식 언어'); Note "인식 언어 메뉴 순번=$idx"
        for ($k = 0; $k -le $idx; $k++) { Send-Hotkey -Key Down; Start-Sleep -Milliseconds 60 }
        Send-Hotkey -Key Right; Start-Sleep -Milliseconds 800
        Save-Screenshot -Path (Join-Path $ev 'submenu.png') -Rect 1700, 1000, 860, 300
        Close-TrayMenu; Start-Sleep -Milliseconds 300; Send-Hotkey -Key Escape; Start-Sleep -Milliseconds 500
        $before = (Get-Content "$env:APPDATA\th-shot\settings.json" | ConvertFrom-Json).Language
        Invoke-TrayMenuItem -Path '인식 언어', '0' | Out-Null; Start-Sleep 1
        Save-Screenshot -Path (Join-Path $ev 'select-ko-hud.png')
        Note "settings.json Language: '$before' → '$((Get-Content "$env:APPDATA\th-shot\settings.json" | ConvertFrom-Json).Language)'"
        DumpLog $t0
    }
    'login' {
        $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
        function RunVal { (Get-ItemProperty $key -ErrorAction SilentlyContinue).'th-shot' }
        Note "처음 Run 값: '$(RunVal)'"
        Invoke-TrayMenuItem -Path 'Windows 시작 시 실행'; Start-Sleep 1
        Save-Screenshot -Path (Join-Path $ev 'on-hud.png')
        Note "켠 뒤 Run 값: '$(RunVal)'"
        $items = Get-TrayMenuItems -Menu (Open-TrayMenu); Close-TrayMenu
        Note "메뉴 Checked=$(($items | Where-Object Name -like 'Windows 시작*').Checked)"
        Invoke-TrayMenuItem -Path 'Windows 시작 시 실행'; Start-Sleep 1
        Note "끈 뒤 Run 값: '$(RunVal)'"
        $items = Get-TrayMenuItems -Menu (Open-TrayMenu); Close-TrayMenu
        Note "메뉴 Checked=$(($items | Where-Object Name -like 'Windows 시작*').Checked)"
        reg query 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' | Out-File (Join-Path $ev 'run-key-final.txt') -Encoding UTF8
        DumpLog $t0
    }
    'table' {
        # Ctrl+Alt+Shift+T → 드래그 → 클립보드에 탭 구분 글 + HTML Format
        foreach ($t in 'table-grid', 'table-plain') {
            $clip = CaptureImage (Join-Path $layout "$t.png") { Send-Hotkey -Ctrl -Alt -Shift -Key T } $t
            Check "$t 클립보드 글자 = table.tsv" $clip (ReadText (Join-Path $layout 'table.tsv'))
            $formats = Get-ClipboardFormats
            Note "$t 클립보드 형식: $($formats.Formats -join ', ')"
            $html = $formats.Html
            ($html ?? '') | Out-File (Join-Path $ev "$t-clipboard-html.txt") -Encoding UTF8
            $hasText = $formats.Formats -contains 'UnicodeText'; $hasHtml = $formats.Formats -contains 'HTML Format'
            $cells = $html -and $html.Contains('<td>사과 주스</td>') -and ([regex]::Matches($html, '<tr>').Count -eq 4) -and ([regex]::Matches($html, '<td>').Count -eq 12)
            Note "$(if ($hasText -and $hasHtml -and $cells) { 'PASS' } else { 'FAIL' }) $t 형식: UnicodeText=$hasText, HTML Format=$hasHtml, tr 4개·td 12개=$([bool]$cells)"
        }
        DumpLog $t0 | Where-Object { $_ -match '표 완료|클립보드|단축키 수신|고정밀' }
    }
    'paragraph' {
        # 문단 합치기 끔(기본) → 줄 그대로, 메뉴에서 켬 → 문단별 한 줄 + 빈 줄, 다시 끔
        Note "문단 합치기 처음 상태 Checked=$(MenuChecked '문단 합치기')"
        foreach ($t in 'paragraph', 'paragraph-indent') {
            $clip = CaptureImage (Join-Path $layout "$t.png") { Send-Hotkey -Ctrl -Shift -Key D2 } "$t-off"
            Check "$t 끔 = 줄 그대로" $clip (ReadText (Join-Path $layout "$t.lines.txt"))
        }
        ToggleMenu '문단 합치기'
        Note "켠 뒤 Checked=$(MenuChecked '문단 합치기'), settings MergeParagraphs=$((Get-Content "$env:APPDATA\th-shot\settings.json" | ConvertFrom-Json).MergeParagraphs)"
        try {
            foreach ($t in 'paragraph', 'paragraph-indent') {
                $clip = CaptureImage (Join-Path $layout "$t.png") { Send-Hotkey -Ctrl -Shift -Key D2 } "$t-on"
                Check "$t 켬 = 문단 합침" $clip (ReadText (Join-Path $layout "$t.txt"))
            }
        } finally {
            Start-Sleep -Milliseconds 2500
            ToggleMenu '문단 합치기'
            Note "복원 Checked=$(MenuChecked '문단 합치기'), settings MergeParagraphs=$((Get-Content "$env:APPDATA\th-shot\settings.json" | ConvertFrom-Json).MergeParagraphs)"
        }
        DumpLog $t0 | Where-Object { $_ -match 'OCR 완료|설정|단축키 수신' }
    }
    { $_ -in 'ppocr', 'ppocr-fallback' } {
        # 고정밀 모드를 메뉴에서 켜고 Ctrl+Shift+2 → 클립보드. text.png 첫 줄은 기본 엔진이 "스크린사트"로 읽는 문장이다.
        $want = "스크린샤트 글자 인식 테스트입니다`r`nThe quick brown fox jumps over`r`nthe lazy dog 2026-10-15"
        $clip = CaptureImage $textPng { Send-Hotkey -Ctrl -Shift -Key D2 } 'off'
        Note "고정밀 끔(기본 엔진): $(($clip ?? '<없음>') -replace '\r?\n', ' / ')"
        $base = $clip
        ToggleMenu '고정밀 모드'
        Note "켠 뒤 Checked=$(MenuChecked '고정밀 모드'), settings HighAccuracy=$((Get-Content "$env:APPDATA\th-shot\settings.json" | ConvertFrom-Json).HighAccuracy)"
        try {
            $clip = CaptureImage $textPng { Send-Hotkey -Ctrl -Shift -Key D2 } 'on'
            if ($Scenario -eq 'ppocr') { Check '고정밀 켬 = 정답 3줄' $clip $want }
            else { Check '모델 실패 시 기본 엔진 결과와 같음' $clip ($base ?? '').TrimEnd("`r", "`n") }
        } finally {
            Start-Sleep -Milliseconds 2500
            ToggleMenu '고정밀 모드'
            Note "복원 Checked=$(MenuChecked '고정밀 모드'), settings HighAccuracy=$((Get-Content "$env:APPDATA\th-shot\settings.json" | ConvertFrom-Json).HighAccuracy)"
        }
        $log = DumpLog $t0 | Where-Object { $_ -match 'OCR 완료|고정밀|설정|단축키 수신' }
        $log
        if ($Scenario -eq 'ppocr-fallback') { Note "$(if ($log -match '고정밀 모델 사용 실패') { 'PASS' } else { 'FAIL' }) 로그에 '고정밀 모델 사용 실패 → 기본 인식'" }
        else { Note "$(if ($log -match '엔진 ppocr') { 'PASS' } else { 'FAIL' }) 로그에 '엔진 ppocr'" }
    }
    default { throw "모르는 시나리오: $Scenario" }
}
Note "scenario=$Scenario 끝"
