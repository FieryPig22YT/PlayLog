; Playlog Windows installer. Built on Windows by Build-Installer.ps1.
; The repository stays public. This setup installs the desktop app.

#ifndef MyAppVersion
  #define MyAppVersion "0.0.0"
#endif

#define MyAppName "Playlog"
#define MyAppPublisher "CrimsonFiery"
#define MyAppExeName "Playlog.exe"

[Setup]
AppId={{8F3C2A71-6B14-4E90-9D55-1C7A4B8E2F01}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL=https://github.com/FieryPig22YT/PlayLog
AppSupportURL=https://github.com/FieryPig22YT/PlayLog
DefaultDirName={localappdata}\Playlog
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=..
OutputBaseFilename=Playlog-Setup
SetupIconFile=..\playlog.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
Compression=lzma
SolidCompression=yes
WizardStyle=modern hidebevels
; The native wizard is used in high-contrast and silent mode, where PlaylogUI.iss does not run.
WizardImageFile=ui\playlog-wizard.png
WizardSmallImageFile=ui\playlog-logo.png
DisableWelcomePage=no
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
RestartApplications=no
LicenseFile=..\LICENSE
InfoBeforeFile=..\README.md

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"; Flags: unchecked

[Files]
Source: "ui\playlog-btn-back.png"; Flags: dontcopy noencryption
Source: "ui\playlog-btn-browse.png"; Flags: dontcopy noencryption
Source: "ui\playlog-btn-cancel.png"; Flags: dontcopy noencryption
Source: "ui\playlog-btn-finish.png"; Flags: dontcopy noencryption
Source: "ui\playlog-btn-install.png"; Flags: dontcopy noencryption
Source: "ui\playlog-btn-next-disabled.png"; Flags: dontcopy noencryption
Source: "ui\playlog-btn-next.png"; Flags: dontcopy noencryption
Source: "ui\playlog-btn-start.png"; Flags: dontcopy noencryption
Source: "ui\playlog-fixed.png"; Flags: dontcopy noencryption
Source: "ui\playlog-library.png"; Flags: dontcopy noencryption
Source: "ui\playlog-logo.png"; Flags: dontcopy noencryption
Source: "ui\playlog-off.png"; Flags: dontcopy noencryption
Source: "ui\playlog-on.png"; Flags: dontcopy noencryption
Source: "ui\playlog-radio-off.png"; Flags: dontcopy noencryption
Source: "ui\playlog-radio-on.png"; Flags: dontcopy noencryption

Source: "..\Playlog.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\playlog.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\Start-Playlog.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\Start-Playlog.bat"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\Start-Playlog.vbs"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\version.json"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\Microsoft.Web.WebView2.Core.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\Microsoft.Web.WebView2.WinForms.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\WebView2Loader.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\src\*.ps1"; DestDir: "{app}\src"; Flags: ignoreversion
Source: "..\src\catalog.json"; DestDir: "{app}\src"; Flags: ignoreversion
Source: "..\web\*"; DestDir: "{app}\web"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\legal\*"; DestDir: "{app}\legal"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Playlog"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"
Name: "{group}\Uninstall Playlog"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Playlog"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Open Playlog"; Flags: nowait postinstall skipifsilent

#include "PlaylogUI.iss"
