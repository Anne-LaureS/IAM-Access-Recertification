#requires -Version 5.1
<#
.SYNOPSIS
    Fait un relevé daté de l'annuaire et vérifie les révocations. Lecture seule sur l'AD.

.DESCRIPTION
    Crée releves\AAAA-MM-JJ (puis AAAA-MM-JJ-2 s'il en existe déjà un) avec l'audit des rôles applicatifs, direct et
    imbriqué, la vérification des révocations et les logins des comptes désactivés. Un relevé existant n'est jamais
    écrasé. Si une étape échoue ou si l'audit est incomplet, le dossier est supprimé : AccessRisk prend le relevé le
    plus récent, un relevé partiel fausserait le risque.

.PARAMETER Credential
    Compte de lecture de l'annuaire. Sans lui, le compte de service du JIT est retiré du coffre (retrait consigné).

.PARAMETER Server
    Contrôleur de domaine.

.PARAMETER ReleveRoot
    Dossier des relevés.

.PARAMETER AuditToolPath
    Dossier du dépôt LDAP-App-Role-Audit.

.PARAMETER JitPath
    Dossier du dépôt IAM-JIT-PAM.

.PARAMETER RemediationCsv
    Révocations décidées par la campagne.

.PARAMETER AppIds
    Applications auditées. Par défaut, celles de app-owners.json (le catalogue de la CMDB du lab).

.PARAMETER AppOwnersJson
    Catalogue des applications (app-owners.json par défaut).

.PARAMETER AsOf
    Date du relevé (aujourd'hui par défaut).

.PARAMETER ExecutionLogCsv
    Journaux d'exécution lus par la vérification. Par défaut : celui du dossier des relevés et celui de ce dépôt
    (releves\Remediation_Execution_Log.csv, où le cockpit PilotIAM consigne les retraits approuvés), s'ils existent.

.EXAMPLE
    .\New-Releve.ps1
#>
[CmdletBinding()]
param(
    [System.Management.Automation.PSCredential]$Credential,
    [string]$Server = 'DC1.society.local',
    [string]$ReleveRoot,
    [string]$AuditToolPath,
    [string]$JitPath,
    [string]$RemediationCsv,
    [string[]]$AppIds,
    [string]$AppOwnersJson,
    [ValidatePattern('^\d{4}-\d{2}-\d{2}$')]
    [string]$AsOf = (Get-Date -Format 'yyyy-MM-dd'),
    [string[]]$ExecutionLogCsv
)

$ErrorActionPreference = 'Stop'
if (-not $ReleveRoot)     { $ReleveRoot = Join-Path $PSScriptRoot 'releves' }
if (-not $AuditToolPath)  { $AuditToolPath = Join-Path $PSScriptRoot '..\LDAP-App-Role-Audit' }
if (-not $JitPath)        { $JitPath = Join-Path $PSScriptRoot '..\IAM-JIT-PAM' }
if (-not $RemediationCsv) { $RemediationCsv = Join-Path $PSScriptRoot 'Remediation_Actions.csv' }
# Applications auditées : celles du catalogue (app-owners.json, synchronisé depuis la CMDB), pour qu'une application intégrée
# au lab entre dans le relevé sans modifier ce script.
if (-not $AppIds) {
    if (-not $AppOwnersJson) { $AppOwnersJson = Join-Path $PSScriptRoot 'app-owners.json' }
    $AppIds = @((Get-Content -LiteralPath $AppOwnersJson -Raw -Encoding UTF8 | ConvertFrom-Json).Applications | ForEach-Object { $_.Application })
    if (-not $AppIds.Count) { throw "Aucune application dans $AppOwnersJson : passe -AppIds." }
}

if (-not $Credential) {
    Push-Location $JitPath
    try { $secret = .\Get-VaultSecret.ps1 -SecretName 'svc-jit-pam' -Reason "Relevé de l'annuaire du $AsOf (lecture seule)" }
    finally { Pop-Location }
    if (-not $secret -or $secret.Status -eq 'Failed' -or -not $secret.Secret) { throw "Retrait du coffre impossible : $($secret.Error)" }
    $Credential = New-Object System.Management.Automation.PSCredential("SOCIETY\$($secret.SamAccountName)", $secret.Secret)
}

# Neuf relevés par jour au plus : au-delà, l'ordre alphabétique des dossiers ne serait plus chronologique.
$name = @($AsOf) + @(2..9 | ForEach-Object { "$AsOf-$_" }) | Where-Object { -not (Test-Path -LiteralPath (Join-Path $ReleveRoot $_)) } | Select-Object -First 1
if (-not $name) { throw "Neuf relevés existent déjà pour le $AsOf." }
$out = (New-Item -ItemType Directory -Path (Join-Path $ReleveRoot $name)).FullName
$utf8 = if ($PSVersionTable.PSVersion.Major -ge 6) { 'utf8BOM' } else { 'UTF8' }
$inventory = Join-Path ([IO.Path]::GetTempPath()) "inventaire-$PID.csv"
$done = $false
try {
    $audit = Join-Path $AuditToolPath 'Get-LdapAppRoleAudit.ps1'
    $common = @{ LdapServer = $Server; Port = 636; UseTls = $true; BaseDN = 'OU=Applications,DC=society,DC=local'; AppObjectClass = 'organizationalUnit'
        AppNameAttribute = 'ou'; RoleObjectClass = 'group'; MemberAttribute = 'member'; Credential = $Credential; AppIds = $AppIds }
    & $audit @common -OutputCsv (Join-Path $out 'Audit_Direct.csv') 6> $null
    & $audit @common -ResolveNested -OutputCsv (Join-Path $out 'Audit_ResolveNested.csv') 6> $null

    foreach ($file in 'Audit_Direct.csv', 'Audit_ResolveNested.csv') {
        $rows = @(Import-Csv -LiteralPath (Join-Path $out $file) -Encoding UTF8)
        $missing = @($AppIds | Where-Object { $_ -notin $rows.Application })
        if ($missing.Count) { throw "Audit incomplet ($file) : $($missing -join ', ')." }
        if (-not @($rows | Where-Object { $_.Members }).Count) { throw "Audit sans aucun membre ($file)." }
    }

    $check = @{ RemediationCsv = $RemediationCsv; AuditCsv = (Join-Path $out 'Audit_ResolveNested.csv'); DirectAuditCsv = (Join-Path $out 'Audit_Direct.csv')
        AsOf = $AsOf; OutputCsv = (Join-Path $out 'Remediation_Verification.csv') }
    if (-not $ExecutionLogCsv) {
        $ExecutionLogCsv = @((Join-Path $ReleveRoot 'Remediation_Execution_Log.csv'), (Join-Path $PSScriptRoot 'releves\Remediation_Execution_Log.csv'))
    }
    $logs = @($ExecutionLogCsv | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | ForEach-Object { (Resolve-Path -LiteralPath $_).Path } | Select-Object -Unique)
    if ($logs.Count) { $check.ExecutionLogCsv = $logs }
    & (Join-Path $PSScriptRoot 'Test-RemediationApplied.ps1') @check 6> $null

    # L'inventaire complet reste dans le dossier temporaire : seuls les logins désactivés sont conservés.
    & (Join-Path $AuditToolPath 'Get-LdapAccountInventory.ps1') -LdapServer $Server -Credential $Credential -OutputCsv $inventory 6> $null
    Import-Csv -LiteralPath $inventory -Encoding UTF8 | Where-Object { $_.Enabled -eq 'False' } | Sort-Object SamAccountName |
        Select-Object SamAccountName, Enabled | Export-Csv -LiteralPath (Join-Path $out 'Accounts_Inventory.csv') -NoTypeInformation -Encoding $utf8
    $done = $true
}
finally {
    Remove-Item -LiteralPath $inventory -ErrorAction SilentlyContinue
    if (-not $done) { Remove-Item -LiteralPath $out -Recurse -Force }
}

Write-Host "Relevé créé : $out"
Write-Host 'Recalculer le risque : ..\IAM-Governance-Roadmap\accessrisk\Get-IdentityRisk.ps1'
