<#
.SYNOPSIS
    Déduit la criticité de chaque application (Très élevé / Élevé / Non sensible) à partir de
    critères explicites, et écrit app-criticality.json.

.DESCRIPTION
    La criticité n'est pas saisie : elle découle de cinq critères.

      Déclarés par le métier (app-criteria.json), que l'annuaire ne peut pas connaître :
        FinancialImpact   l'application fait bouger de l'argent ou engage un financement ;
        Regulatory        elle relève d'une obligation réglementaire forte (ex: LCB-FT) ;
        SensitiveData     elle porte des données sensibles (personnelles, clients, juridiques).

      Détectés automatiquement :
        Rôles à privilèges   l'audit montre au moins un rôle dont le nom correspond à
                             -PrivilegedRolePattern (« Admin » par défaut) ;
        Règle SoD validée    l'application figure dans une règle « Validée » de sod-rules.json.

    Règle de décision :
      Très élevé    impact financier OU obligation réglementaire ;
      Élevé         sinon, données sensibles OU rôles à privilèges OU règle SoD validée ;
      Non sensible  aucun critère.

    Une application de l'audit absente de app-criteria.json est signalée : ses critères métier
    restent à déclarer, elle n'est classée que sur les critères détectés.

    Outils d'administration des accès (admin-tools.json, régénéré depuis la CMDB) : midPoint,
    bastion, coffre, Okta, Wazuh. Ils ne sont pas dans l'audit des rôles ni dans les campagnes, mais
    leur criticité compte (MFA exigé, revue des identités non humaines) :
      un outil qui attribue ou ouvre des accès hérite de la criticité la plus haute de ce qu'il
      administre (« * » : toutes les applications de l'audit ; un outil peut en administrer un autre,
      comme Okta devant midPoint et le bastion) ;
      sinon, il est classé sur ses critères déclarés, comme une application.
    Ils sont écrits à part (AdminTools) : les scripts de campagne ne lisent que Applications.

    Le fichier produit garde le format attendu par Find-SoDViolations.ps1,
    New-CertificationCampaign.ps1 et Complete-CertificationCampaign.ps1 (Applications[] avec
    Application et Criticality), plus le détail des critères retenus.

.PARAMETER AuditCsv
    Audit des rôles (Application, Role).

.PARAMETER CriteriaJson
    Critères déclarés (app-criteria.json par défaut).

.PARAMETER SoDRulesJson
    Règles SoD (sod-rules.json par défaut).

.PARAMETER PrivilegedRolePattern
    Expression régulière qui repère un rôle à privilèges (« Admin » par défaut).

.PARAMETER AdminToolsJson
    Outils d'administration des accès (admin-tools.json par défaut). Ignoré s'il est absent.

.PARAMETER OutputJson
    Criticité déduite (app-criticality.json par défaut).

.EXAMPLE
    .\Update-AppCriticality.ps1 -AuditCsv .\sample-data\LDAP_Applications_Roles_Audit.csv
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$AuditCsv,

    [string]$CriteriaJson = "app-criteria.json",

    [string]$SoDRulesJson = "sod-rules.json",

    [string]$PrivilegedRolePattern = 'Admin',

    [string]$AdminToolsJson = "admin-tools.json",

    [string]$OutputJson = "app-criticality.json"
)

foreach ($f in $AuditCsv, $CriteriaJson, $SoDRulesJson) {
    if (-not (Test-Path $f)) { Write-Host "Fichier introuvable : $f" -ForegroundColor Red; exit 1 }
}

$criteria = Get-Content $CriteriaJson -Raw -Encoding UTF8 | ConvertFrom-Json
$declared = @{}
foreach ($a in $criteria.Applications) { $declared[$a.Application] = $a }

$audit = @(Import-Csv $AuditCsv)
$apps = @($audit.Application | Sort-Object -Unique)

$privileged = @{}
foreach ($row in $audit | Where-Object { $_.Role -match $PrivilegedRolePattern }) { $privileged[$row.Application] = $true }

$sodApps = @{}
foreach ($r in (Get-Content $SoDRulesJson -Raw -Encoding UTF8 | ConvertFrom-Json)) {
    if ($r.Status -and $r.Status -ne 'Validée') { continue }
    foreach ($acc in $r.Access1, $r.Access2) { $sodApps[$acc.Split(':')[0]] = $true }
}

$order = @{ 'Très élevé' = 0; 'Élevé' = 1; 'Non sensible' = 2 }
$undeclared = [System.Collections.Generic.List[string]]::new()

