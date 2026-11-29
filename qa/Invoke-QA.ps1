<#
.SYNOPSIS
  Orquesta TODA la prueba del sistema con TestSprite contra el despliegue de Azure y genera las evidencias del informe.

.DESCRIPTION
  Fases (por defecto «Todo»):
    Preflight  → Node/CLI de TestSprite, API key, aplicación en Azure activa, cuentas QA válidas (login por API).
    Preparar   → respaldo de SQL Server (mejor esfuerzo) + un proyecto de TestSprite por rol con su entorno.
    Planificar → el agente de TestSprite genera las pruebas a partir del PRD y de la matriz de casos (qa/prd).
    Ejecutar   → corre la suite en la nube y descarga video + capturas por paso de cada resultado (qa/evidencias/ronda-N).
    Informe    → qa/evidencias/INFORME_PRUEBAS.html (+ resultados.csv) con casos, esperado/obtenido y antes/después.

  Ciclo de corrección de errores:
    1) .\qa\Invoke-QA.ps1                         (Ronda 1: línea base; ver errores, causa y corrección en el informe)
    2) corregir el código (rama + Pull Request + CI en verde + despliegue)
    3) .\qa\Invoke-QA.ps1 -Fase Ejecutar,Informe -Ronda 2   (Ronda 2: regresión; el informe muestra ANTES → DESPUÉS)

.EXAMPLE
  .\qa\Invoke-QA.ps1
.EXAMPLE
  .\qa\Invoke-QA.ps1 -Solo COO,API            # solo Coordinación y API
.EXAMPLE
  .\qa\Invoke-QA.ps1 -Fase Informe            # regenerar el informe con la evidencia ya descargada
.EXAMPLE
  .\qa\Invoke-QA.ps1 -DryRun                  # simulacro con el modo --dry-run oficial del CLI (sin red ni créditos)
#>
[CmdletBinding()]
param(
    [string[]]$Fase = @('Todo'),          # Todo | Preflight | Preparar | Planificar | Ejecutar | Informe (admite varias, separadas por coma)
    [int]$Ronda = 1,
    [string[]]$Solo,                      # PUB | ADM | COO | FIN | TSO | VOL | DON | AUD | API (admite varias, separadas por coma)
    [switch]$OmitirRespaldo,
    [switch]$ForzarPlan,
    [switch]$DryRun,
    [switch]$SinRed      # solo para probar el propio kit sin Internet: omite comprobaciones HTTP/Azure
)
$ErrorActionPreference = 'Stop'
# Acepta «-Fase Ejecutar,Informe» tanto desde la consola como con powershell -File (donde la coma no separa).
$Fase = @($Fase | ForEach-Object { $_ -split '[,;\s]+' } | Where-Object { $_ })
$Solo = @($Solo | ForEach-Object { $_ -split '[,;\s]+' } | Where-Object { $_ } | ForEach-Object { $_.ToUpper() })
$fasesValidas = 'Todo', 'Preflight', 'Preparar', 'Planificar', 'Ejecutar', 'Informe'
$clavesValidas = 'PUB', 'ADM', 'COO', 'FIN', 'TSO', 'VOL', 'DON', 'AUD', 'API'
foreach ($f in $Fase) { if ($fasesValidas -notcontains $f) { throw "Fase desconocida '$f'. Valores: $($fasesValidas -join ', ')" } }
foreach ($c in $Solo) { if ($clavesValidas -notcontains $c) { throw "Proyecto desconocido '$c'. Valores: $($clavesValidas -join ', ')" } }
if ($Solo.Count -eq 0) { $Solo = $null }
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false); $OutputEncoding = [Console]::OutputEncoding } catch { }
$qaDir = $PSScriptRoot
$root = Split-Path -Parent $qaDir
Import-Module (Join-Path $qaDir 'QA.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $qaDir 'QA.Flow.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $qaDir 'QA.Report.psm1') -Force -DisableNameChecking
$ctx = Initialize-QA -Root $root -DryRun:$DryRun -SinRed:$SinRed
if ($ctx.Casos.casos.Count -eq 0) { throw 'qa/prd/casos.json no contiene casos.' }

