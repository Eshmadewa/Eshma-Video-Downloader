# Delegate removal to the installer's file manifest; never recursively delete the script directory.
$ErrorActionPreference = 'Stop'
$uninstaller = Join-Path $PSScriptRoot 'unins000.exe'
if (-not (Test-Path -LiteralPath $uninstaller -PathType Leaf) -or
    -not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'EshmaDownloader.ps1') -PathType Leaf) -or
    (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'VERSION.txt') -Raw).Trim() -ne '4.0.4') {
    throw 'Run this from the installed Eshma Video Downloader 4.0.4 directory.'
}
Start-Process -FilePath $uninstaller -Wait