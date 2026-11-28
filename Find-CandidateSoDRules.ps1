<#
.SYNOPSIS
    Propose des règles SoD candidates en confrontant les rôles réels d'une application à des
    archétypes de conflits (Créer vs Approuver, Payer vs Approuver, Administrer vs Contrôler…).

.DESCRIPTION
    Complément de Find-CrossAppAdminOverlap.ps1, qui ne repère que les cumuls « admin + admin »
    entre applications différentes. Ici, pour chaque application, les rôles dont le nom ou la
    description correspondent aux deux côtés d'un même archétype (sod-archetypes.json) forment
    une paire candidate.

    Pour chaque paire, le script indique :
      - l'archétype et le niveau proposé (repris de l'archétype) ;
      - le nombre de personnes qui cumulent déjà les deux rôles, pour prioriser la validation ;
      - si la paire figure déjà dans sod-rules.json.

    Les candidates ne sont jamais appliquées telles quelles : elles portent le statut
    « Candidate » et doivent être qualifiées par le propriétaire de l'application avant d'être
    copiées dans sod-rules.json (statut « À valider », puis « Validée »). Les mots-clés sont
    génériques et produisent des faux positifs : c'est un point de départ, pas un catalogue.

    Deux façons de placer un rôle d'un côté d'un archétype :
      - par FAMILLE (recommandé, -RoleFamilyCsv) : le rattachement rôle -> famille produit par
        Get-RoleFamilyMapping.ps1 (LDAP-App-Role-Audit) ; l'archétype oppose deux familles
        (Side1Families / Side2Families). Un même modèle de rôles sert alors à classer les rôles
        et à détecter les conflits ;
      - par MOTS-CLÉS (repli, sans -RoleFamilyCsv) : Side1Keywords / Side2Keywords cherchés dans
        le nom et la description du rôle.

.PARAMETER RoleFamilyCsv
    (Facultatif) Rattachement rôle -> famille (colonnes Application, Role, Family).

.PARAMETER AuditCsv
    CSV d'audit (colonnes : Application, Role, RoleDescription, Members).

.PARAMETER ArchetypesJson
    Catalogue d'archétypes et de mots-clés (sod-archetypes.json par défaut).

.PARAMETER SoDRulesJson
    (Facultatif) Règles existantes, pour signaler les candidates déjà au catalogue.

.PARAMETER RulesOutputJson
    Candidates au format de sod-rules.json (statut « Candidate »).

.PARAMETER EvidenceOutputCsv
    Détail par candidate, trié par nombre de personnes concernées.

.EXAMPLE
    .\Find-CandidateSoDRules.ps1 -AuditCsv .\sample-data\LDAP_Applications_Roles_Audit.csv -RoleFamilyCsv .\sample-data\Role_Family_Mapping.csv -SoDRulesJson .\sod-rules.json
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$AuditCsv,

    [string]$RoleFamilyCsv,

    [string]$ArchetypesJson = "sod-archetypes.json",

    [string]$SoDRulesJson,

    [string]$RulesOutputJson = "Candidate_SoD_Rules_Archetypes.json",

    [string]$EvidenceOutputCsv = "Candidate_SoD_Rules_Archetypes_Evidence.csv"
)

foreach ($f in @($AuditCsv, $RoleFamilyCsv, $ArchetypesJson, $SoDRulesJson)) {
    if ($f -and -not (Test-Path $f)) {
        Write-Host "Fichier introuvable : $f" -ForegroundColor Red
        exit 1
    }
}

$csvEncoding = if ($PSVersionTable.PSVersion.Major -ge 6) { 'utf8BOM' } else { 'UTF8' }

function ConvertTo-MatchText([string]$Text) {
    # « Rôle Décisionnaire Crédit - accord » -> « role decisionnaire credit accord » :
    # minuscules, sans accents, CamelCase et tirets séparés, pour un matching robuste.
    if (-not $Text) { return '' }
    $Text = $Text -creplace '([a-z])([A-Z])', '$1 $2' -replace '[_\-/]', ' '
    $normalized = $Text.Normalize([Text.NormalizationForm]::FormD)
    $sb = [System.Text.StringBuilder]::new()
    foreach ($ch in $normalized.ToCharArray()) {
        if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [Globalization.UnicodeCategory]::NonSpacingMark) {
            [void]$sb.Append($ch)
        }
    }
    return $sb.ToString().ToLowerInvariant()
}

function Test-Keyword([string]$MatchText, [string[]]$Keywords) {
    # Un mot-clé doit commencer un mot : « valid » trouve « validateur », pas « invalide ».
    foreach ($kw in $Keywords) {
        if ($MatchText -match ('(^|[^a-z0-9])' + [regex]::Escape($kw))) { return $true }
    }
    return $false
}

