<#
.SYNOPSIS
    Génère une feuille de recertification des accès (1 ligne par personne + application/rôle)
    à partir d'un export d'audit d'accès : chaque ligne a son reviewer, son niveau de risque et
    une recommandation, pour que la revue ne se réduise pas à tout approuver.

.DESCRIPTION
    Éclate chaque ligne de l'audit (qui peut lister plusieurs personnes dans "Members") en
    une ligne par personne, et ajoute les colonnes à remplir par le reviewer : Decision
    (Approve/Revoke), DecidedOn (date de la décision), Comment.

    Avec -AppCriticalityJson, chaque ligne indique aussi la criticité de l'application et la
    fréquence de revue qui en découle :
      Très élevé, Élevé : semestrielle
      Non sensible      : annuelle
    et -Criticality permet de ne générer qu'une campagne ciblée (ex: la campagne semestrielle
    des applications Très élevé et Élevé).

    Attribution du reviewer (avec -AppOwnersJson)
      Le propriétaire de l'application revoit la ligne. Personne ne revoit ses propres accès :
      si le propriétaire est le titulaire, la ligne passe au suppléant ; si le suppléant l'est
      aussi, ou si l'application n'a pas de propriétaire déclaré, au comité des accès.
      La colonne ReviewerRole dit lequel des trois a été retenu.

    Contexte de décision (avec -SoDViolationsCsv et/ou -DormantAccountsCsv)
      RiskFlags       ce qui rend la ligne sensible : cumul SoD (niveau, règle, dérogation),
                      compte orphelin, leaver encore actif, désactivé avec accès, dormant,
                      rôle à privilèges ;
      RiskScore       criticité de l'application (1 à 3) + cumul SoD (validé sans dérogation :
                      3 à 5 selon le niveau ; à valider : 2 ; sous dérogation active : 1)
                      + compte à risque (1 à 4 selon la gravité) + rôle à privilèges (2) ;
      Priority        Haute (score 6 et plus : par exemple un compte orphelin ou un leaver sur une
                      application Très élevé), Moyenne (4 ou 5), Basse ;
      Recommendation  action attendue quand les faits la dictent (révoquer, justifier,
                      maintenir sous dérogation), vide sinon.
      La campagne est triée par reviewer puis par score décroissant : chaque reviewer voit
      d'abord ses lignes les plus risquées.

    Reprise (-PreviousCampaignCsv)
      Les décisions déjà prises dans une campagne précédente (même personne, application et
      rôle) sont reprises : Decision, DecidedOn, Comment.

.PARAMETER AuditCsv
    CSV d'audit d'accès en entrée.

.PARAMETER OutputCsv
    CSV de campagne en sortie, à ouvrir dans Excel/LibreOffice pour la revue.

.PARAMETER AppCriticalityJson
    (Facultatif) Criticité de chaque application (app-criticality.json).

.PARAMETER Criticality
    (Facultatif, avec -AppCriticalityJson) Ne garder que les applications de ces niveaux.

.PARAMETER AppOwnersJson
    (Facultatif) Propriétaire et suppléant de chaque application (app-owners.json).

.PARAMETER SoDViolationsCsv
    (Facultatif) Violations SoD (SoD_Violations.csv de Find-SoDViolations.ps1).

.PARAMETER DormantAccountsCsv
    (Facultatif) Comptes à risque (Dormant_Accounts.csv de Find-DormantAccounts.ps1).

.PARAMETER PrivilegedRolePattern
    Expression régulière qui repère un rôle à privilèges (« Admin » par défaut).

.PARAMETER PreviousCampaignCsv
    (Facultatif) Campagne précédente dont on reprend les décisions.

