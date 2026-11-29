<#
.SYNOPSIS
    Revue des identités non humaines : comptes de service et de test de l'annuaire, secrets du coffre,
    jetons d'API et applications de service Okta. Chaque identité reçoit ses constats, un niveau de
    risque, une recommandation et un reviewer : le fichier produit est aussi la feuille de
    recertification.

.DESCRIPTION
    Une identité non humaine n'a pas de manager ni de départ RH : rien ne la fait disparaître toute
    seule. La politique (nhi-policy.json) exige :
      - un propriétaire nominatif, présent dans le référentiel RH (ni une équipe, ni une personne partie) ;
      - un secret récent : mot de passe de moins de MaxPasswordAgeDays jours, clé de moins de
        MaxKeyAgeDays jours ;
      - pour les comptes de service (RequireVaultForTypes) : un secret sous coffre ;
      - un usage : pas de compte jamais utilisé ou inutilisé depuis DormantDays jours ;
      - aucun compte de test actif ;
      - une déclaration au registre des comptes techniques : tout compte qui ressemble à un compte de
        service (ServiceAccountPattern) et n'y figure pas est signalé ;
      - pour Okta : un jeton qui n'a pas les droits d'un super administrateur et qui est restreint à
        une zone réseau, une application de service authentifiée par clé (private_key_jwt).

    Niveau de risque : Élevé quand l'identité est sensible (privilèges déclarés, rôle Admin, accès à
    une application Très élevé, jeton super administrateur) et a au moins un constat, ou quand elle
    n'a pas de propriétaire ; Moyen pour tout autre constat ; Conforme sinon. Un compte désactivé est
    classé « Désactivé », sans autre contrôle : il reste à le supprimer après la quarantaine.

    Reviewer : le propriétaire s'il est une personne présente, sinon le comité des accès. Colonnes
    Decision (Conserver / Faire tourner / Désactiver), Comment, DecidedOn : à remplir.

.PARAMETER AsOf
    Date de référence des âges et de l'inactivité (aujourd'hui par défaut).

.EXAMPLE
    .\Get-NonHumanIdentityReview.ps1 -AsOf 2026-11-29
#>

[CmdletBinding()]
param(
    [string]$AccountsCsv,
    [string]$RegisterCsv,
    [string]$VaultInventoryCsv,
    [string]$OktaInventoryCsv,
    [string]$AuditCsv,
    [string]$HrReferentialCsv,
    [string]$AppCriticalityJson,
    [string]$AppOwnersJson,
    [string]$PolicyJson,
    [datetime]$AsOf = (Get-Date).Date,
    [string]$OutputCsv
)

$ErrorActionPreference = 'Stop'
# Valeurs par défaut calculées ici : sous Windows PowerShell 5.1, $PSScriptRoot est vide dans le bloc param.
$here = $PSScriptRoot
if (-not $AccountsCsv)        { $AccountsCsv        = Join-Path $here 'nhi\Accounts_Inventory.csv' }
if (-not $RegisterCsv)        { $RegisterCsv        = Join-Path $here 'nhi\Technical_Accounts_Register.csv' }
if (-not $VaultInventoryCsv)  { $VaultInventoryCsv  = Join-Path $here '..\IAM-JIT-PAM\Vault_Inventory.csv' }
if (-not $OktaInventoryCsv)   { $OktaInventoryCsv   = Join-Path $here '..\Okta-SSO-Debug-Lab\identites-non-humaines\Okta_NHI_Inventory.csv' }
if (-not $AuditCsv)           { $AuditCsv           = Join-Path $here 'sample-data\LDAP_Applications_Roles_Audit.csv' }
if (-not $HrReferentialCsv)   { $HrReferentialCsv   = Join-Path $here 'sample-data\HR_Referential.csv' }
if (-not $AppCriticalityJson) { $AppCriticalityJson = Join-Path $here 'app-criticality.json' }
if (-not $AppOwnersJson)      { $AppOwnersJson      = Join-Path $here 'app-owners.json' }
if (-not $PolicyJson)         { $PolicyJson         = Join-Path $here 'nhi-policy.json' }
if (-not $OutputCsv)          { $OutputCsv          = Join-Path $here 'nhi\NHI_Review.csv' }
$csvEncoding = if ($PSVersionTable.PSVersion.Major -ge 6) { 'utf8BOM' } else { 'UTF8' }

