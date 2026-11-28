<#
.SYNOPSIS
    Traite une campagne de recertification remplie (générée par New-CertificationCampaign.ps1)
    et produit la liste des actions de remédiation (accès à révoquer) + un résumé.

.DESCRIPTION
    Lit le CSV de campagne une fois la colonne "Decision" remplie par les reviewers
    (valeurs attendues : Approve / Revoke, insensible à la casse). Produit :
    - un CSV des accès à révoquer (une ligne par Decision = Revoke)
    - un résumé en console : nombre d'accès revus, approuvés, révoqués, non traités

    Chaque révocation reçoit une échéance, comptée depuis la clôture de la campagne :
      15 jours : application « Très élevé » ou rôle à privilèges (-PrivilegedRolePattern)
      30 jours : autres accès
    La criticité est lue dans la colonne AppCriticality de la campagne si elle existe, sinon
    dans -AppCriticalityJson.

.PARAMETER CampaignCsv
    CSV de campagne rempli en entrée (colonnes : Person, Application, Role, AccessLabel,
    Reviewer, Decision, Comment ; AppCriticality facultative).

.PARAMETER OutputCsv
    CSV de sortie listant les actions de remédiation (révocations).

.PARAMETER AppCriticalityJson
    (Facultatif) Criticité de chaque application, si la campagne ne la porte pas.

.PARAMETER PrivilegedRolePattern
    Expression régulière qui repère un rôle à privilèges (« Admin » par défaut).

.PARAMETER ClosedOn
    Date de clôture de la campagne, point de départ des échéances (aujourd'hui par défaut).

.EXAMPLE
    .\Complete-CertificationCampaign.ps1 -CampaignCsv .\CertificationCampaign_2026-08-21.csv -AppCriticalityJson .\app-criticality.json
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$CampaignCsv,

    [string]$OutputCsv = "Remediation_Actions.csv",

    [string]$AppCriticalityJson,

    [string]$PrivilegedRolePattern = 'Admin',

    [datetime]$ClosedOn = (Get-Date)
)

foreach ($f in @($CampaignCsv, $AppCriticalityJson)) {
    if ($f -and -not (Test-Path $f)) {
        Write-Host "Fichier introuvable : $f" -ForegroundColor Red
        exit 1
    }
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

$campaignRows = Import-Csv $CampaignCsv
Write-Host "Lignes de campagne chargées : $($campaignRows.Count)"

$revoked   = [System.Collections.ArrayList]::new()
$approved  = 0
$untreated = [System.Collections.ArrayList]::new()

foreach ($row in $campaignRows) {
    $decision = if ($row.Decision) { $row.Decision.Trim().ToLower() } else { "" }

    switch ($decision) {
        "revoke" {
            $crit = if ($row.AppCriticality) { $row.AppCriticality }
                    elseif ($criticalityByApp.ContainsKey($row.Application)) { $criticalityByApp[$row.Application] }
                    else { 'Non classée' }
            $privileged = [bool]($row.Role -match $PrivilegedRolePattern)
            $days = if ($crit -eq 'Très élevé' -or $privileged) { 15 } else { 30 }

            [void]$revoked.Add([PSCustomObject]@{
                Person         = $row.Person
                Application    = $row.Application
                Role           = $row.Role
                AccessLabel    = $row.AccessLabel
                Reviewer       = $row.Reviewer
                Comment        = $row.Comment
                AppCriticality = $crit
                Privileged     = if ($privileged) { 'Oui' } else { 'Non' }
                DueDate        = $ClosedOn.Date.AddDays($days).ToString('yyyy-MM-dd')
            })
        }
        "approve" {
            $approved++
        }
        default {
            [void]$untreated.Add($row)
        }
    }
}

$revoked | Sort-Object DueDate, Person, Application, Role | Export-Csv $OutputCsv -NoTypeInformation -Encoding $csvEncoding

Write-Host ""
Write-Host "=== Résumé de la campagne ===" -ForegroundColor Cyan
Write-Host "Accès revus au total : $($campaignRows.Count)"
Write-Host "Approuvés            : $approved" -ForegroundColor Green
Write-Host "À révoquer           : $($revoked.Count) -> $OutputCsv" -ForegroundColor Yellow
$revoked | Group-Object DueDate | Sort-Object Name |
    ForEach-Object { Write-Host ("  échéance {0} : {1} révocation(s)" -f $_.Name, $_.Count) }
if ($untreated.Count -gt 0) {
    Write-Host "Non traités (Decision vide ou invalide) : $($untreated.Count)" -ForegroundColor Red
    Write-Host "  -> vérifier que 'Decision' contient bien 'Approve' ou 'Revoke' pour chaque ligne." -ForegroundColor Red
}
