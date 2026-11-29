<#
.SYNOPSIS
    Rotation coordonnée du compte de service du connecteur Active Directory de midPoint : nouveau mot
    de passe dans l'annuaire et dans le coffre d'IAM-JIT-PAM, puis dans la ressource midPoint, puis
    test de connexion de la ressource.

.DESCRIPTION
    Le mot de passe de svc-midpoint est aussi enregistré dans la ressource midPoint (propriété
    bindPassword du connecteur) : le changer dans l'annuaire seul casserait la synchronisation. Étapes,
    arrêt au premier échec :
      1. le secret entre au coffre s'il n'y est pas (valeur provisoire, remplacée à l'étape 2) ;
      2. Rotate-VaultSecret.ps1 : mot de passe aléatoire de 20 caractères posé dans l'annuaire et
         chiffré dans le coffre ;
      3. retrait du coffre (motivé) et mise à jour de bindPassword dans la ressource par l'API REST
         (midPoint le chiffre à son tour) ;
      4. test de connexion de la ressource : il doit réussir.
    Le mot de passe ne s'affiche jamais et n'est écrit dans aucun fichier en clair.
    Entre les étapes 2 et 3, midPoint ne peut plus se connecter : à lancer quand aucune tâche de
    synchronisation n'est en cours.

.PARAMETER AdCredential
    Compte autorisé à réinitialiser le mot de passe de svc-midpoint dans l'annuaire.

.PARAMETER MidpointCredential
    Compte d'administration de midPoint (API REST).

.EXAMPLE
    .\Rotate-MidpointServiceAccount.ps1 -AdCredential (Import-Clixml $env:USERPROFILE\.lab-ad-cred.xml) `
        -MidpointCredential (Import-Clixml $env:USERPROFILE\.midpoint-cred.xml)
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)] [pscredential]$AdCredential,
    [Parameter(Mandatory)] [pscredential]$MidpointCredential,
    [string]$SecretName = 'svc-midpoint',
    [string]$ResourceName = 'AD society',
    [string]$BaseUrl = 'http://localhost:8888/midpoint/ws/rest',
    [string]$PamPath,
    [string]$Server = 'DC1.society.local'
)

$ErrorActionPreference = 'Stop'
if (-not $PamPath) { $PamPath = Join-Path $PSScriptRoot '..\..\IAM-JIT-PAM' }
$vault = @{ VaultJson = Join-Path $PamPath 'Vault.json'; KeyFile = Join-Path $PamPath 'vault.key' }
$rest = @{ Authentication = 'Basic'; Credential = $MidpointCredential; AllowUnencryptedAuthentication = $true }

function Write-Step([string]$Text) { Write-Host "  $Text" -ForegroundColor Cyan }

# --- Ressource midPoint et espace de noms des propriétés du connecteur ---
$list = Invoke-RestMethod @rest -Uri "$BaseUrl/resources" -Headers @{ Accept = 'application/json' }
$resources = @($list.object.object); if (-not $resources[0]) { $resources = @($list.object) }
$resource = $resources | Where-Object name -eq $ResourceName | Select-Object -First 1
if (-not $resource) { throw "Ressource midPoint introuvable : $ResourceName" }
$xml = [xml](Invoke-RestMethod @rest -Uri "$BaseUrl/resources/$($resource.oid)?exclude=schema" -Headers @{ Accept = 'application/xml' }).OuterXml
$bind = $xml.SelectSingleNode("//*[local-name()='configurationProperties']/*[local-name()='bindPassword']")
if (-not $bind) { throw "Propriété bindPassword absente de la ressource $ResourceName" }
$cfgNs = $bind.NamespaceURI

# --- 1. Entrée au coffre si besoin ---
$entries = @(if (Test-Path $vault.VaultJson) { Get-Content $vault.VaultJson -Raw | ConvertFrom-Json | ForEach-Object { $_ } })
if (-not ($entries | Where-Object SecretName -eq $SecretName)) {
    $placeholder = New-Object System.Security.SecureString
    foreach ($c in [guid]::NewGuid().ToString().ToCharArray()) { $placeholder.AppendChar($c) }
    $added = & (Join-Path $PamPath 'Add-VaultSecret.ps1') -SecretName $SecretName -SamAccountName $SecretName -Password $placeholder @vault 6> $null
    if ($added.Status -ne 'Success') { throw "Entrée au coffre impossible : $($added.Error)" }
    Write-Step "1. $SecretName entre au coffre (valeur provisoire)"
} else { Write-Step "1. $SecretName déjà au coffre" }

# --- 2. Rotation : annuaire et coffre ---
$rot = & (Join-Path $PamPath 'Rotate-VaultSecret.ps1') -SecretName $SecretName -Server $Server -Credential $AdCredential @vault 6> $null
if ($rot.Status -ne 'Success') { throw "Rotation refusée par l'annuaire : $($rot.Error) (midPoint n'a pas été modifié)" }
Write-Step "2. nouveau mot de passe posé dans l'annuaire et le coffre ($($rot.LastRotated))"

# --- 3. Ressource midPoint ---
$secret = & (Join-Path $PamPath 'Get-VaultSecret.ps1') -SecretName $SecretName -Reason "Rotation coordonnée : mise à jour de la ressource midPoint $ResourceName" `
    -CheckoutLedgerCsv (Join-Path $PamPath 'Vault_Checkout_Ledger.csv') @vault 6> $null
if ($secret.Status -ne 'Success') { throw "Retrait du coffre impossible : $($secret.Error)" }
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret.Secret)
try {
    $clear = [Security.SecurityElement]::Escape([Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr))
    $body = @"
<objectModification xmlns="http://midpoint.evolveum.com/xml/ns/public/common/api-types-3"
    xmlns:c="http://midpoint.evolveum.com/xml/ns/public/common/common-3"
    xmlns:t="http://prism.evolveum.com/xml/ns/public/types-3"
    xmlns:icfc="http://midpoint.evolveum.com/xml/ns/public/connector/icf-1/connector-schema-3"
    xmlns:cfg="$cfgNs">
  <itemDelta>
    <t:modificationType>replace</t:modificationType>
    <t:path>c:connectorConfiguration/icfc:configurationProperties/cfg:bindPassword</t:path>
    <t:value><t:clearValue>$clear</t:clearValue></t:value>
  </itemDelta>
</objectModification>
"@
    $r = Invoke-WebRequest @rest -Method Patch -Uri "$BaseUrl/resources/$($resource.oid)" -ContentType 'application/xml; charset=utf-8' `
        -Body ([Text.Encoding]::UTF8.GetBytes($body)) -SkipHttpErrorCheck
} finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr); $clear = $null; $body = $null; $secret.Secret.Dispose()
}
if ($r.StatusCode -ge 300) { throw "Mise à jour de la ressource refusée (HTTP $($r.StatusCode)) : le mot de passe a changé dans l'annuaire, la synchronisation midPoint est interrompue tant que la ressource n'est pas corrigée" }
Write-Step "3. ressource midPoint « $ResourceName » mise à jour"

# --- 4. Test de connexion ---
$t = Invoke-WebRequest @rest -Method Post -Uri "$BaseUrl/resources/$($resource.oid)/test" -Headers @{ Accept = 'application/xml' } -SkipHttpErrorCheck
$status = ([xml]$t.Content).DocumentElement.SelectSingleNode("*[local-name()='status']").InnerText
if ($status -ne 'success') { throw "Test de connexion de la ressource : $status" }
Write-Step "4. test de connexion de la ressource : $status"
Write-Host "=== Rotation coordonnée de $SecretName terminée ===" -ForegroundColor Green
