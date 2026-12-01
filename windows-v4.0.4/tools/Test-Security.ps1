param([string]$AppRoot = (Join-Path (Split-Path -Parent $PSScriptRoot) 'app'))
$ErrorActionPreference = 'Stop'
$tokens=$null; $errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $AppRoot 'EshmaDownloader.ps1'),[ref]$tokens,[ref]$errors)
if($errors.Count) { throw $errors[0] }
$definition=$ast.Find({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Test-VerifiedOutput'},$true)
Invoke-Expression $definition.Extent.Text
$script:outputDirectory=Join-Path (Split-Path -Parent $PSScriptRoot) 'verification\unit-output'
New-Item -ItemType Directory -Path $script:outputDirectory -Force | Out-Null
$script:formatIndex=0
$checks=New-Object 'System.Collections.Generic.List[object]'
function Check([string]$name,[bool]$expected) {
    $actual=Test-VerifiedOutput
    $checks.Add([pscustomobject]@{name=$name;expected=$expected;actual=$actual;passed=($actual -eq $expected)})
}
$script:lastFile=Join-Path $script:outputDirectory 'valid.mp4'
[IO.File]::WriteAllBytes($script:lastFile,[byte[]](1,2,3)); Check 'nonempty MP4 in selected folder' $true
$script:lastFile=Join-Path $script:outputDirectory 'empty.mp4'
[IO.File]::WriteAllBytes($script:lastFile,[byte[]]@()); Check 'empty media rejected' $false
$script:lastFile=Join-Path $script:outputDirectory 'missing.mp4'; Check 'missing media rejected' $false
$script:lastFile=Join-Path $AppRoot 'README.txt'; Check 'path outside selected folder rejected' $false
$script:lastFile=Join-Path $script:outputDirectory 'unsafe.exe'
[IO.File]::WriteAllBytes($script:lastFile,[byte[]](1,2,3)); Check 'non-media extension rejected' $false
$script:lastFile=Join-Path $script:outputDirectory 'audio.mp3'
[IO.File]::WriteAllBytes($script:lastFile,[byte[]](1,2,3)); Check 'wrong format rejected' $false
$script:formatIndex=1; Check 'MP3 accepted in audio mode' $true
$checks | ConvertTo-Json | Set-Content -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'verification\security-tests.json') -Encoding UTF8
$checks | Format-Table -AutoSize
if(@($checks | Where-Object {!$_.passed}).Count) { exit 1 }