.EXAMPLE
    .\New-CertificationCampaign.ps1 -AuditCsv .\sample-data\LDAP_Applications_Roles_Audit.csv -AppCriticalityJson .\app-criticality.json `
        -AppOwnersJson .\app-owners.json -SoDViolationsCsv .\SoD_Violations.csv -DormantAccountsCsv .\Dormant_Accounts.csv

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

    [string[]]$Criticality,

    [string]$AppOwnersJson,

    [string]$SoDViolationsCsv,

    [string]$DormantAccountsCsv,

    [string]$PrivilegedRolePattern = 'Admin',

    [string]$PreviousCampaignCsv
)

foreach ($f in @($AuditCsv, $AppCriticalityJson, $AppOwnersJson, $SoDViolationsCsv, $DormantAccountsCsv, $PreviousCampaignCsv)) {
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

# Une personne apparaît sous plusieurs formes selon la source : « Prénom Nom », un login, ou
# « Prénom Nom (login) ». On compare donc sur toutes les formes connues.
function Get-PersonKeys {
    param([string]$Person)
    $p = $Person.Trim()
    $keys = @($p)
    if ($p -match '^(.*?)\s*\(([^)]+)\)\s*$') { $keys += $Matches[1].Trim(); $keys += $Matches[2].Trim() }
    $keys | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() }
}

$criticalityByApp = @{}
if ($AppCriticalityJson) {
    foreach ($a in (Get-Content $AppCriticalityJson -Raw -Encoding UTF8 | ConvertFrom-Json).Applications) {
        $criticalityByApp[$a.Application] = $a.Criticality
    }
}

$owners = @{}
$committee = 'Comité des accès'
if ($AppOwnersJson) {
    $o = Get-Content $AppOwnersJson -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($o.AccessCommittee) { $committee = $o.AccessCommittee }
    foreach ($a in $o.Applications) { $owners[$a.Application] = $a }
}

# Violations SoD, indexées par personne et par rôle (chacun des deux rôles du cumul).
$sodByKey = @{}
if ($SoDViolationsCsv) {
    foreach ($v in (Import-Csv $SoDViolationsCsv)) {
        foreach ($access in $v.Access1, $v.Access2) {
            $role = ($access -split ':', 2)[-1]
            foreach ($k in (Get-PersonKeys $v.Person)) {
                $key = "$k|$role"
                if (-not $sodByKey.ContainsKey($key)) { $sodByKey[$key] = [System.Collections.ArrayList]::new() }
                [void]$sodByKey[$key].Add($v)
            }
        }
    }
}

# Comptes à risque, indexés par login et par nom.
$riskByKey = @{}
if ($DormantAccountsCsv) {
    foreach ($d in (Import-Csv $DormantAccountsCsv)) {
        # @() sur chaque appel : une seule clé reviendrait comme une chaîne, et « + » concatènerait.
        foreach ($k in (@(Get-PersonKeys $d.SamAccountName) + @(Get-PersonKeys $d.Name) | Sort-Object -Unique)) {
            if (-not $riskByKey.ContainsKey($k)) { $riskByKey[$k] = [System.Collections.ArrayList]::new() }
            [void]$riskByKey[$k].Add($d)
        }
    }
}

$previous = @{}
if ($PreviousCampaignCsv) {
    foreach ($r in (Import-Csv $PreviousCampaignCsv)) {
        if ($r.Decision) { $previous["$($r.Person)|$($r.Application)|$($r.Role)"] = $r }
    }
}

$critScore  = @{ 'Très élevé' = 3; 'Élevé' = 2; 'Non sensible' = 1 }
$sodScore   = @{ 'Critique' = 5; 'Élevé' = 4; 'Modéré' = 3 }
$riskScore  = @{ 'Élevée' = 4; 'Moyenne' = 3; 'Faible' = 1 }
$revokeSignals = 'Orphelin', 'Leaver encore actif', 'Désactivé avec accès'
$enriched = [bool]($SoDViolationsCsv -or $DormantAccountsCsv)

$auditRows = Import-Csv $AuditCsv
Write-Host "Lignes d'audit chargées : $($auditRows.Count)"

$campaignRows = [System.Collections.ArrayList]::new()
$carried = 0

foreach ($row in $auditRows) {
    if (-not $row.Members) { continue }

    $crit = if ($criticalityByApp.ContainsKey($row.Application)) { $criticalityByApp[$row.Application] } else { 'Non classée' }
    if ($Criticality -and $crit -notin $Criticality) { continue }

    $members = $row.Members -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" }
    $accessLabel = if ($row.Role) { "$($row.Application) / $($row.Role)" } else { "$($row.Application) (accès direct)" }

    foreach ($person in $members) {
        $keys = @(Get-PersonKeys $person)

        # --- Reviewer : jamais le titulaire de l'accès ---
        $reviewer = ''; $reviewerRole = ''
        if ($AppOwnersJson) {
            $own = $owners[$row.Application]
            if (-not $own) { $reviewer = $committee; $reviewerRole = 'Comité (propriétaire non déclaré)' }
            elseif (@(Get-PersonKeys $own.Owner) | Where-Object { $_ -in $keys }) {
                if ($own.Backup -and -not (@(Get-PersonKeys $own.Backup) | Where-Object { $_ -in $keys })) {
                    $reviewer = $own.Backup; $reviewerRole = 'Suppléant (auto-revue évitée)'
                } else { $reviewer = $committee; $reviewerRole = 'Comité (auto-revue évitée)' }
            }
            else { $reviewer = $own.Owner; $reviewerRole = 'Propriétaire' }
        }

        # --- Contexte de décision ---
        $flags = [System.Collections.ArrayList]::new(); $recos = [System.Collections.ArrayList]::new()
        $score = if ($critScore.ContainsKey($crit)) { $critScore[$crit] } else { 2 }
        if ($row.Role) {
            $sods = @($keys | ForEach-Object { $sodByKey["$_|$($row.Role)"] } | Where-Object { $_ } | ForEach-Object { $_ } | Sort-Object RuleName -Unique)
            $best = 0
            foreach ($v in $sods) {
                $validated = (-not $v.Status -or $v.Status -eq 'Validée')
                $active = $v.Exception -like 'Active*'
                $s = if ($active) { 1 } elseif ($validated) { $sodScore[$v.Level] } else { 2 }
                if ($s -gt $best) { $best = $s }
                $detail = if ($active) { "dérogation $($v.Exception.ToLower())" }
                          elseif (-not $validated) { 'règle à valider' }
                          elseif ($v.Exception -and $v.Exception -ne 'Aucune') { "dérogation $($v.Exception.ToLower())" }
                          else { 'sans dérogation' }
                [void]$flags.Add("SoD $($v.Level) : $($v.RuleName) ($detail)")
                if ($active) { [void]$recos.Add("Maintenir sous dérogation ($($v.Exception))") }
                elseif ($validated) { [void]$recos.Add("Révoquer l'un des deux rôles du cumul ($($v.RuleName))") }
                else { [void]$recos.Add('Justifier le cumul (règle SoD à valider)') }
            }
            $score += $best
        }
        $risks = @($keys | ForEach-Object { $riskByKey[$_] } | Where-Object { $_ } | ForEach-Object { $_ } | Sort-Object Signal -Unique)
        if ($risks) {
            $score += ($risks | ForEach-Object { $riskScore[$_.Severity] } | Measure-Object -Maximum).Maximum
            foreach ($r in $risks) {
                [void]$flags.Add("Compte : $($r.Signal)")
                if ($r.Signal -in $revokeSignals) { [void]$recos.Add("Révoquer (compte $($r.Signal.ToLower()))") }
                else { [void]$recos.Add("Vérifier l'usage (compte $($r.Signal.ToLower()))") }
            }
        }
        if ($row.Role -match $PrivilegedRolePattern) {
            $score += 2
            [void]$flags.Add('Rôle à privilèges')
            if (-not $recos.Count) { [void]$recos.Add('Justifier le rôle à privilèges') }
        }

        $line = [ordered]@{
            Person       = $person
            Application  = $row.Application
            Role         = $row.Role
            AccessLabel  = $accessLabel
            Reviewer     = $reviewer
            Decision     = ""   # à remplir : Approve / Revoke
            Comment      = ""
        }
        if ($AppOwnersJson) { $line.ReviewerRole = $reviewerRole }
        $line.DecidedOn = ""   # à remplir : date de la décision (AAAA-MM-JJ)
        if ($AppCriticalityJson) {
            $line.AppCriticality  = $crit
            $line.ReviewFrequency = switch ($crit) { 'Non sensible' { 'Annuelle' } 'Non classée' { 'À définir' } default { 'Semestrielle' } }
        }
        if ($enriched) {
            $line.RiskFlags      = ($flags | Select-Object -Unique) -join ' ; '
            $line.RiskScore      = $score
            $line.Priority       = if ($score -ge 6) { 'Haute' } elseif ($score -ge 4) { 'Moyenne' } else { 'Basse' }
            $line.Recommendation = ($recos | Select-Object -Unique) -join ' ; '
        }

        $prev = $previous["$person|$($row.Application)|$($row.Role)"]
        if ($prev) {
            $line.Decision = $prev.Decision; $line.Comment = $prev.Comment
            $line.DecidedOn = "$($prev.DecidedOn)"
            $carried++
        }
        [void]$campaignRows.Add([PSCustomObject]$line)
    }
}

$sort = if ($enriched) { @('Reviewer', @{ Expression = { [int]$_.RiskScore }; Descending = $true }, 'Person', 'Application', 'Role') } else { @('Person', 'Application', 'Role') }
$campaignRows | Sort-Object $sort | Export-Csv $OutputCsv -NoTypeInformation -Encoding $csvEncoding

Write-Host ""
Write-Host "=== Campagne générée : $OutputCsv ($($campaignRows.Count) lignes à revoir) ===" -ForegroundColor Green
if ($AppCriticalityJson) {
    $campaignRows | Group-Object AppCriticality | Sort-Object Name |
        ForEach-Object { Write-Host ("  {0,-13} {1} ligne(s)" -f $_.Name, $_.Count) }
}
if ($AppOwnersJson) {
    $reviewers = @($campaignRows.Reviewer | Sort-Object -Unique)
    Write-Host ("  Reviewers : {0} ; lignes confiées au suppléant ou au comité pour éviter une auto-revue : {1}" -f $reviewers.Count, @($campaignRows | Where-Object ReviewerRole -like '*auto-revue*').Count)
}
if ($enriched) {
    $campaignRows | Group-Object Priority | Sort-Object { @{ 'Haute' = 0; 'Moyenne' = 1; 'Basse' = 2 }[$_.Name] } |
        ForEach-Object { Write-Host ("  Priorité {0,-8} {1} ligne(s)" -f $_.Name, $_.Count) }
    Write-Host ("  Lignes avec une recommandation : {0}" -f @($campaignRows | Where-Object Recommendation).Count)
}
if ($PreviousCampaignCsv) { Write-Host "  Décisions reprises de la campagne précédente : $carried" }
Write-Host "Remplir 'Decision' (Approve / Revoke) et 'DecidedOn', puis lancer Complete-CertificationCampaign.ps1"
