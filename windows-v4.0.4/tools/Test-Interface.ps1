param([string]$AppRoot = (Join-Path (Split-Path -Parent $PSScriptRoot) 'verification\installed-4.0.3'))
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Xaml
$source=Get-Content -LiteralPath (Join-Path $AppRoot 'EshmaDownloader.ps1') -Raw -Encoding UTF8
$expression=[regex]::Match($source,'\$controls = (@\([^\r\n]+\))').Groups[1].Value
$tokens=$null; $errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseInput($expression,[ref]$tokens,[ref]$errors)
$names=$ast.EndBlock.Statements[0].GetPureExpression().SafeGetValue()
$xaml=Get-Content -LiteralPath (Join-Path $AppRoot 'EshmaUI.xaml') -Raw -Encoding UTF8
$reader=[Xml.XmlReader]::Create([IO.StringReader]::new($xaml))
try {$window=[Windows.Markup.XamlReader]::Load($reader)} finally {$reader.Dispose()}
foreach($name in $names) {if(!$window.FindName($name)) {throw "Missing original UI control: $name"}}
$window.FindName('HeaderSpearIcon').Source=[Windows.Media.Imaging.BitmapFrame]::Create([uri](Join-Path $AppRoot 'EshmaSpear.png'))
$content=$window.Content
$content.Measure([Windows.Size]::new(1010,818))
$content.Arrange([Windows.Rect]::new(0,0,1010,818))
$content.UpdateLayout()
$bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new(1010,818,96,96,[Windows.Media.PixelFormats]::Pbgra32)
$bitmap.Render($content)
$encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new()
$encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
$root=Split-Path -Parent $PSScriptRoot
$file=[IO.File]::Create((Join-Path $root 'verification\interface-render.png'))
try {$encoder.Save($file)} finally {$file.Dispose()}
[pscustomobject]@{xamlLoaded=$true;originalControlsFound=$names.Count;downloadEnabled=$window.FindName('DownloadButton').IsEnabled;cancelDisabled=(-not $window.FindName('CancelButton').IsEnabled);originalWidth=$window.Width;originalHeight=$window.Height} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $root 'verification\interface-test.json') -Encoding UTF8
$window.Close()
Get-Content -LiteralPath (Join-Path $root 'verification\interface-test.json')
