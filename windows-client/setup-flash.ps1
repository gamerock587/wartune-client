$ErrorActionPreference = 'Stop'
$runtimeDir = Join-Path $env:LOCALAPPDATA 'Invnty/WartuneRuntime/plugins'
$pluginName = 'NPSWF32_32_0_0_371.dll'
$pluginPath = Join-Path $runtimeDir $pluginName
$pluginHash = '7E368E6FF47D9875B678E609DB5F4190688512381717AA554686694F98D39C56'
if ((Test-Path -LiteralPath $pluginPath) -and (Get-FileHash -LiteralPath $pluginPath -Algorithm SHA256).Hash -eq $pluginHash) {
    Write-Output "Verified Flash 32 is ready: $pluginPath"
    exit 0
}

# Archive of the original Adobe download, also catalogued by ReactOS rapps-db.
# The installer and extracted DLL are pinned and Authenticode-verified.
$sourceUrl = 'https://web.archive.org/web/20200524055912if_/https://fpdownload.macromedia.com/pub/flashplayer/pdc/32.0.0.371/install_flash_player.exe'
$stageDir = Join-Path $env:TEMP ('WartuneFlash-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
$installer = Join-Path $stageDir 'flash32-installer.exe'
Invoke-WebRequest -Uri $sourceUrl -OutFile $installer
if ((Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash -ne '136E8244C5098B1C6C24748D81B4FD35355DBA0CB68942FBEB31092F823AFAA1') {
    throw 'Unexpected installer hash. Nothing was installed.'
}
function Assert-AdobeSignature([string] $filePath) {
    $signature = Get-AuthenticodeSignature -LiteralPath $filePath
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O=Adobe Inc\.') {
        throw "Adobe signature verification failed: $filePath"
    }
}
Assert-AdobeSignature $installer
$stagedPlugin = Join-Path $stageDir $pluginName
python (Join-Path $PSScriptRoot 'tools/extract-flash.py') $installer $stagedPlugin
if ($LASTEXITCODE -ne 0) { throw 'Extraction failed. Requires Python and pefile (python -m pip install pefile).' }
Assert-AdobeSignature $stagedPlugin
New-Item -ItemType Directory -Path $runtimeDir -Force | Out-Null
Copy-Item -LiteralPath $stagedPlugin -Destination $pluginPath -Force
Write-Output "Verified Flash 32 is ready: $pluginPath"
