<#
.SYNOPSIS
    Détecte les violations de séparation des tâches (SoD — Separation of Duties) à partir
    d'un export d'audit d'accès (ex: produit par LDAP-App-Role-Audit), et fixe pour chacune
    un délai de traitement selon le niveau de la règle, la criticité de l'application et
    les dérogations accordées.

.DESCRIPTION
    Reconstruit la vue par personne (qui a quels rôles, sur quelles applications) à partir
    d'un CSV d'audit au format Application/AppDescription/Role/RoleDescription/MemberCount/
    Members, puis vérifie pour chaque personne si elle cumule deux accès déclarés
    incompatibles dans un fichier de règles SoD.

    Chaque violation reçoit :
      - le niveau (Critique / Élevé / Modéré), le statut (Validée / À valider) et
        l'archétype de la règle ;
      - la criticité la plus haute des deux applications concernées (app-criticality.json) ;
      - l'état de la dérogation éventuelle (sod-exceptions.json) ;
      - une date d'échéance et un indicateur de retard.

    Délais de traitement, comptés depuis la première détection :
      Critique : 1 jour   (aucune dérogation recevable)
      Élevé    : 5 jours  (ou date de fin d'une dérogation active)
      Modéré   : 15 jours sur une application « Très élevé », 30 jours sinon
      Règle « À valider » : pas d'échéance, la violation est remontée pour chiffrage.

.PARAMETER AuditCsv
    CSV d'audit d'accès en entrée (colonnes attendues : Application, Role, Members).

.PARAMETER SoDRulesJson
    Fichier JSON définissant les paires d'accès incompatibles. Format :
    [
      { "RuleName": "...", "Access1": "Application:Role", "Access2": "Application:Role",
        "Archetype": "A1", "Level": "Critique", "Status": "Validée" }
    ]
    Archetype, Level et Status sont facultatifs (défauts : vide, « Non qualifié », « Validée »).

.PARAMETER OutputCsv
    CSV de sortie listant chaque violation trouvée.

.PARAMETER ExceptionsJson
    (Facultatif) Dérogations accordées : Person, RuleName, StartDate, EndDate,
    CompensatingControl, ApprovedBy, Justification.

.PARAMETER AppCriticalityJson
    (Facultatif) Criticité de chaque application : Très élevé, Élevé ou Non sensible.

.PARAMETER AsOf
    Date de référence du contrôle (aujourd'hui par défaut). Utile pour rejouer un contrôle
    à une date donnée.

.PARAMETER Cumulate
    Fusionne avec le OutputCsv existant au lieu de l'écraser : une violation déjà connue garde
    sa date de première détection (son échéance ne glisse donc pas d'un contrôle à l'autre),
    et les violations d'audits précédents (autres périmètres) sont conservées.

.EXAMPLE
    .\Find-SoDViolations.ps1 -AuditCsv .\sample-data\LDAP_Applications_Roles_Audit.csv -SoDRulesJson .\sod-rules.json -ExceptionsJson .\sod-exceptions.json -AppCriticalityJson .\app-criticality.json
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$AuditCsv,

    [Parameter(Mandatory)]
    [string]$SoDRulesJson,

    [string]$OutputCsv = "SoD_Violations.csv",

    [string]$ExceptionsJson,

    [string]$AppCriticalityJson,

    [datetime]$AsOf = (Get-Date),

    [switch]$Cumulate
)

foreach ($f in @($AuditCsv, $SoDRulesJson, $ExceptionsJson, $AppCriticalityJson)) {
    if ($f -and -not (Test-Path $f)) {
        Write-Host "Fichier introuvable : $f" -ForegroundColor Red
        exit 1
    }
}

# -Encoding UTF8 ajoute le BOM sous Windows PowerShell 5.1 mais pas sous PowerShell 7+, où
# Excel (locale FR) lit alors les accents comme du Windows-1252 et les corrompt. On force le
# BOM sur les deux versions.
$csvEncoding = if ($PSVersionTable.PSVersion.Major -ge 6) { 'utf8BOM' } else { 'UTF8' }

$today       = $AsOf.Date
$dateFormat  = 'yyyy-MM-dd'
$columns     = 'Person', 'RuleName', 'Access1', 'Access2', 'Archetype', 'Level', 'Status',
               'AppCriticality', 'Exception', 'DetectedOn', 'DueDate', 'Overdue', 'LastSeen'
$levelOrder  = @{ 'Critique' = 0; 'Élevé' = 1; 'Modéré' = 2 }
$critOrder   = @{ 'Très élevé' = 0; 'Élevé' = 1; 'Non sensible' = 2 }

$auditRows  = Import-Csv $AuditCsv
$sodRules   = Get-Content $SoDRulesJson -Raw -Encoding UTF8 | ConvertFrom-Json
$exceptions = if ($ExceptionsJson) { @(Get-Content $ExceptionsJson -Raw -Encoding UTF8 | ConvertFrom-Json) } else { @() }

$criticalityByApp = @{}
if ($AppCriticalityJson) {
    foreach ($a in (Get-Content $AppCriticalityJson -Raw -Encoding UTF8 | ConvertFrom-Json).Applications) {
        $criticalityByApp[$a.Application] = $a.Criticality
    }
}

Write-Host "Lignes d'audit chargées : $($auditRows.Count)"
Write-Host "Règles SoD chargées : $($sodRules.Count)"
Write-Host "Dérogations chargées : $($exceptions.Count)"

# --- Fonctions de qualification ---

function Get-AppCriticality([string]$access1, [string]$access2) {
    # Criticité la plus haute des deux applications de la règle.
    $levels = foreach ($acc in $access1, $access2) {
        $app = $acc.Split(':')[0]
        if ($criticalityByApp.ContainsKey($app)) { $criticalityByApp[$app] } else { 'Non classée' }
    }
    $levels | Sort-Object { if ($critOrder.ContainsKey($_)) { $critOrder[$_] } else { 9 } } | Select-Object -First 1
}

function Get-ExceptionState($person, $rule, [string]$level) {
    # Renvoie l'état lisible de la dérogation et, si elle est active, sa date de fin.
    $ex = $exceptions | Where-Object { $_.Person -eq $person -and $_.RuleName -eq $rule } | Select-Object -First 1
    if (-not $ex) { return @{ Label = 'Aucune'; ActiveUntil = $null } }
    if ($level -eq 'Critique') { return @{ Label = 'Non recevable (règle Critique)'; ActiveUntil = $null } }
    $start = [datetime]$ex.StartDate
    $end   = [datetime]$ex.EndDate
    if ($today -lt $start) { return @{ Label = "Pas encore active (début $($start.ToString($dateFormat)))"; ActiveUntil = $null } }
    if ($today -gt $end)   { return @{ Label = "Expirée le $($end.ToString($dateFormat))"; ActiveUntil = $null } }
    return @{ Label = "Active jusqu'au $($end.ToString($dateFormat))"; ActiveUntil = $end }
}

function Get-DueDate([datetime]$detectedOn, [string]$level, [string]$status, [string]$appCriticality, $activeUntil) {
    if ($status -ne 'Validée') { return $null }          # règle pas encore validée : pas d'échéance
    if ($activeUntil)          { return $activeUntil }  # dérogation active : échéance = sa date de fin
    switch ($level) {
        'Critique' { return $detectedOn.AddDays(1) }
        'Élevé'    { return $detectedOn.AddDays(5) }
        default    { if ($appCriticality -eq 'Très élevé') { return $detectedOn.AddDays(15) } else { return $detectedOn.AddDays(30) } }
    }
}

# --- Reconstruction de la vue par personne : Personne -> liste de "Application:Role" ---
$accessByPerson = @{}

foreach ($row in $auditRows) {
    # Ne sauter que les lignes sans membre — PAS les lignes à Role vide : un Role vide
    # signifie "accès direct à l'application" (pas via un rôle), c'est un accès légitime à
    # part entière, pas une ligne invalide à ignorer. (-not $row.Role) serait vrai pour une
    # chaîne vide et sauterait ces lignes à tort.
    if (-not $row.Members) { continue }

    $accessKey = "$($row.Application):$($row.Role)"
    $members = $row.Members -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" }

    foreach ($person in $members) {
        if (-not $accessByPerson.ContainsKey($person)) {
            $accessByPerson[$person] = [System.Collections.Generic.List[string]]::new()
        }
        $accessByPerson[$person].Add($accessKey)
    }
}

Write-Host "Personnes distinctes trouvées : $($accessByPerson.Keys.Count)"

# --- Violations déjà connues (mode -Cumulate) ---
$previous = @{}
if ($Cumulate -and (Test-Path $OutputCsv)) {
    foreach ($p in (Import-Csv $OutputCsv)) { $previous["$($p.Person)|$($p.RuleName)"] = $p }
    Write-Host "Violations déjà connues (cumul) : $($previous.Count)"
}

# --- Application des règles SoD ---
$violations = [System.Collections.ArrayList]::new()
$seen = @{}

foreach ($person in $accessByPerson.Keys) {
    $personAccess = $accessByPerson[$person]

    foreach ($rule in $sodRules) {
        if (-not ($personAccess -contains $rule.Access1 -and $personAccess -contains $rule.Access2)) { continue }

        $key    = "$person|$($rule.RuleName)"
        $level  = if ($rule.Level)  { $rule.Level }  else { 'Non qualifié' }
        $status = if ($rule.Status) { $rule.Status } else { 'Validée' }
        $crit   = Get-AppCriticality $rule.Access1 $rule.Access2
        $exc    = Get-ExceptionState $person $rule.RuleName $level

        # Une violation déjà connue garde sa date de première détection.
        $detectedOn = if ($previous.ContainsKey($key) -and $previous[$key].DetectedOn) { [datetime]$previous[$key].DetectedOn } else { $today }
        $due = Get-DueDate $detectedOn $level $status $crit $exc.ActiveUntil

        $seen[$key] = $true
        [void]$violations.Add([PSCustomObject]@{
            Person         = $person
            RuleName       = $rule.RuleName
            Access1        = $rule.Access1
            Access2        = $rule.Access2
            Archetype      = $rule.Archetype
            Level          = $level
            Status         = $status
            AppCriticality = $crit
            Exception      = $exc.Label
            DetectedOn     = $detectedOn.ToString($dateFormat)
            DueDate        = if ($due) { $due.ToString($dateFormat) } else { '' }
            Overdue        = if ($due -and $due -lt $today) { 'Oui' } else { 'Non' }
            LastSeen       = $today.ToString($dateFormat)
        })
    }
}

# Violations d'un contrôle précédent non revues cette fois (autre périmètre, ou accès retiré) :
# conservées telles quelles, LastSeen indique la dernière fois où elles ont été constatées.
foreach ($key in $previous.Keys) {
    if (-not $seen.ContainsKey($key)) { [void]$violations.Add(($previous[$key] | Select-Object $columns)) }
}

if ($violations.Count -gt 0) {
    $violations |
        Sort-Object @{ Expression = { if ($levelOrder.ContainsKey($_.Level)) { $levelOrder[$_.Level] } else { 9 } } },
                    @{ Expression = { if ($critOrder.ContainsKey($_.AppCriticality)) { $critOrder[$_.AppCriticality] } else { 9 } } },
                    Person, RuleName |
        Select-Object $columns |
        Export-Csv $OutputCsv -NoTypeInformation -Encoding $csvEncoding

    Write-Host ""
    Write-Host "=== $($violations.Count) violation(s) SoD trouvée(s) -> $OutputCsv ===" -ForegroundColor Yellow
    $violations | Group-Object Level | Sort-Object { if ($levelOrder.ContainsKey($_.Name)) { $levelOrder[$_.Name] } else { 9 } } |
        ForEach-Object { Write-Host ("  {0,-13} {1}" -f $_.Name, $_.Count) }
    $overdue = @($violations | Where-Object Overdue -eq 'Oui').Count
    $pending = @($violations | Where-Object Status -ne 'Validée').Count
    if ($overdue) { Write-Host "  Échéance dépassée : $overdue" -ForegroundColor Red }
    if ($pending) { Write-Host "  Issues de règles non validées (sans échéance) : $pending" -ForegroundColor Yellow }
}
else {
    Write-Host ""
    Write-Host "=== Aucune violation SoD trouvée ===" -ForegroundColor Green
    # On exporte quand même un fichier avec en-têtes pour que le résultat soit toujours
    # exploitable par un pipeline/script suivant, plutôt que de ne rien produire. Export-Csv ne
    # peut pas écrire des en-têtes à partir d'un pipeline vide : on écrit la ligne d'en-têtes
    # directement à la place.
    ($columns | ForEach-Object { "`"$_`"" }) -join ',' | Out-File $OutputCsv -Encoding $csvEncoding
}