foreach ($f in $AccountsCsv, $RegisterCsv, $AuditCsv, $HrReferentialCsv, $AppCriticalityJson, $AppOwnersJson, $PolicyJson) {
    if (-not (Test-Path $f)) { Write-Host "Fichier introuvable : $f" -ForegroundColor Red; exit 1 }
}
function Read-OptionalCsv([string]$Path) {
    if (Test-Path $Path) { @(Import-Csv $Path -Encoding UTF8) } else { Write-Host "Source facultative absente : $Path" -ForegroundColor Yellow; @() }
}

$policy    = Get-Content $PolicyJson -Raw -Encoding UTF8 | ConvertFrom-Json
$accounts  = @(Import-Csv $AccountsCsv -Encoding UTF8)
$register  = @(Import-Csv $RegisterCsv -Encoding UTF8)
$vault     = @(Read-OptionalCsv $VaultInventoryCsv)
$okta      = @(Read-OptionalCsv $OktaInventoryCsv)
$audit     = @(Import-Csv $AuditCsv -Encoding UTF8)
$hr        = @(Import-Csv $HrReferentialCsv -Encoding UTF8)
$committee = (Get-Content $AppOwnersJson -Raw -Encoding UTF8 | ConvertFrom-Json).AccessCommittee
$critByApp = @{}
(Get-Content $AppCriticalityJson -Raw -Encoding UTF8 | ConvertFrom-Json).Applications | ForEach-Object { $critByApp[$_.Application] = $_.Criticality }

$accountBySam = @{}; foreach ($a in $accounts) { $accountBySam[$a.SamAccountName] = $a }
$registerByName = @{}; foreach ($r in $register) { $registerByName[$r.SamAccountName] = $r }
$vaultBySam = @{}; foreach ($v in $vault) { $vaultBySam[$v.SamAccountName] = $v }
$people = @{}; foreach ($p in $hr | Where-Object Type -eq 'Employee') { $people[$p.Name] = $p }

# Rôles applicatifs de chaque compte (membres de l'audit au format « Nom (login) » ou « Nom »)
$rolesBySam = @{}
foreach ($row in $audit | Where-Object { $_.Role -and $_.Members }) {
    foreach ($m in $row.Members -split ';') {
        $sam = if ($m -match '\(([^)]+)\)\s*$') { $Matches[1] } else { $m.Trim() }
        if (-not $rolesBySam.ContainsKey($sam)) { $rolesBySam[$sam] = [System.Collections.Generic.List[object]]::new() }
        $rolesBySam[$sam].Add([PSCustomObject]@{ Application = $row.Application; Role = $row.Role })
    }
}

function Get-AgeDays([string]$Date) { if ($Date) { [int]($AsOf - [datetime]$Date.Substring(0, 10)).TotalDays } }

function Get-OwnerState([string]$Owner) {
    # Renvoie le constat sur le propriétaire (vide si conforme) et le reviewer.
    if (-not $Owner) { return @{ Finding = 'Sans propriétaire'; Reviewer = $committee; Role = 'Comité (sans propriétaire)' } }
    $p = $people[$Owner]
    if (-not $p) { return @{ Finding = "Propriétaire non nominatif (« $Owner »)"; Reviewer = $committee; Role = 'Comité (propriétaire non nominatif)' } }
    if ($p.Status -ne 'Active') { return @{ Finding = "Propriétaire parti ($Owner)"; Reviewer = $committee; Role = 'Comité (propriétaire parti)' } }
    @{ Finding = ''; Reviewer = $Owner; Role = 'Propriétaire' }
}

