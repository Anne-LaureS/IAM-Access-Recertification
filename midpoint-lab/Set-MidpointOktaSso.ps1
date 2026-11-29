<#
.SYNOPSIS
    Branche la connexion à midPoint sur Okta (OpenID Connect), avec la politique Okta « deux
    facteurs » : l'administration de l'outil IGA passe par le MFA, le mot de passe local
    `administrator` ne reste qu'en accès de secours.

.DESCRIPTION
    Rejouable : chaque élément déjà en place est laissé tel quel (ou complété).

    Okta (jeton d'API, jamais affiché) :
      application OIDC web « Lab - midPoint » : adresse de retour
        <midPoint>/auth/<suffixe>/<module>/authenticate/<registrationId>
      (et non /login/oauth2/code/… : c'est le chemin propre à midPoint), adresses de retour après
      déconnexion, application assignée à l'utilisateur du jeton, politique -OktaPolicyName.
    midPoint (API REST, compte administrator) :
      utilisateur nommé d'après l'identifiant Okta (« sub ») de l'utilisateur du jeton, rôle
      Superuser, sans mot de passe local : aucune adresse personnelle n'est stockée ;
      module OIDC « okta » avec les adresses d'Okta déclarées explicitement (midPoint 4.10 ne
      les découvre pas à partir de l'émetteur : « authorizationUri cannot be empty ») et le
      secret client chiffré par midPoint ;
      séquence d'authentification « okta-sso », non par défaut, sur /midpoint/auth/okta : la
      connexion par mot de passe reste l'entrée normale et l'accès de secours.

    Prérequis hors script, une fois : le magasin de confiance de midPoint
    (/opt/midpoint/var/keystore.jceks) ne contient aucune autorité de certification ; sans la
    racine d'Okta (DigiCert Global Root G2), l'échange du code contre le jeton échoue
    (« trustAnchors parameter must be non-empty »). Commande dans docs/okta-sso.md.

.PARAMETER OktaDomain
    Domaine de l'organisation Okta.

.PARAMETER OktaTokenPath
    Jeton d'API Okta (%USERPROFILE%\.okta-lab-token par défaut).

.PARAMETER OktaPolicyName
    Politique d'authentification Okta appliquée (« Lab - MFA obligatoire » par défaut).

.PARAMETER MidpointUrl
    Adresse de midPoint, telle que la voit le navigateur.

.PARAMETER Credential
    Compte midPoint autorisé à modifier la politique de sécurité (demandé si absent).

.EXAMPLE
    ./Set-MidpointOktaSso.ps1 -OktaDomain integrator-1234567.okta.com -Credential (Get-Credential administrator)
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$OktaDomain,
    [string]$OktaTokenPath = (Join-Path $env:USERPROFILE '.okta-lab-token'),
    [string]$OktaPolicyName = 'Lab - MFA obligatoire',
    [string]$OktaAppLabel = 'Lab - midPoint',
    [string]$MidpointUrl = 'http://localhost:8888/midpoint',
    [pscredential]$Credential,
    [string]$SequenceSuffix = 'okta',
    [string]$ModuleId = 'okta',
    [string]$RegistrationId = 'okta',
    [string]$SecurityPolicyOid = '00000000-0000-0000-0000-000000000120'
)

$ErrorActionPreference = 'Stop'
if (-not $Credential) { $Credential = Get-Credential -UserName administrator -Message 'Compte midPoint' }
$oktaModule = Join-Path $PSScriptRoot '..\..\Okta-SSO-Debug-Lab\mfa-par-criticite\OktaLab.psm1'
if (Test-Path $oktaModule) { Import-Module $oktaModule -Force }
else {
    # Repli sans le dépôt Okta-SSO-Debug-Lab : mêmes fonctions, minimales.
    function Get-OktaHeaders { param([string]$TokenPath) @{ Authorization = "SSWS $((Get-Content $TokenPath -Raw).Trim())"; Accept = 'application/json'; 'Content-Type' = 'application/json' } }
    function Invoke-Okta { param([hashtable]$Headers, [string]$Uri, [string]$Method = 'Get', $Body)
        $p = @{ Headers = $Headers; Uri = $Uri; Method = $Method }
        if ($null -ne $Body) { $p.Body = [Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Depth 10)) }
        $r = Invoke-RestMethod @p; if ($r -is [array]) { foreach ($x in $r) { $x } } elseif ($null -ne $r) { $r } }
}
$h = Get-OktaHeaders -TokenPath $OktaTokenPath
$api = "https://$OktaDomain/api/v1"
$redirect = "$MidpointUrl/auth/$SequenceSuffix/$ModuleId/authenticate/$RegistrationId"
$base = ([Uri]$MidpointUrl).GetLeftPart([UriPartial]::Authority)
$postLogout = @($MidpointUrl, "$MidpointUrl/", "$MidpointUrl/login", "$MidpointUrl/auth/$SequenceSuffix", "$base/")

