#requires -Version 5.1
<#
.SYNOPSIS
    Neutralise un compte orphelin : retrait de ses rôles applicatifs, puis désactivation. Simulation par défaut.

.DESCRIPTION
    Pour un compte que personne ne revendique (absent du référentiel RH). Sans -Apply, rien n'est modifié.
    Avec -Apply, le compte est retiré des groupes de rôles situés sous OU=Applications, puis désactivé
    (il n'est pas supprimé : Enable-ADAccount et un ajout au groupe reviennent en arrière). Chaque retrait
    est consigné dans releves\\Remediation_Execution_Log.csv. La preuve reste le relevé suivant.

.PARAMETER SamAccountName
    Login du compte orphelin.

.PARAMETER Server
    Contrôleur de domaine.

.PARAMETER Credential
    Compte autorisé à modifier les groupes et les comptes. Demandé à l'écran s'il n'est pas fourni.

.PARAMETER ExecutionLogCsv
    Journal cumulé des exécutions.

.PARAMETER Apply
    Effectue réellement les modifications.

.EXAMPLE
    .\Disable-OrphanAccount.ps1 -SamAccountName legacy-admin
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SamAccountName,
    [string]$Server = 'DC1.society.local',
    [System.Management.Automation.PSCredential]$Credential,
    [string]$ExecutionLogCsv,
    [switch]$Apply
)

$ErrorActionPreference = 'Stop'
if (-not $ExecutionLogCsv) { $ExecutionLogCsv = Join-Path $PSScriptRoot 'releves\Remediation_Execution_Log.csv' }
if (-not (Get-Command Get-ADUser -ErrorAction SilentlyContinue)) { Import-Module ActiveDirectory }
if (-not $Credential) { $Credential = Get-Credential -Message "Compte autorisé à modifier les comptes sur $Server" }
if (-not $Credential) { throw 'Aucun identifiant fourni : rien n''est fait.' }
$ad = @{ Server = $Server; Credential = $Credential }

$user = Get-ADUser -Identity $SamAccountName -Properties MemberOf @ad
$roles = @($user.MemberOf | Where-Object { $_ -match ',OU=Applications,' })
Write-Host "Compte $SamAccountName : activé = $($user.Enabled), $($roles.Count) rôle(s) applicatif(s)."

$log = @()
if (Test-Path -LiteralPath $ExecutionLogCsv) { $log = @(Import-Csv -LiteralPath $ExecutionLogCsv -Encoding UTF8) }
$ticket = [int](@($log | ForEach-Object { if ($_.Ticket -match '-(\d+)$') { [int]$Matches[1] } }) | Measure-Object -Maximum).Maximum
$csvEncoding = if ($PSVersionTable.PSVersion.Major -ge 6) { 'utf8BOM' } else { 'UTF8' }

foreach ($dn in $roles) {
    $role = if ($dn -match '^CN=([^,]+),') { $Matches[1] } else { $dn }
    $application = if ($dn -match ',OU=([^,]+),OU=Applications,') { $Matches[1] } else { '' }
    if (-not $Apply) { Write-Host "  PRÉVU   retirer $SamAccountName du rôle $role"; continue }
    Remove-ADGroupMember -Identity $dn -Members $user.DistinguishedName -Confirm:$false @ad
    $ticket++
    $log += [pscustomobject][ordered]@{
        Person = $SamAccountName; Application = $application; Role = $role
        ExecutedOn = (Get-Date).ToString('yyyy-MM-dd'); ExecutedBy = $Credential.UserName
        Ticket = 'REM-2026-{0:D3}' -f $ticket
    }
    $log | Export-Csv -LiteralPath $ExecutionLogCsv -NoTypeInformation -Encoding $csvEncoding
    Write-Host "  RETIRÉ  $role" -ForegroundColor Green
}
if (-not $Apply) {
    Write-Host "  PRÉVU   désactiver le compte $SamAccountName"
    Write-Host "SIMULATION : rien n'a été modifié. Relancer avec -Apply."
    return
}
Disable-ADAccount -Identity $user.DistinguishedName @ad
Write-Host "  DÉSACTIVÉ $SamAccountName" -ForegroundColor Green
