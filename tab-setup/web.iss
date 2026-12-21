; Galaxy Tab S12 Ultra laptop pack — web installer (single EXE that
; downloads the verified payload from the GitHub release during install).
#define WEBINSTALLER
#define MyAppName "Galaxy Tab S12 Ultra"
#define MyAppVersion "2026.12.21-1"

[Setup]
AppId={{8F3B2E4A-9C1D-4E57-A6B2-7D5E9F0A1C34}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher=Omotoso Omotayo Olawande
AppPublisherURL=https://github.com/ola1de
AppSupportURL=https://github.com/ola1de
AppUpdatesURL=https://github.com/ola1de
DefaultDirName=C:\TabS12
DefaultGroupName=Galaxy Tab S12 Ultra
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir=..\build\out
OutputBaseFilename=TabS12Ultra-Setup-21Dec2026
Compression=lzma2/max
SolidCompression=yes
DiskSpanning=no
WizardStyle=modern
InfoBeforeFile=limits.txt
UninstallDisplayName=Galaxy Tab S12 Ultra
UninstallDisplayIcon={app}\emulator\emulator.exe
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "7za.exe"; DestDir: "{tmp}"; Flags: dontcopy

[Icons]
Name: "{autodesktop}\Galaxy Tab (Desktop)"; Filename: "{app}\GalaxyTab.bat"; Parameters: "desktop"; WorkingDir: "{app}"; IconFilename: "{app}\emulator\emulator.exe"; Comment: "Open the Galaxy Tab as a desktop (DeX windows)"
Name: "{autodesktop}\Galaxy Tab (Tablet)"; Filename: "{app}\GalaxyTab.bat"; Parameters: "tablet"; WorkingDir: "{app}"; IconFilename: "{app}\emulator\emulator.exe"; Comment: "Open the Galaxy Tab as a tablet"
Name: "{autodesktop}\Galaxy Tab (Takeover)"; Filename: "{app}\GalaxyTab.bat"; Parameters: "takeover"; WorkingDir: "{app}"; IconFilename: "{app}\emulator\emulator.exe"; Comment: "The Tab takes the whole screen until you exit (Ctrl+Alt+Q)"
Name: "{autodesktop}\Galaxy Tab (Desktop Takeover)"; Filename: "{app}\GalaxyTab.bat"; Parameters: "desktop-takeover"; WorkingDir: "{app}"; IconFilename: "{app}\emulator\emulator.exe"; Comment: "Desktop mode, full screen, until you exit (Ctrl+Alt+Q)"
Name: "{autodesktop}\Update Galaxy Tab"; Filename: "{app}\UPDATE.bat"; WorkingDir: "{app}"; Comment: "Check for Samsung updates for your Tab"
Name: "{group}\Galaxy Tab (Desktop)"; Filename: "{app}\GalaxyTab.bat"; Parameters: "desktop"; WorkingDir: "{app}"; IconFilename: "{app}\emulator\emulator.exe"
Name: "{group}\Galaxy Tab (Tablet)"; Filename: "{app}\GalaxyTab.bat"; Parameters: "tablet"; WorkingDir: "{app}"; IconFilename: "{app}\emulator\emulator.exe"
Name: "{group}\Galaxy Tab (Takeover)"; Filename: "{app}\GalaxyTab.bat"; Parameters: "takeover"; WorkingDir: "{app}"; IconFilename: "{app}\emulator\emulator.exe"
Name: "{group}\Galaxy Tab (Desktop Takeover)"; Filename: "{app}\GalaxyTab.bat"; Parameters: "desktop-takeover"; WorkingDir: "{app}"; IconFilename: "{app}\emulator\emulator.exe"
Name: "{group}\Update Galaxy Tab"; Filename: "{app}\UPDATE.bat"; WorkingDir: "{app}"
Name: "{group}\Galaxy Tab Guide"; Filename: "{sys}\notepad.exe"; Parameters: """{app}\README-INSTALL.md"""; WorkingDir: "{app}"
Name: "{group}\Credits"; Filename: "{sys}\notepad.exe"; Parameters: """{app}\CREDITS.txt"""; WorkingDir: "{app}"

[Run]
Filename: "{app}\GalaxyTab.bat"; Parameters: "desktop"; Description: "Open the Galaxy Tab now (first launch prepares it, a few minutes)"; Flags: postinstall skipifsilent unchecked

[UninstallDelete]
Type: filesandordirs; Name: "{app}"

#include "common.issinc"
