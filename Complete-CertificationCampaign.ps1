<#
.SYNOPSIS
    Traite une campagne de recertification remplie (générée par New-CertificationCampaign.ps1) :
    révocations à exécuter, contrôle de la qualité de la revue, règle de clôture des lignes non
    traitées, et preuve d'audit de la campagne.

.DESCRIPTION
    Lit le CSV de campagne une fois les colonnes "Decision" (Approve / Revoke, insensible à la
    casse) et "DecidedOn" remplies par les reviewers. Produit :

    1. Révocations (OutputCsv)
       Une ligne par Decision = Revoke, avec une échéance comptée depuis la clôture :
         15 jours : application « Très élevé » ou rôle à privilèges (-PrivilegedRolePattern)
         30 jours : autres accès
       La criticité est lue dans la colonne AppCriticality de la campagne si elle existe, sinon
       dans -AppCriticalityJson.

    2. Qualité de la revue (QualityCsv) : une revue de façade se repère dans les décisions.
         Auto-revue                     le reviewer est le titulaire de l'accès
         Décision non datée             Decision remplie, DecidedOn vide
         Décision après l'échéance      DecidedOn postérieure à -ReviewDeadline
         Compte à risque approuvé       Approve alors que la recommandation était de révoquer
                                        (compte orphelin, leaver actif, désactivé avec accès)
         Cumul SoD maintenu             (avec -SoDViolationsCsv) cumul d'une règle validée, sans
                                        dérogation active, dont au moins un rôle est approuvé et
                                        aucun n'est révoqué
         Approbation systématique       reviewer qui a décidé au moins -RubberStampMinimum lignes
                                        et n'en a révoqué aucune
       Chaque reviewer reçoit aussi son taux d'avancement et ses lignes prioritaires restantes.

    3. Lignes non traitées à l'échéance (UntreatedCsv) : la règle de clôture dit quoi en faire.
         Révocation par défaut   application Très élevé, rôle à privilèges ou priorité Haute :
                                 un accès sensible non justifié n'est pas conservé ;
         Escalade                autres lignes : relance, puis décision par le suppléant ou le
                                 comité des accès (colonne EscalateTo, avec -AppOwnersJson).
       Sans -ApplyUntreatedPolicy, ces actions sont seulement listées (campagne en cours). Avec,
       les révocations par défaut sont ajoutées au fichier des révocations.

    4. Preuve d'audit (EvidenceJson) : dates, paramètres, compteurs, statistiques par reviewer
       et empreinte SHA-256 de la campagne et de chaque fichier produit. Une modification
       ultérieure de la campagne close se voit en recalculant l'empreinte.

.PARAMETER CampaignCsv
    CSV de campagne rempli en entrée (colonnes : Person, Application, Role, AccessLabel,
    Reviewer, Decision, Comment ; facultatives : DecidedOn, ReviewerRole, AppCriticality,
    Priority, Recommendation).

.PARAMETER OutputCsv
    CSV de sortie listant les actions de remédiation (révocations).

.PARAMETER AppCriticalityJson
    (Facultatif) Criticité de chaque application, si la campagne ne la porte pas.

.PARAMETER AppOwnersJson
    (Facultatif) Propriétaires et suppléants (app-owners.json) : destinataires des escalades.

.PARAMETER SoDViolationsCsv
    (Facultatif) Violations SoD, pour repérer les cumuls maintenus.

.PARAMETER PrivilegedRolePattern
    Expression régulière qui repère un rôle à privilèges (« Admin » par défaut).

.PARAMETER ClosedOn
    Date de clôture de la campagne, point de départ des échéances (aujourd'hui par défaut).

.PARAMETER ReviewDeadline
    Date limite des décisions (la date de clôture par défaut).

.PARAMETER ApplyUntreatedPolicy
    Applique la règle de clôture : les révocations par défaut rejoignent les révocations.

.PARAMETER RubberStampMinimum
    Nombre de décisions à partir duquel un reviewer sans aucune révocation est signalé (5).

.EXAMPLE
    .\Complete-CertificationCampaign.ps1 -CampaignCsv .\CertificationCampaign.csv -AppOwnersJson .\app-owners.json -SoDViolationsCsv .\SoD_Violations.csv
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$CampaignCsv,

    [string]$OutputCsv = "Remediation_Actions.csv",

    [string]$AppCriticalityJson,

    [string]$AppOwnersJson,

    [string]$SoDViolationsCsv,

    [string]$PrivilegedRolePattern = 'Admin',

    [datetime]$ClosedOn = (Get-Date),

    [Nullable[datetime]]$ReviewDeadline,

    [switch]$ApplyUntreatedPolicy,

    [int]$RubberStampMinimum = 5,

    [string]$QualityCsv = "Review_Quality.csv",

    [string]$UntreatedCsv = "Untreated_Actions.csv",

    [string]$EvidenceJson = "Campaign_Evidence.json"
)

