$ErrorActionPreference = 'Stop'
$oldEngine = $env:ORBITRING_ENGINE
$oldExpected = $env:ORBITRING_EXPECT_ENGINE
Push-Location (Join-Path $PSScriptRoot '..')
try {
    $env:ORBITRING_ENGINE = 'rust'
    $env:ORBITRING_EXPECT_ENGINE = 'rust'
    dotnet run --project Windows/Tests/Tests.csproj -c Release -p:OrbitRust=true
    if ($LASTEXITCODE) { throw 'Rust comparison failed' }
    dotnet build Windows/OrbitRing.csproj -c Release -p:OrbitRust=true -o .build/windows-rust
    if ($LASTEXITCODE) { throw 'WPF build failed' }
    & ./Scripts/package-windows.ps1 -BuildDirectory .build/windows-rust -WithRust
    $version = [System.Reflection.AssemblyName]::GetAssemblyName((Resolve-Path '.build/windows-rust/OrbitRing.exe').Path).Version.ToString(3)
    $zip = "dist/OrbitRing-$version-Windows-rust-x64.zip"
    $stage = (New-Item -ItemType Directory -Path ".build/check-$([guid]::NewGuid())").FullName
    Expand-Archive -LiteralPath $zip -DestinationPath $stage
    foreach ($mode in 'rust','native','missing','incompatible') {
        $work = Join-Path $stage $mode
        New-Item -ItemType Directory -Path "$work/Shared/Plugins" -Force | Out-Null
        Copy-Item Shared/Plugins/*.json "$work/Shared/Plugins/"
        if ($mode -eq 'missing') {
            Rename-Item -LiteralPath "$stage/orbit_ffi.dll" -NewName 'disabled.dll'
        }
        if ($mode -eq 'incompatible') {
            '#[no_mangle] pub extern "C" fn orbit_abi_version() -> u32 { 999 }' |
                rustc --edition 2021 --crate-name incompatible --crate-type cdylib - -o "$stage/orbit_ffi.dll"
            if ($LASTEXITCODE) { throw 'Incompatible library build failed' }
        }
        $env:ORBITRING_ENGINE = if ($mode -eq 'native') { 'native' } else { $null }
        $env:ORBITRING_EXPECT_ENGINE = if ($mode -eq 'rust') { 'rust' } else { 'native' }
        $test = Start-Process -FilePath "$stage/OrbitRing.exe" -WorkingDirectory $work -ArgumentList '--self-test' -WindowStyle Hidden -PassThru
        if (!$test.WaitForExit(45000) -or $test.ExitCode -ne 0 -or (Test-Path "$work/smoke-error.txt") -or !(Test-Path "$work/windows-preview.png")) {
            throw "Packaged self-test failed ($mode) in $work"
        }
        Write-Host "Packaged self-test passed ($mode)"
    }
} finally {
    $env:ORBITRING_ENGINE = $oldEngine
    $env:ORBITRING_EXPECT_ENGINE = $oldExpected
    Pop-Location
}
