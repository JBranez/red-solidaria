# Bootstrap para una PC nueva: instala dependencias, autentica Azure y abre SSMS.
[CmdletBinding()]
param(
    [switch]$InstallDependenciesElevated,
    [string]$ConnectorUrl = 'https://raw.githubusercontent.com/JBranez/red-solidaria/main/scripts/Connect-RedSolidaria-SSMS.ps1'
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

if ($PSVersionTable.PSVersion -lt [version]'5.1') {
    throw 'Se requiere Windows PowerShell 5.1 o posterior.'
}
if (-not $env:WINDIR -or -not (Test-Path (Join-Path $env:WINDIR 'System32'))) {
    throw 'Este bootstrap requiere Windows.'
}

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
    if (-not (Get-Command az -ErrorAction SilentlyContinue)) { $missing += 'AzureCLI' }
    if (-not (Get-Command ssh.exe -ErrorAction SilentlyContinue) -or
        -not (Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue)) { $missing += 'OpenSSH' }
    if (-not (Get-SsmsPath)) { $missing += 'SSMS' }
    return $missing
}

function Refresh-ProcessPath {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = @($machinePath, $userPath) -join ';'
    $programFilesX86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    foreach ($candidate in @(
        "$env:ProgramFiles\Microsoft SDKs\Azure\CLI2\wbin",
        "$programFilesX86\Microsoft SDKs\Azure\CLI2\wbin",
        "$env:WINDIR\System32\OpenSSH"
    )) {
        if ($candidate -and (Test-Path -LiteralPath $candidate) -and
            (($env:Path -split ';') -notcontains $candidate)) {
            $env:Path = "$candidate;$env:Path"
        }
    }
}

function Invoke-WingetInstall {
    param([Parameter(Mandatory)][string]$PackageId)
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $winget) {
        throw 'No encuentro winget (App Installer de Microsoft). Instala App Installer desde Microsoft Store y vuelve a ejecutar el mismo comando.'
    }
    Write-Host "Instalando $PackageId desde el catálogo de Microsoft..."
    & $winget.Source install --exact --id $PackageId --accept-source-agreements --accept-package-agreements --silent
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        throw "winget no pudo instalar $PackageId (código $code). Revisa la ventana de instalación y vuelve a ejecutar el bootstrap."
    }
}

function Install-MissingDependencies {
    $missing = @(Get-MissingDependencies)
    if ($missing -contains 'AzureCLI') {
        Invoke-WingetInstall -PackageId 'Microsoft.AzureCLI'
    }
    if ($missing -contains 'SSMS') {
        Invoke-WingetInstall -PackageId 'Microsoft.SQLServerManagementStudio.22'
    }
    if ($missing -contains 'OpenSSH') {
        Write-Host 'Instalando Windows OpenSSH Client...'
        $capability = Get-WindowsCapability -Online -Name 'OpenSSH.Client~~~~0.0.1.0'
        if ($capability.State -ne 'Installed') {
            $result = Add-WindowsCapability -Online -Name 'OpenSSH.Client~~~~0.0.1.0'
            if ($result.RestartNeeded) {
                throw 'Windows requiere reiniciarse para completar OpenSSH. Reinicia y vuelve a ejecutar el bootstrap.'
            }
        }
    }
}

$missing = @(Get-MissingDependencies)
if ($missing.Count -gt 0) {
    Write-Host ('Faltan: ' + ($missing -join ', '))
    if ($InstallDependenciesElevated) {
        if (-not (Test-IsAdministrator)) { throw 'La instalación elevada no recibió permisos de administrador.' }
        Install-MissingDependencies
        exit 0
    }

    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        Start-Process 'ms-windows-store://pdp/?ProductId=9NBLGGH4NNS1'
        throw 'Se abrió Microsoft Store para App Installer. Instálalo y vuelve a ejecutar el bootstrap.'
    }

    if (-not (Test-IsAdministrator)) {
        Write-Host 'Windows mostrará una solicitud UAC para instalar componentes del sistema. Después, Azure continuará en esta sesión normal.'
        $powerShellExe = Join-Path $PSHOME 'powershell.exe'
        $quotedScriptPath = '"' + $PSCommandPath + '"'
        $arguments = @('-NoProfile','-ExecutionPolicy','Bypass','-File',$quotedScriptPath,'-InstallDependenciesElevated')
        $installer = Start-Process -FilePath $powerShellExe -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -Wait -PassThru
        if ($installer.ExitCode -ne 0) {
            throw "La instalación de dependencias terminó con código $($installer.ExitCode)."
        }
    } else {
        Install-MissingDependencies
    }
    Refresh-ProcessPath
}

$stillMissing = @(Get-MissingDependencies)
if ($stillMissing.Count -gt 0) {
    throw ('No se instalaron correctamente: ' + ($stillMissing -join ', ') + '. Ejecuta otra vez el bootstrap.')
}

$az = Get-Command az -ErrorAction Stop
$previousPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$versionJson = & $az.Source version -o json 2>&1
$versionExitCode = $LASTEXITCODE
$ErrorActionPreference = $previousPreference
if ($versionExitCode -ne 0) { throw ('Azure CLI no inicia correctamente: ' + ($versionJson -join ' ')) }
$azVersionData = ($versionJson -join [Environment]::NewLine) | ConvertFrom-Json
$azVersion = [string]$azVersionData.'azure-cli'
if ([version]$azVersion -lt [version]'2.61.0') {
    throw "Se requiere Azure CLI 2.61.0 o posterior para el inicio de sesión por navegador; detectado: $azVersion. Actualiza desde winget y vuelve a ejecutar."
}
Write-Host "Dependencias listas: Azure CLI $azVersion, OpenSSH y SSMS."

# Descarga solo el conector necesario; evita bajar y extraer el repositorio entero.
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$work = Join-Path $env:LOCALAPPDATA 'RedSolidaria-Connect'
New-Item -ItemType Directory -Path $work -Force | Out-Null
$connector = Join-Path $work 'Connect-RedSolidaria-SSMS.ps1'
Invoke-WebRequest -Uri $ConnectorUrl -OutFile $connector
Unblock-File -LiteralPath $connector

$localPort = 14333
while (Get-NetTCPConnection -LocalPort $localPort -State Listen -ErrorAction SilentlyContinue) {
    $localPort++
}
Write-Host 'Si Azure no tiene sesión, el siguiente paso abrirá el navegador para iniciar sesión y completar MFA.'
Write-Host "El puerto local elegido para el túnel es $localPort."
& $connector -LocalPort $localPort
