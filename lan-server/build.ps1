$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
cmake -S (Join-Path $root 'windows-client') -B (Join-Path $root 'build/windows-native') -A Win32
if ($LASTEXITCODE -ne 0) { throw 'CMake configuration failed.' }
cmake --build (Join-Path $root 'build/windows-native') --config Release
if ($LASTEXITCODE -ne 0) { throw 'Native engine build failed.' }
$destination = Join-Path $root 'build/lan-server'
dotnet publish $PSScriptRoot -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o $destination
if ($LASTEXITCODE -ne 0) { throw 'Server build failed. Stop the running server before rebuilding.' }
Copy-Item -LiteralPath (Join-Path $root 'build/windows-native/Release/WartuneDesktop.exe') -Destination $destination -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'README.md') -Destination $destination -Force
Write-Output (Join-Path $destination 'WartuneServer.exe')
