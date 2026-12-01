#define AppVersion "4.0.4"
[Setup]
AppId=EshmaVideoDownloaderWindows404
AppName=Eshma Video Downloader
AppVersion={#AppVersion}
AppPublisher=Eshmadewa
DefaultDirName={localappdata}\Programs\Eshma Video Downloader 4.0.4
DefaultGroupName=Eshma Video Downloader 4.0.4
UsePreviousAppDir=no
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.16299
DisableProgramGroupPage=yes
OutputDir=..\dist
OutputBaseFilename=EshmaVideoDownloader_Setup_v4.0.4
SetupIconFile=..\app\EshmaSpear.ico
UninstallDisplayIcon={app}\EshmaVideoDownloader.exe
UninstallDisplayName=Eshma Video Downloader 4.0.4
CreateUninstallRegKey=not IsVerificationInstall
VersionInfoVersion=4.0.4.0
VersionInfoProductVersion=4.0.4
Compression=lzma2/fast
SolidCompression=yes
WizardStyle=modern
CloseApplications=no
RestartApplications=no

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked; Check: not IsVerificationInstall

[Files]
Source: "..\app\*"; DestDir: "{app}"; Excludes: "__pycache__,*.pyc"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Eshma Video Downloader 4.0.4"; Filename: "{app}\EshmaVideoDownloader.exe"; WorkingDir: "{app}"; IconFilename: "{app}\EshmaSpear.ico"; AppUserModelID: "Eshmadewa.EshmaVideoDownloader"; Check: not IsVerificationInstall
Name: "{autodesktop}\Eshma Video Downloader 4.0.4"; Filename: "{app}\EshmaVideoDownloader.exe"; WorkingDir: "{app}"; IconFilename: "{app}\EshmaSpear.ico"; AppUserModelID: "Eshmadewa.EshmaVideoDownloader"; Tasks: desktopicon; Check: not IsVerificationInstall

[Run]
Filename: "{app}\EshmaVideoDownloader.exe"; Description: "{cm:LaunchProgram,Eshma Video Downloader}"; Flags: nowait postinstall skipifsilent

[Code]
function IsVerificationInstall: Boolean;
begin
  Result := ExpandConstant('{param:VERIFYINSTALL|0}') = '1';
end;
