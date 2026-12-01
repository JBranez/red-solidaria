# Red Solidaria - instalacion y conexion completa desde otra PC.
# Pega este bloque completo en Windows PowerShell 5.1.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if ($PSVersionTable.PSVersion -lt [version]'5.1') { throw 'Se requiere Windows PowerShell 5.1 o posterior.' }
if (-not $env:WINDIR) { throw 'Este script requiere Windows.' }

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
function Get-SsmsPath {
    $candidates = @(
        "$env:ProgramFiles\Microsoft SQL Server Management Studio 22\Release\Common7\IDE\SSMS.exe",
        "$env:ProgramFiles\Microsoft SQL Server Management Studio 21\Release\Common7\IDE\SSMS.exe",
        "$env:ProgramFiles\Microsoft SQL Server Management Studio 20\Common7\IDE\Ssms.exe"
    )
    return ($candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1)
}
function Get-MissingDependencies {
    $missing = @()
    if (-not (Get-Command az -ErrorAction SilentlyContinue)) { $missing += 'Azure CLI' }
    if (-not (Get-Command ssh.exe -ErrorAction SilentlyContinue) -or -not (Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue)) { $missing += 'Windows OpenSSH Client' }
    if (-not (Get-SsmsPath)) { $missing += 'SSMS 20+' }
    return $missing
}

$missing = @(Get-MissingDependencies)
if ($missing.Count -gt 0) {
    Write-Host ('Se instalaran: ' + ($missing -join ', ')) -ForegroundColor Yellow
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        Start-Process 'ms-windows-store://pdp/?ProductId=9NBLGGH4NNS1'
        throw 'Instala App Installer desde Microsoft Store y vuelve a pegar este bloque.'
    }
$installCode = @'
$ErrorActionPreference = 'Stop'
$winget = Get-Command winget.exe -ErrorAction Stop
if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    & $winget.Source install --exact --id Microsoft.AzureCLI --accept-source-agreements --accept-package-agreements --silent
    if ($LASTEXITCODE -ne 0) { throw 'winget no pudo instalar Azure CLI.' }
}
$ssmsCandidates = @("$env:ProgramFiles\Microsoft SQL Server Management Studio 22\Release\Common7\IDE\SSMS.exe", "$env:ProgramFiles\Microsoft SQL Server Management Studio 21\Release\Common7\IDE\SSMS.exe", "$env:ProgramFiles\Microsoft SQL Server Management Studio 20\Common7\IDE\Ssms.exe")
if (-not ($ssmsCandidates | Where-Object { Test-Path -LiteralPath $_ })) {
    & $winget.Source install --exact --id Microsoft.SQLServerManagementStudio.22 --accept-source-agreements --accept-package-agreements --silent
    if ($LASTEXITCODE -ne 0) { throw 'winget no pudo instalar SSMS.' }
}
if (-not (Get-Command ssh.exe -ErrorAction SilentlyContinue) -or -not (Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue)) {
    $capability = Get-WindowsCapability -Online -Name 'OpenSSH.Client~~~~0.0.1.0'
    if ($capability.State -ne 'Installed') {
        $result = Add-WindowsCapability -Online -Name 'OpenSSH.Client~~~~0.0.1.0'
        if ($result.RestartNeeded) { throw 'Windows requiere reiniciarse para completar OpenSSH. Reinicia y vuelve a pegar este bloque.' }
    }
}
'@
    if (Test-IsAdministrator) {
        & ([scriptblock]::Create($installCode))
    } else {
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($installCode))
        $installer = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',$encoded) -Verb RunAs -WindowStyle Hidden -Wait -PassThru
        if ($installer.ExitCode -ne 0) { throw "La instalacion elevada fallo (codigo $($installer.ExitCode)). Si OpenSSH pidio reinicio, reinicia y repite." }
    }
    $machinePath = [Environment]::GetEnvironmentVariable('Path','Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path','User')
    $env:Path = @($machinePath,$userPath) -join ';'
    $programFilesX86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    foreach ($candidate in @("$env:ProgramFiles\Microsoft SDKs\Azure\CLI2\wbin", "$programFilesX86\Microsoft SDKs\Azure\CLI2\wbin", "$env:WINDIR\System32\OpenSSH")) {
        if ($candidate -and (Test-Path -LiteralPath $candidate) -and (($env:Path -split ';') -notcontains $candidate)) { $env:Path = "$candidate;$env:Path" }
    }
}
$stillMissing = @(Get-MissingDependencies)
if ($stillMissing.Count -gt 0) { throw ('No se instalaron: ' + ($stillMissing -join ', ') + '. Reinicia si Windows lo requiere y repite.') }
Write-Host 'Dependencias listas. Azure iniciara sesion en el navegador; completa tu cuenta y MFA.' -ForegroundColor Green