$auditRows  = Import-Csv $AuditCsv
$archetypes = Get-Content $ArchetypesJson -Raw -Encoding UTF8 | ConvertFrom-Json
$familyOf = @{}
if ($RoleFamilyCsv) {
    foreach ($m in (Import-Csv $RoleFamilyCsv)) { $familyOf["$($m.Application):$($m.Role)"] = $m.Family }
}
$useFamilies = $familyOf.Count -gt 0
$known = @{}
if ($SoDRulesJson) {
    foreach ($r in (Get-Content $SoDRulesJson -Raw | ConvertFrom-Json)) {
        $known[((@($r.Access1, $r.Access2) | Sort-Object) -join '||')] = $r.RuleName
    }
}

# Rôles par application (les lignes à Role vide = accès direct, sans rôle à comparer).
$rolesByApp = @{}
foreach ($row in $auditRows) {
    if (-not $row.Application -or -not $row.Role) { continue }
    if (-not $rolesByApp.ContainsKey($row.Application)) {
        $rolesByApp[$row.Application] = [System.Collections.Generic.List[object]]::new()
    }
    $rolesByApp[$row.Application].Add([PSCustomObject]@{
        Role      = $row.Role
        Family    = $familyOf["$($row.Application):$($row.Role)"]
        MatchText = ConvertTo-MatchText "$($row.Role) $($row.RoleDescription)"
        Members   = @($row.Members -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    })
}

Write-Host "Applications avec rôles : $($rolesByApp.Count)"
Write-Host "Archétypes chargés : $($archetypes.Count)"
if ($useFamilies) {
    $unmapped = @($rolesByApp.Values | ForEach-Object { $_ } | Where-Object { -not $_.Family }).Count
    Write-Host "Mode : familles de rôles ($($familyOf.Count) rôles rattachés$(if ($unmapped) { ", $unmapped rôle(s) de l'audit sans famille, ignorés" }))"
} else {
    Write-Host "Mode : mots-clés (sans -RoleFamilyCsv)"
}

$candidates = [System.Collections.ArrayList]::new()
$seenPairs  = @{}   # une paire n'est proposée qu'une fois, sous le premier archétype qui la trouve

foreach ($app in ($rolesByApp.Keys | Sort-Object)) {
    $roles = $rolesByApp[$app]
    foreach ($arch in $archetypes) {
        if ($useFamilies) {
            $side1 = @($roles | Where-Object { $_.Family -and $_.Family -in $arch.Side1Families })
            $side2 = @($roles | Where-Object { $_.Family -and $_.Family -in $arch.Side2Families })
        } else {
            $side1 = @($roles | Where-Object { Test-Keyword $_.MatchText $arch.Side1Keywords })
            $side2 = @($roles | Where-Object { Test-Keyword $_.MatchText $arch.Side2Keywords })
        }
        foreach ($r1 in $side1) {
            foreach ($r2 in $side2) {
                if ($r1.Role -eq $r2.Role) { continue }
                $access1 = "${app}:$($r1.Role)"
                $access2 = "${app}:$($r2.Role)"
                $pairKey = (@($access1, $access2) | Sort-Object) -join '||'
                if ($seenPairs.ContainsKey($pairKey)) { continue }
                $seenPairs[$pairKey] = $true

                $overlap = @($r1.Members | Where-Object { $r2.Members -contains $_ })
                [void]$candidates.Add([PSCustomObject]@{
                    RuleName          = "$app — $($arch.Name)"
                    Access1           = $access1
                    Access2           = $access2
                    Archetype         = $arch.Code
                    Families          = if ($useFamilies) { "$($r1.Family) / $($r2.Family)" } else { '' }
                    Level             = $arch.ProposedLevel
                    Status            = 'Candidate'
                    Comment           = $arch.Comment
                    AlreadyInCatalog  = if ($known.ContainsKey($pairKey)) { $known[$pairKey] } else { '' }
                    PeopleAffectedNow = $overlap.Count
                    PeopleNames       = $overlap -join '; '
                })
            }
        }
    }
}

Write-Host ""
$new = @($candidates | Where-Object { -not $_.AlreadyInCatalog })
Write-Host "=== $($candidates.Count) paire(s) candidate(s), dont $($new.Count) absente(s) du catalogue ===" -ForegroundColor Yellow

$new | Select-Object RuleName, Access1, Access2, Archetype, Level, Status, Comment |
    ConvertTo-Json -Depth 5 | Out-File $RulesOutputJson -Encoding utf8
$candidates | Sort-Object @{ Expression = 'PeopleAffectedNow'; Descending = $true }, RuleName |
    Export-Csv $EvidenceOutputCsv -NoTypeInformation -Encoding $csvEncoding

Write-Host "Candidates absentes du catalogue -> $RulesOutputJson"
Write-Host "Preuves (toutes les paires)     -> $EvidenceOutputCsv"
Write-Host "Rappel : à faire qualifier par le propriétaire de l'application avant tout ajout à sod-rules.json." -ForegroundColor Yellow