foreach ($f in @($CampaignCsv, $AppCriticalityJson, $AppOwnersJson, $SoDViolationsCsv)) {
    if ($f -and -not (Test-Path $f)) {
        Write-Host "Fichier introuvable : $f" -ForegroundColor Red
        exit 1
    }
}
# Windows PowerShell 5.1 déballe un [Nullable[datetime]] : on le lit directement.
$deadline = if ($ReviewDeadline) { ([datetime]$ReviewDeadline).Date } else { $ClosedOn.Date }

# -Encoding UTF8 ajoute le BOM sous Windows PowerShell 5.1 mais pas sous PowerShell 7+, où
# Excel (locale FR) lit alors les accents comme du Windows-1252 et les corrompt. On force le
# BOM sur les deux versions.
$csvEncoding = if ($PSVersionTable.PSVersion.Major -ge 6) { 'utf8BOM' } else { 'UTF8' }

function Get-PersonKeys {
    param([string]$Person)
    $p = "$Person".Trim()
    $keys = @($p)
    if ($p -match '^(.*?)\s*\(([^)]+)\)\s*$') { $keys += $Matches[1].Trim(); $keys += $Matches[2].Trim() }
    $keys | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() }
}
function Test-SamePerson { param([string]$A, [string]$B)
    if (-not $A -or -not $B) { return $false }
    [bool](@(Get-PersonKeys $A) | Where-Object { $_ -in @(Get-PersonKeys $B) })
}

$criticalityByApp = @{}
if ($AppCriticalityJson) {
    foreach ($a in (Get-Content $AppCriticalityJson -Raw -Encoding UTF8 | ConvertFrom-Json).Applications) {
        $criticalityByApp[$a.Application] = $a.Criticality
    }
}
$owners = @{}; $committee = 'Comité des accès'
if ($AppOwnersJson) {
    $o = Get-Content $AppOwnersJson -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($o.AccessCommittee) { $committee = $o.AccessCommittee }
    foreach ($a in $o.Applications) { $owners[$a.Application] = $a }
}

$campaignRows = @(Import-Csv $CampaignCsv)
Write-Host "Lignes de campagne chargées : $($campaignRows.Count)"

function Get-Criticality($row) {
    if ($row.AppCriticality) { $row.AppCriticality }
    elseif ($criticalityByApp.ContainsKey($row.Application)) { $criticalityByApp[$row.Application] }
    else { 'Non classée' }
}
function Get-Decision($row) { if ($row.Decision) { $row.Decision.Trim().ToLower() } else { '' } }