# Valores de infraestructura del proyecto; no son contrasenas.
$SubscriptionId = '09054927-5863-4fae-acf8-558d72a271ac'
$TenantId = '966233e3-0b75-4c77-877a-d9b70a69ea01'
$ResourceGroup = 'rg-redsolidaria'
$VmName = 'vm-redsolidaria'
$NsgName = 'nsg-redsolidaria'
$NsgRuleName = 'Allow-SSH-My-IP'
$HostName = 'redsolidaria-jbranez.chilecentral.cloudapp.azure.com'
$SshUser = 'azureuser'
$Database = 'RedSolidaria'
$SqlUser = 'sa'
$LocalPort = 14333
while (Get-NetTCPConnection -LocalPort $LocalPort -State Listen -ErrorAction SilentlyContinue) { $LocalPort++ }

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Mantiene la sesión del conector aislada de la configuración global de Azure CLI.
$azureConfigDir = Join-Path $env:LOCALAPPDATA 'RedSolidaria-Connect\AzureConfig'
New-Item -ItemType Directory -Path $azureConfigDir -Force | Out-Null
$env:AZURE_CONFIG_DIR = $azureConfigDir

function Invoke-AzChecked {
    param([Parameter(Mandatory)][string[]]$Arguments)
    $result = & az @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Azure CLI falló (exit $LASTEXITCODE): $($result -join [Environment]::NewLine)"
    }
    return ($result -join [Environment]::NewLine)
}

$az = Get-Command az -ErrorAction SilentlyContinue
$ssh = Get-Command ssh.exe -ErrorAction SilentlyContinue
$keygen = Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue
if (!$az -or !$ssh -or !$keygen) {
    throw 'Instala Azure CLI y Windows OpenSSH Client antes de ejecutar este script.'
}
$azVersionData = (& az version -o json 2>$null | ConvertFrom-Json)
$azVersion = [string]$azVersionData.'azure-cli'
if ($LASTEXITCODE -ne 0 -or [version]$azVersion -lt [version]'2.61.0') {
    throw "Azure CLI 2.61.0 o posterior es requerido para el inicio de sesión por navegador; detectado: $azVersion"
}
$previousPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$sshVersionText = (& $ssh.Source -V 2>&1 | Select-Object -First 1).ToString()
$ErrorActionPreference = $previousPreference
if ($sshVersionText -notmatch 'OpenSSH_for_Windows_(\d+\.\d+)') {
    throw "No pude validar la versión de Windows OpenSSH Client: $sshVersionText"
}
Write-Host "Azure CLI $azVersion; $sshVersionText"

$ssmsCandidates = @(
    "$env:ProgramFiles\Microsoft SQL Server Management Studio 22\Release\Common7\IDE\SSMS.exe",
    "$env:ProgramFiles\Microsoft SQL Server Management Studio 21\Release\Common7\IDE\SSMS.exe",
    "$env:ProgramFiles\Microsoft SQL Server Management Studio 20\Common7\IDE\Ssms.exe"
)
$ssms = $ssmsCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (!$ssms) { throw 'No encuentro SSMS instalado. Instala SSMS desde Microsoft y vuelve a ejecutar.' }
$ssmsVersion = [Diagnostics.FileVersionInfo]::GetVersionInfo($ssms).ProductVersion
if ([version]($ssmsVersion -replace '[^0-9.].*$','') -lt [version]'20.0') {
    throw "Se requiere SSMS 20 o posterior; detectado: $ssmsVersion"
}
Write-Host "SSMS $ssmsVersion"

$previousPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$accountText = & $az.Source account show --output json --only-show-errors 2>&1
$accountExitCode = $LASTEXITCODE
$ErrorActionPreference = $previousPreference
$needsLogin = ($accountExitCode -ne 0)
if (-not $needsLogin) {
    try {
        $currentAccount = $accountText | ConvertFrom-Json
        $needsLogin = ([string]$currentAccount.tenantId -ne $TenantId)
    } catch {
        $needsLogin = $true
    }
}
if ($needsLogin) {
    Write-Host 'Se abrirá el navegador para iniciar sesión en Azure. Completa el acceso y MFA allí.' -ForegroundColor Yellow
    # Azure CLI moderno usa WAM por omisión en Windows; esta sesión aislada usa el navegador.
    Invoke-AzChecked @('config','set','core.enable_broker_on_windows=false','--only-show-errors') | Out-Null
    $previousPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $az.Source login --tenant $TenantId --output none
    $loginExitCode = $LASTEXITCODE
    $ErrorActionPreference = $previousPreference
    if ($loginExitCode -ne 0) {
        throw "Azure CLI no pudo completar el inicio de sesión (código $loginExitCode). Ejecuta de nuevo el bootstrap y completa el acceso en el navegador."
    }
    $previousPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $accountText = & $az.Source account show --output json --only-show-errors 2>&1
    $accountExitCode = $LASTEXITCODE
    $ErrorActionPreference = $previousPreference
    if ($accountExitCode -ne 0) { throw 'Azure inició sesión, pero no pudo consultar la suscripción. Verifica que la cuenta tenga acceso a Azure for Students.' }
}
$account = $accountText | ConvertFrom-Json
if ([string]$account.tenantId -ne $TenantId) { throw 'La cuenta iniciada no pertenece al tenant de Red Solidaria.' }
if ($account.state -ne 'Enabled') { throw "La suscripción Azure está en estado $($account.state)." }
Invoke-AzChecked @('account','set','--subscription',$SubscriptionId) | Out-Null

$ip = (Invoke-RestMethod -Uri 'https://api.ipify.org' -TimeoutSec 15).Trim()
if ($ip -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { throw "No pude validar la IP pública: $ip" }
$cidr = "$ip/32"
$sshDir = Join-Path $HOME '.ssh'
New-Item -ItemType Directory -Force -Path $sshDir | Out-Null
$keyPath = Join-Path $sshDir 'redsolidaria_university'
if (!(Test-Path -LiteralPath $keyPath)) {
    & $keygen.Source -q -t ed25519 -N '' -C "redsolidaria-$(Get-Date -Format yyyyMMdd)" -f $keyPath
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo generar la llave SSH local.' }
}
$publicKey = (Get-Content -LiteralPath "$keyPath.pub" -Raw).Trim()
if ($publicKey -notmatch '^ssh-ed25519\s+[A-Za-z0-9+/]+=*') { throw 'La llave pública SSH local no tiene formato ed25519.' }

Write-Host "Autorizando temporalmente SSH desde $cidr en el NSG..."
Invoke-AzChecked @('network','nsg','rule','update','--resource-group',$ResourceGroup,'--nsg-name',$NsgName,'--name',$NsgRuleName,'--source-address-prefixes',$cidr,'--output','none') | Out-Null

# Azure Run Command transporta solo la llave PÚBLICA y cambia UFW a la IP
# actual. La llave de host obtenida mediante Azure Resource Manager se valida
# localmente antes de escribirla en known_hosts.
$pub64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($publicKey))
$keyBlob = ($publicKey -split '\s+')[1]
$remoteScript = @(
    'set -eu',
    "install -d -m 700 -o $SshUser -g $SshUser /home/$SshUser/.ssh",
    "touch /home/$SshUser/.ssh/authorized_keys",
    "chmod 600 /home/$SshUser/.ssh/authorized_keys",
    "grep -Fv '$keyBlob' /home/$SshUser/.ssh/authorized_keys > /home/$SshUser/.ssh/authorized_keys.redsolidaria-tmp || true",
    "printf '%s' '$pub64' | base64 -d >> /home/$SshUser/.ssh/authorized_keys.redsolidaria-tmp",
    "printf '\n' >> /home/$SshUser/.ssh/authorized_keys.redsolidaria-tmp",
    "mv /home/$SshUser/.ssh/authorized_keys.redsolidaria-tmp /home/$SshUser/.ssh/authorized_keys",
    "chmod 600 /home/$SshUser/.ssh/authorized_keys",
    "chown ${SshUser}:${SshUser} /home/$SshUser/.ssh/authorized_keys",
    "ufw allow from $ip to any port 22 proto tcp",
    'ufw --force delete allow 22/tcp >/dev/null 2>&1 || true',
    'cat /etc/ssh/ssh_host_ed25519_key.pub'
) -join '; '
$runResult = Invoke-AzChecked @('vm','run-command','invoke','--resource-group',$ResourceGroup,'--name',$VmName,'--command-id','RunShellScript','--scripts',$remoteScript,'--output','json')
$runJson = $runResult | ConvertFrom-Json
$message = ($runJson.value | ForEach-Object message) -join "`n"
$hostKeyMatch = [regex]::Match($message,'(?m)^ssh-ed25519\s+[A-Za-z0-9+/]+={0,2}(?:\s+[^\r\n]*)?$')
if (!$hostKeyMatch.Success) { throw "Azure Run Command no devolvió una llave de host Ed25519 válida: $message" }
$hostKeyLine = $hostKeyMatch.Value.Trim()
$hostKeyFile = Join-Path $env:TEMP ("rs-hostkey-" + [guid]::NewGuid().ToString('N'))
try {
    $hostKeyLine | Set-Content -LiteralPath $hostKeyFile -Encoding ascii
    $previousPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $fingerprintOutput = @(& $keygen.Source -lf $hostKeyFile 2>&1)
    $keygenExitCode = $LASTEXITCODE
    $ErrorActionPreference = $previousPreference
    if ($keygenExitCode -ne 0 -or $fingerprintOutput.Count -eq 0) {
        throw "La llave de host recibida de Azure no es válida (ssh-keygen exit $keygenExitCode): $($fingerprintOutput -join ' ')."
    }
    $fingerprintParts = ([string]$fingerprintOutput[0] -split '\s+')
    if ($fingerprintParts.Count -lt 2) { throw "ssh-keygen devolvió una respuesta inesperada: $($fingerprintOutput -join ' ')" }
    $trustedFingerprint = $fingerprintParts[1]
} finally { Remove-Item -LiteralPath $hostKeyFile -Force -ErrorAction SilentlyContinue }
if ([string]::IsNullOrWhiteSpace($trustedFingerprint) -or $trustedFingerprint -notmatch '^SHA256:') {
    throw "La huella SSH recibida de Azure no tiene el formato esperado: $trustedFingerprint"
}

