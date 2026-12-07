; Inno Setup script for Doctori (Windows x64).
; Built by .github/workflows/build-windows.yml after `flutter build windows --release`.

#define AppName "دكتوري"
#define AppVersion "1.0.0"
#define AppExe "doctori.exe"

[Setup]
AppId={{8F3C2B7E-4D1A-4E55-9B7C-3A5D1F0E2B01}}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=Doctori
DefaultDirName={autopf64}\Doctori
DefaultGroupName=Doctori
DisableProgramGroupPage=yes
OutputDir=..\out
OutputBaseFilename=doctori-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin
UninstallDisplayIcon={app}\{#AppExe}
SetupIconFile=..\windows\runner\resources\app_icon.ico

[Languages]
Name: "arabic"; MessagesFile: "compiler:Languages\Arabic.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "إنشاء اختصار على سطح المكتب"; GroupDescription: "اختصارات:"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "vc_redist.x64.exe"; DestDir: "{tmp}"; Flags: deleteafterinstall

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{group}\إلغاء تثبيت {#AppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
; Visual C++ runtime needed by Flutter on machines that do not have it yet.
Filename: "{tmp}\vc_redist.x64.exe"; Parameters: "/install /quiet /norestart"; StatusMsg: "تثبيت مكتبات Visual C++..."; Flags: waituntilterminated
Filename: "{app}\{#AppExe}"; Description: "تشغيل {#AppName}"; Flags: nowait postinstall skipifsilent
