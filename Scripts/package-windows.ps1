param([string]$BuildDirectory = "win-out")
$ErrorActionPreference = "Stop"
Set-Location "$PSScriptRoot/.."
$exe = (Resolve-Path "$BuildDirectory/OrbitRing.exe").Path
$version = [System.Reflection.AssemblyName]::GetAssemblyName($exe).Version.ToString(3)
if ($env:GITHUB_REF_TYPE -eq 'tag' -and $env:GITHUB_REF_NAME -ne "v$version") {
    throw "Windows assembly version does not match release tag"
}
New-Item -Path dist -ItemType Directory -Force | Out-Null
$name = "OrbitRing-$version-Windows-portable.zip"
$stage = Join-Path ([System.IO.Path]::GetTempPath()) ("orbitring-" + [guid]::NewGuid())
New-Item -Path $stage -ItemType Directory | Out-Null
try {
    # Keep one AnyCPU WPF executable and load the native library matching the actual process.
    $targets = [ordered]@{ x64 = 'x86_64-pc-windows-msvc'; x86 = 'i686-pc-windows-msvc'; arm64 = 'aarch64-pc-windows-msvc' }
    foreach ($arch in $targets.Keys) {
        $target = $targets[$arch]
        cargo build --release --locked --offline --manifest-path Core/Cargo.toml --target-dir Core/target --target $target
        if ($LASTEXITCODE) { throw "Cannot build Rust target $target" }
        $folder = New-Item -ItemType Directory -Force -Path "$stage/native/$arch"
        Copy-Item "Core/target/$target/release/orbit_core.dll" $folder.FullName
    }
    Copy-Item $exe, "$exe.config", "Windows/README.md", "Shared/Five.orbitring.json" $stage
    Copy-Item LICENSE "$stage/LICENSE.txt"
    Compress-Archive -Path "$stage/*" -DestinationPath "dist/$name" -Force
    $digest = (Get-FileHash -Algorithm SHA256 "dist/$name").Hash.ToLowerInvariant()
    [System.IO.File]::WriteAllText((Join-Path (Resolve-Path dist).Path "$name.sha256"), "$digest  $name" + [char]10, [Text.Encoding]::ASCII)
    Write-Host "$digest  $name"
} finally {
    Remove-Item -LiteralPath $stage -Recurse -Force
}