# --- Okta : application OIDC ---
$me = Invoke-Okta $h "$api/users/me"
$app = @(Invoke-Okta $h "$api/apps?limit=200") | Where-Object label -eq $OktaAppLabel | Select-Object -First 1
$secret = $null
if (-not $app) {
    $app = Invoke-Okta $h "$api/apps" 'Post' @{
        name = 'oidc_client'; label = $OktaAppLabel; signOnMode = 'OPENID_CONNECT'
        credentials = @{ oauthClient = @{ token_endpoint_auth_method = 'client_secret_basic' } }
        settings = @{ oauthClient = @{ redirect_uris = @($redirect); post_logout_redirect_uris = $postLogout
            response_types = @('code'); grant_types = @('authorization_code'); application_type = 'web'; consent_method = 'TRUSTED' } } }
    $secret = $app.credentials.oauthClient.client_secret
    Write-Host "Okta : application « $OktaAppLabel » créée" -ForegroundColor Green
} else {
    $o = $app.settings.oauthClient
    if (@($o.redirect_uris) -notcontains $redirect -or @($postLogout | Where-Object { @($o.post_logout_redirect_uris) -notcontains $_ }).Count) {
        $o.redirect_uris = @($redirect)
        $o | Add-Member -NotePropertyName post_logout_redirect_uris -NotePropertyValue $postLogout -Force
        $app = Invoke-Okta $h "$api/apps/$($app.id)" 'Put' $app
        Write-Host "Okta : adresses de retour mises à jour" -ForegroundColor Green
    } else { Write-Host "Okta : application « $OktaAppLabel » déjà configurée" -ForegroundColor DarkGray }
}
$clientId = $app.credentials.oauthClient.client_id
if (-not (@(Invoke-Okta $h "$api/apps/$($app.id)/users") | Where-Object id -eq $me.id)) {
    $null = Invoke-Okta $h "$api/apps/$($app.id)/users" 'Post' @{ id = $me.id; scope = 'USER' }
    Write-Host "Okta : application assignée à l'utilisateur du jeton" -ForegroundColor Green
}
$policy = @(Invoke-Okta $h "$api/policies?type=ACCESS_POLICY") | Where-Object name -eq $OktaPolicyName | Select-Object -First 1
if (-not $policy) { throw "Politique Okta introuvable : $OktaPolicyName" }
$null = Invoke-Okta $h "$api/apps/$($app.id)/policies/$($policy.id)" 'Put'
Write-Host "Okta : politique « $OktaPolicyName »" -ForegroundColor Green

# --- midPoint ---
$rest = @{ Authentication = 'Basic'; Credential = $Credential; AllowUnencryptedAuthentication = $true }
$mp = "$MidpointUrl/ws/rest"
$ns = 'xmlns="http://midpoint.evolveum.com/xml/ns/public/common/api-types-3" xmlns:c="http://midpoint.evolveum.com/xml/ns/public/common/common-3" xmlns:t="http://prism.evolveum.com/xml/ns/public/types-3" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"'
function Send-Mp([string]$Method, [string]$Path, [string]$Body) {
    $r = Invoke-WebRequest @rest -Method $Method -Uri "$mp/$Path" -ContentType 'application/xml; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($Body)) -SkipHttpErrorCheck
    if ($r.StatusCode -ge 300) { throw "midPoint $Method $Path : HTTP $($r.StatusCode)" }
}

$users = (Invoke-RestMethod @rest -Headers @{ Accept = 'application/json' } "$mp/users").object.object
if (-not (@($users) | Where-Object { $(if ($_.name -is [string]) { $_.name } else { $_.name.orig }) -eq $me.id })) {
    Send-Mp Post 'users' @"
<user xmlns="http://midpoint.evolveum.com/xml/ns/public/common/common-3">
  <name>$($me.id)</name>
  <description>Administratrice IAM, authentifiée par Okta (OIDC, identifiant Okta « sub ») avec deux facteurs. Pas de mot de passe local.</description>
  <fullName>Admin IAM (Okta)</fullName>
  <assignment><targetRef oid="00000000-0000-0000-0000-000000000004" type="RoleType"/></assignment>
</user>
"@
    Write-Host "midPoint : utilisateur Okta créé (Superuser, sans mot de passe local)" -ForegroundColor Green
} else { Write-Host "midPoint : utilisateur Okta déjà présent" -ForegroundColor DarkGray }

