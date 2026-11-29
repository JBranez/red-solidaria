# QA.psm1 — Automatización de pruebas de Red Solidaria con TestSprite (CLI oficial).
# Compatible con Windows PowerShell 5.1 y PowerShell 7. Reutiliza scripts/RedSolidaria.Native.psm1.
# NUNCA imprime ni guarda contraseñas: se leen de %USERPROFILE%\.redsolidaria\<Owner>-<Repo>.env y de la sesión.

$script:QA = $null

# ───────────────────────────── utilidades básicas ─────────────────────────────
function Get-P {
    # Acceso seguro a propiedades anidadas: Get-P $obj 'a.b.c' → $null si algo falta.
    param($Obj, [string]$Path)
    $cur = $Obj
    foreach ($seg in $Path.Split('.')) {
        if ($null -eq $cur) { return $null }
        if ($cur -is [System.Collections.IDictionary]) { $cur = $cur[$seg]; continue }
        $p = $cur.PSObject.Properties[$seg]
        if ($null -eq $p) { return $null }
        $cur = $p.Value
    }
    return $cur
}

function Write-Utf8 {
    param([string]$Path, [string]$Text)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding($false)))
}

function Write-QA {
    param([string]$Message, [ValidateSet('INFO', 'OK', 'WARN', 'ERROR', 'STEP')][string]$Level = 'INFO')
    $color = @{ INFO = 'Gray'; OK = 'Green'; WARN = 'Yellow'; ERROR = 'Red'; STEP = 'Cyan' }[$Level]
    $prefix = @{ INFO = '   '; OK = ' ✔ '; WARN = ' ! '; ERROR = ' ✘ '; STEP = '▶ ' }[$Level]
    Write-Host ($prefix + $Message) -ForegroundColor $color
    if ($script:QA -and $script:QA.LogFile) {
        $line = '{0} [{1}] {2}' -f (Get-Date).ToString('s'), $Level, $Message
        [IO.File]::AppendAllText($script:QA.LogFile, $line + [Environment]::NewLine, (New-Object Text.UTF8Encoding($false)))
    }
}

function Initialize-QA {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [switch]$DryRun, [switch]$SinRed)
    $qaDir = Join-Path $Root 'qa'
    $cfg = Import-PowerShellDataFile -Path (Join-Path $qaDir 'qa.config.psd1')
    $ctx = @{
        Root = $Root; QaDir = $qaDir; Config = $cfg; DryRun = [bool]$DryRun; SinRed = [bool]$SinRed
        Estado = Join-Path $qaDir '.estado'; Evidencias = Join-Path $qaDir 'evidencias'
        Prd = Join-Path $qaDir 'prd'; LogFile = $null
    }
    foreach ($d in @($ctx.Estado, $ctx.Evidencias, (Join-Path $ctx.Estado 'prompts'))) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
    }
    $ctx.LogFile = Join-Path $ctx.Evidencias 'qa.log'
    $script:QA = $ctx
    Import-Module (Join-Path $Root 'scripts/RedSolidaria.Native.psm1') -Force -DisableNameChecking
    $ctx.Casos = Get-Content -LiteralPath (Join-Path $ctx.Prd 'casos.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    return $ctx
}

function Get-QAContext { return $script:QA }

# ───────────────────────────── secretos y URL ─────────────────────────────
function Read-EnvFile {
    param([string]$Path)
    $map = @{}
    if (Test-Path -LiteralPath $Path) {
        foreach ($line in [IO.File]::ReadAllLines($Path)) {
            if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)=(.*)$') { $map[$matches[1]] = $matches[2].Trim() }
        }
    }
    return $map
}

function Get-QASecrets {
    $cfg = $script:QA.Config
    $home_ = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
    $path = Join-Path (Join-Path $home_ '.redsolidaria') ('{0}-{1}.env' -f $cfg.Owner, $cfg.Repository)
    $map = Read-EnvFile -Path $path
    $map['__ruta'] = $path
    return $map
}

function Get-QABaseUrl {
    $s = Get-QASecrets
    $domain = $s['DOMAIN']
    if (-not $domain) { $domain = $script:QA.Config.Dominio }
    if (-not $domain) { throw 'No se pudo determinar el dominio. Define Dominio en qa/qa.config.psd1.' }
    return ('https://' + $domain.Trim().TrimEnd('/'))
}

function Get-QAPassword {
    # Devuelve la contraseña del usuario QA sin mostrarla. Admin: SEED_ADMIN_PASSWORD; demás: SEED_DEMO_PASSWORD.
    param([string]$Usuario)
    $s = Get-QASecrets
    if ($Usuario -eq 'admin') { return $s['SEED_ADMIN_PASSWORD'] }
    return $s['SEED_DEMO_PASSWORD']
}

