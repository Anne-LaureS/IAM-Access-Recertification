<#
.SYNOPSIS
    Crée une nouvelle campagne de recertification, avec ses propres règles : campagne-N/.

.DESCRIPTION
    Une campagne close est une preuve d'audit : elle ne doit plus jamais changer quand les règles évoluent.
    Ce script prépare donc chaque campagne avec une COPIE DATÉE des règles vivantes de la racine du dépôt
    (regles/), puis enchaîne les scripts existants en lisant cette copie, jamais les fichiers vivants :

      1. copie des règles (SoD, dérogations, critères, propriétaires, outils d'administration) ;
      2. criticité des applications (Update-AppCriticality.ps1) -> regles/app-criticality.json ;
      3. cumuls SoD (Find-SoDViolations.ps1) -> SoD_Violations.csv ;
      4. comptes dormants (Find-DormantAccounts.ps1), si l'inventaire des comptes est fourni ;
      5. feuille de campagne (New-CertificationCampaign.ps1) -> CertificationCampaign.csv ;
      6. LISEZ-MOI.md dans regles/ : date, source et empreinte SHA-256 de chaque règle copiée.

    Aucune écriture dans l'annuaire : le script ne lit que des fichiers. Il refuse d'écraser un dossier de
    campagne existant. Les décisions d'une campagne précédente peuvent être reprises (-PreviousCampaignCsv).
    Le scellement reste une décision à part : Seal-Campaign.ps1, une fois la campagne close.

.PARAMETER Numero
    Numéro de la campagne (3 crée campagne-3).

.PARAMETER AsOf
    Date de référence : détection des cumuls et des dormants, échéances. Aujourd'hui par défaut.

.PARAMETER AuditCsv
    Audit des rôles applicatifs (imbriqué). Par défaut, celui du relevé le plus récent de releves/.

.PARAMETER Deadline
    Échéance de la revue (AsOf + 30 jours par défaut). Écrite dans regles/LISEZ-MOI.md.

.PARAMETER AccountsCsv
    Inventaire des comptes (facultatif) pour repérer les dormants, avec -ReferentialCsv pour les leavers.

.PARAMETER Criticality
    Criticités à revoir ce mois-ci (Très élevé et Élevé par défaut, comme la campagne 2).

.PARAMETER PreviousCampaignCsv
    Campagne précédente dont on reprend les décisions déjà prises (même personne, application, rôle).

.PARAMETER RulesFolder
    Dossier des règles vivantes (la racine du dépôt par défaut).

.PARAMETER OutputRoot
    Dossier où créer campagne-N (la racine du dépôt par défaut).

.EXAMPLE
    .\New-Campaign.ps1 -Numero 3 -AsOf 2027-01-11
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateRange(1, 999)][int]$Numero,
    [datetime]$AsOf = (Get-Date).Date,
    [string]$AuditCsv,
    [datetime]$Deadline,
    [string]$AccountsCsv,
    [string]$ReferentialCsv,
    [string[]]$Criticality = @('Très élevé', 'Élevé'),
    [string]$PreviousCampaignCsv,
    [string]$RulesFolder = $PSScriptRoot,
    [string]$OutputRoot = $PSScriptRoot
)
$ErrorActionPreference = 'Stop'
if (-not $PSBoundParameters.ContainsKey('Deadline')) { $Deadline = $AsOf.AddDays(30) }

$dest = Join-Path $OutputRoot "campagne-$Numero"
if (Test-Path -LiteralPath $dest) { throw "campagne-$Numero existe déjà ($dest) : une campagne n'est jamais écrasée." }

if (-not $AuditCsv) {
    $rel = Get-ChildItem -LiteralPath (Join-Path $RulesFolder 'releves') -Directory -ErrorAction SilentlyContinue |
        Where-Object Name -match '^\d{4}-\d{2}-\d{2}(-\d)?$' | Sort-Object Name | Select-Object -Last 1
    if ($rel -and (Test-Path -LiteralPath (Join-Path $rel.FullName 'Audit_ResolveNested.csv'))) { $AuditCsv = Join-Path $rel.FullName 'Audit_ResolveNested.csv' }
}
if (-not $AuditCsv -or -not (Test-Path -LiteralPath $AuditCsv)) { throw "Audit introuvable : fais un relevé (New-Releve.ps1) ou passe -AuditCsv." }

$ruleFiles = 'sod-rules.json', 'sod-exceptions.json', 'app-criteria.json', 'app-owners.json', 'admin-tools.json'
foreach ($f in $ruleFiles) { if (-not (Test-Path -LiteralPath (Join-Path $RulesFolder $f))) { throw "Règle introuvable : $(Join-Path $RulesFolder $f)" } }

