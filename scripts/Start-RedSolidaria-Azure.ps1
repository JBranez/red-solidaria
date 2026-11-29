#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path $HOME 'Documents\RedSolidaria-config.ps1'),
    [string]$SubscriptionId = '09054927-5863-4fae-acf8-558d72a271ac',
    [string]$AzureResourceGroup = 'rg-redsolidaria',
    [string]$AzureVmName = 'vm-redsolidaria'
)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'RedSolidaria.Native.psm1') -Force
$az = (Get-Command az -ErrorAction Stop).Source

function Invoke-AzChecked {
    param([string[]]$Arguments)
    $result = Invoke-RSNative -FilePath $script:az -ArgumentList $Arguments -ShowOutput
    if ($result.ExitCode -ne 0) {
        throw ('az {0} falló (código {1}). {2}' -f ($Arguments -join ' '),$result.ExitCode,$result.StdErr)
    }
    return $result.StdOut
}

if (!(Test-Path -LiteralPath $ConfigPath -PathType Leaf)) { throw "Falta $ConfigPath. Ejecuta primero Provision-RedSolidaria-Azure.ps1." }
. $ConfigPath
# Un archivo antiguo RedSolidaria-config.ps1 puede contener solo los datos SSH
# del VPS y no los identificadores Azure. Los valores por defecto de este
# proyecto mantienen Start funcional; una configuración generada más reciente
# puede seguir sobrescribiéndolos al cargarse arriba.
if (!$SubscriptionId -or !$AzureResourceGroup -or !$AzureVmName) { throw 'Faltan datos Azure en el archivo de configuración.' }
Invoke-AzChecked @('account','set','--subscription',$SubscriptionId) | Out-Null
Invoke-AzChecked @('vm','start','--resource-group',$AzureResourceGroup,'--name',$AzureVmName,'--only-show-errors') | Out-Null
$ready = $false
for ($attempt = 1; $attempt -le 36; $attempt++) {
    $state = Invoke-AzChecked @('vm','get-instance-view','--resource-group',$AzureResourceGroup,'--name',$AzureVmName,'--query',"instanceView.statuses[?code=='PowerState/running'].displayStatus | [0]",'--output','tsv','--only-show-errors')
    if ($state.Trim() -eq 'VM running') { $ready = $true; break }
    Start-Sleep -Seconds 5
}
if (-not $ready) { throw 'La VM no llegó al estado VM running en 3 minutos. Revisa az vm get-instance-view.' }
$target = if ($Domain) { $Domain } elseif ($ServerIp) { $ServerIp } else { "$AzureVmName ($AzureResourceGroup)" }
Write-Host "VM iniciada: $target" -ForegroundColor Green
