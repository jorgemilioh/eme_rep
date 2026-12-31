; Instalador de Windows, solo para el usuario actual: no pide permisos de administrador.
; Antes hay que compilar la app: flutter build windows --release --split-debug-info=build/simbolos
;   ISCC.exe /DVersion=0.15.0 "/DRuntime=<carpeta Microsoft.VC145.CRT>" windows\instalador.iss
#define App "Eme Rep"
#define Exe "EmeRep.exe"

[Setup]
; Identifica la app para actualizarla y quitarla: no cambia nunca.
AppId={{6E0E6E2B-52C8-4B0B-9D2C-0E3E9C5B7A41}
AppName={#App}
AppVersion={#Version}
AppVerName={#App} {#Version}
AppPublisher={#App}
VersionInfoVersion={#Version}
DefaultDirName={autopf}\{#App}
PrivilegesRequired=lowest
DisableProgramGroupPage=yes
DisableDirPage=auto
DisableReadyPage=yes
DisableWelcomePage=no
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=..\entregas
OutputBaseFilename=EmeRep-{#Version}-instalador
SourceDir=.
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#Exe}
UninstallDisplayName={#App}
WizardStyle=modern
WizardImageFile=instalador\lateral-100.png,instalador\lateral-150.png,instalador\lateral-200.png
WizardSmallImageFile=instalador\esquina-100.png,instalador\esquina-150.png,instalador\esquina-200.png
Compression=lzma2/ultra64
SolidCompression=yes
; Si está abierta, la cierra para poder cambiar sus archivos.
CloseApplications=yes
RestartApplications=no
ChangesAssociations=yes

[Languages]
Name: es; MessagesFile: compiler:Languages\Spanish.isl

[Messages]
es.WelcomeLabel2=Se instalará [name/ver] solo en esta cuenta de Windows, sin permisos de administrador.%n%nSi ya estaba instalado, se actualiza: la biblioteca, las favoritas y las listas siguen igual.

[Tasks]
Name: escritorio; Description: Poner un icono en el escritorio; Flags: unchecked

[Files]
Source: ..\build\windows\x64\runner\Release\*; DestDir: {app}; Flags: ignoreversion recursesubdirs
; Las tres de Microsoft que necesita el motor y que no tiene cualquier PC.
Source: {#Runtime}\msvcp140.dll; DestDir: {app}; Flags: ignoreversion
Source: {#Runtime}\vcruntime140.dll; DestDir: {app}; Flags: ignoreversion
Source: {#Runtime}\vcruntime140_1.dll; DestDir: {app}; Flags: ignoreversion

[Icons]
; El mismo identificador que main.cpp.
Name: {autoprograms}\{#App}; Filename: {app}\{#Exe}; AppUserModelID: EmeRep
Name: {autodesktop}\{#App}; Filename: {app}\{#Exe}; AppUserModelID: EmeRep; Tasks: escritorio

[Registry]
; Los temas se abren con doble clic.
Root: HKA; Subkey: Software\Classes\.tema; ValueType: string; ValueData: EmeRep.tema; Flags: uninsdeletevalue
Root: HKA; Subkey: Software\Classes\EmeRep.tema; ValueType: string; ValueData: Tema de {#App}; Flags: uninsdeletekey
Root: HKA; Subkey: Software\Classes\EmeRep.tema\DefaultIcon; ValueType: string; ValueData: "{app}\{#Exe},0"
Root: HKA; Subkey: Software\Classes\EmeRep.tema\shell\open\command; ValueType: string; ValueData: """{app}\{#Exe}"" ""%1"""

[Run]
Filename: {app}\{#Exe}; Description: Abrir {#App}; Flags: nowait postinstall skipifsilent

[Code]
{ Los datos se quedan, salvo que se pida lo contrario. Nunca se tocan la música ni los temas. }
procedure CurUninstallStepChanged(Step: TUninstallStep);
begin
  if (Step = usPostUninstall) and not UninstallSilent then
    if DirExists(ExpandConstant('{userappdata}\dev.reproductor\Reproductor')) then
      if MsgBox('¿Borrar también las favoritas, las listas y los ajustes?' + #13#10#13#10 +
          'La música y los temas no se tocan. Lo borrado no se puede recuperar.',
          mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
      begin
        DelTree(ExpandConstant('{userappdata}\dev.reproductor\Reproductor'), True, True, True);
        { Solo si queda vacía. }
        RemoveDir(ExpandConstant('{userappdata}\dev.reproductor'));
      end;
end;