# ───────────────────────────── TestSprite CLI ─────────────────────────────
function ConvertFrom-TSOutput {
    # El CLI puede anteponer líneas informativas; se parsea desde el primer '{' o '[' al inicio de línea.
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $m = [regex]::Match($Text, '(?m)^[\{\[]')
    if (-not $m.Success) { return $null }
    $body = $Text.Substring($m.Index)
    try { return ($body | ConvertFrom-Json) } catch { }
    # Respaldo: líneas JSON independientes (p. ej. eventos) → toma el último objeto de nivel superior.
    $last = $null
    foreach ($l in ($Text -split "`r?`n")) { if ($l.StartsWith('{')) { try { $last = $l | ConvertFrom-Json } catch { } } }
    return $last
}

function Invoke-TS {
    <#
      Ejecuta `testsprite` y devuelve { Code; Out; Err; Json }. Códigos de salida distintos de 0 NO lanzan excepción:
      el llamador decide (el CLI usa códigos con significado: 1 = pruebas fallidas, 7 = tiempo agotado, 12 = sin créditos…).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string[]]$Args_, [string]$StdIn, [switch]$NoJson)
    $cmd = Get-Command testsprite -ErrorAction SilentlyContinue
    if (-not $cmd) { throw "No se encontró 'testsprite'. Ejecuta: npm install -g @testsprite/testsprite-cli" }
    $all = @()
    if (-not $NoJson) { $all += @('--output', 'json') }
    if ($script:QA.DryRun) { $all += '--dry-run' }
    $all += $Args_
    $shown = ($all | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
    Write-QA ('testsprite ' + $shown) 'INFO'
    $p = @{ FilePath = $cmd.Source; ArgumentList = $all }
    if ($PSBoundParameters.ContainsKey('StdIn')) { $p['StandardInputText'] = $StdIn }
    $r = Invoke-RSNative @p
    $json = if ($NoJson) { $null } else { ConvertFrom-TSOutput $r.StdOut }
    return [pscustomobject]@{ Code = $r.ExitCode; Out = $r.StdOut; Err = $r.StdErr; Json = $json }
}

function Assert-QAPrerequisites {
    Write-QA 'Comprobando requisitos…' 'STEP'
    $node = Get-Command node -ErrorAction SilentlyContinue
    if (-not $node) { throw 'Falta Node.js (20.19+, 22.13+ o 24+). Instálalo desde https://nodejs.org y repite.' }
    $v = [version](& node --version).TrimStart('v')
    $ok = ($v.Major -eq 20 -and $v -ge [version]'20.19.0') -or ($v.Major -eq 22 -and $v -ge [version]'22.13.0') -or ($v.Major -ge 24)
    if (-not $ok) { throw "Node $v no es compatible con el CLI de TestSprite (se requiere 20.19+, 22.13+ o 24+)." }
    Write-QA "Node $v" 'OK'
    if (-not (Get-Command testsprite -ErrorAction SilentlyContinue)) {
        Write-QA 'Instalando @testsprite/testsprite-cli (global)…' 'INFO'
        $npm = (Get-Command npm -ErrorAction Stop).Source
        $r = Invoke-RSNative -FilePath $npm -ArgumentList @('install', '-g', '@testsprite/testsprite-cli@latest') -ShowOutput
        if ($r.ExitCode -ne 0) { throw ('npm install falló: ' + $r.StdErr) }
        $env:PATH = (& $npm prefix -g) + [IO.Path]::PathSeparator + $env:PATH
        if (-not (Get-Command testsprite -ErrorAction SilentlyContinue)) { throw 'testsprite quedó instalado pero no está en el PATH. Abre una consola nueva y repite.' }
    }
    $ver = Invoke-TS -Args_ @('--version') -NoJson
    Write-QA ('TestSprite CLI ' + $ver.Out.Trim()) 'OK'
}

