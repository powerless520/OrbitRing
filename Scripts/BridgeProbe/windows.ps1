$ErrorActionPreference = 'Stop'
$output = (New-Item -ItemType Directory -Force -Path "$PSScriptRoot/../../.build/probe/windows-x64").FullName
rustc --edition 2021 --crate-type cdylib -O --target x86_64-pc-windows-msvc "$PSScriptRoot/probe.rs" -o "$output/orbit_probe.dll"
if ($LASTEXITCODE) { throw 'Rust DLL build failed' }
& "$env:WINDIR/Microsoft.NET/Framework64/v4.0.30319/csc.exe" /nologo /platform:x64 "/out:$output\Probe.exe" "$PSScriptRoot\Probe.cs"
if ($LASTEXITCODE) { throw 'Probe compilation failed' }
& "$output/Probe.exe"
if ($LASTEXITCODE) { throw 'Unexpected ABI result' }
