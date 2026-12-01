param([string]$AppRoot = (Join-Path (Split-Path -Parent $PSScriptRoot) 'app'))
$ErrorActionPreference = 'Stop'
$verification = Join-Path (Split-Path -Parent $PSScriptRoot) 'verification\v4.0.4'
$testRoot = Join-Path $verification ('unit-output\' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
$sourcePath = Join-Path $AppRoot 'EshmaDownloader.ps1'
$tokens = $null; $parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($sourcePath, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count) { throw $parseErrors[0] }
$checks = New-Object 'System.Collections.Generic.List[object]'
function Check([string]$name, [scriptblock]$body) {
    try {
        $passed = [bool](& $body)
        $detail = if ($passed) { '' } else { 'Expected condition was false' }
    } catch { $passed = $false; $detail = $_.Exception.Message }
    $checks.Add([pscustomobject]@{name = $name; passed = $passed; detail = $detail})
}
$productionFunctions = @($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] })
foreach ($definition in $productionFunctions) { Invoke-Expression $definition.Extent.Text }
foreach ($helperName in @('Test-WritableDirectory', 'Save-DownloadSettings', 'Initialize-DownloadDirectory', 'Get-InstagramErrorMessage')) {
    Check ('production helper exists: ' + $helperName) { [bool](Get-Command $helperName -CommandType Function -ErrorAction SilentlyContinue) }
}
$script:root = $AppRoot
$script:toolsRoot = Join-Path $AppRoot 'tools'
$script:deno = Join-Path $script:toolsRoot 'deno.exe'
$script:settingsPath = Join-Path $testRoot 'settings\settings.json'
$selected = Join-Path $testRoot 'Видео [тест] с пробелами'
New-Item -ItemType Directory -Path $selected | Out-Null
$script:outputDirectory = $selected
$script:folderNotice = ''
Check 'existing Unicode folder is writable without leftover probe files' {
    (Test-WritableDirectory $selected) -and @(Get-ChildItem -LiteralPath $selected -Force).Count -eq 0
}
$missing = Join-Path $testRoot 'disconnected-drive\media'
Check 'missing output folder is rejected and not silently created' {
    -not (Test-WritableDirectory $missing) -and -not (Test-Path -LiteralPath $missing)
}
$filePath = Join-Path $testRoot 'not-a-folder.txt'
[IO.File]::WriteAllText($filePath, 'file')
Check 'a regular file is rejected as output directory' { -not (Test-WritableDirectory $filePath) }
Check 'empty or invalid output paths are rejected' {
    -not (Test-WritableDirectory '') -and -not (Test-WritableDirectory ([string][char]0))
}
Check 'selected folder is persisted as valid UTF-8 JSON' {
    if (-not (Save-DownloadSettings)) { return $false }
    $saved = Get-Content -LiteralPath $script:settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $saved.outputDirectory -ceq $selected
}
Check 'a fresh Windows PowerShell process restores the chosen folder' {
    $childPath = Join-Path $testRoot 'restore.ps1'
    $child = @'
param([string]$SourcePath, [string]$SettingsPath, [string]$AppRoot)
$ErrorActionPreference = 'Stop'
$tokens = $null; $parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($SourcePath, [ref]$tokens, [ref]$parseErrors)
foreach ($definition in $ast.EndBlock.Statements) {
    if ($definition -is [System.Management.Automation.Language.FunctionDefinitionAst]) { Invoke-Expression $definition.Extent.Text }
}
$script:root = $AppRoot
$script:settingsPath = $SettingsPath
$script:outputDirectory = ''
$script:folderNotice = ''
Initialize-DownloadDirectory
Write-Output ('ESHMA_PATH:' + $script:outputDirectory)
'@
    [IO.File]::WriteAllText($childPath, $child, [Text.UTF8Encoding]::new($true))
    $lines = @(& "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $childPath $sourcePath $script:settingsPath $AppRoot 2>&1)
    ($LASTEXITCODE -eq 0) -and ($lines -contains ('ESHMA_PATH:' + $selected))
}
Check 'unavailable saved folder falls back with notice and preserves preference' {
    $json = @{outputDirectory = $missing} | ConvertTo-Json
    [IO.File]::WriteAllText($script:settingsPath, $json, [Text.UTF8Encoding]::new($false))
    $script:outputDirectory = $missing; $script:folderNotice = ''
    Initialize-DownloadDirectory
    ($script:outputDirectory -ne $missing) -and -not [string]::IsNullOrWhiteSpace($script:folderNotice) -and
        ([IO.File]::ReadAllText($script:settingsPath) -ceq $json) -and -not (Test-Path -LiteralPath $missing)
}
Check 'malformed settings do not crash initialization' {
    [IO.File]::WriteAllText($script:settingsPath, '{invalid JSON')
    $script:outputDirectory = ''; $script:folderNotice = ''
    Initialize-DownloadDirectory
    if ([string]::IsNullOrWhiteSpace($script:outputDirectory)) {
        return -not [string]::IsNullOrWhiteSpace($script:folderNotice)
    }
    Test-WritableDirectory $script:outputDirectory
}
Check 'settings write failure returns false without crashing the app' {
    $script:settingsPath = Join-Path $filePath 'settings.json'
    $script:outputDirectory = $selected
    -not (Save-DownloadSettings)
}
$script:outputDirectory = $selected
$script:formatIndex = 0
$selectors = @('bv*+ba/b', 'bv*[height<=2160]+ba/b[height<=2160]', 'bv*[height<=1080]+ba/b[height<=1080]', 'bv*[height<=720]+ba/b[height<=720]')
for ($quality = 0; $quality -lt $selectors.Count; $quality++) {
    $script:qualityIndex = $quality
    Check ('MP4 quality policy preserved: ' + $quality) {
        $argsList = @(Get-DownloadArguments 'https://www.youtube.com/watch?v=jNQXAC9IVRw')
        $i = [Array]::IndexOf($argsList, '-f')
        $i -ge 0 -and $argsList[$i + 1] -ceq $selectors[$quality] -and
            ($argsList -contains '--merge-output-format') -and ($argsList -contains '--remux-video') -and
            ($argsList -contains 'mp4') -and ($argsList[-2] -eq '--') -and
            ($argsList -contains ('deno:' + $script:deno)) -and ($argsList -contains $script:toolsRoot)
    }
}
$script:formatIndex = 1
Check 'MP3 still requests audio extraction at original quality' {
    $argsList = @(Get-DownloadArguments 'https://www.youtube.com/watch?v=jNQXAC9IVRw')
    $audio = [Array]::IndexOf($argsList, '--audio-format'); $quality = [Array]::IndexOf($argsList, '--audio-quality')
    ($argsList -contains '-x') -and $audio -ge 0 -and $argsList[$audio + 1] -eq 'mp3' -and
        $quality -ge 0 -and $argsList[$quality + 1] -eq '0' -and ($argsList -notcontains '-f')
}
$script:formatIndex = 0; $script:qualityIndex = 0
Check 'bundled loader ignores external configs and plugin directories' {
    $argsList = @(Get-DownloadArguments 'https://www.youtube.com/watch?v=jNQXAC9IVRw')
    ($argsList -contains '--ignore-config') -and ($argsList -contains '--no-plugin-dirs')
}
Check 'Instagram gets a longer bounded timeout and finite retries' {
    $argsList = @(Get-DownloadArguments 'https://www.instagram.com/reel/TEST_ID/')
    $timeout = [Array]::IndexOf($argsList, '--socket-timeout'); $retries = [Array]::IndexOf($argsList, '--retries')
    $timeout -ge 0 -and [int]$argsList[$timeout + 1] -ge 45 -and [int]$argsList[$timeout + 1] -le 120 -and
        $retries -ge 0 -and [int]$argsList[$retries + 1] -ge 0 -and [int]$argsList[$retries + 1] -le 3
}
Check 'Instagram network policy does not alter other platforms or lookalike domains' {
    $youtube = @(Get-DownloadArguments 'https://www.youtube.com/watch?v=jNQXAC9IVRw')
    $lookalike = @(Get-DownloadArguments 'https://instagram.com.example.org/reel/x/')
    ($youtube -notcontains '--socket-timeout') -and ($lookalike -notcontains '--socket-timeout')
}
$timeoutInput = 'ERROR: Failed to perform, curl: (28) Connection timed out after 20006 milliseconds. https://private.invalid/?sessionid=PRIVATE_MARKER'
$authInput = 'ERROR: Login required. Use --cookies-from-browser. sessionid=PRIVATE_MARKER'
Check 'Instagram timeout gets a clear localized network error without raw data' {
    $message = Get-InstagramErrorMessage @($timeoutInput)
    -not [string]::IsNullOrWhiteSpace($message) -and $message -match 'врем|соедин|сет|тайм|ожидан' -and
        $message -notmatch 'PRIVATE_MARKER|private\.invalid|20006|curl:|sessionid='
}
Check 'Instagram authorization gets a localized login explanation without raw data' {
    $message = Get-InstagramErrorMessage @($authInput)
    -not [string]::IsNullOrWhiteSpace($message) -and $message -match 'вход|авториза|аккаунт' -and
        $message -notmatch 'PRIVATE_MARKER|sessionid='
}
Check 'Instagram rate limiting is distinct from a network timeout' {
    $limited = Get-InstagramErrorMessage @('ERROR: HTTP Error 429: Too Many Requests')
    $timeout = Get-InstagramErrorMessage @($timeoutInput)
    -not [string]::IsNullOrWhiteSpace($limited) -and $limited -ne $timeout -and $limited -match 'огранич|позже|част'
}
Check 'unknown Instagram error still produces a safe useful message' {
    $message = Get-InstagramErrorMessage @('ERROR: unknown failure sessionid=PRIVATE_MARKER https://private.invalid')
    -not [string]::IsNullOrWhiteSpace($message) -and $message -notmatch 'PRIVATE_MARKER|private\.invalid|sessionid='
}
$checks | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $verification 'regression-tests.json') -Encoding UTF8
$checks | Format-Table -AutoSize -Wrap
Write-Output ('Passed: {0}/{1}' -f @($checks | Where-Object passed).Count, $checks.Count)
if (@($checks | Where-Object { -not $_.passed }).Count) { exit 1 }
