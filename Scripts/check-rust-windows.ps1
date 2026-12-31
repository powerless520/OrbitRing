param([switch]$MultiArch = $true, [string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
$oldEngine = $env:ORBITRING_ENGINE
$oldExpected = $env:ORBITRING_EXPECT_ENGINE
$oldStep = $env:ORBITRING_STEP
$oldExpectedStep = $env:ORBITRING_EXPECT_STEP
Push-Location (Join-Path $PSScriptRoot '..')
try {
    $env:ORBITRING_STEP = 'ref'
    $env:ORBITRING_EXPECT_STEP = 'ref'
    $env:ORBITRING_ENGINE = $null
    $env:ORBITRING_EXPECT_ENGINE = 'rust'
    dotnet run --project Windows/Tests/Tests.csproj -c Release -p:OrbitRust=true
    if ($LASTEXITCODE) { throw 'Rust comparison failed' }
    if (!$BuildDirectory) {
        $BuildDirectory = '.build/windows-rust'
        dotnet build Windows/OrbitRing.csproj -c Release -o $BuildDirectory
        if ($LASTEXITCODE) { throw 'WPF build failed' }
    }
    if ($MultiArch) {
        & ./Scripts/package-windows.ps1 -BuildDirectory $BuildDirectory
    } else {
        & ./Scripts/package-windows.ps1 -BuildDirectory $BuildDirectory -MultiArch:$false
    }
    $version = [System.Reflection.AssemblyName]::GetAssemblyName((Resolve-Path "$BuildDirectory/Vekori.exe").Path).Version.ToString(3)
    $suffix = if ($MultiArch) { 'portable' } else { 'rust-x64' }
    $zip = "dist/Vekori-$version-Windows-$suffix.zip"
    $stage = (New-Item -ItemType Directory -Path ".build/check-$([guid]::NewGuid())").FullName
    Expand-Archive -LiteralPath $zip -DestinationPath $stage
    $library = "$stage/orbit_ffi.dll"
    $modes = 'rust','native','missing','incompatible'
    if ($MultiArch) {
        $arch = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString().ToLowerInvariant()
        $library = "$stage/native/$arch/orbit_ffi.dll"
        if ($arch -eq 'x64') {
            dotnet build Windows/OrbitRing.csproj -t:Rebuild -c Release -p:PlatformTarget=x86 -o .build/windows-x86
            if ($LASTEXITCODE) { throw 'WOW64 probe build failed' }
            Copy-Item .build/windows-x86/Vekori.exe "$stage/Probe32.exe"
            Copy-Item .build/windows-x86/Vekori.exe.config "$stage/Probe32.exe.config"
            $modes = @('wow64') + $modes + @('wrong-architecture')
        }
    }
    foreach ($mode in $modes) {
        $work = Join-Path $stage "checks/$mode"
        New-Item -ItemType Directory -Path "$work/Shared/Plugins" -Force | Out-Null
        Copy-Item Shared/Plugins/*.json "$work/Shared/Plugins/"
        if ($mode -eq 'missing') {
            Rename-Item -LiteralPath $library -NewName 'disabled.dll'
        }
        if ($mode -eq 'incompatible') {
            '#[no_mangle] pub extern "C" fn orbit_abi_version() -> u32 { 999 }' |
                rustc --edition 2021 --crate-name incompatible --crate-type cdylib - -o $library
            if ($LASTEXITCODE) { throw 'Incompatible library build failed' }
        }
        if ($mode -eq 'wrong-architecture') {
            Copy-Item "$stage/native/x86/orbit_ffi.dll" $library -Force
        }
        $env:ORBITRING_ENGINE = if ($mode -eq 'native') { 'native' } else { $null }
        $env:ORBITRING_EXPECT_ENGINE = if ($mode -in 'rust','wow64') { 'rust' } else { 'native' }
        $exe = if ($mode -eq 'wow64') { "$stage/Probe32.exe" } else { "$stage/Vekori.exe" }
        $test = Start-Process -FilePath $exe -WorkingDirectory $work -ArgumentList '--self-test' -WindowStyle Hidden -PassThru
        if (!$test.WaitForExit(45000) -or $test.ExitCode -ne 0 -or (Test-Path "$work/smoke-error.txt") -or !(Test-Path "$work/windows-preview.png")) {
            throw "Packaged self-test failed ($mode) in $work"
        }
        Write-Host "Packaged self-test passed ($mode)"
    }
} finally {
    $env:ORBITRING_STEP = $oldStep
    $env:ORBITRING_EXPECT_STEP = $oldExpectedStep
    $env:ORBITRING_ENGINE = $oldEngine
    $env:ORBITRING_EXPECT_ENGINE = $oldExpected
    Pop-Location
}
