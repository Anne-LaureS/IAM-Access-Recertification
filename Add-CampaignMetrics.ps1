<#
.SYNOPSIS
    Ajoute une ligne à la série de mesures des campagnes (mesures/Campaign_Metrics.csv), en ajout seulement.

.DESCRIPTION
    Chaque campagne close laisse UN point dans la série, écrit à la clôture et jamais recalculé ensuite :
    un mois de plus, un point de plus, aucun point ancien ne bouge. Les courbes d'AccessRisk et de PilotIAM
    lisent ce fichier. Le script lit les fichiers de la campagne (feuille, cumuls SoD, comptes dormants, empreinte
    de SEAL.json si la campagne est scellée) et refuse d'ajouter deux fois la même campagne.

.PARAMETER CampaignFolder
    Dossier de la campagne (contient CertificationCampaign.csv), par exemple .\campagne-3.

.PARAMETER Name
    Nom de la campagne dans la série (nom du dossier par défaut).

.PARAMETER AsOf
    Date de référence de la campagne (SEAL.json ou date du dossier à défaut : à passer si inconnue).

.PARAMETER Annotation
    Annotation affichée sur la courbe (« nouvelle application », « règles SoD validées »…).

.PARAMETER MetricsCsv
    Fichier de la série (mesures\Campaign_Metrics.csv par défaut).

.EXAMPLE
    .\Add-CampaignMetrics.ps1 -CampaignFolder .\campagne-3 -AsOf 2027-01-11 -Annotation 'nouvelle application'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$CampaignFolder,
    [string]$Name,
    [Parameter(Mandatory)][datetime]$AsOf,
    [string]$Annotation = '',
    [string]$MetricsCsv = (Join-Path $PSScriptRoot 'mesures\Campaign_Metrics.csv')
)
$ErrorActionPreference = 'Stop'
$folder = (Resolve-Path -LiteralPath $CampaignFolder).Path.TrimEnd('\', '/')
$campCsv = Join-Path $folder 'CertificationCampaign.csv'
if (-not (Test-Path -LiteralPath $campCsv)) { throw "CertificationCampaign.csv est absent de $folder." }
if (-not $Name) { $Name = Split-Path $folder -Leaf }

$exists = Test-Path -LiteralPath $MetricsCsv
if ($exists -and (@(Import-Csv -LiteralPath $MetricsCsv -Encoding UTF8) | Where-Object Campaign -eq $Name)) {
    throw "La campagne $Name est déjà dans la série ($MetricsCsv) : un point n'est jamais recalculé."
}

$rows = @(Import-Csv -LiteralPath $campCsv -Encoding UTF8)
$approved = @($rows | Where-Object Decision -eq 'Approve').Count
$revoked = @($rows | Where-Object Decision -eq 'Revoke').Count
$score = [int](($rows | ForEach-Object { if ($_.RiskScore -match '^\d+$') { [int]$_.RiskScore } else { 0 } } | Measure-Object -Sum).Sum)
$prio = { param($p) @($rows | Where-Object Priority -eq $p).Count }
$sodCsv = Join-Path $folder 'SoD_Violations.csv'
if (-not (Test-Path -LiteralPath $sodCsv) -and $Name -eq 'campagne-1') { $sodCsv = Join-Path (Split-Path $folder -Parent) 'SoD_Violations.csv' }
$sod = if (Test-Path -LiteralPath $sodCsv) { @(Import-Csv -LiteralPath $sodCsv -Encoding UTF8) } else { @() }
$dormCsv = Join-Path $folder 'Dormant_Accounts.csv'
$dorm = if (Test-Path -LiteralPath $dormCsv) { @(Import-Csv -LiteralPath $dormCsv -Encoding UTF8).Count } else { '' }
$seal = Join-Path $folder 'SEAL.json'
$sealSha = ''; $sealedOn = ''
if (Test-Path -LiteralPath $seal) { $s = Get-Content -LiteralPath $seal -Raw -Encoding UTF8 | ConvertFrom-Json; $sealSha = $s.manifestSha256; $sealedOn = $s.sealedOn }

$row = [pscustomobject][ordered]@{
    Campaign = $Name; AsOf = $AsOf.ToString('yyyy-MM-dd'); SealedOn = $sealedOn
    Lines = $rows.Count; Decided = ($approved + $revoked); TreatmentRate = $(if ($rows.Count) { ([math]::Round(100 * ($approved + $revoked) / $rows.Count, 1)).ToString([Globalization.CultureInfo]::InvariantCulture) } else { 0 })
    Approved = $approved; Revoked = $revoked; Untreated = ($rows.Count - $approved - $revoked)
    RiskScoreTotal = $score; PriorityHigh = (& $prio 'Haute'); PriorityMedium = (& $prio 'Moyenne'); PriorityLow = (& $prio 'Basse')
    SoDViolations = $sod.Count; SoDCritical = @($sod | Where-Object Level -eq 'Critique').Count
    DormantAccounts = $dorm; Applications = @($rows | Select-Object -ExpandProperty Application -Unique).Count
    SealManifestSha256 = $sealSha; Event = $Annotation
}
$dir = Split-Path $MetricsCsv -Parent
if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
$csv = @($row | ConvertTo-Csv -NoTypeInformation)
$text = if ($exists) { ($csv | Select-Object -Skip 1) -join "`r`n" } else { $csv -join "`r`n" }
if ($exists) { [IO.File]::AppendAllText($MetricsCsv, $text + "`r`n", (New-Object Text.UTF8Encoding($false))) }
else { [IO.File]::WriteAllText($MetricsCsv, $text + "`r`n", (New-Object Text.UTF8Encoding($true))) }

Write-Host "=== Point ajouté à la série : $Name ($($row.AsOf)) : $($rows.Count) lignes, $($row.Decided) décidées, score $score, $($sod.Count) cumuls SoD -> $MetricsCsv ==="
$row