$result = foreach ($app in $apps) {
    $d = $declared[$app]
    if (-not $d) { $undeclared.Add($app) }
    $reasons = [System.Collections.Generic.List[string]]::new()
    if ($d -and $d.FinancialImpact) { $reasons.Add('impact financier') }
    if ($d -and $d.Regulatory)      { $reasons.Add("réglementaire ($($d.Regulatory))") }
    if ($d -and $d.SensitiveData)   { $reasons.Add('données sensibles') }
    if ($privileged[$app])          { $reasons.Add('rôles à privilèges') }
    if ($sodApps[$app])             { $reasons.Add('règle SoD validée') }

    $level = if ($d -and ($d.FinancialImpact -or $d.Regulatory)) { 'Très élevé' }
             elseif ($reasons.Count) { 'Élevé' }
             else { 'Non sensible' }

    [PSCustomObject][ordered]@{
        Application = $app
        Criticality = $level
        Criteria    = if ($reasons.Count) { $reasons -join ', ' } else { 'aucun critère' }
        Note        = if ($d) { $d.Note } else { 'critères métier non déclarés' }
    }
}
$result = @($result | Sort-Object @{ Expression = { $order[$_.Criticality] } }, Application)

# --- Outils d'administration des accès ---
$toolsOut = @()
if (Test-Path $AdminToolsJson) {
    $levelOf = @{}
    foreach ($r in $result) { $levelOf[$r.Application] = $r.Criticality }
    $toolDefs = @{}
    foreach ($x in (Get-Content $AdminToolsJson -Raw -Encoding UTF8 | ConvertFrom-Json).Tools) { $toolDefs[$x.Tool] = $x }
    $levels = @('Très élevé', 'Élevé', 'Non sensible')
    $toolLevel = @{}; $toolReason = @{}
    function Resolve-ToolLevel([string]$Name, [string[]]$Path) {
        if ($toolLevel.ContainsKey($Name)) { return $toolLevel[$Name] }
        if ($Name -in $Path) { throw "Outils qui s'administrent en boucle : $(($Path + $Name) -join ' -> ')" }
        $x = $toolDefs[$Name]
        $reasons = [System.Collections.Generic.List[string]]::new()
        $best = 2
        if ($x.GrantsAccess) {
            $targets = @(foreach ($a in @($x.Administers)) { if ($a -eq '*') { $result.Application } else { $a } }) | Select-Object -Unique
            $top = @()
            foreach ($a in $targets) {
                $l = if ($toolDefs.ContainsKey($a)) { Resolve-ToolLevel $a ($Path + $Name) } elseif ($levelOf.ContainsKey($a)) { $levelOf[$a] } else { $null }
                if ($null -eq $l) { continue }
                $rank = $order[$l]
                if ($rank -lt $best) { $best = $rank; $top = @($a) } elseif ($rank -eq $best) { $top += $a }
            }
            $scope = if (@($x.Administers) -contains '*') { "toutes les applications de l'annuaire" } else { (@($x.Administers) -join ', ') }
            $shown = @($top | Sort-Object | Select-Object -First 3)
            $more = if ($top.Count -gt 3) { '…' } else { '' }
            $reasons.Add("attribue ou ouvre des accès : $scope, dont $($levels[$best]) ($($shown -join ', ')$more)")
        }
        if ($x.SensitiveData) {
            $reasons.Add('données sensibles')
            if ($best -gt 1) { $best = 1 }
        }
        $toolLevel[$Name] = $levels[$best]
        $toolReason[$Name] = if ($reasons.Count) { $reasons -join ' ; ' } else { 'aucun critère' }
        return $toolLevel[$Name]
    }
    $toolsOut = @(foreach ($n in $toolDefs.Keys | Sort-Object) {
        $lvl = Resolve-ToolLevel $n @()
        [PSCustomObject][ordered]@{ Application = $n; Criticality = $lvl; Criteria = $toolReason[$n]; Note = $toolDefs[$n].Note }
    })
    $toolsOut = @($toolsOut | Sort-Object @{ Expression = { $order[$_.Criticality] } }, Application)
}

$out = [ordered]@{
    Comment      = "GÉNÉRÉ par Update-AppCriticality.ps1 à partir de $([IO.Path]::GetFileName($CriteriaJson)), de l'audit des rôles et de $([IO.Path]::GetFileName($SoDRulesJson)) : ne pas modifier à la main, modifier les critères."
    Levels       = $criteria.Levels
    Applications = $result
}
if ($toolsOut.Count) { $out.AdminTools = $toolsOut }
$utf8 = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText($(if ([IO.Path]::IsPathRooted($OutputJson)) { $OutputJson } else { Join-Path (Get-Location) $OutputJson }), ($out | ConvertTo-Json -Depth 5), $utf8)

Write-Host "=== Criticité déduite pour $($result.Count) applications -> $OutputJson ===" -ForegroundColor Green
$result | Group-Object Criticality | Sort-Object { $order[$_.Name] } |
    ForEach-Object { Write-Host ("  {0,-13} {1,2} : {2}" -f $_.Name, $_.Count, (($_.Group.Application) -join ', ')) }
foreach ($x in $toolsOut) { Write-Host ("  outil         {0} : {1} ({2})" -f $x.Application, $x.Criticality, $x.Criteria) }
if ($undeclared.Count) {
    Write-Host "Critères métier à déclarer dans $CriteriaJson : $($undeclared -join ', ')" -ForegroundColor Yellow
}
