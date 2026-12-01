# Eshma Video Downloader v4.0.4 — Windows PowerShell 5.1 + WPF
# Runtime: Windows 10/11, no Python or external .NET runtime required.
# yt-dlp/FFmpeg are the original local tools; no cmd.exe or console UI is used.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Xaml
Add-Type -AssemblyName System.Windows.Forms

# A hidden PowerShell process must still show startup errors instead of disappearing.
trap {
    try {
        [System.Windows.MessageBox]::Show(('Ошибка приложения: ' + $_.Exception.Message), 'Eshma Video Downloader', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
    } catch {}
    break
}

$script:root = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:toolsRoot = Join-Path $script:root 'tools'
$script:yt = Join-Path $script:toolsRoot 'yt-dlp.exe'
$script:ffmpeg = Join-Path $script:toolsRoot 'ffmpeg.exe'
$script:ffprobe = Join-Path $script:toolsRoot 'ffprobe.exe'
$script:deno = Join-Path $script:toolsRoot 'deno.exe'
$script:settingsPath = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Eshma Video Downloader\settings.json'
$script:folderNotice = ''
$script:formatIndex = 0
$script:qualityIndex = 0
$script:progressRatio = 0
$script:activeProcess = $null
$script:lastFile = $null
$script:lastDownloadHost = ''
$script:lastDownloadIsStory = $false
$script:cancelled = $false
$script:logLines = New-Object 'System.Collections.Generic.List[string]'
$script:readOut = 0
$script:readErr = 0
$script:logOut = Join-Path $env:TEMP ('eshma-out-' + [Guid]::NewGuid().ToString('N') + '.log')
$script:logErr = Join-Path $env:TEMP ('eshma-err-' + [Guid]::NewGuid().ToString('N') + '.log')

function Brush([string]$hex) {
    return [System.Windows.Media.BrushConverter]::new().ConvertFromString($hex)
}
function Quote-Argument([string]$s) {
    # Preserve Windows argv quoting, including trailing backslashes and quotes.
    return '"' + ($s -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}
function Test-WritableDirectory([string]$path) {
    $probe = $null
    try {
        if ([string]::IsNullOrWhiteSpace($path) -or -not [IO.Path]::IsPathRooted($path) -or
            -not [IO.Directory]::Exists($path)) { return $false }
        $probe = Join-Path $path ('.eshma-write-' + [Guid]::NewGuid().ToString('N') + '.tmp')
        $stream = [IO.File]::Open($probe,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        $stream.Dispose()
        return $true
    } catch { return $false }
    finally { if ($probe -and [IO.File]::Exists($probe)) { try { [IO.File]::Delete($probe) } catch {} } }
}
function Save-DownloadSettings {
    $tempPath = $null
    try {
        $folder = [IO.Path]::GetDirectoryName($script:settingsPath)
        [void][IO.Directory]::CreateDirectory($folder)
        $tempPath = Join-Path $folder ([Guid]::NewGuid().ToString('N') + '.tmp')
        $json = @{ outputDirectory = $script:outputDirectory } | ConvertTo-Json
        [IO.File]::WriteAllText($tempPath,$json,[Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($script:settingsPath)) { [IO.File]::Replace($tempPath,$script:settingsPath,$null) }
        else { [IO.File]::Move($tempPath,$script:settingsPath) }
        return $true
    } catch { return $false }
    finally { if ($tempPath -and [IO.File]::Exists($tempPath)) { try { [IO.File]::Delete($tempPath) } catch {} } }
}
function Initialize-DownloadDirectory {
    $script:folderNotice = ''
    $script:outputDirectory = ''
    if ([IO.File]::Exists($script:settingsPath)) {
        try {
            $saved = Get-Content -LiteralPath $script:settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if (Test-WritableDirectory $saved.outputDirectory) {
                $script:outputDirectory = [IO.Path]::GetFullPath($saved.outputDirectory)
                return
            }
            $script:folderNotice = 'Сохранённая папка недоступна. Выбрана доступная папка; при необходимости укажи другую.'
        } catch { $script:folderNotice = 'Не удалось прочитать настройки папки. Выбери папку для сохранения.' }
    }
    foreach ($candidate in @((Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'),[Environment]::GetFolderPath('MyDocuments'))) {
        if (Test-WritableDirectory $candidate) { $script:outputDirectory = $candidate; return }
    }
    $script:folderNotice = 'Нет доступной папки для сохранения. Выбери папку кнопкой рядом с путём.'
}
function Get-InstagramErrorMessage([string[]]$details) {
    $text = ($details -join ' ') -replace 'https?://\S+',''
    if ($text -match '(?i)429|too many requests|rate.limit|please wait.*minutes') {
        return 'Instagram временно ограничил запросы. Подожди и повтори загрузку позже.'
    }
    if ($text -match '(?i)login|log.in|sign.in|authenticat|cookies|private|registered users|follow this account|401|403|not granting access') {
        return 'Instagram требует вход или разрешение на просмотр. Открой публикацию в своём аккаунте. Для загрузки доступного тебе видео можно выбрать локальный файл cookies Instagram; пароль приложение не запрашивает.'
    }
    if ($text -match '(?i)curl:?\s*\(?28\)?|timed?\s*out|timeout|could not resolve|connection|network') {
        return 'Instagram не ответил вовремя. Проверь подключение и повтори загрузку. Доступ в браузере может отличаться от доступа загрузчика.'
    }
    return 'Не удалось скачать публикацию Instagram. Проверь ссылку и доступ к ней в браузере; публикация могла быть удалена или ограничена.'
}
function Get-DownloadArguments([string]$url) {
    # Preserve the original format/quality policy and use the bundled JS runtime.
    $downloadArgs = @('--ignore-config','--no-plugin-dirs','--encoding','utf-8','--newline','--progress','--no-simulate','--no-playlist','--windows-filenames',
                     '--ffmpeg-location',$script:toolsRoot,'--js-runtimes',('deno:' + $script:deno),
                     '-P',$script:outputDirectory,'--print','after_move:ESHMA_FILE:%(filepath)s')
    if (([uri]$url).Host -match '(^|\.)instagram\.com$') {
        $downloadArgs += @('--socket-timeout','45','--retries','2','--extractor-retries','1',
                           '--plugin-dirs',(Join-Path $script:root 'plugins'),'--compat-options','prefer-legacy-http-handler')
        if ($script:instagramCookiesPath) { $downloadArgs += @('--cookies',$script:instagramCookiesPath) }
    }
    if ($script:formatIndex -eq 1) {
        $downloadArgs += @('-x','--audio-format','mp3','--audio-quality','0')
    } else {
        $selector = 'bv*+ba/b'
        if ($script:qualityIndex -eq 1) { $selector = 'bv*[height<=2160]+ba/b[height<=2160]' }
        if ($script:qualityIndex -eq 2) { $selector = 'bv*[height<=1080]+ba/b[height<=1080]' }
        if ($script:qualityIndex -eq 3) { $selector = 'bv*[height<=720]+ba/b[height<=720]' }
        $downloadArgs += @('-f',$selector,'--merge-output-format','mp4','--remux-video','mp4')
    }
    $downloadArgs += @('--',$url)
    return $downloadArgs
}
function Show-Problem([string]$title,[string]$message) {
    [System.Windows.MessageBox]::Show($script:window, $message, $title, [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
}
function Save-ErrorLog([int]$exitCode,[string[]]$details) {
    # Technical diagnostics stay outside the user-facing dialog.
    try {
        $logFolder = Join-Path $env:LOCALAPPDATA 'Eshma Video Downloader\logs'
        if (-not (Test-Path -LiteralPath $logFolder -PathType Container)) {
            New-Item -ItemType Directory -Path $logFolder -Force -ErrorAction Stop | Out-Null
        }
        $logFile = Join-Path $logFolder 'download-errors.log'
        $header = ('[{0}] host={1}; exit={2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$script:lastDownloadHost,$exitCode)
        # Do not retain signed media URLs, cookie values, or local filenames.
        $category = if ($script:lastDownloadHost -match '(^|\.)instagram\.com$') { Get-InstagramErrorMessage $details } else { 'Download failed; private technical details omitted.' }
        $data = @($header,$category,'---')
        Add-Content -LiteralPath $logFile -Encoding UTF8 -Value $data -ErrorAction Stop
    } catch {
        # Log failures must never prevent the user from seeing the friendly message.
    }
}
function Show-StoryNotice {
    # Short themed WPF dialog; never exposes raw yt-dlp output.
    $dialogXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Instagram Stories" Width="470" Height="278" WindowStyle="None"
        AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize"
        WindowStartupLocation="CenterOwner" ShowInTaskbar="False" FontFamily="Segoe UI">
  <Border Margin="8" CornerRadius="22" Background="#1E1D21" BorderBrush="#9E4865" BorderThickness="1.5">
    <Grid Margin="26,22,26,22">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/><RowDefinition Height="14"/>
        <RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="52"/>
      </Grid.RowDefinitions>
      <StackPanel Orientation="Horizontal">
        <Border Width="42" Height="42" CornerRadius="13" Background="#54273A" BorderBrush="#9E4865" BorderThickness="1">
          <TextBlock Text="!" Foreground="#F1BBCB" FontWeight="Bold" FontSize="24" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <TextBlock Text="Instagram Stories" Foreground="#FFF4EE" FontSize="22" FontWeight="SemiBold" Margin="14,0,0,0" VerticalAlignment="Center"/>
      </StackPanel>
      <StackPanel Grid.Row="2">
        <TextBlock Text="Скачивание Stories сейчас недоступно." Foreground="#F5E6E6" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock Text="Проверь доступ к публикации. Можно попробовать ссылку на Reel." Foreground="#CBB6BC" FontSize="14" TextWrapping="Wrap" Margin="0,10,0,0"/>
      </StackPanel>
      <Button x:Name="CloseNotice" Grid.Row="4" Content="Понятно" HorizontalAlignment="Right" Width="145" Height="44" Foreground="#FFF5F2" Background="#84213E" BorderBrush="#BA5377" BorderThickness="1" FontSize="14" FontWeight="SemiBold" Cursor="Hand">
        <Button.Template>
          <ControlTemplate TargetType="Button">
            <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="14">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
          </ControlTemplate>
        </Button.Template>
      </Button>
    </Grid>
  </Border>
</Window>
'@
    try {
        $reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($dialogXaml))
        try { $notice = [Windows.Markup.XamlReader]::Load($reader) }
        finally { $reader.Dispose() }
        $notice.Owner = $script:window
        $script:storyNoticeWindow = $notice
        $notice.FindName('CloseNotice').Add_Click({ $script:storyNoticeWindow.Close() })
        try { [void]$notice.ShowDialog() }
        finally { $script:storyNoticeWindow = $null }
    } catch {
        # If themed rendering fails, fall back to the same concise message.
        Show-Problem 'Instagram Stories' ('Скачивание Stories сейчас недоступно.' + [Environment]::NewLine + 'Проверь доступ к публикации. Можно попробовать ссылку на Reel.')
    }
}
function Set-Buttons([bool]$running) {
    $DownloadButton.IsEnabled = -not $running
    $CancelButton.IsEnabled = $running
    $BrowseButton.IsEnabled = -not $running
    $FormatPicker.IsEnabled = -not $running
    $QualityPicker.IsEnabled = (-not $running -and $script:formatIndex -eq 0)
    $LinkInput.IsEnabled = -not $running
}
function Set-Result([string]$title,[string]$file,[string]$path,[bool]$success) {
    $ResultTitle.Text = $title
    $ResultFile.Text = $file
    $ResultPath.Text = $path
    $SuccessCheck.Visibility = if ($success) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $ResultGlyph.Text = if ($success) { '✓' } else { '↓' }
    $ResultCard.Background = Brush $(if ($success) { '#25312E' } else { '#292D2F' })
    $ResultCard.BorderBrush = Brush $(if ($success) { '#5E816E' } else { '#596064' })
}
function Set-Progress([double]$percent) {
    $script:progressRatio = [Math]::Min(100.0, [Math]::Max(0.0, $percent))
    $track = [System.Windows.Controls.Border]$ProgressFill.Parent.Parent
    if ($null -ne $track) {
        $ProgressFill.Width = [Math]::Max(0.0, ($track.ActualWidth - 2.0) * $script:progressRatio / 100.0)
    }
}
function Append-Log([string]$line) {
    if (-not [string]::IsNullOrWhiteSpace($line)) {
        $script:logLines.Add($line)
        if ($script:logLines.Count -gt 150) { $script:logLines.RemoveAt(0) }
    }
}
function Test-VerifiedOutput {
    # A successful process exit does not prove a download was written.
    if ([string]::IsNullOrWhiteSpace($script:lastFile)) { return $false }
    try {
        $expectedExtension = if ($script:formatIndex -eq 1) { '.mp3' } else { '.mp4' }
        $candidate = [System.IO.Path]::GetFullPath($script:lastFile)
        $outputRoot = [System.IO.Path]::GetFullPath($script:outputDirectory).TrimEnd([char[]]'\/') + [System.IO.Path]::DirectorySeparatorChar
        if (-not $candidate.StartsWith($outputRoot,[StringComparison]::OrdinalIgnoreCase) -or
            [System.IO.Path]::GetExtension($candidate) -ine $expectedExtension) { return $false }
        $fileInfo = Get-Item -LiteralPath $script:lastFile -ErrorAction Stop
        return (-not $fileInfo.PSIsContainer -and $fileInfo.Length -gt 0)
    } catch { return $false }
}
function Refresh-ResultFile {
    # yt-dlp prints the final filepath only after any merge/conversion is done.
    if (Test-VerifiedOutput) { return }
    $script:lastFile = $null
    if (-not (Test-Path -LiteralPath $script:logOut -PathType Leaf)) { return }
    $lines = @(Get-Content -LiteralPath $script:logOut -Encoding UTF8 -ErrorAction SilentlyContinue)
    foreach ($line in $lines) {
        if ($line.StartsWith('ESHMA_FILE:')) {
            $candidate = $line.Substring('ESHMA_FILE:'.Length).Trim()
            $script:lastFile = $candidate
            if (-not (Test-VerifiedOutput)) { $script:lastFile = $null }
        }
    }
}
function Process-OutputLines([string]$path,[string]$counter) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return }
    $lines = @(Get-Content -LiteralPath $path -Encoding UTF8 -ErrorAction SilentlyContinue)
    $old = if ($counter -eq 'out') { $script:readOut } else { $script:readErr }
    for ($i = $old; $i -lt $lines.Count; $i++) {
        $line = [string]$lines[$i]
        if ($line.StartsWith('ESHMA_FILE:')) {
            $candidate = $line.Substring('ESHMA_FILE:'.Length).Trim()
            $script:lastFile = $candidate
            if (-not (Test-VerifiedOutput)) { $script:lastFile = $null }
        }
        if ($line -match '^\[download\]\s+(\d+(?:[\.,]\d+)?)%') {
            $pct = [double]::Parse($matches[1].Replace(',','.'),[Globalization.CultureInfo]::InvariantCulture)
            Set-Progress $pct
            $StatusText.Text = ('Загружается... {0:0}%' -f $pct)
        }
        if ($line -match '\[Merger\]|\[ExtractAudio\]|\[VideoRemuxer\]') {
            $StatusText.Text = 'Объединение видео и звука...'
        }
        if ($line -match 'WARNING:|ERROR:|Error:|^ERROR ') { Append-Log $line }
        elseif ($line -match '\[download\] Destination:|\[Merger\]|\[ExtractAudio\]|\[VideoRemuxer\]|already been downloaded|Deleting original file') { Append-Log $line }
    }
    if ($counter -eq 'out') { $script:readOut = $lines.Count } else { $script:readErr = $lines.Count }
}
function Finish-Download([int]$exitCode) {
    Set-Buttons $false
    Refresh-ResultFile
    if ($script:cancelled) {
        $StatusText.Text = 'Загрузка отменена'
        Set-Result 'Загрузка отменена' 'Попробуй снова' '' $false
    } elseif (($exitCode -eq 0) -and (Test-VerifiedOutput)) {
        Set-Progress 100
        $StatusText.Text = 'Видео или аудио успешно скачано'
        $OpenFileButton.IsEnabled = $true
        $ShowFolderButton.IsEnabled = $true
        $CopyPathButton.IsEnabled = $true
        Set-Result 'Скачивание завершено!' ([System.IO.Path]::GetFileName($script:lastFile)) $script:lastFile $true
    } else {
        Append-Log "Код завершения: $exitCode"
        if ($exitCode -eq 0) { Append-Log 'yt-dlp finished without creating a verified media file.' }
        $lastLines = @($script:logLines | Select-Object -Last 12)
        if ($lastLines.Count -eq 0) { $lastLines = @('Нет сведений об ошибке от yt-dlp.') }
        Save-ErrorLog $exitCode $lastLines
        $isInstagram = $script:lastDownloadHost -match '(^|\.)instagram\.com$'
        $isStory = $isInstagram -and ($script:lastDownloadIsStory -or (($lastLines -join ' ') -match '(?i)instagram:story'))
        if ($isStory) {
            $StatusText.Text = 'Instagram Stories: скачивание недоступно'
            Set-Result 'Instagram Stories недоступны' 'Проверь доступ к публикации' 'Можно попробовать ссылку на Reel' $false
            Show-StoryNotice
        } else {
            $StatusText.Text = 'Не удалось скачать файл'
            Set-Result 'Ошибка загрузки' 'Файл не создан. Проверь ссылку или доступ к видео.' '' $false
            $hint = 'Не удалось сохранить видео.'
            if ($isInstagram) {
                $hint = Get-InstagramErrorMessage $lastLines
                Show-Problem 'Ошибка скачивания' $hint
                if (-not $script:instagramCookiesPath -and ($lastLines -join ' ') -match '(?i)login.required|log.in|sign.in|registered users|private|401|403') {
                    $answer = [System.Windows.MessageBox]::Show($script:window, 'Выбрать локальный файл cookies Instagram для следующей попытки? Используй только cookies своего аккаунта. Они нужны только на время работы приложения.', 'Вход в Instagram', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)
                    if ($answer -eq [System.Windows.MessageBoxResult]::Yes) { Select-InstagramCookies }
                }
            } else {
                Show-Problem 'Ошибка скачивания' $hint
            }
        }
    }
    if ($null -ne $script:activeProcess) {
        $script:activeProcess.Dispose()
        $script:activeProcess = $null
    }
    # Temporary logs are not part of user downloads.
    Remove-Item -LiteralPath $script:logOut,$script:logErr -ErrorAction SilentlyContinue
}
function Select-InstagramCookies {
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Title = 'Cookies своего аккаунта Instagram (Netscape TXT)'
    $dialog.Filter = 'Cookies (*.txt)|*.txt'
    try {
        if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
        $lines = @(Get-Content -LiteralPath $dialog.FileName -Encoding UTF8 | Where-Object {
            $fields = ($_ -replace '^#HttpOnly_','') -split "`t"
            $fields.Count -eq 7 -and $fields[0] -match '(^|\.)instagram\.com$'
        })
        if ($lines.Count -eq 0) { throw 'Файл не содержит cookies Instagram в формате Netscape.' }
        $cookiePath = Join-Path $env:TEMP ('eshma-instagram-' + [Guid]::NewGuid().ToString('N') + '.txt')
        $stream = [IO.File]::Create($cookiePath)
        $stream.Dispose()
        $acl = New-Object Security.AccessControl.FileSecurity
        $acl.SetAccessRuleProtection($true,$false)
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent().User
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($identity,'FullControl','Allow'))
        Set-Acl -LiteralPath $cookiePath -AclObject $acl
        [IO.File]::WriteAllLines($cookiePath,(@('# Netscape HTTP Cookie File') + $lines),[Text.UTF8Encoding]::new($false))
        $script:instagramCookiesPath = $cookiePath
        $StatusText.Text = 'Cookies Instagram выбраны. Нажми «Скачать», чтобы повторить.'
    } catch {
        if ($cookiePath) { Remove-Item -LiteralPath $cookiePath -ErrorAction SilentlyContinue }
        Show-Problem 'Не удалось прочитать cookies' 'Выбери корректный файл cookies Instagram в формате Netscape TXT.'
    }
    finally { $dialog.Dispose() }
}
Initialize-DownloadDirectory
try {
    $xaml = Get-Content -LiteralPath (Join-Path $script:root 'EshmaUI.xaml') -Raw -Encoding UTF8
    $xmlReader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($xaml))
    try { $script:window = [Windows.Markup.XamlReader]::Load($xmlReader) }
    finally { $xmlReader.Dispose() }
} catch {
    [System.Windows.MessageBox]::Show(('Не удалось открыть интерфейс: ' + $_.Exception.Message),'Eshma Video Downloader') | Out-Null
    return
}
$controls = @('HeaderDragSurface','HeaderSpearIcon','MinimizeButton','CloseButton','LinkInput','LinkPlaceholder','FormatPicker','QualityPicker','FormatText','QualityText','FormatPopup','QualityPopup','FormatMP4','FormatMP3','QualityBest','Quality4K','Quality1080','Quality720','FolderText','BrowseButton','DownloadButton','CancelButton','ProgressFill','StatusText','ResultCard','ResultTitle','ResultFile','ResultPath','ResultGlyph','SuccessCheck','OpenFileButton','ShowFolderButton','CopyPathButton','AuthorText')
foreach ($name in $controls) {
    $item = $script:window.FindName($name)
    if ($null -eq $item) { Show-Problem 'Ошибка интерфейса' ("Не найден элемент: $name"); return }
    Set-Variable -Scope Script -Name $name -Value $item
}
$script:window.Title = 'Eshma Video Downloader 4.0.4'
$AuthorText.Text = $AuthorText.Text + ' · v4.0.4'
# Taskbar/window icon bundled with the application.
try {
    $iconPath = Join-Path $script:root 'EshmaSpear.png'
    if (Test-Path -LiteralPath $iconPath -PathType Leaf) {
        $approvedIcon = [System.Windows.Media.Imaging.BitmapFrame]::Create([Uri]::new($iconPath))
        $script:window.Icon = $approvedIcon
        $HeaderSpearIcon.Source = $approvedIcon
    }
} catch {} # An invalid icon must never block launching the downloader.
$FolderText.Text = $script:outputDirectory
if ($script:folderNotice) { $StatusText.Text = $script:folderNotice }
$FormatPopup.PlacementTarget = $FormatPicker
$QualityPopup.PlacementTarget = $QualityPicker
$script:timer = New-Object System.Windows.Threading.DispatcherTimer
$script:timer.Interval = [TimeSpan]::FromMilliseconds(350)

$HeaderDragSurface.Add_MouseLeftButtonDown({
    if ([System.Windows.Input.Mouse]::LeftButton -eq [System.Windows.Input.MouseButtonState]::Pressed) {
        try { $script:window.DragMove() } catch {}
    }
})
$MinimizeButton.Add_Click({ $script:window.WindowState = [System.Windows.WindowState]::Minimized })
$CloseButton.Add_Click({ $script:window.Close() })
$LinkInput.Add_TextChanged({
    $LinkPlaceholder.Visibility = if ([string]::IsNullOrEmpty($LinkInput.Text)) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
})
$FormatPicker.Add_Click({ $FormatPopup.IsOpen = -not $FormatPopup.IsOpen; $QualityPopup.IsOpen = $false })
$QualityPicker.Add_Click({ if ($QualityPicker.IsEnabled) { $QualityPopup.IsOpen = -not $QualityPopup.IsOpen; $FormatPopup.IsOpen = $false } })
$FormatMP4.Add_Click({ $script:formatIndex = 0; $FormatText.Text = '▣   MP4 — видео + звук'; $QualityPicker.IsEnabled = $true; $FormatPopup.IsOpen = $false })
$FormatMP3.Add_Click({ $script:formatIndex = 1; $FormatText.Text = '♫   MP3 — только аудио'; $QualityPicker.IsEnabled = $false; $FormatPopup.IsOpen = $false })
$QualityBest.Add_Click({ $script:qualityIndex = 0; $QualityText.Text = 'Максимальное'; $QualityPopup.IsOpen = $false })
$Quality4K.Add_Click({ $script:qualityIndex = 1; $QualityText.Text = 'До 4K'; $QualityPopup.IsOpen = $false })
$Quality1080.Add_Click({ $script:qualityIndex = 2; $QualityText.Text = 'До 1080p'; $QualityPopup.IsOpen = $false })
$Quality720.Add_Click({ $script:qualityIndex = 3; $QualityText.Text = 'До 720p'; $QualityPopup.IsOpen = $false })
$BrowseButton.Add_Click({
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = 'Выбери папку для видео и музыки'
    $dialog.SelectedPath = $script:outputDirectory
    try {
        if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            if (-not (Test-WritableDirectory $dialog.SelectedPath)) {
                Show-Problem 'Папка недоступна' 'В выбранную папку нельзя записать файл. Выбери другую папку.'
                return
            }
            $script:outputDirectory = $dialog.SelectedPath
            $FolderText.Text = $script:outputDirectory
            if (-not (Save-DownloadSettings)) {
                Show-Problem 'Настройки не сохранены' 'Папка выбрана на этот сеанс, но сохранить её для следующего запуска не удалось.'
            } else { $StatusText.Text = 'Папка сохранена' }
        }
    } finally { $dialog.Dispose() }
})
$OpenFileButton.Add_Click({
    if ($script:lastFile -and (Test-Path -LiteralPath $script:lastFile -PathType Leaf)) {
        try { Start-Process -FilePath $script:lastFile } catch { Show-Problem 'Не удалось открыть файл' $_.Exception.Message }
    }
})
$ShowFolderButton.Add_Click({
    try {
        if ($script:lastFile -and (Test-Path -LiteralPath $script:lastFile -PathType Leaf)) {
            Start-Process -FilePath 'explorer.exe' -ArgumentList ('/select,' + (Quote-Argument $script:lastFile))
        } elseif (Test-Path -LiteralPath $script:outputDirectory -PathType Container) {
            Start-Process -FilePath 'explorer.exe' -ArgumentList (Quote-Argument $script:outputDirectory)
        }
    } catch { Show-Problem 'Не удалось открыть папку' $_.Exception.Message }
})
$CopyPathButton.Add_Click({
    if ($script:lastFile) {
        try { [System.Windows.Clipboard]::SetText($script:lastFile) } catch { Show-Problem 'Ошибка буфера обмена' $_.Exception.Message }
    }
})
$DownloadButton.Add_Click({
    $url = $LinkInput.Text.Trim()
    $uri = $null
    if (-not [Uri]::TryCreate($url, [UriKind]::Absolute, [ref]$uri) -or ($uri.Scheme -notin @('http','https'))) {
        Show-Problem 'Нужна ссылка' 'Вставь ссылку на видео с http:// или https://'
        return
    }
    if (-not (Test-Path -LiteralPath $script:yt -PathType Leaf)) {
        Show-Problem 'Не найден yt-dlp' 'В архиве отсутствует tools\yt-dlp.exe. Распакуй весь ZIP, а не отдельный файл.'
        return
    }
    if (-not (Test-Path -LiteralPath $script:ffmpeg -PathType Leaf) -or -not (Test-Path -LiteralPath $script:ffprobe -PathType Leaf)) {
        Show-Problem 'Не найден FFmpeg' 'В архиве отсутствуют ffmpeg.exe или ffprobe.exe в папке tools.'
        return
    }
    if (-not (Test-WritableDirectory $script:outputDirectory)) {
        Show-Problem 'Папка недоступна' 'В выбранную папку нельзя записать файл. Подключи диск или выбери другую папку.'
        return
    }
    if (-not (Test-Path -LiteralPath $script:deno -PathType Leaf)) {
        Show-Problem 'Не найден Deno' 'В архиве отсутствует tools\deno.exe. Переустанови полный комплект приложения.'
        return
    }
    $script:lastDownloadHost = $uri.Host.ToLowerInvariant()
    $script:lastDownloadIsStory = ($script:lastDownloadHost -match '(^|\.)instagram\.com$') -and ($uri.AbsolutePath -match '(?i)^/stories(?:/|$)')
    $downloadArguments = @(Get-DownloadArguments $url)
    $arguments = ($downloadArguments | ForEach-Object { Quote-Argument $_ }) -join ' '
    $script:cancelled = $false
    $script:lastFile = $null
    $script:readOut = 0
    $script:readErr = 0
    $script:logLines.Clear()
    Remove-Item -LiteralPath $script:logOut,$script:logErr -ErrorAction SilentlyContinue
    $OpenFileButton.IsEnabled = $false
    $ShowFolderButton.IsEnabled = $false
    $CopyPathButton.IsEnabled = $false
    Set-Progress 0
    Set-Buttons $true
    $StatusText.Text = 'Подключение...'
    Set-Result 'Скачивание...' 'Получаем информацию о видео' $script:outputDirectory $false
    try {
        $script:activeProcess = Start-Process -FilePath $script:yt -ArgumentList $arguments -WorkingDirectory $script:toolsRoot -PassThru -WindowStyle Hidden -RedirectStandardOutput $script:logOut -RedirectStandardError $script:logErr
        # Windows PowerShell 5.1 can lose ExitCode for redirected processes unless the handle is retained.
        [void]$script:activeProcess.Handle
        $script:timer.Start()
    } catch {
        $script:timer.Stop()
        Set-Buttons $false
        Set-Result 'Ошибка запуска' 'Не удалось запустить загрузчик' '' $false
        Show-Problem 'Ошибка запуска yt-dlp' $_.Exception.Message
    }
})
$CancelButton.Add_Click({
    if ($null -ne $script:activeProcess -and -not $script:activeProcess.HasExited) {
        $script:cancelled = $true
        $StatusText.Text = 'Отмена загрузки...'
        try { $script:activeProcess.Kill() } catch {}
    }
})
$script:timer.Add_Tick({
    Process-OutputLines $script:logOut 'out'
    Process-OutputLines $script:logErr 'err'
    if ($null -ne $script:activeProcess -and $script:activeProcess.HasExited) {
        $script:timer.Stop()
        try { $script:activeProcess.WaitForExit() } catch {}
        Process-OutputLines $script:logOut 'out'
        Process-OutputLines $script:logErr 'err'
        Refresh-ResultFile
        $exitCode = $script:activeProcess.ExitCode
        Finish-Download $exitCode
    }
})
$script:window.Add_SizeChanged({ Set-Progress $script:progressRatio })
$script:window.Add_ContentRendered({ Set-Progress 0; $LinkInput.Focus() | Out-Null })
$script:window.Add_Closing({
    $script:timer.Stop()
    if ($null -ne $script:activeProcess) {
        try { if (-not $script:activeProcess.HasExited) { $script:activeProcess.Kill() } } catch {}
        try { $script:activeProcess.Dispose() } catch {}
    }
    Remove-Item -LiteralPath $script:logOut,$script:logErr -ErrorAction SilentlyContinue
    if ($script:instagramCookiesPath) { Remove-Item -LiteralPath $script:instagramCookiesPath -ErrorAction SilentlyContinue }
})
try { [void]$script:window.ShowDialog() }
catch {
    [System.Windows.MessageBox]::Show(('Ошибка приложения: ' + $_.Exception.Message),'Eshma Video Downloader') | Out-Null
}
