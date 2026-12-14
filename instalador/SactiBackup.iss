; ============================================================
;  Instalador SACTI-BACKUP  (self-contained .NET 8, ofuscado)
;  Genera: Output\SactiBackup_Setup_<version>.exe
; ============================================================

#define MyAppName "SACTIBACKUP"
#ifndef MyAppVersion
  #define MyAppVersion "0.0.0"
#endif
#define MyAppPublisher "SACTI"
#define MyAppExe "SACTIBACKUP.exe"
#define MyTaskName "SACTI Backup"

[Setup]
AppId={{E5DEE0B1-0BFA-4F1A-BF04-FC4C94C9C903}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
; En Panel de control se muestra solo "SACTIBACKUP" (sin version ni fecha).
AppVerName={#MyAppName}
AppPublisher={#MyAppPublisher}
; Carpeta FIJA y escribible: la app guarda SactiBackup.json y backup.log junto al exe.
DefaultDirName=C:\SACTI\SACTIBACKUP
DisableDirPage=no
DefaultGroupName={#MyAppName}
AllowNoIcons=yes
; Requiere admin: crear C:\SACTI y registrar la tarea programada.
PrivilegesRequired=admin
OutputDir=C:\SACTI\SactiBackup-Build\Output
OutputBaseFilename=SACTI BACKUP SETUP
SetupIconFile=sactibackup.ico
UninstallDisplayIcon={app}\{#MyAppExe}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
; Deja que el instalador cierre la app si esta abierta.
CloseApplicationsFilter=SACTIBACKUP.exe

[Languages]
Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"

[Tasks]
Name: "desktopicon"; Description: "Crear un acceso directo en el Escritorio"; GroupDescription: "Accesos directos adicionales:"

[Files]
; Todo el publish self-contained (incluye el runtime .NET 8).
Source: "C:\SACTI\SactiBackup-Build\app\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion
; NOTA: no se incluye SactiBackup.json ni backup.log: la configuracion del cliente se conserva.

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExe}"
Name: "{group}\Desinstalar {#MyAppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExe}"; Tasks: desktopicon

[Run]
; 1) Registrar la tarea programada (inicio con Windows, privilegios altos).
;    Se hace desde el instalador (ya elevado) para que el cliente no reciba un UAC extra al abrir la app.
Filename: "{sys}\schtasks.exe"; \
  Parameters: "/create /tn ""{#MyTaskName}"" /tr ""\""{app}\{#MyAppExe}\"""" /sc onlogon /rl highest /f"; \
  Flags: runhidden waituntilterminated; \
  StatusMsg: "Registrando el inicio automatico con Windows..."
; 2) Abrir la app para que el cliente capture su configuracion.
Filename: "{app}\{#MyAppExe}"; Description: "Abrir SACTIBACKUP para configurarlo ahora"; \
  Flags: postinstall nowait skipifsilent

[UninstallRun]
; Quitar la tarea programada al desinstalar.
Filename: "{sys}\schtasks.exe"; Parameters: "/delete /tn ""{#MyTaskName}"" /f"; \
  Flags: runhidden; RunOnceId: "DelSactiBackupTask"

[UninstallDelete]
; Limpieza de archivos que genera la app en tiempo de ejecucion.
Type: files; Name: "{app}\backup.log"
Type: files; Name: "{app}\scheduler.log"
Type: filesandordirs; Name: "{app}\_respaldo_previo"

[Code]
// Antes de copiar archivos: cerrar la app y detener su tarea programada,
// para que el .exe NO quede bloqueado y el instalador pueda reemplazarlo.
// (Sin esto, si la app esta corriendo, la actualizacion deja el exe viejo.)
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ResultCode: Integer;
begin
  Exec(ExpandConstant('{sys}\schtasks.exe'), '/end /tn "SACTI Backup"', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/f /im SACTIBACKUP.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Sleep(800);
  Result := '';
end;
