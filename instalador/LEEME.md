# SACTI-BACKUP — Instalador para portal (self-contained + ofuscado)

**Salida final:** `Output\SactiBackup_Setup_2026.11.23.exe` (~99 MB)
Un solo .exe. El cliente lo descarga del portal, lo ejecuta como administrador y queda instalado y programado.

## Dónde está cada cosa
- **En el repo (`SACTI.BACKUP\instalador\`)**: `build.ps1`, `Obfuscar.xml`, `SactiBackup.iss`, `sactibackup.ico`, este LEEME.
- **Fuera del repo (`C:\SACTI\SactiBackup-Build\`)**: carpeta de trabajo que genera el build (`app`, `obf` con `Mapping.txt`, `Output`). No se versiona.
- La versión del instalador la pasa `build.ps1` a Inno Setup (`/DMyAppVersion=`); no se edita el .iss.

## Qué hace el instalador
- Instala en `C:\SACTI\SACTIBACKUP` (carpeta escribible: la app guarda `SactiBackup.json` y `backup.log` junto al .exe).
- Incluye el runtime .NET 8 (self-contained): el cliente NO necesita instalar .NET.
- Registra la tarea programada **"SACTI Backup"** (`/sc onlogon /rl highest`) desde el propio instalador (ya elevado), para que el cliente no reciba un UAC extra.
- Crea accesos directos (Menú Inicio y, opcional, Escritorio) y entrada en *Agregar o quitar programas*.
- Al terminar abre la app para que el cliente capture su configuración.
- **No sobrescribe** `SactiBackup.json` ni `backup.log` al reinstalar/actualizar (no se incluyen en el paquete).
- Al desinstalar: elimina la tarea programada y limpia logs.

## El .exe está ofuscado (renombrado seguro, Obfuscar)
- Se ofusca la **lógica** (`Infrastructure`, `Domain`) — es el IP valioso (algoritmo de respaldo, FTP, licencia).
- Los **DTOs de `Entidades` (`Backup`, `RutaFireBirdBD`, `InstanciasSQL`) se excluyen**: se (de)serializan con
  `System.Text.Json` por nombre de propiedad (case-insensitive) y renombrarlos rompe `SactiBackup.json`
  con "The JSON property name ... collides". Excluir vía `SkipType` (SkipNamespace no funciona en esta versión).
- Se **excluyen** los formularios (`VistaPrincipal`, `Configuraciones`, `PwdConfirm`), `Program` y `Properties.*`,
  porque WinForms/DevExpress resuelven por nombre vía reflexión y renombrarlos rompe el diseñador y los .resx.
- Mapa de símbolos (para descifrar un stack trace ofuscado): `obf\Mapping.txt` — **no distribuir**, guardar en privado.

## Cómo reconstruir

**Usar siempre el script** (publica, ofusca, VALIDA y empaqueta; si algo falla se detiene y no genera instalador):

```
powershell -ExecutionPolicy Bypass -File C:\SACTI\SACTI.BACKUP\instalador\build.ps1 [-Version 2026.12.12] [-Publicar]
```

`-Publicar` sube el setup a Cloudflare R2 (bucket `sacti-descargas`, objeto `SACTI BACKUP SETUP.exe`), que es lo que
descarga el botón de la landing `respaldos.sacti.mx` (`https://descargas.sacti.mx/SACTI%20BACKUP%20SETUP.exe`),
y después descarga la URL pública y compara SHA256 contra el build. Requiere las variables de entorno de usuario
`R2_ACCESS_KEY_ID` y `R2_SECRET_ACCESS_KEY` (R2 API Token, Object Read & Write solo en `sacti-descargas`).
No hay que tocar ni redesplegar la landing.
Cloudflare guarda en caché esa URL hasta 4 h: con `CF_PURGE_TOKEN` (API token de zona sacti.mx, permiso Zone > Cache Purge)
y `CF_ZONE_ID` el script la purga solo; sin ellos avisa y hay que purgarla a mano (Caching > Purge Cache > Custom Purge > URL).

Valida: que no haya `dynamic` en el código, que el DLL ofuscado no use `RuntimeBinder`, y que formularios y DTOs
conserven su nombre (si agregas un formulario o DTO, agrégalo en `Obfuscar.xml` y en `$TiposQueNoSeOfuscan` de `build.ps1`).

Pasos manuales equivalentes (solo referencia):
Requiere: .NET SDK 8, Obfuscar (`dotnet tool install -g Obfuscar.GlobalTool`), Inno Setup 6.

```
# 1) Publicar self-contained
dotnet publish C:\SACTI\SACTI.BACKUP\SACTIBACKUP.csproj -c Release -r win-x64 --self-contained true ^
  -p:PublishSingleFile=false -p:DebugType=none -p:DebugSymbols=false -o C:\SACTI\SactiBackup-Build\app
# 2) Ofuscar (reemplaza la DLL de lógica)
obfuscar.console C:\SACTI\SACTI.BACKUP\instalador\Obfuscar.xml
copy /Y C:\SACTI\SactiBackup-Build\obf\SACTIBACKUP.dll C:\SACTI\SactiBackup-Build\app\SACTIBACKUP.dll
# 3) Compilar el instalador
"%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe" C:\SACTI\SACTI.BACKUP\instalador\SactiBackup.iss
```

## Verificado
- Metadatos del ensamblado ofuscado íntegros (carga con MetadataLoadContext: 90 tipos, 441 métodos).
- Formularios conservan su nombre original; lógica renombrada.
- El instalador compila y es un PE válido (producto "SACTI Backup", versión 2026.11.23).

## PENDIENTE antes de subir al portal (IMPORTANTE)
1. **Probar la instalación en una máquina/VM de prueba limpia** (no se probó en runtime en la máquina de build):
   - Ejecutar el setup como admin → confirmar que instala, crea la tarea y **abre la ventana de DevExpress sin error**.
   - Configurar una empresa de prueba y correr `ForzarRespaldoAhora.bat`; revisar correo y `backup.log`.
   - Probar una corrida con la instancia SQL apagada → debe llegar correo de ERROR y la nube NO debe tocarse.
   - Desinstalar → confirmar que se borra la tarea.
2. **Firmar el .exe** (Authenticode) para que SmartScreen/antivirus no lo bloqueen en los clientes. Sin firma, Windows mostrará "Editor desconocido".
3. **Quitar la contraseña del correo hardcodeada** en `BackupRunner.cs` (viaja dentro del .exe).
