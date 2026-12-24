param([Parameter(Mandatory=$true)][string]$Baseline, [int]$Pairs=5)
$ErrorActionPreference = "Stop"
Set-Location "$PSScriptRoot/.."
$root = (Get-Location).Path
$base = (Resolve-Path $Baseline).Path
$work = Join-Path $root '.build/compare-windows'
New-Item -ItemType Directory -Force -Path $work | Out-Null
foreach ($build in 'base','new') {
    $src = if ($build -eq 'base') { $base } else { $root }
    dotnet build Benchmarks/Win.csproj -t:Rebuild -c Release -p:OrbitSource="$src" -o "$work/$build"
    if ($LASTEXITCODE) { throw "Build failed ($build)" }
}
Copy-Item 'win-out/orbit_core.dll' "$work/new/" -Force
$results = @()
for ($i=0; $i -lt $Pairs; ++$i) {
    $order = if ($i % 2 -eq 0) { 'base','new' } else { 'new','base' }
    foreach ($build in $order) {
        $line = & "$work/$build/Win.exe"
        if ($LASTEXITCODE -or -not ($line -match 'trace=64 digest=166605165 checksum=1152260336')) {
            throw "Windows replay failed ($build) $line"
        }
        Write-Host "$build $line"
        $results += "$build $line"
    }
}
$results | Set-Content windows-benchmark.txt -Encoding ascii