# --- 1. Révocations ---
$revoked   = [System.Collections.ArrayList]::new()
$approved  = 0
$untreated = [System.Collections.ArrayList]::new()
foreach ($row in $campaignRows) {
    switch (Get-Decision $row) {
        "revoke" {
            $crit = Get-Criticality $row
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
        "approve" { $approved++ }
        default   { [void]$untreated.Add($row) }
    }
}

# --- 2. Qualité de la revue ---
$findings = [System.Collections.ArrayList]::new()
function Add-Finding($row, [string]$type, [string]$detail) {
    [void]$findings.Add([PSCustomObject]@{
        Finding = $type; Reviewer = $row.Reviewer; Person = $row.Person; Application = $row.Application
        Role = $row.Role; Decision = $row.Decision; DecidedOn = $row.DecidedOn; Detail = $detail
    })
}
foreach ($row in $campaignRows) {
    $d = Get-Decision $row
    if ($d -and (Test-SamePerson $row.Reviewer $row.Person)) { Add-Finding $row 'Auto-revue' 'Le reviewer est le titulaire de l''accès.' }
    if ($d -in 'approve', 'revoke') {
        if (-not $row.DecidedOn) { Add-Finding $row 'Décision non datée' 'DecidedOn vide : la décision ne peut pas être située par rapport à l''échéance.' }
        elseif (([datetime]$row.DecidedOn).Date -gt $deadline) { Add-Finding $row 'Décision après l''échéance' "Décidée le $($row.DecidedOn), échéance le $($deadline.ToString('yyyy-MM-dd'))." }
    }
    if ($d -eq 'approve' -and $row.Recommendation -match 'Révoquer \(compte') {
        Add-Finding $row 'Compte à risque approuvé' $row.Recommendation
    }
}
if ($SoDViolationsCsv) {
    $byPersonRole = @{}
    foreach ($row in $campaignRows) { foreach ($k in (Get-PersonKeys $row.Person)) { $byPersonRole["$k|$($row.Role)"] = $row } }
    foreach ($v in (Import-Csv $SoDViolationsCsv)) {
        if ($v.Status -and $v.Status -ne 'Validée') { continue }
        if ($v.Exception -like 'Active*') { continue }
        $lines = foreach ($access in $v.Access1, $v.Access2) {
            $role = ($access -split ':', 2)[-1]
            @(Get-PersonKeys $v.Person) | ForEach-Object { $byPersonRole["$_|$role"] } | Where-Object { $_ } | Select-Object -First 1
        }
        $decisions = @($lines | ForEach-Object { Get-Decision $_ })
        if ($decisions -contains 'approve' -and $decisions -notcontains 'revoke') {
            $first = @($lines | Where-Object { (Get-Decision $_) -eq 'approve' })[0]
            Add-Finding $first 'Cumul SoD maintenu' "$($v.RuleName) ($($v.Level)) : aucun des deux rôles révoqué, pas de dérogation active."
        }
    }
}
$reviewerStats = @($campaignRows | Group-Object Reviewer | ForEach-Object {
    $g = $_.Group
    $ap = @($g | Where-Object { (Get-Decision $_) -eq 'approve' }).Count
    $rv = @($g | Where-Object { (Get-Decision $_) -eq 'revoke' }).Count
    [PSCustomObject][ordered]@{
        Reviewer          = if ($_.Name) { $_.Name } else { '(non attribué)' }
        Lines             = $g.Count
        Approved          = $ap
        Revoked           = $rv
        Untreated         = $g.Count - $ap - $rv
        CompletionPercent = [math]::Round(100 * ($ap + $rv) / $g.Count, 1)
        HighPriorityLeft  = @($g | Where-Object { $_.Priority -eq 'Haute' -and -not (Get-Decision $_) }).Count
    }
})
foreach ($s in $reviewerStats) {
    if ($s.Approved + $s.Revoked -ge $RubberStampMinimum -and $s.Revoked -eq 0) {
        [void]$findings.Add([PSCustomObject]@{ Finding = 'Approbation systématique'; Reviewer = $s.Reviewer; Person = ''; Application = ''; Role = ''
            Decision = ''; DecidedOn = ''; Detail = "$($s.Approved) décisions, aucune révocation." })
    }
}
$findings | Sort-Object Finding, Reviewer, Person | Export-Csv $QualityCsv -NoTypeInformation -Encoding $csvEncoding

# --- 3. Lignes non traitées : règle de clôture ---
$untreatedActions = @(foreach ($row in $untreated) {
    $crit = Get-Criticality $row
    $privileged = [bool]($row.Role -match $PrivilegedRolePattern)
    $sensitive = ($crit -eq 'Très élevé' -or $privileged -or $row.Priority -eq 'Haute')
    $own = $owners[$row.Application]
    $escalateTo = if ($sensitive) { '' }
                  elseif ($own -and $own.Backup -and $row.Reviewer -ne $own.Backup -and -not (Test-SamePerson $own.Backup $row.Person)) { $own.Backup }
                  else { $committee }
    [PSCustomObject][ordered]@{
        Person         = $row.Person
        Application    = $row.Application
        Role           = $row.Role
        Reviewer       = $row.Reviewer
        AppCriticality = $crit
        Priority       = $row.Priority
        Action         = if ($sensitive) { 'Révocation par défaut' } else { 'Escalade' }
        Reason         = if ($crit -eq 'Très élevé') { 'Application Très élevé non revue' } elseif ($privileged) { 'Rôle à privilèges non revu' } elseif ($sensitive) { 'Ligne de priorité Haute non revue' } else { 'Relance, puis décision par le suppléant ou le comité' }
        EscalateTo     = $escalateTo
        DueDate        = $ClosedOn.Date.AddDays(15).ToString('yyyy-MM-dd')
    }
})
$untreatedActions | Sort-Object Action, Application, Person | Export-Csv $UntreatedCsv -NoTypeInformation -Encoding $csvEncoding
$defaultRevocations = @($untreatedActions | Where-Object Action -eq 'Révocation par défaut')
if ($ApplyUntreatedPolicy) {
    foreach ($u in $defaultRevocations) {
        [void]$revoked.Add([PSCustomObject]@{
            Person = $u.Person; Application = $u.Application; Role = $u.Role
            AccessLabel = "$($u.Application) / $($u.Role)"; Reviewer = 'Règle de clôture'
            Comment = "Révocation par défaut : $($u.Reason.ToLower())"; AppCriticality = $u.AppCriticality
            Privileged = if ($u.Role -match $PrivilegedRolePattern) { 'Oui' } else { 'Non' }; DueDate = $u.DueDate
        })
    }
}
$revoked | Sort-Object DueDate, Person, Application, Role | Export-Csv $OutputCsv -NoTypeInformation -Encoding $csvEncoding

# --- 4. Preuve d'audit ---
function Get-FileEvidence([string]$Path, [string]$Role) {
    [ordered]@{ role = $Role; file = (Split-Path $Path -Leaf); sha256 = (Get-FileHash $Path -Algorithm SHA256).Hash.ToLower(); lines = @(Import-Csv $Path).Count }
}
$evidence = [ordered]@{
    campaign       = (Split-Path $CampaignCsv -Leaf)
    closedOn       = $ClosedOn.ToString('yyyy-MM-dd')
    reviewDeadline = $deadline.ToString('yyyy-MM-dd')
    generatedAt    = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss')
    generatedBy    = 'Complete-CertificationCampaign.ps1'
    policy         = [ordered]@{
        revocationDelays     = 'Très élevé ou rôle à privilèges : 15 jours ; autres : 30 jours'
        untreatedLines       = 'Très élevé, rôle à privilèges ou priorité Haute : révocation par défaut ; autres : escalade'
        untreatedPolicyApplied = [bool]$ApplyUntreatedPolicy
        rubberStampMinimum   = $RubberStampMinimum
    }
    counts         = [ordered]@{
        lines = $campaignRows.Count; approved = $approved; revoked = @($revoked | Where-Object Reviewer -ne 'Règle de clôture').Count
        untreated = $untreated.Count; defaultRevocations = $defaultRevocations.Count
        escalations = @($untreatedActions | Where-Object Action -eq 'Escalade').Count
        qualityFindings = $findings.Count
    }
    reviewers      = $reviewerStats
    files          = @(
        (Get-FileEvidence $CampaignCsv 'campagne revue')
        (Get-FileEvidence $OutputCsv 'révocations')
        (Get-FileEvidence $QualityCsv 'qualité de la revue')
        (Get-FileEvidence $UntreatedCsv 'lignes non traitées')
    )
}
$evidencePath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($EvidenceJson)
[IO.File]::WriteAllText($evidencePath, ($evidence | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding $false))

# --- Résumé ---
Write-Host ""
Write-Host "=== Résumé de la campagne (clôture $($ClosedOn.ToString('yyyy-MM-dd')), échéance des décisions $($deadline.ToString('yyyy-MM-dd'))) ===" -ForegroundColor Cyan
Write-Host "Accès revus au total : $($campaignRows.Count)"
Write-Host "Approuvés            : $approved" -ForegroundColor Green
Write-Host "À révoquer           : $($revoked.Count) -> $OutputCsv" -ForegroundColor Yellow
$revoked | Group-Object DueDate | Sort-Object Name |
    ForEach-Object { Write-Host ("  échéance {0} : {1} révocation(s)" -f $_.Name, $_.Count) }
if ($untreated.Count -gt 0) {
    $verb = if ($ApplyUntreatedPolicy) { 'appliquée' } else { 'à appliquer à la clôture' }
    Write-Host ("Non traités : {0} -> {1} (règle de clôture {2})" -f $untreated.Count, $UntreatedCsv, $verb) -ForegroundColor Red
    Write-Host ("  révocation par défaut : {0} ; escalade : {1}" -f $defaultRevocations.Count, ($untreated.Count - $defaultRevocations.Count))
}
Write-Host "Qualité de la revue : $($findings.Count) constat(s) -> $QualityCsv" -ForegroundColor $(if ($findings.Count) { 'Yellow' } else { 'Green' })
$findings | Group-Object Finding | Sort-Object Name | ForEach-Object { Write-Host ("  {0,-28} {1}" -f $_.Name, $_.Count) }
Write-Host "Preuve d'audit : $EvidenceJson (empreintes SHA-256 de la campagne et des fichiers produits)"
