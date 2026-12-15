; Instalador de Windows para Reproductor Inteligente
; Requiere Inno Setup 6: https://jrsoftware.org/isdl.php
;
; Uso:
;   1) flutter build windows --release
;   2) ISCC.exe installer_windows.iss
; (o ejecuta build_installer_windows.cmd)

#define MyAppName "Reproductor Inteligente"
#define MyAppVersion "1.0.2"
#define MyAppPublisher "Rhenzo160"
#define MyAppExeName "reproductor_2.exe"
#define MyAppUrl "https://github.com/Rhenzo160/ProyectoIA"

[Setup]
AppId={{A7D6F8A2-3B41-4E9C-9D2F-8C1B5E4A7F20}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppUrl}
AppSupportURL={#MyAppUrl}
AppUpdatesURL={#MyAppUrl}/releases
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
; Salida del instalador
OutputDir=build\installer
OutputBaseFilename=ReproductorInteligente-Setup-{#MyAppVersion}-windows-x64
SetupIconFile=windows\runner\resources\app_icon.ico
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\{#MyAppExeName}

[Languages]
Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; Copia TODO el build de Release (exe, dlls, data/, plugins, libmpv, ANGLE).
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
