param([ValidateRange(1,100)][int]$Rounds = 8)
$ErrorActionPreference = 'Stop'
$oldEngine = $env:ORBITRING_ENGINE
$oldStep = $env:ORBITRING_STEP
Push-Location "$PSScriptRoot/../.."
try {
    dotnet build Windows/Benchmarks/Baseline.csproj -c Release -p:OrbitRust=true -o .build/benchmarks
    if ($LASTEXITCODE) { throw 'Trace build failed' }
    $rows = @('round,engine,p50_ns,p95_ns,digest,checksum')
    for ($i = 1; $i -le $Rounds; $i++) {
        $order = if ($i % 2) { 'value','ref' } else { 'ref','value' }
        foreach ($mode in $order) {
            $env:ORBITRING_ENGINE = 'rust'
            $env:ORBITRING_STEP = $mode
            $line = & ./.build/benchmarks/Baseline.exe --trace
            if ($LASTEXITCODE -or !$line.StartsWith("$mode,")) { throw "Trace failed ($mode)" }
            $rows += "$i,$line"
        }
    }
    $rows | Set-Content -Encoding ascii .build/benchmarks/trace-windows.csv
    $rows
} finally {
    $env:ORBITRING_ENGINE = $oldEngine
    $env:ORBITRING_STEP = $oldStep
    Pop-Location
}
