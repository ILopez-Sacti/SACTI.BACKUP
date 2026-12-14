# Genera el instalador de SACTI-BACKUP: publicar -> ofuscar -> validar -> empaquetar.
# Si cualquier validacion falla, se detiene y NO genera instalador.
# Uso:  powershell -ExecutionPolicy Bypass -File C:\SACTI\SACTI.BACKUP\instalador\build.ps1 [-Version 2026.12.12] [-Publicar]
#   -Publicar  sube el instalador a Cloudflare R2 (lo que descarga la landing respaldos.sacti.mx)
#              y verifica que la URL publica entregue exactamente el archivo generado.
#              Requiere variables de entorno R2_ACCESS_KEY_ID y R2_SECRET_ACCESS_KEY
#              (R2 API Token con Object Read & Write sobre el bucket sacti-descargas).
param(
    [string]$Version = (Get-Date -Format 'yyyy.MM.dd'),
    [switch]$Publicar
)

$ErrorActionPreference = 'Stop'
$Root    = 'C:\SACTI\SactiBackup-Build'          # carpeta de trabajo: app, obf, Output (no va a git)
$Repo    = $PSScriptRoot                         # instalador\ dentro del repo SACTI.BACKUP
$Src     = Split-Path $PSScriptRoot -Parent
$App     = Join-Path $Root 'app'
$Obf     = Join-Path $Root 'obf'
$Iss     = Join-Path $Repo 'SactiBackup.iss'
$Iscc    = Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe'

# Tipos que se resuelven POR NOMBRE en runtime (WinForms/DevExpress, System.Text.Json).
# Deben salir del ofuscador con su nombre original. Si agregas un formulario o DTO, agregalo
# aqui Y en Obfuscar.xml.
$TiposQueNoSeOfuscan = @(
    'SACTIBACKUP.Program',
    'SACTIBACKUP.VistaPrincipal',
    'SACTIBACKUP.Configuraciones',
    'SACTIBACKUP.PwdConfirm',
    'SACTIBACKUP.Entidades.Backup',
    'SACTIBACKUP.Entidades.RutaFireBirdBD',
    'SACTIBACKUP.Entidades.InstanciasSQL'
)

