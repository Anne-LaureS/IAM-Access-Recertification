<#
.SYNOPSIS
    Génère une feuille de recertification des accès (1 ligne par personne + application/rôle)
    à partir d'un export d'audit d'accès — à faire remplir par les reviewers (managers/
    propriétaires d'application).

.DESCRIPTION
    Éclate chaque ligne de l'audit (qui peut lister plusieurs personnes dans "Members") en
    une ligne par personne, et ajoute les colonnes vides à remplir par le reviewer :
    Decision (Approve/Revoke), Reviewer, Comment.

    Avec -AppCriticalityJson, chaque ligne indique aussi la criticité de l'application et la
    fréquence de revue qui en découle :
      Très élevé, Élevé : semestrielle
      Non sensible      : annuelle
    et -Criticality permet de ne générer qu'une campagne ciblée (ex: la campagne semestrielle
    des applications Très élevé et Élevé).

.PARAMETER AuditCsv
    CSV d'audit d'accès en entrée.

.PARAMETER OutputCsv
    CSV de campagne en sortie, à ouvrir dans Excel/LibreOffice pour la revue.

.PARAMETER AppCriticalityJson
    (Facultatif) Criticité de chaque application (app-criticality.json).

.PARAMETER Criticality
    (Facultatif, avec -AppCriticalityJson) Ne garder que les applications de ces niveaux.

.EXAMPLE
    .\New-CertificationCampaign.ps1 -AuditCsv .\sample-data\LDAP_Applications_Roles_Audit.csv -AppCriticalityJson .\app-criticality.json

.EXAMPLE
    # Campagne semestrielle : applications Très élevé et Élevé seulement
    .\New-CertificationCampaign.ps1 -AuditCsv .\sample-data\LDAP_Applications_Roles_Audit.csv -AppCriticalityJson .\app-criticality.json -Criticality 'Très élevé','Élevé'
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$AuditCsv,

    [string]$OutputCsv = "CertificationCampaign_$(Get-Date -Format 'yyyy-MM-dd').csv",

    [string]$AppCriticalityJson,

    [string[]]$Criticality
)

foreach ($f in @($AuditCsv, $AppCriticalityJson)) {
    if ($f -and -not (Test-Path $f)) {
        Write-Host "Fichier introuvable : $f" -ForegroundColor Red
        exit 1
    }
}
if ($Criticality -and -not $AppCriticalityJson) {
    Write-Host "-Criticality nécessite -AppCriticalityJson." -ForegroundColor Red
    exit 1
}

# -Encoding UTF8 ajoute le BOM sous Windows PowerShell 5.1 mais pas sous PowerShell 7+, où
# Excel (locale FR) lit alors les accents comme du Windows-1252 et les corrompt. On force le
# BOM sur les deux versions.
$csvEncoding = if ($PSVersionTable.PSVersion.Major -ge 6) { 'utf8BOM' } else { 'UTF8' }

$criticalityByApp = @{}
if ($AppCriticalityJson) {
    foreach ($a in (Get-Content $AppCriticalityJson -Raw | ConvertFrom-Json).Applications) {
        $criticalityByApp[$a.Application] = $a.Criticality
    }
}

$auditRows = Import-Csv $AuditCsv
Write-Host "Lignes d'audit chargées : $($auditRows.Count)"

$campaignRows = [System.Collections.ArrayList]::new()

foreach ($row in $auditRows) {
    if (-not $row.Members) { continue }

    $crit = if ($criticalityByApp.ContainsKey($row.Application)) { $criticalityByApp[$row.Application] } else { 'Non classée' }
    if ($Criticality -and $crit -notin $Criticality) { continue }

    $members = $row.Members -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" }
    $accessLabel = if ($row.Role) { "$($row.Application) / $($row.Role)" } else { "$($row.Application) (accès direct)" }

    foreach ($person in $members) {
        $line = [ordered]@{
            Person      = $person
            Application = $row.Application
            Role        = $row.Role
            AccessLabel = $accessLabel
            Reviewer    = ""
            Decision    = ""   # à remplir : Approve / Revoke
            Comment     = ""
        }
        if ($AppCriticalityJson) {
            $line.AppCriticality  = $crit
            $line.ReviewFrequency = switch ($crit) { 'Non sensible' { 'Annuelle' } 'Non classée' { 'À définir' } default { 'Semestrielle' } }
        }
        [void]$campaignRows.Add([PSCustomObject]$line)
    }
}

$campaignRows |
    Sort-Object Person, Application, Role |
    Export-Csv $OutputCsv -NoTypeInformation -Encoding $csvEncoding

Write-Host ""
Write-Host "=== Campagne générée : $OutputCsv ($($campaignRows.Count) lignes à revoir) ===" -ForegroundColor Green
if ($AppCriticalityJson) {
    $campaignRows | Group-Object AppCriticality | Sort-Object Name |
        ForEach-Object { Write-Host ("  {0,-13} {1} ligne(s)" -f $_.Name, $_.Count) }
}
Write-Host "Remplir la colonne 'Decision' (Approve / Revoke) puis lancer Complete-CertificationCampaign.ps1"
