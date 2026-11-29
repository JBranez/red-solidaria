<#
.SYNOPSIS
  Regenera la infografía de usuarios (PNG + PDF) desde docs\infografia\datos.json y la plantilla HTML.
.DESCRIPTION
  Edita docs\infografia\datos.json (por ejemplo, con los resultados de tu encuesta real) y ejecuta este script:
  la infografía se vuelve a generar completa en docs\infografia\ (o en -Salida).
.EXAMPLE
  .\qa\New-Infografia.ps1
#>
[CmdletBinding()]
param([string]$Datos, [string]$Salida, [string]$Nombre = 'Infografia_Usuarios_HEART')
$ErrorActionPreference = 'Stop'
$qaDir = $PSScriptRoot; $root = Split-Path -Parent $qaDir; $pw = Join-Path $qaDir 'playwright'
if (-not $Datos) { $Datos = Join-Path $root 'docs\infografia\datos.json' }
if (-not $Salida) { $Salida = Join-Path $root 'docs\infografia' }
$node = Get-Command node -ErrorAction Stop; $npm = Get-Command npm -ErrorAction Stop
if (-not (Test-Path -LiteralPath (Join-Path $pw 'node_modules/playwright'))) {
    Write-Host '▶ Instalando Playwright (solo la primera vez)…' -ForegroundColor Cyan
    Push-Location $pw
    try {
        & $npm.Source install --no-audit --no-fund; if ($LASTEXITCODE) { throw 'npm install falló.' }
        & $npm.Source exec -- playwright install chromium; if ($LASTEXITCODE) { throw 'playwright install chromium falló.' }
    } finally { Pop-Location }
}
Push-Location $pw
try { & $node.Source render-infografia.mjs --datos $Datos --salida $Salida --nombre $Nombre; if ($LASTEXITCODE) { throw "render-infografia.mjs terminó con código $LASTEXITCODE" } }
finally { Pop-Location }