function Stop-Build([string]$msg) {
    Write-Host ''
    Write-Host "BUILD DETENIDO: $msg" -ForegroundColor Red
    if (-not $script:InstaladorListo) { Write-Host 'No se genero instalador.' -ForegroundColor Red }
    exit 1
}
function Write-Paso([string]$msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Write-Ok([string]$msg)   { Write-Host "    OK  $msg" -ForegroundColor Green }

# ---------------------------------------------------------------------------
# 1) Validacion del codigo fuente (antes de compilar)
# ---------------------------------------------------------------------------
Write-Paso 'Validando codigo fuente contra patrones que rompen con la ofuscacion'
$cs = Get-ChildItem $Src -Recurse -Filter *.cs |
      Where-Object { $_.FullName -notmatch '\\(obj|bin|publish)\\' }

# 'dynamic' resuelve miembros por NOMBRE en runtime; el ofuscador renombra -> RuntimeBinderException
# (asi fallo "'A.F' does not contain a definition for 'Save'").
$hallazgos = $cs | Select-String -Pattern '\bdynamic\b' |
             Where-Object { $_.Line -notmatch '^\s*//' }
if ($hallazgos) {
    $hallazgos | ForEach-Object { Write-Host "    $($_.Path):$($_.LineNumber): $($_.Line.Trim())" -ForegroundColor Yellow }
    Stop-Build "se encontro 'dynamic' en el codigo. Usa tipos concretos (p.ej. JObject con indexadores)."
}
Write-Ok "sin 'dynamic' ($($cs.Count) archivos revisados)"

# ---------------------------------------------------------------------------
# 2) Publicar self-contained
# ---------------------------------------------------------------------------
Write-Paso 'Publicando (Release, win-x64, self-contained)'
dotnet publish "$Src\SACTIBACKUP.csproj" -c Release -r win-x64 --self-contained true `
    -p:PublishSingleFile=false -p:DebugType=none -p:DebugSymbols=false -o $App -nologo -v q
if ($LASTEXITCODE -ne 0) { Stop-Build 'fallo dotnet publish.' }
Write-Ok 'publicado'

# ---------------------------------------------------------------------------
# 3) Ofuscar
# ---------------------------------------------------------------------------
Write-Paso 'Ofuscando'
if (Test-Path $Obf) { Remove-Item $Obf -Recurse -Force }
obfuscar.console (Join-Path $Repo 'Obfuscar.xml')
if ($LASTEXITCODE -ne 0) { Stop-Build 'fallo Obfuscar.' }
$dllObf  = Join-Path $Obf 'SACTIBACKUP.dll'
$mapping = Join-Path $Obf 'Mapping.txt'
if (-not (Test-Path $dllObf))  { Stop-Build "Obfuscar no genero $dllObf" }
if (-not (Test-Path $mapping)) { Stop-Build "Obfuscar no genero $mapping" }
Write-Ok 'ofuscado'

# ---------------------------------------------------------------------------
# 4) Validar el binario ofuscado
# ---------------------------------------------------------------------------
Write-Paso 'Validando binario ofuscado'
$bytes = [System.IO.File]::ReadAllBytes($dllObf)
$ascii = [System.Text.Encoding]::ASCII.GetString($bytes)

# El DLL no debe usar el binder de C# dinamico (llamadas por nombre en runtime).
foreach ($patron in @('RuntimeBinder', 'CSharpArgumentInfo')) {
    if ($ascii.Contains($patron)) {
        Stop-Build "el DLL ofuscado referencia '$patron' (uso de dynamic). Fallaria en el cliente."
    }
}
Write-Ok 'sin RuntimeBinder'

# Los tipos que se resuelven por nombre deben haberse quedado sin ofuscar.
$map = Get-Content $mapping -Raw
foreach ($t in $TiposQueNoSeOfuscan) {
    $regla = [regex]::Escape("[SACTIBACKUP]$t skipped:")
    if ($map -notmatch $regla) {
        Stop-Build "el tipo $t fue ofuscado. Debe estar excluido con SkipType en Obfuscar.xml."
    }
}
Write-Ok "$($TiposQueNoSeOfuscan.Count) tipos por-nombre conservan su nombre"

# ---------------------------------------------------------------------------
# 5) Reemplazar el DLL y verificar que el que se empaqueta es el ofuscado
# ---------------------------------------------------------------------------
$dllApp = Join-Path $App 'SACTIBACKUP.dll'
Copy-Item $dllObf $dllApp -Force
if ((Get-FileHash $dllObf).Hash -ne (Get-FileHash $dllApp).Hash) {
    Stop-Build 'el DLL en app\ no coincide con el ofuscado.'
}
Write-Ok 'DLL ofuscado copiado a app\'

# ---------------------------------------------------------------------------
# 6) Version + instalador
# ---------------------------------------------------------------------------
Write-Paso "Generando instalador version $Version"

if (-not (Test-Path $Iscc)) { Stop-Build "no se encontro Inno Setup en $Iscc" }
foreach ($d in 'app','Output') { New-Item -ItemType Directory -Force (Join-Path $Root $d) | Out-Null }
& $Iscc $Iss /Q "/DMyAppVersion=$Version"
if ($LASTEXITCODE -ne 0) { Stop-Build 'fallo Inno Setup.' }

$script:InstaladorListo = $true
$setup = Get-ChildItem (Join-Path $Root 'Output') -Filter *.exe | Sort-Object LastWriteTime -Descending | Select-Object -First 1
Write-Host ''
Write-Host "INSTALADOR OK: $($setup.FullName)  ($([math]::Round($setup.Length/1MB,1)) MB, v$Version)" -ForegroundColor Green
Write-Host 'Mapping.txt (privado, NO distribuir): ' $mapping

if (-not $Publicar) {
    Write-Host 'No se publico (usa -Publicar para subirlo a descargas.sacti.mx).' -ForegroundColor Yellow
    exit 0
}

# ---------------------------------------------------------------------------
# 7) Publicar en Cloudflare R2 y verificar lo que descarga el publico
# ---------------------------------------------------------------------------
$R2Account   = 'a8716340ca6baa06ae0e132ea6763700'
$R2Bucket    = 'sacti-descargas'
$R2Objeto    = 'SACTI%20BACKUP%20SETUP.exe'          # nombre EXACTO al que apunta la landing
$UrlR2       = "https://$R2Account.r2.cloudflarestorage.com/$R2Bucket/$R2Objeto"
$UrlPublica  = "https://descargas.sacti.mx/$R2Objeto"
$Curl        = Join-Path $env:SystemRoot 'System32\curl.exe'

function Get-EnvVar([string]$n) {
    $v = [Environment]::GetEnvironmentVariable($n, 'Process')
    if (-not $v) { $v = [Environment]::GetEnvironmentVariable($n, 'User') }
    if (-not $v) { $v = [Environment]::GetEnvironmentVariable($n, 'Machine') }
    return $v
}
$keyId  = Get-EnvVar 'R2_ACCESS_KEY_ID'
$secret = Get-EnvVar 'R2_SECRET_ACCESS_KEY'
if (-not $keyId -or -not $secret) {
    Stop-Build 'faltan las variables de entorno R2_ACCESS_KEY_ID / R2_SECRET_ACCESS_KEY. El instalador SI se genero, pero no se publico.'
}

Write-Paso "Publicando en R2 ($R2Bucket/SACTI BACKUP SETUP.exe)"
$hashLocal = (Get-FileHash $setup.FullName -Algorithm SHA256).Hash

# Credenciales en un config temporal (-K) para que no aparezcan en la linea de comandos.
# Se escribe SIN BOM (con BOM curl rechaza la opcion 'user') y se borra al terminar.
$cfgFile = Join-Path $env:TEMP ("r2_" + [guid]::NewGuid().ToString('N') + '.cfg')
try {
    [System.IO.File]::WriteAllText($cfgFile, "user = `"$($keyId):$($secret)`"`n", (New-Object System.Text.UTF8Encoding($false)))
    $codigo = & $Curl -sS -K $cfgFile --aws-sigv4 'aws:amz:auto:s3' `
        -H 'x-amz-content-sha256: UNSIGNED-PAYLOAD' -H 'Content-Type: application/octet-stream' `
        -T $setup.FullName -o NUL -w '%{http_code}' $UrlR2
}
finally {
    Remove-Item $cfgFile -Force -ErrorAction SilentlyContinue
}
if ($LASTEXITCODE -ne 0 -or $codigo -ne '200') {
    Stop-Build "R2 rechazo la subida (HTTP $codigo). Revisa el token R2. Lo publicado NO cambio."
}
Write-Ok 'subido a R2'

# La URL publica pasa por la cache de Cloudflare (max-age 4 h): sin purga se sigue entregando la version anterior.
# Purga automatica si existen CF_PURGE_TOKEN (API token de zona sacti.mx con permiso Cache Purge) y CF_ZONE_ID.
$purgeToken = Get-EnvVar 'CF_PURGE_TOKEN'
$zoneId     = Get-EnvVar 'CF_ZONE_ID'
$urlVerificar = $UrlPublica
if ($purgeToken -and $zoneId) {
    Write-Paso 'Purgando cache de Cloudflare para la URL publica'
    $body = Join-Path $env:TEMP ("purge_" + [guid]::NewGuid().ToString('N') + '.json')
    $hdr  = Join-Path $env:TEMP ("purge_" + [guid]::NewGuid().ToString('N') + '.cfg')
    try {
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($body, "{`"files`":[`"$UrlPublica`"]}", $utf8)
        [System.IO.File]::WriteAllText($hdr, "header = `"Authorization: Bearer $purgeToken`"`n", $utf8)
        $resp = & $Curl -sS -K $hdr -X POST -H 'Content-Type: application/json' --data-binary "@$body" `
            "https://api.cloudflare.com/client/v4/zones/$zoneId/purge_cache"
    }
    finally {
        Remove-Item $body, $hdr -Force -ErrorAction SilentlyContinue
    }
    if (($resp -join '') -notmatch '"success"\s*:\s*true') {
        Stop-Build "la purga de cache fallo: $resp. El archivo SI esta en R2; purga la URL a mano en Cloudflare."
    }
    Write-Ok 'cache purgada'
    Start-Sleep -Seconds 5
}
else {
    # Sin token de purga: se verifica el origen saltando la cache (?v=) y se avisa.
    $urlVerificar = "$UrlPublica`?v=$($hashLocal.Substring(0,12))"
}

Write-Paso 'Verificando la descarga publica'
$tmp = Join-Path $env:TEMP 'sactibackup_verificacion.exe'
& $Curl -sS -f -o $tmp $urlVerificar
if ($LASTEXITCODE -ne 0) { Stop-Build "no se pudo descargar $urlVerificar para verificar." }
$hashPublico = (Get-FileHash $tmp -Algorithm SHA256).Hash
Remove-Item $tmp -Force
if ($hashPublico -ne $hashLocal) {
    Stop-Build "la URL publica NO entrega el instalador recien generado (SHA256 distinto)."
}
Write-Ok "la URL publica entrega este build (SHA256 $($hashLocal.Substring(0,16))...)"
Write-Host ''
Write-Host "PUBLICADO: $UrlPublica  (v$Version)" -ForegroundColor Green
if (-not ($purgeToken -and $zoneId)) {
    Write-Host ''
    Write-Host 'AVISO: R2 ya tiene este build, pero la cache de Cloudflare puede entregar la version ANTERIOR hasta 4 h.' -ForegroundColor Yellow
    Write-Host '       Purga ya la URL en Cloudflare (Caching > Purge Cache > Custom Purge > URL) o configura' -ForegroundColor Yellow
    Write-Host '       CF_PURGE_TOKEN y CF_ZONE_ID para que este script la purgue solo.' -ForegroundColor Yellow
}
