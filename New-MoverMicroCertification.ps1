<#
.SYNOPSIS
    Revue au fil de l'eau : crée une micro-campagne de certification à chaque mouvement interne
    (mover), sur les seuls accès qui survivent au mouvement sans être justifiés par le nouveau
    département. N'attend pas la campagne périodique.

.DESCRIPTION
    Lit le rapport d'un batch JML (Invoke-JMLBatch.ps1, IAM-JML-Lifecycle) : pour chaque ligne
    Mover dont UnjustifiedAction vaut « À revoir », chaque groupe de UnjustifiedGroups devient une
    ligne de micro-campagne. Un accès déjà retiré par le batch (-RemoveUnjustifiedOnMover) n'a
    plus à être revu.

    Les lignes sont construites par New-CertificationCampaign.ps1, avec les mêmes règles :
    reviewer propriétaire de l'application, jamais le titulaire (suppléant, puis comité) ; signaux
    de risque, score, priorité et recommandation. S'y ajoutent :
      Trigger     le mouvement (ancien -> nouveau département) ;
      EventDate   date de l'évènement RH ;
      DueDate     échéance de la décision : -DueDays jours après l'évènement (5 par défaut),
                  beaucoup plus court qu'une campagne périodique ;
      Recommendation  « Révoquer, sauf justification » : l'accès n'est plus prévu pour le poste ;
                  suivie des faits relevés avant le mouvement (cumul SoD, compte à risque).

    La micro-campagne se traite ensuite comme une campagne : Complete-CertificationCampaign.ps1.

.PARAMETER JmlReportCsv
    Rapport du batch JML (avec les colonnes OldDepartment, NewDepartment, UnjustifiedGroups,
    UnjustifiedAction, EventDate).

.PARAMETER AuditCsv
    Audit des rôles : sert à retrouver l'application de chaque groupe.

.PARAMETER AccountsCsv
    Inventaire des comptes (SamAccountName, Name) : nom affiché de la personne.

.PARAMETER DueDays
    Délai de décision, en jours après l'évènement (5 par défaut).

.PARAMETER OutputCsv
    Micro-campagne produite (MoverMicroCertification.csv par défaut).

.EXAMPLE
    .\New-MoverMicroCertification.ps1 -JmlReportCsv ..\IAM-JML-Lifecycle\sample-data\JML_Run_Report_Mover_Revue.csv
#>

# DueDays est lu dans une propriété calculée (Select-Object), que l'analyseur ne suit pas.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'DueDays', Justification = 'Utilisé dans la colonne calculée DueDate')]
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$JmlReportCsv,

    [string]$AuditCsv,

    [string]$AccountsCsv,

    [string]$AppCriticalityJson,

    [string]$AppOwnersJson,

    [string]$SoDViolationsCsv,

    [string]$DormantAccountsCsv,

    [int]$DueDays = 5,

    [string]$OutputCsv = "MoverMicroCertification.csv"
)

# Valeurs par défaut calculées ici : sous Windows PowerShell 5.1, $PSScriptRoot est vide dans le
# bloc param.
if (-not $AuditCsv)           { $AuditCsv           = Join-Path $PSScriptRoot "sample-data\LDAP_Applications_Roles_Audit.csv" }
if (-not $AccountsCsv)        { $AccountsCsv        = Join-Path $PSScriptRoot "sample-data\Accounts_Inventory.csv" }
if (-not $AppCriticalityJson) { $AppCriticalityJson = Join-Path $PSScriptRoot "app-criticality.json" }
if (-not $AppOwnersJson)      { $AppOwnersJson      = Join-Path $PSScriptRoot "app-owners.json" }
if (-not $SoDViolationsCsv)   { $SoDViolationsCsv   = Join-Path $PSScriptRoot "SoD_Violations.csv" }
if (-not $DormantAccountsCsv) { $DormantAccountsCsv = Join-Path $PSScriptRoot "Dormant_Accounts.csv" }

foreach ($f in $JmlReportCsv, $AuditCsv, $AccountsCsv, $AppCriticalityJson, $AppOwnersJson, $SoDViolationsCsv, $DormantAccountsCsv) {
    if (-not (Test-Path $f)) { Write-Host "Fichier introuvable : $f" -ForegroundColor Red; exit 1 }
}
$csvEncoding = if ($PSVersionTable.PSVersion.Major -ge 6) { 'utf8BOM' } else { 'UTF8' }

