[Setup]
AppId={{3D7C0A2C-0AD6-4EDE-9033-A2FF4461E78D}
AppName=JohhnySines
AppVersion={#AppVersion}
; Inno 6's default text; Inno 7's drops "version" from the Add/Remove Programs name.
AppVerName=JohhnySines version {#AppVersion}
AppPublisher=JohhnySines
PrivilegesRequired=lowest
CloseApplications=yes
RestartApplications=no
DefaultDirName={localappdata}\Programs\JohhnySines
DefaultGroupName=JohhnySines
DisableProgramGroupPage=yes
OutputBaseFilename=JohhnySines-Windows-{#AppArch}-Setup-{#AppVersion}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
SetupIconFile=..\..\runner\resources\app_icon.ico
; Installed files keep their real time; local times from a CI build in UTC put them hours ahead west of UTC.
TimeStampsInUTC=yes
#if AppArch == "x64"
  ArchitecturesAllowed=x64compatible
  ArchitecturesInstallIn64BitMode=x64compatible
#else
  ArchitecturesAllowed={#AppArch}
  ArchitecturesInstallIn64BitMode={#AppArch}
#endif

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#AppDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\JohhnySines"; Filename: "{app}\JohhnySines.exe"
Name: "{autodesktop}\JohhnySines"; Filename: "{app}\JohhnySines.exe"; Tasks: desktopicon

[Run]
; libVLC's plugin cache, made on the installed files: Inno rounds timestamps to
; two seconds, and libVLC trusts an entry only if the DLL's time and size match
; exactly. Without it the first player after launch loads all 360 plugins
; (spec 1.7).
Filename: "{app}\vlc-cache-gen.exe"; Parameters: """{app}\plugins"""; Flags: runhidden waituntilterminated
Filename: "{app}\JohhnySines.exe"; Description: "{cm:LaunchProgram,JohhnySines}"; Flags: nowait postinstall

[UninstallDelete]
Type: files; Name: "{app}\plugins\plugins.dat"