$knownHosts = Join-Path $sshDir 'redsolidaria_known_hosts'
"$HostName $hostKeyLine" | Set-Content -LiteralPath $knownHosts -Encoding ascii
Write-Host "Huella del servidor obtenida por Azure: $trustedFingerprint"
$existing = Get-NetTCPConnection -LocalPort $LocalPort -State Listen -ErrorAction SilentlyContinue
if ($existing) { throw "El puerto local $LocalPort ya está ocupado. Cierra el túnel existente o elige otro puerto." }

Write-Host "Abriendo túnel 127.0.0.1:$LocalPort -> SQL privado de Azure..."
$sshArgs = @('-i',$keyPath,'-N','-L',"127.0.0.1:${LocalPort}:127.0.0.1:1433",'-o','ExitOnForwardFailure=yes','-o','StrictHostKeyChecking=yes','-o',"UserKnownHostsFile=$knownHosts",'-o','ServerAliveInterval=30',"$SshUser@$HostName")
$tunnel = Start-Process -FilePath $ssh.Source -ArgumentList $sshArgs -WindowStyle Hidden -PassThru
$ready = $false
for ($i=0; $i -lt 30; $i++) {
    Start-Sleep -Milliseconds 500
    if (Get-NetTCPConnection -LocalPort $LocalPort -State Listen -ErrorAction SilentlyContinue) { $ready=$true; break }
    if ($tunnel.HasExited) { throw "SSH terminó antes de abrir el túnel (exit $($tunnel.ExitCode))." }
}
if (!$ready) { Stop-Process -Id $tunnel.Id -Force -ErrorAction SilentlyContinue; throw 'No abrió el puerto local del túnel.' }

Write-Host "Túnel activo en 127.0.0.1:$LocalPort. Abriendo SSMS; escribe allí la contraseña SQL." -ForegroundColor Green
Start-Process -FilePath $ssms -ArgumentList @('-S',"127.0.0.1,$LocalPort",'-d',$Database,'-U',$SqlUser,'-C')
Write-Host 'No cierres el túnel SSH mientras uses SSMS. Finaliza el túnel con: Stop-Process -Id' $tunnel.Id
