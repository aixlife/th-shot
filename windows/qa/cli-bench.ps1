# 엔진별 CLI 결과 모으기 (PowerShell 7). 정확도는 맥에서 qa/ocr-accuracy.py 로 계산한다.
# 예: pwsh qa/cli-bench.ps1 -Exe dist\th-shot.exe -OutDir out [-BaseExe old\th-shot.exe]
#  out\<엔진>\<그림>.txt + .stats(ms·load), -BaseExe 를 주면 기본 엔진 출력이 예전 빌드와 바이트까지 같은지 본다.
param(
    [Parameter(Mandatory)][string]$Exe,
    [Parameter(Mandatory)][string]$OutDir,
    [string]$BaseExe,
    [string[]]$Engines = @('windows', 'ppocr', 'ppocr-winbox'),
    [string[]]$SampleDirs = @((Join-Path $PSScriptRoot 'samples'), (Join-Path $PSScriptRoot 'samples\web'), (Join-Path $PSScriptRoot 'samples\layout'), $PSScriptRoot)
)
$ErrorActionPreference = 'Stop'
$Exe = (Resolve-Path $Exe).ProviderPath
$pngs = foreach ($d in $SampleDirs) { if (Test-Path $d) { Get-ChildItem $d -Filter *.png -File | Where-Object Name -ne 'qr.png' } }
function Run([string]$exe, [string[]]$a) {
    $q = ($a | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $p = Start-Process -FilePath $exe -ArgumentList $q -Wait -PassThru -WindowStyle Hidden
    [pscustomobject]@{ Exit = $p.ExitCode; WallMs = $sw.ElapsedMilliseconds }
}
$rows = @()
foreach ($e in $Engines) {
    $dir = Join-Path $OutDir $e; New-Item -ItemType Directory -Force $dir | Out-Null
    foreach ($png in $pngs) {
        $out = Join-Path $dir "$($png.BaseName).txt"; $st = Join-Path $dir "$($png.BaseName).stats"
        $r = Run $Exe @('--ocr', $png.FullName, $out, '--engine', $e, '--stats', $st)
        $stats = if (Test-Path $st) { Get-Content $st -Raw } else { '' }
        $rows += [pscustomobject]@{ engine = $e; file = $png.BaseName; exit = $r.Exit; wallMs = $r.WallMs; stats = $stats }
    }
}
$rows | Export-Csv (Join-Path $OutDir 'bench.csv') -NoTypeInformation -Encoding utf8NoBOM
$rows | Format-Table -AutoSize | Out-String -Width 220

if ($BaseExe) {
    # 회귀: 옵션 없는 기본 실행(줄바꿈 유지 / --flow)이 예전 빌드와 같은가
    $BaseExe = (Resolve-Path $BaseExe).ProviderPath
    $same = 0; $diff = @()
    foreach ($png in $pngs) {
        foreach ($flow in $false, $true) {
            $tag = "$($png.BaseName)$(if ($flow) { '.flow' })"
            $a = Join-Path $OutDir "reg-base\$tag.txt"; $b = Join-Path $OutDir "reg-new\$tag.txt"
            New-Item -ItemType Directory -Force (Split-Path $a), (Split-Path $b) | Out-Null
            $extra = @(if ($flow) { '--flow' })
            Run $BaseExe (@('--ocr', $png.FullName, $a) + $extra) | Out-Null
            Run $Exe (@('--ocr', $png.FullName, $b) + $extra) | Out-Null
            if ((Get-FileHash $a).Hash -eq (Get-FileHash $b).Hash -and (Get-Item $a).Length -gt 0) { $same++ } else { $diff += $tag }
        }
    }
    "REGRESSION same=$same diff=$($diff.Count) $($diff -join ',')"
}
