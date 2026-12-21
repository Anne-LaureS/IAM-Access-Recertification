<#
.SYNOPSIS
    Vérifie dans l'annuaire que les révocations décidées en recertification ont réellement été
    exécutées (boucle fermée) : une révocation décidée, ou déclarée faite, n'est pas une
    révocation faite.

.DESCRIPTION
    Compare trois sources :
      - les révocations à exécuter (Remediation_Actions.csv de Complete-CertificationCampaign.ps1),
        avec leur échéance ;
      - le journal d'exécution (facultatif) : ce que l'équipe d'exploitation déclare avoir fait
        (date, auteur, ticket) ;
      - un audit de l'annuaire relancé APRÈS l'exécution, avec résolution des groupes imbriqués
        (Get-LdapAppRoleAudit.ps1 -ResolveNested) : la seule preuve que l'accès a disparu.

    Statut de chaque révocation :
      Vérifiée                 accès absent de l'audit, exécution déclarée
      Vérifiée, non tracée     accès absent, mais aucune exécution déclarée : le retrait n'a pas
                               de trace (ticket) à présenter en audit
      Échec                    exécution déclarée, accès toujours présent
      En attente               accès présent, rien de déclaré, échéance non dépassée
      Hors délai               accès présent, échéance dépassée

    Avec -DirectAuditCsv (audit des membres directs), un accès encore présent est qualifié :
    direct, ou indirect par un groupe imbriqué. Un accès indirect ne disparaît pas en retirant la
    personne du groupe de l'application : il faut la retirer du groupe imbriqué.

.PARAMETER RemediationCsv
    Révocations décidées (Remediation_Actions.csv).

.PARAMETER AuditCsv
    Audit de l'annuaire relancé après l'exécution, avec -ResolveNested.

.PARAMETER DirectAuditCsv
    (Facultatif) Même audit, membres directs seulement : distingue accès direct et indirect.

.PARAMETER ExecutionLogCsv
    (Facultatif) Un ou plusieurs journaux d'exécutions déclarées : Person, Application, Role, ExecutedOn,
    ExecutedBy, Ticket. Tous sont lus : un retrait consigné dans l'un d'eux compte comme tracé.

