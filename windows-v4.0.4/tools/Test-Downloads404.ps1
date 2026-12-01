param([Parameter(Mandatory=$true)][string]$AppRoot,[string]$InstagramUrl='https://www.instagram.com/reel/Chunk8-jurw/')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$verification=Join-Path $root 'verification\v4.0.4'
$env:DENO_DIR=Join-Path $verification 'deno-cache'
$tokens=$null; $errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $AppRoot 'EshmaDownloader.ps1'),[ref]$tokens,[ref]$errors)
if($errors.Count) {throw $errors[0]}
foreach($name in @('Quote-Argument','Get-DownloadArguments','Test-VerifiedOutput')) {
    $definition=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
    Invoke-Expression $definition.Extent.Text
}
$script:root=$AppRoot
$script:toolsRoot=Join-Path $AppRoot 'tools'
$script:deno=Join-Path $script:toolsRoot 'deno.exe'
$cases=@(
    @{name='instagram-reel';url=$InstagramUrl;format=0;quality=0;height=0;section=$false},
    @{name='youtube-mp4';url='https://www.youtube.com/watch?v=jNQXAC9IVRw';format=0;quality=0;height=0;section=$false},
    @{name='youtube-mp3';url='https://www.youtube.com/watch?v=jNQXAC9IVRw';format=1;quality=0;height=0;section=$false},
    @{name='youtube-720p';url='https://www.youtube.com/watch?v=aqz-KE-bpKQ';format=0;quality=3;height=720;section=$true},
    @{name='youtube-1080p';url='https://www.youtube.com/watch?v=aqz-KE-bpKQ';format=0;quality=2;height=1080;section=$true},
    @{name='youtube-4k';url='https://www.youtube.com/watch?v=aqz-KE-bpKQ';format=0;quality=1;height=2160;section=$true}
)
$records=New-Object 'Collections.Generic.List[object]'
foreach($case in $cases) {
    $script:outputDirectory=Join-Path $verification ('media\'+$case.name)
    [void][IO.Directory]::CreateDirectory($script:outputDirectory)
    $script:formatIndex=$case.format; $script:qualityIndex=$case.quality; $script:lastFile=$null
    $arguments=New-Object 'Collections.Generic.List[string]'
    $arguments.AddRange([string[]]@(Get-DownloadArguments $case.url))
    if($case.section) {$arguments.InsertRange($arguments.Count-2,[string[]]@('--download-sections','*0-3'))}
    $outLog=Join-Path $verification ($case.name+'.out.log')
    $errLog=Join-Path $verification ($case.name+'.err.log')
    $p=Start-Process (Join-Path $script:toolsRoot 'yt-dlp.exe') -ArgumentList (($arguments | ForEach-Object {Quote-Argument $_}) -join ' ') -WorkingDirectory $script:toolsRoot -WindowStyle Hidden -PassThru -RedirectStandardOutput $outLog -RedirectStandardError $errLog
    [void]$p.Handle
    $deadline=(Get-Date).AddSeconds(240)
    while(-not $p.WaitForExit(1000) -and (Get-Date) -lt $deadline) {}
    $expired=-not $p.HasExited
    if($expired) {$p.Kill(); $p.WaitForExit()}
    $exitCode=$p.ExitCode; $p.Dispose()
    foreach($line in @(Get-Content -LiteralPath $outLog -Encoding UTF8)) {
        if($line.StartsWith('ESHMA_FILE:')) {$script:lastFile=$line.Substring(11).Trim()}
    }
    $record=[ordered]@{name=$case.name;exit=$exitCode;deadlineReached=$expired;passed=$false;bytes=0;video=$false;audio=$false;height=0;decodeExit=$null}
    if(-not $expired -and $exitCode -eq 0 -and (Test-VerifiedOutput)) {
        $probe=(& (Join-Path $script:toolsRoot 'ffprobe.exe') -v error -show_streams -show_format -of json $script:lastFile | ConvertFrom-Json)
        $video=@($probe.streams | Where-Object codec_type -eq video)
        $audio=@($probe.streams | Where-Object codec_type -eq audio)
        $record.bytes=(Get-Item -LiteralPath $script:lastFile).Length
        $record.video=$video.Count -gt 0; $record.audio=$audio.Count -gt 0
        if($video.Count) {$record.height=[int]$video[0].height}
        & (Join-Path $script:toolsRoot 'ffmpeg.exe') -v error -i $script:lastFile -t 2 -f null - 2> (Join-Path $verification ($case.name+'.decode.log'))
        $record.decodeExit=$LASTEXITCODE
        $record.passed=$record.audio -and ($record.decodeExit -eq 0) -and (($case.format -eq 1 -and -not $record.video) -or ($case.format -eq 0 -and $record.video))
        if($case.height -gt 0 -and $record.height -ne $case.height) {$record.passed=$false}
    }
    $records.Add([pscustomobject]$record)
    $records | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $verification 'installed-download-tests.json') -Encoding UTF8
    Write-Output ($case.name+': passed='+$record.passed+'; exit='+$exitCode+'; height='+$record.height+'; bytes='+$record.bytes)
}
if(@($records | Where-Object {-not $_.passed}).Count) {exit 1}
