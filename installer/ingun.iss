; Inno Setup script. Build: iscc /DAppVersion=1.0.0 installer\ingun.iss
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
[Setup]
AppId={{6E1E2B57-3C0C-4E0B-9C53-1A6E0F2D7A41}
AppName=IngUn Explorer
AppVersion={#AppVersion}
AppPublisher=IngUn
DefaultDirName={autopf}\IngUn Explorer
DisableProgramGroupPage=yes
; Installs for the current user without administrator rights by default.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir=..\dist
OutputBaseFilename=IngUn-Explorer-Setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\IngUnExplorer.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{autoprograms}\IngUn Explorer"; Filename: "{app}\IngUnExplorer.exe"
Name: "{autodesktop}\IngUn Explorer"; Filename: "{app}\IngUnExplorer.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\IngUnExplorer.exe"; Description: "{cm:LaunchProgram,IngUn Explorer}"; Flags: nowait postinstall skipifsilent