.PARAMETER AsOf
    Date de vérification, comparée aux échéances (aujourd'hui par défaut).

.PARAMETER OutputCsv
    Résultat (Remediation_Verification.csv par défaut).

.EXAMPLE
    .\Test-RemediationApplied.ps1 -AuditCsv ..\LDAP-App-Role-Audit\Audit_Applications_OU_ResolveNested.csv `
        -DirectAuditCsv ..\LDAP-App-Role-Audit\Audit_Applications_OU.csv -ExecutionLogCsv .\Remediation_Execution_Log.csv
#>

[CmdletBinding()]
param(
    [string]$RemediationCsv = "Remediation_Actions.csv",

    [Parameter(Mandatory)]
    [string]$AuditCsv,

    [string]$DirectAuditCsv,

    [string[]]$ExecutionLogCsv,

    [datetime]$AsOf = (Get-Date),

    [string]$OutputCsv = "Remediation_Verification.csv"
)

foreach ($f in @($RemediationCsv, $AuditCsv, $DirectAuditCsv) + @($ExecutionLogCsv)) {
    if ($f -and -not (Test-Path $f)) {
        Write-Host "Fichier introuvable : $f" -ForegroundColor Red
        exit 1
    }
}
$csvEncoding = if ($PSVersionTable.PSVersion.Major -ge 6) { 'utf8BOM' } else { 'UTF8' }

# Une personne apparaît sous plusieurs formes selon la source : « Prénom Nom », un login, ou
# « Prénom Nom (login) ».
function Get-PersonKeys {
    param([string]$Person)
    $p = "$Person".Trim()
    $keys = @($p)
    if ($p -match '^(.*?)\s*\(([^)]+)\)\s*$') { $keys += $Matches[1].Trim(); $keys += $Matches[2].Trim() }
    $keys | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() }
}
function Get-MemberIndex {
    # Rôle -> liste des membres tels qu'écrits dans l'audit.
    param([string]$Path)
    $index = @{}
    foreach ($r in (Import-Csv $Path | Where-Object Role)) {
        $index[$r.Role] = @($r.Members -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    }
    $index
}
function Test-Member { param([string[]]$Members, [string]$Person)
    $keys = @(Get-PersonKeys $Person)
    [bool]($Members | Where-Object { @(Get-PersonKeys $_) | Where-Object { $_ -in $keys } })
}

$nested = Get-MemberIndex $AuditCsv
$direct = if ($DirectAuditCsv) { Get-MemberIndex $DirectAuditCsv } else { $null }
$declared = @{}
foreach ($logFile in @($ExecutionLogCsv | Where-Object { $_ })) {
    foreach ($e in (Import-Csv $logFile)) {
        foreach ($k in (Get-PersonKeys $e.Person)) { $declared["$k|$($e.Role)"] = $e }
    }
}

$results = foreach ($r in (Import-Csv $RemediationCsv)) {
    $log = @(Get-PersonKeys $r.Person) | ForEach-Object { $declared["$_|$($r.Role)"] } | Where-Object { $_ } | Select-Object -First 1
    $roleExists = $nested.ContainsKey($r.Role)
    $present = $roleExists -and (Test-Member $nested[$r.Role] $r.Person)
    $path = '—'; $detail = ''
    if ($present -and $direct) {
        if ($direct.ContainsKey($r.Role) -and (Test-Member $direct[$r.Role] $r.Person)) { $path = 'Direct' }
        else {
            $path = 'Indirect'
            $groups = @($direct[$r.Role] | Where-Object { $_ -match '^G-' })
            $detail = "Accès par un groupe imbriqué ($($groups -join ', ')) : retirer la personne de ce groupe, pas du groupe de l'application."
        }
    }
    $overdue = $r.DueDate -and $AsOf.Date -gt ([datetime]$r.DueDate)
    $status = if (-not $present) { if ($log) { 'Vérifiée' } else { 'Vérifiée, non tracée' } }
              elseif ($log) { 'Échec' }
              elseif ($overdue) { 'Hors délai' }
              else { 'En attente' }
    if (-not $roleExists) { $detail = 'Rôle absent de l''audit (supprimé ou renommé).' }
    elseif ($status -eq 'Échec' -and -not $detail) { $detail = 'Exécution déclarée, mais l''accès est toujours présent dans l''annuaire.' }
    elseif ($status -eq 'Vérifiée, non tracée') { $detail = 'Accès retiré, sans exécution déclarée : rattacher le retrait à un ticket.' }

    [PSCustomObject][ordered]@{
        Person      = $r.Person
        Application = $r.Application
        Role        = $r.Role
        DueDate     = $r.DueDate
        Declared    = if ($log) { 'Oui' } else { 'Non' }
        ExecutedOn  = if ($log) { $log.ExecutedOn } else { '' }
        Ticket      = if ($log) { $log.Ticket } else { '' }
        StillPresent = if ($present) { 'Oui' } else { 'Non' }
        AccessPath  = $path
        Status      = $status
        VerifiedOn  = $AsOf.ToString('yyyy-MM-dd')
        Detail      = $detail
    }
}
$results = @($results)
$order = @{ 'Échec' = 0; 'Hors délai' = 1; 'En attente' = 2; 'Vérifiée, non tracée' = 3; 'Vérifiée' = 4 }
$results | Sort-Object @{ Expression = { $order[$_.Status] } }, DueDate, Person | Export-Csv $OutputCsv -NoTypeInformation -Encoding $csvEncoding

Write-Host "=== Vérification des révocations au $($AsOf.ToString('yyyy-MM-dd')) : $($results.Count) -> $OutputCsv ===" -ForegroundColor Green
foreach ($s in 'Vérifiée', 'Vérifiée, non tracée', 'En attente', 'Hors délai', 'Échec') {
    $g = @($results | Where-Object Status -eq $s)
    if (-not $g.Count) { continue }
    $color = switch ($s) { 'Vérifiée' { 'Green' } 'En attente' { 'Gray' } default { 'Red' } }
    Write-Host ("  {0,-21} {1,2}" -f $s, $g.Count) -ForegroundColor $color
    if ($s -ne 'En attente') {
        foreach ($x in $g) { Write-Host ("      {0} / {1}{2}" -f $x.Person, $x.Role, $(if ($x.Detail) { " : $($x.Detail)" } else { '' })) }
    }
}
