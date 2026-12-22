; Installateur Windows d'IPTV Player (Inno Setup 6), compilé en CI après « flutter build windows ».
; Sans droits administrateur : installé dans %LOCALAPPDATA%\Programs\IPTV Player, comme l'ancienne version,
; qu'il remplace (fichiers Python et VLC retirés, ancienne entrée « Applications installées » supprimée).
; Les sources, profils et favoris de l'ancienne version (%APPDATA%\IPTVPlayer) sont repris au premier lancement.

#ifndef AppVersion
  #define AppVersion "4.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\dist"
#endif

[Setup]
AppId={{6F2C1E4A-9B7D-4C1E-A5F3-1D2B3C4D5E6F}
AppName=IPTV Player
AppVersion={#AppVersion}
AppVerName=IPTV Player {#AppVersion}
AppPublisher=Asvind
VersionInfoVersion={#AppVersion}
DefaultDirName={localappdata}\Programs\IPTV Player
DefaultGroupName=IPTV Player
DisableProgramGroupPage=yes
DirExistsWarning=no
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename=IPTV-Player-{#AppVersion}-Windows-Setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\IPTV-Player.exe
UninstallDisplayName=IPTV Player
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
ChangesAssociations=yes

[Languages]
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"

[Tasks]
Name: "desktopicon"; Description: "Créer un raccourci sur le Bureau"; GroupDescription: "Raccourcis :"

[InstallDelete]
; ancienne version (Python + VLC) installée au même endroit
Type: files; Name: "{app}\*.py"
Type: files; Name: "{app}\*.pyw"
Type: files; Name: "{app}\Installer.bat"
Type: files; Name: "{app}\LISEZMOI.txt"
Type: files; Name: "{app}\install.json"
Type: files; Name: "{app}\admin.html"
Type: files; Name: "{app}\exemple.m3u"
Type: filesandordirs; Name: "{app}\vlc"
Type: filesandordirs; Name: "{app}\__pycache__"
Type: files; Name: "{userprograms}\IPTV Player\Désinstaller IPTV Player.lnk"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\IPTV Player"; Filename: "{app}\IPTV-Player.exe"
Name: "{autodesktop}\IPTV Player"; Filename: "{app}\IPTV-Player.exe"; Tasks: desktopicon

[Registry]
; « Ouvrir avec → IPTV Player » pour les listes .m3u / .m3u8 (l'application par défaut ne change pas)
Root: HKCU; Subkey: "Software\Classes\IPTVPlayer.m3u"; ValueType: string; ValueName: ""; ValueData: "Liste M3U (IPTV Player)"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\IPTVPlayer.m3u"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "Liste M3U (IPTV Player)"
Root: HKCU; Subkey: "Software\Classes\IPTVPlayer.m3u\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\IPTV-Player.exe,0"
Root: HKCU; Subkey: "Software\Classes\IPTVPlayer.m3u\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\IPTV-Player.exe"" ""%1"""
Root: HKCU; Subkey: "Software\Classes\.m3u\OpenWithProgids"; ValueType: none; ValueName: "IPTVPlayer.m3u"; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.m3u8\OpenWithProgids"; ValueType: none; ValueName: "IPTVPlayer.m3u"; Flags: uninsdeletevalue
; ancienne entrée « Applications installées » de la version Python
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Uninstall\IPTVPlayer"; Flags: deletekey noerror

[Run]
Filename: "{app}\IPTV-Player.exe"; Description: "Lancer IPTV Player"; Flags: nowait postinstall skipifsilent