$fases = if ($Fase -contains 'Todo') { @('Preflight', 'Preparar', 'Planificar', 'Ejecutar', 'Informe') } else { @($Fase) }
Write-Host ''
Write-QA ("RED SOLIDARIA · QA con TestSprite · fases: {0}{1}" -f ($fases -join ' → '), $(if ($DryRun) { '  [SIMULACRO --dry-run]' } else { '' })) 'STEP'
$claves = $Solo
try {
    if ($fases -contains 'Preflight') {
        Assert-QAPrerequisites
        Connect-TestSprite
        Start-QAVmIfNeeded
        $cuentas = Test-QAAccounts -Claves $claves
        $malas = @($cuentas | Where-Object { $_.Estado -notlike 'OK*' -and $_.Estado -ne 'DEBE_CAMBIAR_CLAVE' })
        if ($malas.Count) {
            Write-QA ('Cuentas no utilizables: ' + (($malas | ForEach-Object { $_.Clave + '=' + $_.Estado }) -join ', ') + '. Se excluyen de la ejecución.') 'WARN'
            $buenas = @($cuentas | Where-Object { $_.Estado -like 'OK*' -or $_.Estado -eq 'DEBE_CAMBIAR_CLAVE' } | ForEach-Object { $_.Clave })
            $sinCuenta = @($ctx.Casos.proyectos | Where-Object { -not $_.usuario } | ForEach-Object { $_.clave })
            $claves = @($buenas + $sinCuenta | Where-Object { -not $Solo -or $Solo -contains $_ })
        }
        if (@($cuentas | Where-Object { $_.Estado -eq 'DEBE_CAMBIAR_CLAVE' }).Count) {
            Write-QA 'Hay cuentas que deben cambiar su clave al ingresar: sus pruebas de interfaz podrían bloquearse. Cámbiala una vez desde el navegador y repite.' 'WARN'
        }
    }
    if ($fases -contains 'Preparar') {
        Backup-QADatabase -Omitir:$OmitirRespaldo
        [void](Initialize-QAProjects -Claves $claves)
    }
    if ($fases -contains 'Planificar') {
        $plan = Invoke-QAPlan -Claves $claves -Forzar:$ForzarPlan
        $plan | Format-Table -AutoSize | Out-Host
    }
    if ($fases -contains 'Ejecutar') {
        $res = Invoke-QARun -Ronda $Ronda -Claves $claves
        $res | Select-Object clave, total, aprobados, fallidos, otros | Format-Table -AutoSize | Out-Host
    }
    if ($fases -contains 'Informe' -or $fases -contains 'Ejecutar') {
        $rondas = @(1..[math]::Max($Ronda, 1))
        $rep = New-QAReport -Rondas $rondas
        if ($rep) {
            Write-Host ''
            Write-QA 'LISTO. Abre el informe en el navegador y guarda también la carpeta qa/evidencias (anexos del informe técnico):' 'OK'
            Write-Host ('   ' + $rep.Html) -ForegroundColor Green
            Write-Host ''
            Write-Host 'Siguiente paso:' -ForegroundColor Cyan
            Write-Host '  • Si hubo FALLOS en la ronda 1: pásame qa\evidencias\ronda-1\**\result.json (causa y corrección propuestas) y los corrijo; luego:' -ForegroundColor Gray
            Write-Host '      .\qa\Invoke-QA.ps1 -Fase Ejecutar,Informe -Ronda 2' -ForegroundColor Gray
            Write-Host '  • Todo queda también visible en tu portal de TestSprite (proyectos «Red Solidaria - …»).' -ForegroundColor Gray
        }
    }
} catch {
    Write-QA ('ERROR: ' + $_.Exception.Message) 'ERROR'
    Write-QA ('Detalle en: ' + $ctx.LogFile) 'INFO'
    throw
}