$rows = [System.Collections.Generic.List[object]]::new()
function Add-Review {
    param($Identity, $Kind, $Owner, [string[]]$Sensitivity, [string[]]$Findings, $SecretDate, $LastUsed, $InVault, [string[]]$Access)
    $o = Get-OwnerState $Owner
    $all = @(@($o.Finding) + $Findings | Where-Object { $_ })
    $sensitive = [bool]@($Sensitivity | Where-Object { $_ }).Count
    $risk = if (-not $all.Count) { 'Conforme' }
            elseif ($o.Finding -like 'Sans propriétaire*' -or $o.Finding -like 'Propriétaire parti*' -or $sensitive) { 'Élevé' }
            else { 'Moyen' }
    $reco = if (-not $all.Count) { 'Conserver' }
            elseif ($all -match '^Compte de test actif|^Jamais utilisé|^Inutilisé depuis') { 'Désactiver (inutilisé ou de test), après confirmation du propriétaire' }
            elseif ($all -match '^Absent du registre|^Sans propriétaire|^Propriétaire') { 'Déclarer au registre avec un propriétaire nominatif, puis recertifier' }
            elseif ($all -match 'super administrateur|n''importe quel réseau') { 'Remplacer par un jeton d''un compte de service au rôle minimal, restreint à une zone réseau' }
            elseif ($all -match '^Secret hors coffre|^Secret de|^Clé de|^Secret client') { 'Mettre le secret sous coffre et le faire tourner' }
            else { 'Corriger les constats' }
    $rows.Add([PSCustomObject][ordered]@{
        Identity       = $Identity
        Kind           = $Kind
        Owner          = $Owner
        Reviewer       = $o.Reviewer
        ReviewerRole   = $o.Role
        Sensitivity    = (@($Sensitivity | Where-Object { $_ }) -join ' ; ')
        Access         = (@($Access | Where-Object { $_ }) -join ' ; ')
        SecretSetOn    = $SecretDate
        SecretAgeDays  = Get-AgeDays $SecretDate
        LastUsed       = $LastUsed
        InVault        = $InVault
        Findings       = ($all -join ' ; ')
        Risk           = $risk
        Recommendation = $reco
        Decision       = ''
        Comment        = ''
        DecidedOn      = ''
    })
}

# --- Comptes de service et de test de l'annuaire (déclarés, ou au nom de compte de service) ---
$candidates = @($register | Where-Object Type -in 'Service', 'Test' | ForEach-Object SamAccountName) +
              @($accounts | Where-Object { $_.SamAccountName -match $policy.ServiceAccountPattern } | ForEach-Object SamAccountName)
foreach ($sam in $candidates | Sort-Object -Unique) {
    $acc = $accountBySam[$sam]; $reg = $registerByName[$sam]
    if (-not $acc) { continue }   # déclaré mais absent de l'annuaire : hors périmètre de cette revue
    $findings = [System.Collections.Generic.List[string]]::new()
    $type = if ($reg) { $reg.Type } else { 'Service' }
    if ($acc.Enabled -ne 'True') {
        # Désactivée : plus utilisable, les autres contrôles n'ont plus d'objet. Reste à la supprimer
        # après la quarantaine (le temps de vérifier que rien n'en dépendait).
        $rows.Add([PSCustomObject][ordered]@{
            Identity = $sam; Kind = $(if ($type -eq 'Test') { "Compte de test de l'annuaire" } else { "Compte de service de l'annuaire" })
            Owner = $(if ($reg) { $reg.Owner } else { '' }); Reviewer = ''; ReviewerRole = ''; Sensitivity = ''; Access = ''
            SecretSetOn = $acc.PasswordLastSet; SecretAgeDays = Get-AgeDays $acc.PasswordLastSet; LastUsed = $acc.LastLogon
            InVault = $(if ($vaultBySam.ContainsKey($sam)) { 'Oui' } else { 'Non' })
            Findings = 'Désactivé : à supprimer après la quarantaine'; Risk = 'Désactivé'
            Recommendation = 'Supprimer après la quarantaine si rien n''en dépendait'; Decision = ''; Comment = ''; DecidedOn = ''
        })
        continue
    }
    if (-not $reg) { $findings.Add('Absent du registre des comptes techniques') }
    if ($type -eq 'Test' -and $acc.Enabled -eq 'True') { $findings.Add('Compte de test actif') }

    $age = Get-AgeDays $acc.PasswordLastSet
    if ($null -ne $age -and $age -gt $policy.MaxPasswordAgeDays) { $findings.Add("Secret de $age jours (maximum $($policy.MaxPasswordAgeDays))") }
    $inVault = $vaultBySam.ContainsKey($sam)
    if ($type -in @($policy.RequireVaultForTypes) -and -not $inVault) { $findings.Add('Secret hors coffre') }
    if (-not $acc.LastLogon) { $findings.Add('Jamais utilisé') }
    elseif ((Get-AgeDays $acc.LastLogon) -gt $policy.DormantDays) { $findings.Add("Inutilisé depuis $(Get-AgeDays $acc.LastLogon) jours") }

    $roles = @(if ($rolesBySam.ContainsKey($sam)) { $rolesBySam[$sam] })
    $sens = [System.Collections.Generic.List[string]]::new()
    if ($reg -and $reg.PSObject.Properties['Privileges'] -and $reg.Privileges) { $sens.Add("privilèges : $($reg.Privileges)") }
    foreach ($ro in $roles) {
        if ($ro.Role -match $policy.PrivilegedRolePattern) { $sens.Add("rôle d'administration $($ro.Role)") }
        elseif ($critByApp[$ro.Application] -eq 'Très élevé') { $sens.Add("accès à $($ro.Application) (Très élevé)") }
    }
    Add-Review -Identity $sam -Kind $(if ($type -eq 'Test') { "Compte de test de l'annuaire" } else { "Compte de service de l'annuaire" }) `
        -Owner $(if ($reg) { $reg.Owner } else { '' }) -Sensitivity $sens -Findings $findings -SecretDate $acc.PasswordLastSet `
        -LastUsed $acc.LastLogon -InVault $(if ($inVault) { 'Oui' } else { 'Non' }) -Access @($roles | ForEach-Object { "$($_.Application) / $($_.Role)" })
}