$report = @(Import-Csv $JmlReportCsv)
if (-not $report -or -not $report[0].PSObject.Properties['UnjustifiedGroups']) {
    Write-Host "Le rapport JML n'a pas de colonne UnjustifiedGroups : relancer Invoke-JMLBatch.ps1 (version à jour)." -ForegroundColor Red
    exit 1
}

$appByRole = @{}
foreach ($r in (Import-Csv $AuditCsv | Where-Object Role)) { $appByRole[$r.Role] = $r.Application }
$nameBySam = @{}
foreach ($a in (Import-Csv $AccountsCsv)) { $nameBySam[$a.SamAccountName.ToLowerInvariant()] = $a.Name }

# Une ligne d'audit par accès à revoir : New-CertificationCampaign.ps1 en fait la campagne.
$events = @{}
$auditRows = foreach ($m in ($report | Where-Object { $_.ActionType -eq 'Mover' -and $_.UnjustifiedAction -eq 'À revoir' -and $_.UnjustifiedGroups })) {
    $sam = $m.SamAccountName
    $name = $nameBySam[$sam.ToLowerInvariant()]
    $person = if ($name -and $name -ne $sam) { "$name ($sam)" } else { $sam }
    foreach ($g in ($m.UnjustifiedGroups -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
        $app = if ($appByRole.ContainsKey($g)) { $appByRole[$g] } else { 'Application inconnue' }
        $events["$person|$g"] = $m
        [PSCustomObject]@{ Application = $app; AppDescription = ''; Role = $g; RoleDescription = ''; MemberCount = 1; Members = $person }
    }
}
$auditRows = @($auditRows)
if (-not $auditRows.Count) {
    Write-Host "Aucun accès à revoir dans le rapport JML : pas de micro-campagne." -ForegroundColor Green
    exit 0
}

$tmpAudit = [IO.Path]::GetTempFileName()
$tmpCampaign = [IO.Path]::GetTempFileName()
try {
    $auditRows | Export-Csv $tmpAudit -NoTypeInformation -Encoding $csvEncoding
    & (Join-Path $PSScriptRoot 'New-CertificationCampaign.ps1') -AuditCsv $tmpAudit -OutputCsv $tmpCampaign `
        -AppCriticalityJson $AppCriticalityJson -AppOwnersJson $AppOwnersJson `
        -SoDViolationsCsv $SoDViolationsCsv -DormantAccountsCsv $DormantAccountsCsv *> $null

    $lines = foreach ($c in (Import-Csv $tmpCampaign)) {
        $m = $events["$($c.Person)|$($c.Role)"]
        $eventDate = if ($m.EventDate) { [datetime]$m.EventDate } else { Get-Date }
        # La raison du mouvement d'abord ; les autres faits (cumul SoD, compte à risque) sont ceux
        # d'avant le mouvement et viennent en complément.
        $reco = "Révoquer, sauf justification : accès non prévu pour le département $($m.NewDepartment)"
        if ($c.Recommendation) { $reco += " ; avant le mouvement : $($c.Recommendation)" }
        $c | Select-Object *, @{ n = 'Trigger'; e = { "Mover : $($m.OldDepartment) -> $($m.NewDepartment)" } },
            @{ n = 'EventDate'; e = { $eventDate.ToString('yyyy-MM-dd HH:mm') } },
            @{ n = 'DueDate'; e = { $eventDate.Date.AddDays($DueDays).ToString('yyyy-MM-dd') } } -ExcludeProperty Recommendation |
            Select-Object *, @{ n = 'Recommendation'; e = { $reco } }
    }
    $lines = @($lines)
    $lines | Export-Csv $OutputCsv -NoTypeInformation -Encoding $csvEncoding
}
finally { Remove-Item $tmpAudit, $tmpCampaign -ErrorAction SilentlyContinue }

Write-Host "=== Micro-certification des movers : $($lines.Count) accès à revoir -> $OutputCsv ===" -ForegroundColor Green
foreach ($l in $lines) {
    Write-Host ("  {0} | {1} | {2} -> reviewer {3} ({4}), priorité {5}, échéance {6}" -f $l.Person, $l.Trigger, $l.Role, $l.Reviewer, $l.ReviewerRole, $l.Priority, $l.DueDate)
    Write-Host ("      {0}" -f $l.Recommendation) -ForegroundColor DarkYellow
}
