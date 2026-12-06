# 표·문단 검증용 그림 + 정답 생성 (PowerShell 7)
# 출력: qa/samples/layout/ table-grid.png·table-plain.png(정답 table.tsv), paragraph.png·paragraph-indent.png(정답 *.txt = 문단 합치기 켬, *.lines.txt = 끔)
param([string]$OutDir = (Join-Path $PSScriptRoot 'samples\layout'))
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
New-Item -ItemType Directory -Force $OutDir | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)
$fmt = [System.Drawing.StringFormat]::GenericTypographic

function New-Canvas([int]$w, [int]$h) {
    $bmp = New-Object System.Drawing.Bitmap $w, $h, ([System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::White)
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
    $bmp, $g
}
$font = New-Object System.Drawing.Font('Malgun Gothic', [single]18, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
if ($font.FontFamily.GetName(1033) -ne 'Malgun Gothic') { throw '맑은 고딕 없음' }

# ── 표 4행×3열 (한글 + 숫자, 띄어쓰기가 든 칸 포함). 숫자 열은 오른쪽 맞춤.
$table = @(
    @('품목', '수량', '가격'),
    @('사과 주스', '12', '3,500원'),
    @('우유', '3', '12,500원'),
    @('합계', '15', '16,000원')
)
$colX = 20, 180, 290; $colW = 160, 110, 150; $rowH = 40; $top = 16
foreach ($grid in $true, $false) {
    $bmp, $g = New-Canvas 480 ($top * 2 + $rowH * $table.Count)
    $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(120, 120, 120)), 1
    for ($r = 0; $r -lt $table.Count; $r++) {
        for ($c = 0; $c -lt 3; $c++) {
            $t = $table[$r][$c]
            $sz = $g.MeasureString($t, $font, [int]::MaxValue, $fmt)
            $x = if ($c -eq 0) { $colX[$c] + 12 } else { $colX[$c] + $colW[$c] - 12 - $sz.Width }
            $g.DrawString($t, $font, [System.Drawing.Brushes]::Black, [single]$x, [single]($top + $r * $rowH + ($rowH - $font.GetHeight($g)) / 2), $fmt)
            if ($grid) { $g.DrawRectangle($pen, $colX[$c], $top + $r * $rowH, $colW[$c], $rowH) }
        }
    }
    $name = if ($grid) { 'table-grid' } else { 'table-plain' }
    $bmp.Save((Join-Path $OutDir "$name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    "$name 480x$($top * 2 + $rowH * $table.Count)"
}
[System.IO.File]::WriteAllText((Join-Path $OutDir 'table.tsv'), (($table | ForEach-Object { $_ -join "`t" }) -join "`r`n"), $utf8)

# ── 문단: 여러 줄로 나뉜 문단 2개. Gap = 문단 사이를 띄움, Indent = 띄우지 않고 첫 줄 들여쓰기.
$paras = @(
    @('화면에서 고른 영역의 글자를 읽어서 클립보드에 넣는', '프로그램입니다. 줄이 바뀌어도 같은 문단이면 한 줄로', '이어서 붙여 넣을 수 있습니다.'),
    @('두 번째 문단은 여기서 시작합니다. 설정은 트레이 메뉴에서', '바꾸고 2026년 12월 6일 기준으로 표 복사와 문단 합치기를', '지원합니다.')
)
$lineH = 28
foreach ($mode in 'paragraph', 'paragraph-indent') {
    $bmp, $g = New-Canvas 560 (24 * 2 + $lineH * 6 + 22)
    $y = 24
    for ($p = 0; $p -lt $paras.Count; $p++) {
        for ($i = 0; $i -lt $paras[$p].Count; $i++) {
            $x = if ($mode -eq 'paragraph-indent' -and $i -eq 0) { 20 + 22 } else { 20 }
            $g.DrawString($paras[$p][$i], $font, [System.Drawing.Brushes]::Black, [single]$x, [single]$y, $fmt)
            $y += $lineH
        }
        if ($mode -eq 'paragraph') { $y += 22 }
    }
    $bmp.Save((Join-Path $OutDir "$mode.png"), [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    [System.IO.File]::WriteAllText((Join-Path $OutDir "$mode.txt"), (($paras | ForEach-Object { $_ -join ' ' }) -join "`r`n`r`n"), $utf8)
    [System.IO.File]::WriteAllText((Join-Path $OutDir "$mode.lines.txt"), (($paras | ForEach-Object { $_ -join "`r`n" }) -join "`r`n"), $utf8)
    "$mode 560x$(24 * 2 + $lineH * 6 + 22)"
}
"생성 → $OutDir"