$regles = Join-Path $dest 'regles'
New-Item -ItemType Directory -Path $regles -Force | Out-Null
try {
    foreach ($f in $ruleFiles) { Copy-Item -LiteralPath (Join-Path $RulesFolder $f) -Destination (Join-Path $regles $f) }
    $q = { param($n) Join-Path $regles $n }

    & (Join-Path $PSScriptRoot 'Update-AppCriticality.ps1') -AuditCsv $AuditCsv -CriteriaJson (& $q 'app-criteria.json') `
        -SoDRulesJson (& $q 'sod-rules.json') -AdminToolsJson (& $q 'admin-tools.json') -OutputJson (& $q 'app-criticality.json') *> $null

    $sod = Join-Path $dest 'SoD_Violations.csv'
    & (Join-Path $PSScriptRoot 'Find-SoDViolations.ps1') -AuditCsv $AuditCsv -SoDRulesJson (& $q 'sod-rules.json') -ExceptionsJson (& $q 'sod-exceptions.json') `
        -AppCriticalityJson (& $q 'app-criticality.json') -AsOf $AsOf -OutputCsv $sod *> $null

    $dormant = $null
    if ($AccountsCsv) {
        $dormant = Join-Path $dest 'Dormant_Accounts.csv'
        $d = @{ AccountsCsv = $AccountsCsv; AuditCsv = $AuditCsv; AsOf = $AsOf; OutputCsv = $dormant }
        if ($ReferentialCsv) { $d.ReferentialCsv = $ReferentialCsv }
        & (Join-Path $PSScriptRoot 'Find-DormantAccounts.ps1') @d *> $null
    }

    $camp = @{ AuditCsv = $AuditCsv; OutputCsv = (Join-Path $dest 'CertificationCampaign.csv'); AppCriticalityJson = (& $q 'app-criticality.json')
        AppOwnersJson = (& $q 'app-owners.json'); SoDViolationsCsv = $sod; Criticality = $Criticality }
    if ($dormant) { $camp.DormantAccountsCsv = $dormant }
    if ($PreviousCampaignCsv) { $camp.PreviousCampaignCsv = $PreviousCampaignCsv }
    & (Join-Path $PSScriptRoot 'New-CertificationCampaign.ps1') @camp *> $null

    $hashes = foreach ($f in ($ruleFiles + 'app-criticality.json' | Sort-Object)) {
        $h = (Get-FileHash -LiteralPath (& $q $f) -Algorithm SHA256).Hash.ToLowerInvariant()
        "| ``$f`` | ``$h`` |"
    }
    $lines = @(Import-Csv -LiteralPath (Join-Path $dest 'CertificationCampaign.csv') -Encoding UTF8)
    $nv = @(Import-Csv -LiteralPath $sod -Encoding UTF8).Count
    $md = @(
        "# 📌 Règles figées de la campagne $Numero", '',
        "Copie datée des règles et critères avec lesquels ``campagne-$Numero/`` est générée. Elles sont lues par la campagne **à la place** des fichiers vivants de la racine : une règle validée plus tard s'applique à la campagne suivante, jamais à celle-ci.", '',
        "- **Créée le** $($AsOf.ToString('yyyy-MM-dd')) par ``New-Campaign.ps1`` ; échéance de la revue : $($Deadline.ToString('yyyy-MM-dd')).",
        "- **Audit lu** : ``$((Split-Path $AuditCsv -Leaf))`` (dossier ``$((Split-Path (Split-Path $AuditCsv -Parent) -Leaf))``).",
        "- **Contenu** : $($lines.Count) lignes à revoir, $nv cumuls SoD détectés.",
        "- **Après la clôture** : ``Seal-Campaign.ps1`` fige tout le dossier ; une correction passe par un additif daté.", '',
        '| Fichier | SHA-256 |', '|---|---|') + $hashes
    [IO.File]::WriteAllText((Join-Path $regles 'LISEZ-MOI.md'), (($md -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($true)))
} catch {
    Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue   # jamais de campagne à moitié créée
    throw
}

Write-Host "=== campagne-$Numero créée ($($lines.Count) lignes, $nv cumuls SoD, échéance $($Deadline.ToString('yyyy-MM-dd'))) -> $dest ==="
Write-Host "  Règles copiées dans regles\ ; aucune écriture dans l'annuaire."
[pscustomobject]@{ Campaign = "campagne-$Numero"; Path = $dest; Lines = $lines.Count; SoDViolations = $nv; Deadline = $Deadline.ToString('yyyy-MM-dd') }
