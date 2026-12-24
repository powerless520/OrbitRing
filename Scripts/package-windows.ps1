param([string]$BuildDirectory = "win-out", [switch]$WithRust)
$ErrorActionPreference = "Stop"
Set-Location "$PSScriptRoot/.."
$exe = (Resolve-Path "$BuildDirectory/OrbitRing.exe").Path
$version = [System.Reflection.AssemblyName]::GetAssemblyName($exe).Version.ToString(3)
if ($env:GITHUB_REF_TYPE -eq 'tag' -and $env:GITHUB_REF_NAME -ne "v$version") {
    throw "Windows assembly version does not match release tag"
}
New-Item -Path dist -ItemType Directory -Force | Out-Null
$name = "OrbitRing-$version-Windows-portable.zip"
if ($WithRust) { $name = "OrbitRing-$version-Windows-rust-x64.zip" }
$stage = Join-Path ([System.IO.Path]::GetTempPath()) ("orbitring-" + [guid]::NewGuid())
New-Item -Path $stage -ItemType Directory | Out-Null
try {
    Copy-Item $exe, "$exe.config", "Windows/README.md", "Shared/Five.orbitring.json" $stage
    if ($WithRust) { Copy-Item -LiteralPath "$BuildDirectory/orbit_ffi.dll" -Destination $stage }
    Copy-Item LICENSE "$stage/LICENSE.txt"
    Compress-Archive -Path "$stage/*" -DestinationPath "dist/$name" -Force
    $digest = (Get-FileHash -Algorithm SHA256 "dist/$name").Hash.ToLowerInvariant()
    [System.IO.File]::WriteAllText((Join-Path (Resolve-Path dist).Path "$name.sha256"), "$digest  $name" + [char]10, [Text.Encoding]::ASCII)
    Write-Host "$digest  $name"
} finally {
    Remove-Item -LiteralPath $stage -Recurse -Force
}
