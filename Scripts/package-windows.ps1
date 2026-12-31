param(
    [string]$BuildDirectory = "win-out",
    [switch]$WithRust = $true,
    [switch]$MultiArch = $WithRust
)
$ErrorActionPreference = "Stop"
Set-Location "$PSScriptRoot/.."
$exe = (Resolve-Path "$BuildDirectory/Vekori.exe").Path
$version = [System.Reflection.AssemblyName]::GetAssemblyName($exe).Version.ToString(3)
if ($env:GITHUB_REF_TYPE -eq 'tag' -and $env:GITHUB_REF_NAME -ne "v$version") {
    throw "Windows assembly version does not match release tag"
}
New-Item -Path dist -ItemType Directory -Force | Out-Null
if ($MultiArch -and !$WithRust) { throw '-MultiArch requires Rust' }
$name = if ($MultiArch) { "Vekori-$version-Windows-portable.zip" }
        elseif ($WithRust) { "Vekori-$version-Windows-rust-x64.zip" }
        else { "Vekori-$version-Windows-native-portable.zip" }
$stage = Join-Path ([System.IO.Path]::GetTempPath()) ("orbitring-" + [guid]::NewGuid())
New-Item -Path $stage -ItemType Directory | Out-Null
try {
    Copy-Item $exe, "$exe.config", "$BuildDirectory/TinyPinyin.dll", "Windows/README.md", "Shared/Five.orbitring.json" $stage
    Copy-Item -LiteralPath "Windows/Examples" -Destination $stage -Recurse
    # --self-test resolves its two demo manifests relative to the working directory.
    New-Item -ItemType Directory -Path "$stage/Shared/Plugins" -Force | Out-Null
    Copy-Item Shared/Plugins/Desk.plugin.json, Shared/Plugins/Developer.plugin.json "$stage/Shared/Plugins/"
    if ($MultiArch) {
        $targets = [ordered]@{ x64 = 'x86_64'; x86 = 'i686'; arm64 = 'aarch64' }
        $machines = @{ x64 = 0x8664; x86 = 0x14c; arm64 = 0xaa64 }
        foreach ($arch in $targets.Keys) {
            $target = $targets[$arch] + '-pc-windows-msvc'
            cargo build --manifest-path Core/Cargo.toml --target-dir Core/target --release --locked -p orbit-ffi --target $target
            if ($LASTEXITCODE) { throw "Build failed for $target" }
            $dll = "Core/target/$target/release/orbit_ffi.dll"
            $bytes = [IO.File]::ReadAllBytes((Resolve-Path $dll).Path)
            $pe = [BitConverter]::ToInt32($bytes, 60)
            if ([BitConverter]::ToUInt32($bytes, $pe) -ne 0x4550 -or
                [BitConverter]::ToUInt16($bytes, $pe + 4) -ne $machines[$arch]) { throw "Wrong architecture for $dll" }
            $folder = New-Item -ItemType Directory -Force -Path "$stage/native/$arch"
            Copy-Item -LiteralPath $dll -Destination $folder.FullName
        }
    } elseif ($WithRust) {
        Copy-Item -LiteralPath "$BuildDirectory/orbit_ffi.dll" -Destination $stage
    }
    Copy-Item LICENSE "$stage/LICENSE.txt"
    # Verify what the staged executable runs. A DLL next to a C#-only EXE is
    # not sufficient, and an inherited environment override must not mask a failure.
    $oldEngine = $env:ORBITRING_ENGINE
    try {
        foreach ($mode in 'default','override') {
            $env:ORBITRING_ENGINE = if ($mode -eq 'override') { 'native' } else { $null }
            $expected = if ($WithRust -and $mode -eq 'default') { 'rust' } else { 'native' }
            $check = Start-Process -FilePath "$stage/Vekori.exe" -WorkingDirectory $stage -ArgumentList '--check-engine',$expected -PassThru
            if (!$check.WaitForExit(15000) -or $check.ExitCode -ne 0) {
                throw "Staged engine check failed ($mode, expected $expected)"
            }
            Write-Host "Staged engine verified ($mode, $expected)"
        }
    } finally {
        $env:ORBITRING_ENGINE = $oldEngine
    }
    Compress-Archive -Path "$stage/*" -DestinationPath "dist/$name" -Force
    $digest = (Get-FileHash -Algorithm SHA256 "dist/$name").Hash.ToLowerInvariant()
    [System.IO.File]::WriteAllText((Join-Path (Resolve-Path dist).Path "$name.sha256"), "$digest  $name" + [char]10, [Text.Encoding]::ASCII)
    Write-Host "$digest  $name"
} finally {
    Remove-Item -LiteralPath $stage -Recurse -Force
}