function Connect-TestSprite {
    Write-QA 'Autenticando en TestSprite…' 'STEP'
    $st = Invoke-TS -Args_ @('auth', 'status')
    if ($st.Code -eq 0 -and -not $script:QA.DryRun) { Write-QA 'Credenciales de TestSprite ya configuradas.' 'OK'; }
    elseif ($script:QA.DryRun) { Write-QA '[DryRun] se omite la autenticación.' 'WARN'; return }
    else {
        if (-not $env:TESTSPRITE_API_KEY) {
            Write-QA 'Pega tu API key de TestSprite (se oculta al escribir y NO se guarda en el repositorio):' 'INFO'
            $sec = Read-Host -Prompt 'TESTSPRITE_API_KEY' -AsSecureString
            $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
            try { $env:TESTSPRITE_API_KEY = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
            finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
        }
        $s = Invoke-TS -Args_ @('setup', '--from-env', '--yes', '--no-agent', '--no-gitignore') -NoJson
        if ($s.Code -ne 0) { throw ('testsprite setup falló (¿API key válida?): ' + $s.Err + $s.Out) }
        Write-QA 'API key validada y guardada en tu perfil local de TestSprite.' 'OK'
    }
    $d = Invoke-TS -Args_ @('doctor')
    if ($d.Code -ne 0) { Write-QA ('testsprite doctor reportó problemas: ' + $d.Out) 'WARN' } else { Write-QA 'testsprite doctor: todo correcto.' 'OK' }
    $u = Invoke-TS -Args_ @('usage')
    if ($u.Code -eq 0 -and $u.Out) { Write-QA ('Créditos/plan: ' + (($u.Out -replace '\s+', ' ').Trim())) 'INFO' }
}

# ───────────────────────────── cuentas QA (verificación por API) ─────────────────────────────
function Test-QAAccounts {
    <# Inicia sesión por API con cada cuenta del proyecto para confirmar que existen y funcionan. No imprime claves. #>
    param([string[]]$Claves)
    Write-QA 'Verificando cuentas de prueba (login por API)…' 'STEP'
    $base = Get-QABaseUrl
    $res = @()
    foreach ($p in ($script:QA.Casos.proyectos | Where-Object { $_.usuario -and (-not $Claves -or $Claves -contains $_.clave) })) {
        $pwd_ = Get-QAPassword -Usuario $p.usuario
        $estado = 'SIN_CLAVE'; $cambiar = $false; $npermisos = 0
        if ($pwd_ -and -not $script:QA.DryRun -and -not $script:QA.SinRed) {
            try {
                $body = @{ username = $p.usuario; password = $pwd_ } | ConvertTo-Json -Compress
                $r = Invoke-RestMethod -Uri "$base/api/v1/auth/login" -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 30
                $estado = 'OK'; $cambiar = [bool](Get-P $r 'usuario.debe_cambiar_password'); $npermisos = @(Get-P $r 'usuario.permisos').Count
                if ($cambiar) { $estado = 'DEBE_CAMBIAR_CLAVE' }
            } catch {
                $code = if ($_.Exception.Response) { [int]$_.Exception.Response.StatusCode } else { 0 }
                $estado = if ($code -eq 401) { 'CREDENCIAL_INVALIDA' } elseif ($code -eq 423) { 'BLOQUEADA' } else { "ERROR_$code" }
            }
        } elseif ($script:QA.DryRun -or $script:QA.SinRed) { $estado = 'OK(sin red)' }
        $res += [pscustomobject]@{ Clave = $p.clave; Rol = $p.rol; Usuario = $p.usuario; Estado = $estado; Permisos = $npermisos }
        $lvl = if ($estado -like 'OK*') { 'OK' } else { 'WARN' }
        Write-QA ('{0,-4} {1,-15} {2,-15} {3}' -f $p.clave, $p.rol, $p.usuario, $estado) $lvl
    }
    return $res
}

# ───────────────────────────── VM de Azure: arranque, salud y respaldo ─────────────────────────────
function Get-QAAzureConfig {
    $path = Join-Path $HOME 'Documents\RedSolidaria-config.ps1'
    if (-not (Test-Path -LiteralPath $path)) { $path = Join-Path (Join-Path $HOME 'Documents') 'RedSolidaria-config.ps1' }
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    . $path   # define $SubscriptionId, $AzureResourceGroup, $AzureVmName, $ServerIp, $SshUser, $SshPort, $InitialKeyPath, $Domain
    return [pscustomobject]@{
        ServerIp = $ServerIp; SshUser = $SshUser; SshPort = $SshPort; KeyPath = $InitialKeyPath; Domain = $Domain
        ResourceGroup = $AzureResourceGroup; VmName = $AzureVmName
    }
}

function Test-QAHealth {
    param([int]$TimeoutSec = 20)
    $base = Get-QABaseUrl
    try {
        $h = Invoke-RestMethod -Uri "$base/health/db" -Method Get -TimeoutSec $TimeoutSec
        return ($h.estado -eq 'ok')
    } catch { return $false }
}

function Start-QAVmIfNeeded {
    Write-QA 'Comprobando que la aplicación en Azure responde…' 'STEP'
    if ($script:QA.DryRun -or $script:QA.SinRed) { Write-QA 'Modo sin red: se omite la comprobación de la VM.' 'WARN'; return }
    if (Test-QAHealth) { Write-QA ('La aplicación responde: ' + (Get-QABaseUrl)) 'OK'; return }
    Write-QA 'No responde: se intentará iniciar la VM con scripts/Start-RedSolidaria-Azure.ps1…' 'WARN'
    $start = Join-Path $script:QA.Root 'scripts/Start-RedSolidaria-Azure.ps1'
    & $start
    for ($i = 1; $i -le 36; $i++) {
        if (Test-QAHealth) { Write-QA 'La aplicación volvió a responder.' 'OK'; return }
        Start-Sleep -Seconds 10
    }
    throw 'La aplicación no respondió tras iniciar la VM (6 min). Revisa Azure o ejecuta scripts/Test-RedSolidaria-Azure.ps1.'
}

function Backup-QADatabase {
    <# Copia de seguridad de SQL Server (mejor esfuerzo) antes de generar datos de prueba. Queda en el volumen del contenedor. #>
    param([switch]$Omitir)
    Write-QA 'Respaldo de la base de datos antes de las pruebas…' 'STEP'
    if ($Omitir -or $script:QA.DryRun -or $script:QA.SinRed) { Write-QA 'Respaldo omitido.' 'WARN'; return }
    $az = Get-QAAzureConfig
    $key = if ($az) { $az.KeyPath } else { $null }
    if (-not $az -or -not $key -or -not (Test-Path -LiteralPath $key)) {
        Write-QA 'No se encontró ~/Documents/RedSolidaria-config.ps1 o la clave SSH: no se puede respaldar automáticamente.' 'WARN'
        if ((Read-Host '¿Continuar SIN respaldo? Escribe SI para continuar') -ne 'SI') { throw 'Cancelado por el usuario.' }
        return
    }
    $remote = @'
set -e
SQLCMD=""
for p in /opt/mssql-tools18/bin/sqlcmd /opt/mssql-tools/bin/sqlcmd; do if [ -x "$p" ]; then SQLCMD="$p"; break; fi; done
if [ -z "$SQLCMD" ]; then echo "SQLCMD_NO_ENCONTRADO"; exit 3; fi
TS=$(date +%Y%m%d_%H%M%S)
F="/var/opt/mssql/data/RedSolidaria_preQA_${TS}.bak"
"$SQLCMD" -S localhost -U sa -P "$MSSQL_SA_PASSWORD" -C -b -Q "BACKUP DATABASE [RedSolidaria] TO DISK = N'${F}' WITH INIT, CHECKSUM"
echo "BACKUP_OK ${F}"
echo FIN
'@ -replace "`r`n", "`n"
    $sshArgs = @('-i', $key, '-p', "$($az.SshPort)", '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=accept-new', '-o', 'ConnectTimeout=20',
        ("$($az.SshUser)@$($az.ServerIp)"), 'docker exec -i red-solidaria-sql bash -s')
    $r = Invoke-RSNative -FilePath (Get-Command ssh -ErrorAction Stop).Source -ArgumentList $sshArgs -StandardInputText $remote
    if ($r.ExitCode -eq 0 -and $r.StdOut -match 'BACKUP_OK\s+(\S+)') {
        Write-QA ('Respaldo creado dentro del contenedor SQL: ' + $matches[1]) 'OK'
        Write-Utf8 (Join-Path $script:QA.Estado 'ultimo-respaldo.txt') ($matches[1] + "`n")
        return
    }
    Write-QA ('No se pudo respaldar (código {0}). Detalle: {1}' -f $r.ExitCode, (($r.StdErr + ' ' + $r.StdOut) -replace '\s+', ' ').Trim()) 'WARN'
    Write-QA 'Si falló por SSH, actualiza tu IP con scripts/Update-RedSolidaria-AzureSSH.ps1.' 'INFO'
    if ((Read-Host '¿Continuar SIN respaldo? Escribe SI para continuar') -ne 'SI') { throw 'Cancelado: sin respaldo no se generan datos de prueba.' }
}

Export-ModuleMember -Function Get-P, Write-Utf8, Write-QA, Initialize-QA, Get-QAContext, Read-EnvFile, Get-QASecrets, Get-QABaseUrl, Get-QAPassword,
    ConvertFrom-TSOutput, Invoke-TS, Assert-QAPrerequisites, Connect-TestSprite, Test-QAAccounts, Get-QAAzureConfig, Test-QAHealth,
    Start-QAVmIfNeeded, Backup-QADatabase
