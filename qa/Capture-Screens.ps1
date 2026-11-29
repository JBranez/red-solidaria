<#
.SYNOPSIS
  Captura las pantallas clave de cada rol de Red Solidaria (Playwright) para los anexos del informe.
.DESCRIPTION
  Inicia sesión con las cuentas demo (leídas de %USERPROFILE%\.redsolidaria\<Owner>-<Repo>.env, nunca impresas), recorre las
  rutas permitidas (y las denegadas) de cada rol, captura el aviso de feriados y una vista móvil de 390 px.
  Salida: qa\evidencias\capturas\<rol>\*.png  +  index.json
.EXAMPLE
  .\qa\Capture-Screens.ps1
#>
[CmdletBinding()]
param([string]$BaseUrl, [string]$OutDir)
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false) } catch { }
$qaDir = $PSScriptRoot; $root = Split-Path -Parent $qaDir
Import-Module (Join-Path $qaDir 'QA.psm1') -Force -DisableNameChecking
$ctx = Initialize-QA -Root $root
if (-not $BaseUrl) { $BaseUrl = Get-QABaseUrl }
if (-not $OutDir) { $OutDir = Join-Path $ctx.Evidencias 'capturas' }
$pw = Join-Path $qaDir 'playwright'
$node = Get-Command node -ErrorAction Stop; $npm = Get-Command npm -ErrorAction Stop
if (-not (Test-Path -LiteralPath (Join-Path $pw 'node_modules/playwright'))) {
    Write-QA 'Instalando Playwright (solo la primera vez)…' 'STEP'
    Push-Location $pw
    try {
        & $npm.Source install --no-audit --no-fund; if ($LASTEXITCODE) { throw 'npm install falló.' }
        & $npm.Source exec -- playwright install chromium; if ($LASTEXITCODE) { throw 'playwright install chromium falló.' }
    } finally { Pop-Location }
}
$creds = @()
foreach ($p in ($ctx.Casos.proyectos | Where-Object { $_.usuario -and $_.tipo -eq 'frontend' })) {
    $creds += [pscustomobject]@{ clave = $p.clave; usuario = $p.usuario; clave_acceso = (Get-QAPassword -Usuario $p.usuario) }
}
$env:RS_BASE_URL = $BaseUrl; $env:RS_OUT_DIR = $OutDir
$env:RS_CREDS_JSON = (ConvertTo-Json -Compress -InputObject @($creds))   # -InputObject conserva el arreglo en PS 5.1 y 7
Write-QA "Capturando $BaseUrl → $OutDir" 'STEP'
try { Push-Location $pw; & $node.Source capture.mjs; $code = $LASTEXITCODE } finally { Pop-Location; Remove-Item Env:RS_CREDS_JSON -ErrorAction SilentlyContinue }
if ($code -ne 0) { throw "capture.mjs terminó con código $code" }
Write-QA 'Capturas listas.' 'OK'
