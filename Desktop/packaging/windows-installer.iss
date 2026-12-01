; Inno Setup script for the Windows installer (built by the GitHub release workflow).
#define AppVersion GetEnv("VERSION")
#if AppVersion == ""
  #define AppVersion "1.0.0"
#endif

[Setup]
AppId={{7B6F2C3E-8C1A-4E7B-9C8D-C8CA1E0DA7E5}
AppName=C8 Calendar
AppVersion={#AppVersion}
AppPublisher=C8 Server
DefaultDirName={autopf}\C8 Calendar
DefaultGroupName=C8 Calendar
DisableProgramGroupPage=yes
PrivilegesRequiredOverridesAllowed=dialog
OutputDir=..\dist
OutputBaseFilename=C8-Calendar-{#AppVersion}-windows-setup
SetupIconFile=icon.ico
UninstallDisplayIcon={app}\C8 Calendar.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesInstallIn64BitMode=x64compatible arm64

[Files]
Source: "..\dist\c8-calendar-windows-amd64.exe"; DestDir: "{app}"; DestName: "C8 Calendar.exe"; Flags: ignoreversion
Source: "icon.ico"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\C8 Calendar"; Filename: "{app}\C8 Calendar.exe"; IconFilename: "{app}\icon.ico"
Name: "{autodesktop}\C8 Calendar"; Filename: "{app}\C8 Calendar.exe"; IconFilename: "{app}\icon.ico"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Run]
Filename: "{app}\C8 Calendar.exe"; Description: "Open C8 Calendar"; Flags: nowait postinstall skipifsilent
; After an automatic update (silent install) start the new version again.
Filename: "{app}\C8 Calendar.exe"; Flags: nowait; Check: WizardSilent