# --- Okta : jetons d'API et applications de service ---
foreach ($o in $okta) {
    $reg = $registerByName[$o.Name]
    $findings = [System.Collections.Generic.List[string]]::new(); $sens = [System.Collections.Generic.List[string]]::new()
    if ($o.Kind -like 'Jeton*') {
        $privRole = @($policy.PrivilegedOktaRoles | Where-Object { $o.OwnerRole -match $_ })
        if ($privRole) { $findings.Add("Jeton avec les droits d'un super administrateur ($($o.OwnerRole))"); $sens.Add("jeton $($o.OwnerRole)") }
        if ($o.Network -ne $policy.TrustedTokenNetwork) { $findings.Add("Utilisable depuis n'importe quel réseau ($($o.Network))") }
        if ($o.LastUsed -and (Get-AgeDays $o.LastUsed) -gt $policy.DormantDays) { $findings.Add("Inutilisé depuis $(Get-AgeDays $o.LastUsed) jours") }
        $secretDate = $o.Created
    } else {
        if ($o.AuthMethod -ne $policy.PreferredOktaAuthMethod) { $findings.Add("Secret client ($($o.AuthMethod)) : préférer $($policy.PreferredOktaAuthMethod)") }
        if ([int]$o.ActiveSecrets -gt 0) { $findings.Add("Secret client actif depuis le $($o.OldestSecret)") }
        if ([int]$o.ActiveKeys -gt 1) { $findings.Add("$($o.ActiveKeys) clés actives") }
        $keyAge = Get-AgeDays $o.OldestKey
        if ($null -ne $keyAge -and $keyAge -gt $policy.MaxKeyAgeDays) { $findings.Add("Clé de $keyAge jours (maximum $($policy.MaxKeyAgeDays))") }
        $secretDate = if ($o.OldestKey) { $o.OldestKey } else { $o.OldestSecret }
    }
    if (-not $reg) { $findings.Add('Absent du registre des comptes techniques') }
    Add-Review -Identity $o.Name -Kind $o.Kind -Owner $(if ($reg) { $reg.Owner } else { '' }) -Sensitivity $sens -Findings $findings `
        -SecretDate $secretDate -LastUsed $o.LastUsed -InVault '' -Access @()
}

$order = @{ 'Élevé' = 0; 'Moyen' = 1; 'Conforme' = 2; 'Désactivé' = 3 }
$sorted = @($rows | Sort-Object @{ Expression = { $order[$_.Risk] } }, Kind, Identity)
$sorted | Export-Csv $OutputCsv -NoTypeInformation -Encoding $csvEncoding

Write-Host "=== Identités non humaines : $($sorted.Count) revue(s) au $($AsOf.ToString('yyyy-MM-dd')) -> $OutputCsv ===" -ForegroundColor Green
$sorted | Group-Object Risk | Sort-Object { $order[$_.Name] } | ForEach-Object { Write-Host ("  {0,-9} {1}" -f $_.Name, $_.Count) }
$sorted | Where-Object Risk -ne 'Conforme' | ForEach-Object { Write-Host ("    {0,-26} {1,-7} {2}" -f $_.Identity, $_.Risk, $_.Findings) -ForegroundColor DarkYellow }
