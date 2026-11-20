$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path $PSScriptRoot -Parent
$buildDir = Join-Path $repoRoot 'build/windows-native'
cmake -S $PSScriptRoot -B $buildDir -A Win32
if ($LASTEXITCODE -ne 0) { throw 'CMake configuration failed.' }
cmake --build $buildDir --config Release
if ($LASTEXITCODE -ne 0) { throw 'Build failed.' }
$distDir = Join-Path $PSScriptRoot 'dist'
New-Item -ItemType Directory -Path $distDir -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $buildDir 'Release/WartuneDesktop.exe') -Destination $distDir -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'README.md') -Destination $distDir -Force
Write-Output (Join-Path $distDir 'WartuneDesktop.exe')
