# 전처리 조합별 OCR 정확도 벤치 (PowerShell 7)
# 예: pwsh qa/ocr-bench.ps1 -Exe dist\ScreenShart.exe -Pre 'scale=3,gray,pad=16'
#     pwsh qa/ocr-bench.ps1 -Exe dist\ScreenShart.exe -Pre '' -DryRun
param(
    [string]$Exe = (Join-Path $PSScriptRoot '..\dist\ScreenShart.exe'),
    [AllowEmptyString()][string]$Pre = '',
    [string[]]$SampleDirs = @((Join-Path $PSScriptRoot 'samples'), (Join-Path $PSScriptRoot 'samples\web')),
    [string]$OutDir,
    [string]$Lang,
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'

$safe = if ($Pre) { $Pre -replace '[^A-Za-z0-9.\-]', '_' } else { 'none' }
if (-not $OutDir) { $OutDir = Join-Path $PSScriptRoot "evidence\ocr\$safe" }
$acc = Join-Path $PSScriptRoot 'ocr-accuracy.py'

if (-not $DryRun) {
    if (-not (Test-Path $Exe)) { throw "exe 없음: $Exe" }
    $Exe = (Resolve-Path $Exe).ProviderPath
    New-Item -ItemType Directory -Force $OutDir | Out-Null
}
$OutDir = [System.IO.Path]::GetFullPath($OutDir)
if ($DryRun) { $Exe = [System.IO.Path]::GetFullPath($Exe) }

# 정답 .txt 가 있는 png 만
$samples = foreach ($d in $SampleDirs) {
    if (-not (Test-Path $d)) { Write-Warning "폴더 없음(건너뜀): $d"; continue }
    Get-ChildItem -Path $d -Filter *.png -File | Where-Object { Test-Path ([System.IO.Path]::ChangeExtension($_.FullName, '.txt')) }
}
if (-not $samples) { throw '대상 샘플 없음' }

function Quote([string]$s) { '"' + $s.Replace('"', '\"') + '"' }

$prevEnc = [Console]::OutputEncoding
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$rows = @()
try {
    foreach ($png in $samples) {
        $gt = [System.IO.Path]::ChangeExtension($png.FullName, '.txt')
        $tag = (Split-Path -Leaf $png.DirectoryName) + '_' + $png.BaseName
        $out = Join-Path $OutDir "$tag.out.txt"
        $argList = @('--ocr', (Quote $png.FullName), (Quote $out))
        if ($Pre) { $argList += @('--pre', (Quote $Pre)) }
        if ($Lang) { $argList += @('--lang', $Lang) }
        $argStr = $argList -join ' '
        if ($DryRun) { "& $(Quote $Exe) $argStr"; continue }

        if (Test-Path $out) { Remove-Item $out }
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $p = Start-Process -FilePath $Exe -ArgumentList $argStr -Wait -PassThru -WindowStyle Hidden
        $sw.Stop()
        $r = [pscustomobject]@{ file = $tag; acc_nospace = 0.0; acc_spaced = 0.0; ms = $sw.ElapsedMilliseconds; exit = $p.ExitCode; errors = '' }
        if ($p.ExitCode -ne 0 -or -not (Test-Path $out)) {
            $r.errors = "실패(exit $($p.ExitCode)$(if (-not (Test-Path $out)) { ', 출력 없음' }))"
        } else {
            $j = (& python -I $acc $gt $out --json) | ConvertFrom-Json
            if ($LASTEXITCODE -ne 0) { throw "ocr-accuracy.py 실패: $tag" }
            $r.acc_nospace = [double]$j.acc_nospace; $r.acc_spaced = [double]$j.acc_spaced
            $e = ($j.errors -join ', ')
            $r.errors = if ($e.Length -gt 60) { $e.Substring(0, 60) } else { $e }
        }
        $rows += $r
    }
} finally { [Console]::OutputEncoding = $prevEnc }

if ($DryRun) { "DryRun: $(@($samples).Count)개 샘플, 결과 폴더 $OutDir"; return }

$rows | Format-Table file, @{ n = '공백제외%'; e = { $_.acc_nospace } }, @{ n = '공백포함%'; e = { $_.acc_spaced } }, ms, exit, @{ n = '오류요약'; e = { $_.errors } } -AutoSize | Out-String -Width 200
$mean = ($rows | Measure-Object acc_nospace -Average).Average
$meanS = ($rows | Measure-Object acc_spaced -Average).Average
$meanMs = ($rows | Measure-Object ms -Average).Average
"평균: 공백제외 {0:N1}%  공백포함 {1:N1}%  {2:N0}ms  (pre='{3}', {4}개)" -f $mean, $meanS, $meanMs, $Pre, $rows.Count
$rows | Export-Csv -Path (Join-Path $OutDir 'summary.csv') -NoTypeInformation -Encoding utf8NoBOM
'MEAN={0:F1}' -f $mean
