# 한글 OCR 정확도 측정용 샘플 이미지 + 정답 텍스트 생성 (PowerShell 7)
# 출력: qa/samples/<이름>.png, <이름>.txt (UTF-8 no BOM, CRLF), index.csv
param([string]$OutDir = (Join-Path $PSScriptRoot 'samples'))
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

# 받침(ㄱㄴㄷㄹㅁㅂㅅㅇㅈㅊㅋㅌㅍㅎ, ㄳㄵㄶㄺㄻㄼㅄ), 이중모음(ㅘㅙㅚㅝㅞㅟㅢㅒㅖ), ㅑㅕㅛㅠ, 숫자·영문 포함
$Lines = @(
    '스크린샤트는 화면의 글자를 공짜로 읽어 클립보드에 넣는다.'
    '샤트 v2.1은 꽃밭의 부엌, 낯선 숲, 젖은 옷, 넋과 값도 읽는다.'
    '왜 외워? 뭐든 곧 웨이터가 위에서 얘기하면 예약해 둬요.'
    '야간 열차 표와 우유는 12,500원, 젊은 날 많이 앉아 넓은 밤하늘을 봤다.'
)
$Text = $Lines -join "`r`n"

$Specs = @(
    @{ Name = 'malgun-12'; Font = 'Malgun Gothic'; Size = 12; Theme = 'light' }
    @{ Name = 'malgun-14'; Font = 'Malgun Gothic'; Size = 14; Theme = 'light' }
    @{ Name = 'malgun-16'; Font = 'Malgun Gothic'; Size = 16; Theme = 'light' }
    @{ Name = 'malgun-20'; Font = 'Malgun Gothic'; Size = 20; Theme = 'light' }
    @{ Name = 'malgun-24'; Font = 'Malgun Gothic'; Size = 24; Theme = 'light' }
    @{ Name = 'malgun-32'; Font = 'Malgun Gothic'; Size = 32; Theme = 'light' }
    @{ Name = 'gulim-16'; Font = 'Gulim'; Size = 16; Theme = 'light' }
    @{ Name = 'malgun-16-dark'; Font = 'Malgun Gothic'; Size = 16; Theme = 'dark' }
)

$Pad = 8
New-Item -ItemType Directory -Force $OutDir | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)
$rows = @()

foreach ($s in $Specs) {
    $font = New-Object System.Drawing.Font($s.Font, [single]$s.Size, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
    # GDI+ 는 없는 글꼴을 조용히 대체하므로 확인
    if ($font.FontFamily.GetName(1033) -ne $s.Font) { throw "글꼴 '$($s.Font)' 없음 (대체: $($font.Name))" }
    if ($s.Theme -eq 'dark') { $bg = [System.Drawing.Color]::FromArgb(32, 32, 32); $fg = [System.Drawing.Color]::FromArgb(230, 230, 230) }
    else { $bg = [System.Drawing.Color]::White; $fg = [System.Drawing.Color]::Black }

    $fmt = [System.Drawing.StringFormat]::GenericTypographic
    $probe = New-Object System.Drawing.Bitmap 1, 1
    $pg = [System.Drawing.Graphics]::FromImage($probe)
    $pg.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
    $lineH = [math]::Ceiling($font.GetHeight($pg))
    $maxW = 0
    foreach ($l in $Lines) { $maxW = [math]::Max($maxW, $pg.MeasureString($l, $font, [int]::MaxValue, $fmt).Width) }
    $pg.Dispose(); $probe.Dispose()

    $w = [int][math]::Ceiling($maxW) + $Pad * 2 + 2
    $h = [int]($lineH * $Lines.Count) + $Pad * 2
    $bmp = New-Object System.Drawing.Bitmap $w, $h, ([System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear($bg)   # ClearType 는 불투명 배경이 필요
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
    $brush = New-Object System.Drawing.SolidBrush $fg
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $g.DrawString($Lines[$i], $font, $brush, [single]$Pad, [single]($Pad + $i * $lineH), $fmt)
    }
    $png = Join-Path $OutDir "$($s.Name).png"
    $bmp.Save($png, [System.Drawing.Imaging.ImageFormat]::Png)
    $brush.Dispose(); $g.Dispose(); $bmp.Dispose(); $font.Dispose()

    [System.IO.File]::WriteAllText((Join-Path $OutDir "$($s.Name).txt"), $Text, $utf8)
    $rows += [pscustomobject]@{ file = "$($s.Name).png"; gt = "$($s.Name).txt"; font = $s.Font; sizePx = $s.Size; theme = $s.Theme }
    "{0,-16} {1}x{2}" -f $s.Name, $w, $h
}

$rows | Export-Csv -Path (Join-Path $OutDir 'index.csv') -NoTypeInformation -Encoding utf8NoBOM
"생성: $($rows.Count)장 → $OutDir"
