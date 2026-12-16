; The Windows installer for YueMingDiHuang Studio, built with Inno Setup 6
; by the Release workflow (.github/workflows/release.yml):
;
;   iscc /DAppVersion=0.8.0 /DSourceDir=<release folder> studio.iss
;
; It installs for the current user only, so it needs no administrator:
; %LOCALAPPDATA%\Programs\YueMingDiHuang Studio. Your settings, connections
; and recovery copy live in %LOCALAPPDATA%\YueMingDiHuang and are kept when
; the studio is uninstalled. The installer is not signed, so Windows
; SmartScreen warns before it runs.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\build\installer"
#endif

[Setup]
; Never change AppId: Windows uses it to find an installed copy to update.
AppId={{2162C362-BB47-461D-AE29-4849C13AB399}
AppName=YueMingDiHuang Studio
AppVersion={#AppVersion}
AppVerName=YueMingDiHuang Studio {#AppVersion}
AppPublisher=momomozakiki
AppPublisherURL=https://github.com/momomozakiki/YueMingDiHuang
DefaultDirName={localappdata}\Programs\YueMingDiHuang Studio
DefaultGroupName=YueMingDiHuang Studio
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename=YueMingDiHuang-Studio-{#AppVersion}-setup
UninstallDisplayIcon={app}\dihuang_studio.exe
; The Imperial Seal logo (docs/brand), the same icon the app's window uses.
SetupIconFile=..\windows\runner\resources\app_icon.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
; The studio asks to save unsaved work when it closes; let it.
CloseApplications=yes

[Tasks]
Name: "desktopicon"; Description: "Make a desktop shortcut"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\YueMingDiHuang Studio"; Filename: "{app}\dihuang_studio.exe"
Name: "{autodesktop}\YueMingDiHuang Studio"; Filename: "{app}\dihuang_studio.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\dihuang_studio.exe"; Description: "Open YueMingDiHuang Studio now"; Flags: nowait postinstall skipifsilent
