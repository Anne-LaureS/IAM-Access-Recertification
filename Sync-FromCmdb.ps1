<#
.SYNOPSIS
    Fait de la CMDB la source de vérité des applications : interroge son API HTTP, signale les
    écarts avec les fichiers du dépôt, puis régénère app-criteria.json et app-owners.json.

.DESCRIPTION
    La CMDB (cmdb-lab/) publie, pour chaque application, le propriétaire et le suppléant (nom,
    login, adresse) et les critères de criticité déclarés par le métier. Les scripts du dépôt
    lisent des fichiers : ce script en fait des copies générées, versionnées, qui permettent de
    rejouer une campagne sans la CMDB et de voir dans l'historique git ce qui a changé.

    Écarts signalés avant écriture :
      application ajoutée ou retirée du catalogue ;
      changement de propriétaire ou de suppléant : les prochaines campagnes et relances iront
      à la nouvelle personne ;
      changement d'un critère de criticité : relancer Update-AppCriticality.ps1.

    Avec -WhatIf, les écarts sont affichés et rien n'est écrit.

.PARAMETER CmdbUrl
    Racine de la CMDB (http://localhost:8090 par défaut).

.PARAMETER CriteriaJson
    Critères déclarés régénérés (app-criteria.json par défaut).

.PARAMETER OwnersJson
    Propriétaires et suppléants régénérés (app-owners.json par défaut).

.EXAMPLE
    .\Sync-FromCmdb.ps1 -WhatIf
    .\Sync-FromCmdb.ps1
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$CmdbUrl = 'http://localhost:8090',
    [string]$CriteriaJson,
    [string]$OwnersJson
)

$ErrorActionPreference = 'Stop'
# Valeurs par défaut calculées ici : sous Windows PowerShell 5.1, $PSScriptRoot est vide dans le
# bloc param.
if (-not $CriteriaJson) { $CriteriaJson = Join-Path $PSScriptRoot 'app-criteria.json' }
if (-not $OwnersJson)   { $OwnersJson   = Join-Path $PSScriptRoot 'app-owners.json' }

try {
    $health = Invoke-RestMethod "$CmdbUrl/api/health" -TimeoutSec 10
    # ForEach-Object énumère le tableau : Windows PowerShell 5.1 le renvoie comme un seul objet.
    $apps = @(Invoke-RestMethod "$CmdbUrl/api/applications" -TimeoutSec 10 | ForEach-Object { $_ })
    $committee = Invoke-RestMethod "$CmdbUrl/api/access-committee" -TimeoutSec 10
} catch {
    Write-Host "CMDB injoignable ($CmdbUrl) : $($_.Exception.Message). Démarrer cmdb-lab (docker compose up -d)." -ForegroundColor Red
    exit 1
}
Write-Host "CMDB $CmdbUrl : $($apps.Count) applications (catalogue mis à jour le $($health.updated))" -ForegroundColor Cyan

# --- Écarts avec les fichiers actuels ---
$oldCrit = @{}; $oldOwn = @{}
$oldCriteriaDoc = $null
if (Test-Path $CriteriaJson) {
    $oldCriteriaDoc = Get-Content $CriteriaJson -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($a in $oldCriteriaDoc.Applications) { $oldCrit[$a.Application] = $a }
}
if (Test-Path $OwnersJson) { foreach ($a in (Get-Content $OwnersJson -Raw -Encoding UTF8 | ConvertFrom-Json).Applications) { $oldOwn[$a.Application] = $a } }

$changes = [System.Collections.ArrayList]::new()
foreach ($a in $apps) {
    $n = $a.Name
    if (-not $oldCrit.ContainsKey($n)) { [void]$changes.Add("+ $n : nouvelle application"); continue }
    $c = $oldCrit[$n]
    foreach ($k in 'FinancialImpact', 'Regulatory', 'SensitiveData') {
        if ("$($c.$k)" -ne "$($a.BusinessCriteria.$k)") { [void]$changes.Add("~ $n : $k $($c.$k) -> $($a.BusinessCriteria.$k) (relancer Update-AppCriticality.ps1)") }
    }
    $o = $oldOwn[$n]
    if ($o -and $o.Owner -ne $a.Owner.Name)   { [void]$changes.Add("~ $n : propriétaire $($o.Owner) -> $($a.Owner.Name)") }
    if ($o -and $o.Backup -ne $a.Backup.Name) { [void]$changes.Add("~ $n : suppléant $($o.Backup) -> $($a.Backup.Name)") }
}
foreach ($n in $oldCrit.Keys) { if ($n -notin $apps.Name) { [void]$changes.Add("- $n : retirée du catalogue") } }
if ($changes.Count) { $changes | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow } }
else { Write-Host '  Aucun écart avec les fichiers du dépôt.' -ForegroundColor Green }

