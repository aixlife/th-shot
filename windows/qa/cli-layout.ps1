# 표·문단 CLI 검증 (PowerShell 7). 먼저 make-layout-samples.ps1 로 그림과 정답을 만든다.
# 예: pwsh qa/cli-layout.ps1 -Exe dist\th-shot.exe -OutDir out\lay
#  표: --table 결과가 table.tsv 와 바이트까지 같은가. 문단: --paragraph 결과가 <이름>.txt, 옵션 없는 결과가 <이름>.lines.txt 와 같은가.
param(
    [Parameter(Mandatory)][string]$Exe,
    [Parameter(Mandatory)][string]$OutDir,
    [string]$Engines = 'auto,windows,ppocr',   # auto = 앱 기본 (표는 한국어·영어면 PP-OCR, 글자는 윈도우 OCR)
    [string]$Samples = (Join-Path $PSScriptRoot 'samples\layout')
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$Exe = (Resolve-Path $Exe).ProviderPath
New-Item -ItemType Directory -Force $OutDir | Out-Null
$OutDir = (Resolve-Path $OutDir).ProviderPath
function Invoke-Exe([string]$a) { (Start-Process -FilePath $Exe -ArgumentList $a -Wait -PassThru -WindowStyle Hidden).ExitCode }
function Same($a, $b) { (Test-Path $a) -and (Get-FileHash $a).Hash -eq (Get-FileHash $b).Hash }
function Show($path) { if (Test-Path $path) { (Get-Content -Raw -Encoding UTF8 $path) -replace "`t", '<TAB>' } else { '<출력 없음>' } }
$fail = 0
foreach ($e in ($Engines -split ',')) {
    foreach ($t in 'table-grid', 'table-plain') {
        $o = "$OutDir\$t.$e"
        $x = Invoke-Exe "--table `"$Samples\$t.png`" `"$o.tsv`" --engine $e --html `"$o.html`" --cfhtml `"$o.cfhtml`" --stats `"$o.stats`""
        $ok = Same "$o.tsv" "$Samples\table.tsv"
        "{0} {1,-12} {2,-8} exit={3} {4}" -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $t, $e, $x, $(if (Test-Path "$o.stats") { Get-Content "$o.stats" })
        if (-not $ok) { $fail++; Show "$o.tsv" }
    }
    foreach ($t in 'paragraph', 'paragraph-indent') {
        $o = "$OutDir\$t.$e"
        $x1 = Invoke-Exe "--ocr `"$Samples\$t.png`" `"$o.on.txt`" --engine $e --paragraph"
        $x2 = Invoke-Exe "--ocr `"$Samples\$t.png`" `"$o.off.txt`" --engine $e"
        $on = Same "$o.on.txt" "$Samples\$t.txt"; $off = Same "$o.off.txt" "$Samples\$t.lines.txt"
        "{0} {1,-16} {2,-8} 합치기 켬={3} 끔={4}" -f $(if ($on -and $off) { 'PASS' } else { 'FAIL' }), $t, $e, $on, $off
        if (-not $on) { $fail++; '--- 켬'; Show "$o.on.txt" }
        if (-not $off) { $fail++; '--- 끔'; Show "$o.off.txt" }
    }
}
"FAIL=$fail"