$d = Invoke-RestMethod "https://$OktaDomain/.well-known/openid-configuration"
$provider = @"
<c:issuerUri>$($d.issuer)</c:issuerUri><c:authorizationUri>$($d.authorization_endpoint)</c:authorizationUri>
<c:tokenUri>$($d.token_endpoint)</c:tokenUri><c:userInfoUri>$($d.userinfo_endpoint)</c:userInfoUri>
<c:jwkSetUri>$($d.jwks_uri)</c:jwkSetUri><c:endSessionUri>$($d.end_session_endpoint)</c:endSessionUri>
"@
[xml]$pol = (Invoke-RestMethod @rest -Headers @{ Accept = 'application/xml' } "$mp/securityPolicies/$SecurityPolicyOid").OuterXml
$module = @($pol.securityPolicy.authentication.modules.oidc) | Where-Object { $_.identifier -eq $ModuleId } | Select-Object -First 1
if (-not $module) {
    if (-not $secret) {
        # Application Okta existante : secret relu par l'API, sans l'afficher.
        $secret = (@(Invoke-Okta $h "$api/apps/$($app.id)/credentials/secrets") | Where-Object status -eq 'ACTIVE' | Select-Object -First 1).client_secret
    }
    $esc = [Security.SecurityElement]::Escape($secret)
    Send-Mp Patch "securityPolicies/$SecurityPolicyOid" @"
<objectModification $ns>
  <itemDelta><t:modificationType>add</t:modificationType><t:path>c:authentication/c:modules/c:oidc</t:path>
    <t:value xsi:type="c:OidcAuthenticationModuleType">
      <c:identifier>$ModuleId</c:identifier>
      <c:description>Connexion par Okta (OIDC), deux facteurs exigés par la politique Okta « $OktaPolicyName ».</c:description>
      <c:client>
        <c:registrationId>$RegistrationId</c:registrationId>
        <c:clientId>$clientId</c:clientId>
        <c:clientSecret><t:clearValue>$esc</t:clearValue></c:clientSecret>
        <c:nameOfUsernameAttribute>sub</c:nameOfUsernameAttribute>
        <c:openIdProvider>$provider</c:openIdProvider>
      </c:client>
    </t:value></itemDelta>
  <itemDelta><t:modificationType>add</t:modificationType><t:path>c:authentication/c:sequence</t:path>
    <t:value xsi:type="c:AuthenticationSequenceType">
      <c:identifier>okta-sso</c:identifier><c:displayName>Connexion par Okta</c:displayName>
      <c:channel><c:channelId>http://midpoint.evolveum.com/xml/ns/public/common/channels-3#user</c:channelId><c:default>false</c:default><c:urlSuffix>$SequenceSuffix</c:urlSuffix></c:channel>
      <c:module><c:identifier>$ModuleId</c:identifier><c:order>1</c:order><c:necessity>sufficient</c:necessity></c:module>
    </t:value></itemDelta>
</objectModification>
"@
    $secret = $null; $esc = $null
    Write-Host "midPoint : module OIDC « $ModuleId » et séquence « okta-sso » ajoutés" -ForegroundColor Green
} else {
    $cid = @($module.client)[0].id
    Send-Mp Patch "securityPolicies/$SecurityPolicyOid" "<objectModification $ns><itemDelta><t:modificationType>replace</t:modificationType><t:path>c:authentication/c:modules/c:oidc[$($module.id)]/c:client[$cid]/c:openIdProvider</t:path><t:value xsi:type=`"c:OidcOpenIdProviderType`">$provider</t:value></itemDelta></objectModification>"
    Write-Host "midPoint : module OIDC « $ModuleId » déjà présent (adresses d'Okta rafraîchies)" -ForegroundColor DarkGray
}

Write-Host "`nConnexion par Okta : $MidpointUrl/auth/$SequenceSuffix (accès de secours : $MidpointUrl)" -ForegroundColor Cyan
