#requires -Version 5.1
<#
.SYNOPSIS
    Crée une nouvelle application dans l'annuaire du lab expérimental et l'inscrit à la CMDB du lab, pour qu'elle
    entre dans la campagne suivante. Aperçu par défaut ; écriture seulement avec -Apply et une confirmation écrite.

.DESCRIPTION
    Une application, pour la campagne, c'est trois choses : une OU et ses rôles (groupes) dans l'annuaire, une fiche dans
    la CMDB (propriétaire, suppléant, critères métier) et la criticité qui en découle. Sans la fiche, l'application
    n'entre pas dans la campagne ; sans les groupes, la campagne n'a rien à revoir.

    Sans -Apply, le script n'accède ni à l'annuaire ni à la CMDB : il affiche ce qu'il créerait (OU, groupes, fiche).
    Avec -Apply, il demande en plus :
      - un compte autorisé à créer des groupes (-Credential, ou demandé à l'écran, jamais enregistré) ;
      - la confirmation écrite « CREER <application> » (-Confirmation, ou saisie à l'écran).
    Il refuse tout contrôleur hors de .society.local (lab expérimental uniquement), un nom d'application déjà inscrit
    à la CMDB, et un propriétaire ou suppléant introuvable dans l'annuaire. Ce qui existe déjà dans l'annuaire est
    constaté et laissé tel quel (rien n'est écrasé ni supprimé). Chaque création est consignée dans le journal.

    Après -Apply : relancer Sync-FromCmdb.ps1 (la CMDB du lab sert la fiche), puis faire un relevé (New-Releve.ps1)
    et ouvrir la campagne (New-Campaign.ps1). Les comptes de test éventuels (-Members) doivent déjà exister.

.PARAMETER Application
    Nom de l'application (lettres et chiffres, sans espace), par exemple Fidelite.

.PARAMETER Description
    Description affichée dans l'annuaire et la CMDB.

.PARAMETER Roles
    Suffixes des rôles à créer ; l'application Fidelite avec « Lecture », « Admin » donne Fidelite-Lecture et Fidelite-Admin.

.PARAMETER OwnerLogin
    Login du propriétaire (revoit les accès). OwnerName : son nom affiché.

.PARAMETER BackupLogin
    Login du suppléant. BackupName : son nom affiché.

.PARAMETER Members
    Appartenances de test, au format « login:Suffixe » (par exemple « slopes:Lecture »).

.PARAMETER FinancialImpact
    Impact financier direct (critère de criticité déclaré). Avec -Regulatory et -SensitiveData.

.PARAMETER CmdbDataJson
    Catalogue de la CMDB du lab (cmdb-lab\cmdb-data.json par défaut).

.PARAMETER Confirmation
    Confirmation écrite, « CREER <application> », exigée avec -Apply.

.PARAMETER Apply
    Effectue réellement les créations.

.EXAMPLE
    .\New-LabApplication.ps1 -Application Fidelite -Description 'Programme de fidélité' -OwnerLogin slopes -OwnerName 'Sabrina Lopes' -BackupLogin droy -BackupName 'Damien Roy'
.EXAMPLE
    .\New-LabApplication.ps1 -Application Fidelite -Description 'Programme de fidélité' -OwnerLogin slopes -OwnerName 'Sabrina Lopes' -BackupLogin droy -BackupName 'Damien Roy' -Apply
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z][A-Za-z0-9]{1,30}$')][string]$Application,
    [Parameter(Mandatory)][string]$Description,
    [string[]]$Roles = @('Lecture', 'Admin'),
    [Parameter(Mandatory)][string]$OwnerLogin,
    [Parameter(Mandatory)][string]$OwnerName,
    [Parameter(Mandatory)][string]$BackupLogin,
    [Parameter(Mandatory)][string]$BackupName,
    [string[]]$Members = @(),
    [switch]$FinancialImpact,
    [string]$Regulatory = '',
    [switch]$SensitiveData,
    [string]$CmdbDataJson = (Join-Path $PSScriptRoot 'cmdb-lab\cmdb-data.json'),
    [string]$LogCsv = (Join-Path $PSScriptRoot 'releves\Application_Creation_Log.csv'),
    [string]$Server = 'DC1.society.local',
    [string]$ApplicationsOU = 'OU=Applications,DC=society,DC=local',
    [System.Management.Automation.PSCredential]$Credential,
    [string]$Confirmation,
    [switch]$Apply
)
$ErrorActionPreference = 'Stop'

if ($Server -notlike '*.society.local') { throw "Refusé : $Server n'est pas un contrôleur du lab expérimental (*.society.local)." }
$Roles = @($Roles | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique)
if (-not $Roles.Count) { throw 'Au moins un rôle est nécessaire.' }
foreach ($r in $Roles) { if ($r -notmatch '^[A-Za-z][A-Za-z0-9]{1,30}$') { throw "Nom de rôle invalide : $r" } }
$roleNames = @($Roles | ForEach-Object { "$Application-$_" })
$memberPairs = foreach ($m in $Members) {
    if ($m -notmatch '^([A-Za-z0-9._-]+):([A-Za-z0-9]+)$') { throw "Appartenance invalide « $m » : attendu login:Suffixe." }
    if ($Roles -notcontains $Matches[2]) { throw "Appartenance « $m » : le rôle $($Matches[2]) n'est pas dans -Roles." }
    [pscustomobject]@{ Login = $Matches[1]; Group = "$Application-$($Matches[2])" }
}
$appDn = "OU=$Application,$ApplicationsOU"

$entry = [ordered]@{
    Name = $Application; Description = $Description; Status = 'En production'
    BusinessCriteria = [ordered]@{ FinancialImpact = [bool]$FinancialImpact; Regulatory = $Regulatory; SensitiveData = [bool]$SensitiveData }
    Owner  = [ordered]@{ Name = $OwnerName; Login = $OwnerLogin; Email = "$OwnerLogin@society.local" }
    Backup = [ordered]@{ Name = $BackupName; Login = $BackupLogin; Email = "$BackupLogin@society.local" }
}

# Même sans -Apply : une application déjà inscrite à la CMDB est refusée (lecture du fichier seulement).
$cmdb = $null
if (Test-Path -LiteralPath $CmdbDataJson) {
    $cmdb = Get-Content -LiteralPath $CmdbDataJson -Raw -Encoding UTF8 | ConvertFrom-Json
    if (@($cmdb.Applications | Where-Object Name -eq $Application).Count) { throw "L'application $Application est déjà inscrite à la CMDB ($CmdbDataJson)." }
}

Write-Host "Application : $Application — $Description"
Write-Host "  OU        : $appDn"
foreach ($g in $roleNames) { Write-Host "  Groupe    : $g (global, sécurité)" }
foreach ($m in $memberPairs) { Write-Host "  Membre    : $($m.Login) -> $($m.Group)" }
Write-Host "  CMDB      : propriétaire $OwnerName ($OwnerLogin), suppléant $BackupName ($BackupLogin), impact financier $([bool]$FinancialImpact), sensible $([bool]$SensitiveData)"

if (-not $Apply) {
    Write-Host "SIMULATION : rien n'a été créé, ni dans l'annuaire ni dans la CMDB. Relancer avec -Apply pour créer (confirmation « CREER $Application » exigée)."
    return
}

if (-not $Confirmation) { $Confirmation = Read-Host "Pour créer $Application dans l'annuaire du lab, tape : CREER $Application" }
if ($Confirmation -cne "CREER $Application") { throw "Confirmation absente ou différente de « CREER $Application » : rien n'a été créé." }
if (-not (Get-Command New-ADOrganizationalUnit -ErrorAction SilentlyContinue)) { Import-Module ActiveDirectory }
if (-not $Credential) { $Credential = Get-Credential -Message "Compte autorisé à créer des groupes sur $Server (lab expérimental)" }
if (-not $Credential) { throw 'Aucun identifiant fourni : rien n''est fait.' }
$ad = @{ Server = $Server; Credential = $Credential }

# Garde-fous avant la première écriture : le propriétaire, le suppléant et les membres doivent exister.
foreach ($login in (@($OwnerLogin, $BackupLogin) + @($memberPairs | ForEach-Object Login) | Select-Object -Unique)) {
    if (-not (Get-ADUser -Filter "SamAccountName -eq '$login'" @ad)) { throw "Compte introuvable dans l'annuaire : $login. Rien n'a été créé." }
}

$csvEncoding = if ($PSVersionTable.PSVersion.Major -ge 6) { 'utf8BOM' } else { 'UTF8' }
$log = @()
if (Test-Path -LiteralPath $LogCsv) { $log = @(Import-Csv -LiteralPath $LogCsv -Encoding UTF8) }
function Write-Journal([string]$What, [string]$Object, [string]$Status) {
    $script:log += [pscustomobject][ordered]@{ CreatedOn = (Get-Date).ToString('yyyy-MM-dd HH:mm'); CreatedBy = $Credential.UserName; Application = $Application; What = $What; Object = $Object; Status = $Status }
    $dir = Split-Path $LogCsv -Parent; if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $script:log | Export-Csv -LiteralPath $LogCsv -NoTypeInformation -Encoding $csvEncoding   # écrit après chaque création : une interruption laisse une trace
    Write-Host "  $Status  $What $Object" -ForegroundColor $(if ($Status -eq 'CRÉÉ') { 'Green' } else { 'DarkGray' })
}

$ouExists = @(Get-ADOrganizationalUnit -Filter "Name -eq '$Application'" -SearchBase $ApplicationsOU @ad).Count -gt 0
if (-not $ouExists) {
    New-ADOrganizationalUnit -Name $Application -Path $ApplicationsOU -Description $Description -ProtectedFromAccidentalDeletion $false @ad
    Write-Journal 'OU' $appDn 'CRÉÉ'
} else { Write-Journal 'OU' $appDn 'EXISTE' }

foreach ($g in $roleNames) {
    if (-not (Get-ADGroup -Filter "Name -eq '$g'" @ad)) {
        New-ADGroup -Name $g -SamAccountName $g -GroupScope Global -GroupCategory Security -Path $appDn -Description "Rôle $g" @ad
        Write-Journal 'Groupe' $g 'CRÉÉ'
    } else { Write-Journal 'Groupe' $g 'EXISTE' }
}
foreach ($m in $memberPairs) {
    $already = @(Get-ADGroupMember -Identity $m.Group @ad | Where-Object SamAccountName -eq $m.Login).Count
    if (-not $already) { Add-ADGroupMember -Identity $m.Group -Members $m.Login @ad; Write-Journal 'Membre' "$($m.Login) -> $($m.Group)" 'CRÉÉ' }
    else { Write-Journal 'Membre' "$($m.Login) -> $($m.Group)" 'EXISTE' }
}

# Fiche de la CMDB : ajoutée en dernier, quand l'annuaire est en place. Insertion dans le texte, sans réécrire le fichier :
# ConvertTo-Json reformate tout le catalogue (indentation, apostrophes) et noie le changement dans le diff.
if ($cmdb) {
    function ConvertTo-JsonString([string]$Value) { '"' + $Value.Replace('\', '\\').Replace('"', '\"') + '"' }
    function ConvertTo-JsonBool($Value) { if ($Value) { 'true' } else { 'false' } }
    $bc = $entry.BusinessCriteria; $o = $entry.Owner; $bk = $entry.Backup
    $lines = @(
        '    {',
        ('      "Name": ' + (ConvertTo-JsonString $entry.Name) + ','),
        ('      "Description": ' + (ConvertTo-JsonString $entry.Description) + ','),
        ('      "Status": ' + (ConvertTo-JsonString $entry.Status) + ','),
        '      "BusinessCriteria": {',
        ('        "FinancialImpact": ' + (ConvertTo-JsonBool $bc.FinancialImpact) + ','),
        ('        "Regulatory": ' + (ConvertTo-JsonString $bc.Regulatory) + ','),
        ('        "SensitiveData": ' + (ConvertTo-JsonBool $bc.SensitiveData)),
        '      },',
        '      "Owner": {',
        ('        "Name": ' + (ConvertTo-JsonString $o.Name) + ','),
        ('        "Login": ' + (ConvertTo-JsonString $o.Login) + ','),
        ('        "Email": ' + (ConvertTo-JsonString $o.Email)),
        '      },',
        '      "Backup": {',
        ('        "Name": ' + (ConvertTo-JsonString $bk.Name) + ','),
        ('        "Login": ' + (ConvertTo-JsonString $bk.Login) + ','),
        ('        "Email": ' + (ConvertTo-JsonString $bk.Email)),
        '      }',
        '    }')
    $block = $lines -join "`n"
    $raw = [IO.File]::ReadAllText($CmdbDataJson, [Text.Encoding]::UTF8)
    $eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
    $raw = $raw.Replace("`r`n", "`n")
    # Fin du tableau « Applications » : crochet fermant correspondant, en ignorant ceux des chaînes.
    $start = $raw.IndexOf('"Applications"'); $open = if ($start -ge 0) { $raw.IndexOf('[', $start) } else { -1 }
    $depth = 0; $inStr = $false; $end = -1
    for ($i = $open; $open -ge 0 -and $i -lt $raw.Length; $i++) {
        $c = $raw[$i]
        if ($inStr) { if ($c -eq '\') { $i++ } elseif ($c -eq '"') { $inStr = $false }; continue }
        if ($c -eq '"') { $inStr = $true } elseif ($c -eq '[') { $depth++ } elseif ($c -eq ']') { $depth--; if ($depth -eq 0) { $end = $i; break } }
    }
    if ($end -lt 0) { throw "Tableau Applications introuvable dans $CmdbDataJson : fiche à inscrire à la main." }
    $raw = $raw.Substring(0, $end).TrimEnd() + ",`n" + $block + "`n  " + $raw.Substring($end)
    $raw = [regex]::Replace($raw, '("Updated":\s*)"[^"]*"', ('$1"' + (Get-Date).ToString('yyyy-MM-dd') + '"'), 1)
    [IO.File]::WriteAllText($CmdbDataJson, $raw.Replace("`n", $eol), (New-Object Text.UTF8Encoding($false)))
    Write-Journal 'CMDB' $CmdbDataJson 'CRÉÉ'
} else { Write-Warning "Catalogue CMDB introuvable ($CmdbDataJson) : fiche à inscrire à la main." }

Write-Host "Application $Application créée. Suite : Sync-FromCmdb.ps1, puis New-Releve.ps1, puis New-Campaign.ps1."
