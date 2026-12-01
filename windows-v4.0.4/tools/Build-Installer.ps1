$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$app=Join-Path $root 'app'
foreach($name in @('yt-dlp.exe','ffmpeg.exe','ffprobe.exe','deno.exe')) {
    if(!(Test-Path -LiteralPath (Join-Path "$app\tools" $name))) {throw "Missing component: $name"}
}
if((Get-Content -LiteralPath "$app\VERSION.txt" -Raw).Trim() -ne '4.0.4') {throw 'Wrong app version'}
foreach($asset in @(Get-Content -LiteralPath (Join-Path $PSScriptRoot 'approved-design.json') -Raw | ConvertFrom-Json)) {
    if((Get-FileHash -LiteralPath (Join-Path $app $asset.file)).Hash -ine $asset.sha256) {throw "Original design differs: $($asset.file)"}
}
$compiler=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$automation=Get-ChildItem (Join-Path $env:WINDIR 'Microsoft.NET\assembly\GAC_MSIL\System.Management.Automation') -Filter System.Management.Automation.dll -Recurse | Select-Object -First 1 -ExpandProperty FullName
& $compiler /nologo /target:winexe /platform:x64 /optimize+ "/win32icon:$app\EshmaSpear.ico" "/reference:$automation" /reference:System.Windows.Forms.dll "/out:$app\EshmaVideoDownloader.exe" (Join-Path $PSScriptRoot 'EshmaHost.cs')
if($LASTEXITCODE -ne 0) {throw 'Application host compilation failed'}
if((Get-Item "$app\EshmaVideoDownloader.exe").VersionInfo.FileVersion -ne '4.0.4.0') {throw 'Wrong executable version'}
& (Join-Path $PSScriptRoot 'InnoSetup\ISCC.exe') (Join-Path $root 'installer\EshmaVideoDownloader.iss')
if($LASTEXITCODE -ne 0) {throw 'Installer compilation failed'}
$file=Join-Path $root 'dist\EshmaVideoDownloader_Setup_v4.0.4.exe'
$hash=(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  EshmaVideoDownloader_Setup_v4.0.4.exe" | Set-Content -LiteralPath "$file.sha256" -Encoding ascii
Write-Output "SHA256=$hash"