# --- Régénération (une application par ligne, comme les fichiers d'origine) ---
function ConvertTo-JsonValue($v) { ($v | ConvertTo-Json -Compress) }
$order = @($oldCrit.Keys)
$sorted = @($apps | Sort-Object @{ Expression = { $i = [array]::IndexOf($order, $_.Name); if ($i -lt 0) { 9999 } else { $i } } }, Name)
if ($oldCriteriaDoc) { $sorted = @($apps | Sort-Object @{ Expression = { $i = [array]::IndexOf(@($oldCriteriaDoc.Applications.Application), $_.Name); if ($i -lt 0) { 9999 } else { $i } } }, Name) }
$stamp = "Généré par Sync-FromCmdb.ps1 depuis la CMDB ($CmdbUrl, catalogue du $($health.updated)) : ne pas modifier à la main, modifier la CMDB."

$levels = if ($oldCriteriaDoc) { $oldCriteriaDoc.Levels } else { $null }
$critLines = foreach ($a in $sorted) {
    '    { "Application": ' + (ConvertTo-JsonValue $a.Name) + ', "FinancialImpact": ' + (ConvertTo-JsonValue ([bool]$a.BusinessCriteria.FinancialImpact)) +
    ', "Regulatory": ' + (ConvertTo-JsonValue "$($a.BusinessCriteria.Regulatory)") + ', "SensitiveData": ' + (ConvertTo-JsonValue ([bool]$a.BusinessCriteria.SensitiveData)) +
    ', "Note": ' + (ConvertTo-JsonValue "$($a.Description)") + ' }'
}
$critText = "{`n  `"Comment`": " + (ConvertTo-JsonValue "Critères de criticité DÉCLARÉS par le métier ou le propriétaire de l'application : ce que l'annuaire ne peut pas dire. Les deux autres critères (rôles à privilèges, règle SoD validée) sont détectés par Update-AppCriticality.ps1, qui en déduit app-criticality.json. $stamp") +
    ",`n  `"Levels`": " + ($(if ($levels) { ($levels | ConvertTo-Json -Depth 3) -replace "`r?`n", "`n  " } else { '{}' })) +
    ",`n  `"Applications`": [`n" + ($critLines -join ",`n") + "`n  ]`n}`n"

$ownLines = foreach ($a in $sorted) {
    '    { "Application": ' + (ConvertTo-JsonValue $a.Name) + ', "Owner": ' + (ConvertTo-JsonValue $a.Owner.Name) + ', "OwnerEmail": ' + (ConvertTo-JsonValue $a.Owner.Email) +
    ', "Backup": ' + (ConvertTo-JsonValue $a.Backup.Name) + ', "BackupEmail": ' + (ConvertTo-JsonValue $a.Backup.Email) + ' }'
}
$ownText = "{`n  `"Comment`": " + (ConvertTo-JsonValue "Propriétaire et suppléant de chaque application : ils revoient les accès de la campagne de recertification. Personnes fictives du lab. Règle d'attribution (New-CertificationCampaign.ps1) : le propriétaire revoit ; s'il est lui-même le titulaire de l'accès, la ligne passe au suppléant ; si le suppléant l'est aussi, au comité des accès. $stamp") +
    ",`n  `"AccessCommittee`": " + (ConvertTo-JsonValue $committee.Name) + ",`n  `"AccessCommitteeEmail`": " + (ConvertTo-JsonValue $committee.Email) +
    ",`n  `"Applications`": [`n" + ($ownLines -join ",`n") + "`n  ]`n}`n"

foreach ($pair in @(@($CriteriaJson, $critText), @($OwnersJson, $ownText))) {
    if ($PSCmdlet.ShouldProcess($pair[0], 'Régénérer depuis la CMDB')) {
        [IO.File]::WriteAllText($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($pair[0]), $pair[1], (New-Object Text.UTF8Encoding $false))
        Write-Host "Écrit : $($pair[0])" -ForegroundColor Green
    }
}
if ($changes | Where-Object { $_ -match 'Update-AppCriticality' -or $_ -match '^[+-]' }) {
    Write-Host 'Critères modifiés : relancer Update-AppCriticality.ps1 pour recalculer app-criticality.json.' -ForegroundColor Yellow
}
