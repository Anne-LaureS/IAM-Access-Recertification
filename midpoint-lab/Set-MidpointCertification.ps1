<#
.SYNOPSIS
    Prépare dans midPoint une campagne de certification native sur les rôles d'une application,
    avec révocation appliquée dans l'Active Directory : provisioning limité aux groupes de ces
    rôles, propriétaire des rôles comme reviewer, définition de campagne.

.DESCRIPTION
    Rejouable : chaque élément déjà en place est laissé tel quel.

    1. Ressource AD (objet « account/default ») :
         association ri:group, TOLÉRANTE : midPoint ajoute ou retire uniquement les groupes que
         lui donnent ses rôles ; une appartenance qu'il ne gère pas n'est jamais retirée ;
         assignmentPolicyEnforcement « relative » : un retrait de rôle est répercuté sur le compte ;
         mapping d'existence toujours vrai : un compte AD n'est jamais supprimé par midPoint, même
         quand plus aucun rôle ne le donne.
    2. Rôles dont le nom commence par -RolePrefix : une inducement qui pose le groupe AD du rôle
       sur le compte du titulaire (associationFromLink : le rôle est relié à son groupe par
       l'import des groupes). Elle est ajoutée AVANT le propriétaire : midPoint soumet toute
       modification d'un rôle qui a un propriétaire à son approbation.
    3. Propriétaire de ces rôles (-OwnerLogin, relation org:owner) : il reçoit la revue.
    4. Définition de campagne (-DefinitionName) : périmètre limité aux attributions de ces rôles
       (relation par défaut), reviewer = propriétaire du rôle, phase de 14 jours, remédiation
       automatique.

    Côté Active Directory, le compte de service du connecteur doit pouvoir écrire l'attribut
    member de ces groupes, et rien d'autre (moindre privilège), par exemple :
        dsacls <DN du groupe> /G 'SOCIETY\svc-midpoint:WP;member'

    La campagne se crée, se démarre et se clôture ensuite dans l'interface (Certification >
    Définitions de campagne).

.PARAMETER RolePrefix
    Préfixe des rôles concernés (« Paiements- » par défaut).

.PARAMETER OwnerLogin
    Propriétaire des rôles, reviewer de la campagne (« mriviere » par défaut).

.PARAMETER DefinitionName
    Nom de la définition de campagne.

.PARAMETER ResourceOid
    Ressource Active Directory dans midPoint.

.EXAMPLE
    ./Set-MidpointCertification.ps1 -Credential (Get-Credential administrator)
#>

[CmdletBinding()]
param(
    [string]$BaseUrl = 'http://localhost:8888/midpoint/ws/rest',
    [pscredential]$Credential,
    [string]$ResourceOid = 'cf94e9bd-c9d9-4242-a428-c178ae2107ff',
    [string]$RolePrefix = 'Paiements-',
    [string]$OwnerLogin = 'mriviere',
    [string]$DefinitionName = 'Recertification Paiements-SEPA'
)

$ErrorActionPreference = 'Stop'
if (-not $Credential) { $Credential = Get-Credential -UserName administrator -Message 'Compte midPoint' }
$rest = @{ Authentication = 'Basic'; Credential = $Credential; AllowUnencryptedAuthentication = $true }
$ns = 'xmlns="http://midpoint.evolveum.com/xml/ns/public/common/api-types-3" xmlns:c="http://midpoint.evolveum.com/xml/ns/public/common/common-3" xmlns:t="http://prism.evolveum.com/xml/ns/public/types-3" xmlns:ri="http://midpoint.evolveum.com/xml/ns/public/resource/instance-3" xmlns:org="http://midpoint.evolveum.com/xml/ns/public/common/org-3" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"'

function Get-Xml([string]$Path) { [xml](Invoke-RestMethod @rest -Headers @{ Accept = 'application/xml' } -Uri "$BaseUrl/$Path").OuterXml }
function Get-List([string]$Type) {
    $r = Invoke-RestMethod @rest -Headers @{ Accept = 'application/json' } -Uri "$BaseUrl/$Type"
    @(if ($r.object.object) { $r.object.object } else { $r.object })
}
function Get-Orig($v) { if ($v -is [string]) { $v } else { $v.orig } }
function Send-Patch([string]$Path, [string]$Deltas) {
    $r = Invoke-WebRequest @rest -Method Patch -Uri "$BaseUrl/$Path" -ContentType 'application/xml; charset=utf-8' -SkipHttpErrorCheck `
        -Body ([Text.Encoding]::UTF8.GetBytes("<objectModification $ns>$Deltas</objectModification>"))
    if ($r.StatusCode -ge 300) { throw "midPoint PATCH $Path : HTTP $($r.StatusCode) $("$($r.Content)".Substring(0, [Math]::Min(600, "$($r.Content)".Length)))" }
}

# --- 1. Ressource AD ---
$res = (Invoke-RestMethod @rest -Headers @{ Accept = 'application/xml' } -Uri "$BaseUrl/resources/$ResourceOid`?exclude=schema").OuterXml
$deltas = ''
if ($res -notmatch '<(\w+:)?ref>ri:group</(\w+:)?ref>') {
    $deltas += @'
<itemDelta><t:modificationType>add</t:modificationType><t:path>c:schemaHandling/c:objectType[4]/c:association</t:path>
  <t:value xsi:type="c:ResourceObjectAssociationType">
    <c:ref>ri:group</c:ref><c:displayName>Groupes AD gérés par midPoint</c:displayName><c:tolerant>true</c:tolerant>
    <c:kind>entitlement</c:kind><c:intent>group</c:intent><c:direction>objectToSubject</c:direction>
    <c:associationAttribute>ri:member</c:associationAttribute><c:valueAttribute>ri:dn</c:valueAttribute>
    <c:shortcutAssociationAttribute>ri:memberOf</c:shortcutAssociationAttribute><c:shortcutValueAttribute>ri:dn</c:shortcutValueAttribute>
    <c:explicitReferentialIntegrity>false</c:explicitReferentialIntegrity>
  </t:value></itemDelta>
'@
}
if ($res -notmatch '<(\w+:)?assignmentPolicyEnforcement>relative<') {
    $deltas += '<itemDelta><t:modificationType>replace</t:modificationType><t:path>c:schemaHandling/c:objectType[4]/c:projection</t:path><t:value xsi:type="c:ProjectionPolicyType"><c:assignmentPolicyEnforcement>relative</c:assignmentPolicyEnforcement></t:value></itemDelta>'
}
if ($res -notmatch 'Compte AD jamais supprimé par midPoint') {
    $deltas += '<itemDelta><t:modificationType>add</t:modificationType><t:path>c:schemaHandling/c:objectType[4]/c:activation/c:existence/c:outbound</t:path><t:value xsi:type="c:MappingType"><c:name>Compte AD jamais supprimé par midPoint</c:name><c:strength>strong</c:strength><c:expression><c:value>true</c:value></c:expression></t:value></itemDelta>'
}
if ($deltas) { Send-Patch "resources/$ResourceOid" $deltas; Write-Host 'Ressource AD : association tolérante, retraits répercutés, comptes jamais supprimés' -ForegroundColor Green }
else { Write-Host 'Ressource AD : déjà configurée' -ForegroundColor DarkGray }

# --- 2. Inducements (avant le propriétaire, pour ne pas déclencher d'approbation) ---
$roles = @(Get-List 'roles' | Where-Object { (Get-Orig $_.name).StartsWith($RolePrefix) } | Sort-Object { Get-Orig $_.name })
if (-not $roles) { throw "Aucun rôle ne commence par « $RolePrefix »" }
$inducement = @"
<itemDelta><t:modificationType>add</t:modificationType><t:path>c:inducement</t:path>
  <t:value xsi:type="c:AssignmentType">
    <c:description>Pose le groupe AD du rôle sur le compte du titulaire (provisioning limité aux rôles $RolePrefix*).</c:description>
    <c:construction>
      <c:resourceRef oid="$ResourceOid" type="c:ResourceType"/><c:kind>account</c:kind><c:intent>default</c:intent>
      <c:association><c:ref>ri:group</c:ref><c:outbound><c:expression><c:associationFromLink>
        <c:projectionDiscriminator><c:kind>entitlement</c:kind><c:intent>group</c:intent></c:projectionDiscriminator>
      </c:associationFromLink></c:expression></c:outbound></c:association>
    </c:construction>
  </t:value></itemDelta>
"@
foreach ($r in $roles) {
    $x = (Invoke-RestMethod @rest -Headers @{ Accept = 'application/xml' } -Uri "$BaseUrl/roles/$($r.oid)").OuterXml
    if ($x.Contains('associationFromLink')) { Write-Host "  $(Get-Orig $r.name) : lien vers le groupe AD déjà en place" -ForegroundColor DarkGray; continue }
    Send-Patch "roles/$($r.oid)" $inducement
    Write-Host "  $(Get-Orig $r.name) : lien vers le groupe AD ajouté" -ForegroundColor Green
}

# --- 3. Propriétaire ---
$owner = Get-List 'users' | Where-Object { (Get-Orig $_.name) -eq $OwnerLogin } | Select-Object -First 1
if (-not $owner) { throw "Utilisateur introuvable : $OwnerLogin" }
$ownerXml = (Invoke-RestMethod @rest -Headers @{ Accept = 'application/xml' } -Uri "$BaseUrl/users/$($owner.oid)").OuterXml
$missing = @($roles | Where-Object { $ownerXml -notmatch "<targetRef oid=`"$($_.oid)`"[^>]*relation=`"org:owner`"" })
if ($missing) {
    $vals = ($missing | ForEach-Object { "<t:value xsi:type=`"c:AssignmentType`"><c:targetRef oid=`"$($_.oid)`" type=`"c:RoleType`" relation=`"org:owner`"/></t:value>" }) -join ''
    Send-Patch "users/$($owner.oid)" "<itemDelta><t:modificationType>add</t:modificationType><t:path>c:assignment</t:path>$vals</itemDelta>"
    Write-Host "Propriétaire $OwnerLogin : $($missing.Count) rôle(s)" -ForegroundColor Green
} else { Write-Host "Propriétaire $OwnerLogin : déjà en place" -ForegroundColor DarkGray }

# --- 4. Définition de campagne ---
if (Get-List 'accessCertificationDefinitions' | Where-Object { (Get-Orig $_.name) -eq $DefinitionName }) {
    Write-Host "Définition « $DefinitionName » : déjà présente" -ForegroundColor DarkGray
} else {
    $oids = ($roles | ForEach-Object { "'$($_.oid)'" }) -join ', '
    $definition = @"
<accessCertificationDefinition xmlns="http://midpoint.evolveum.com/xml/ns/public/common/common-3" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <name>$DefinitionName</name>
  <description>Revue par le propriétaire des rôles $RolePrefix* des attributions de ces rôles. Révocation appliquée à la clôture, y compris dans l'AD.</description>
  <handlerUri>http://midpoint.evolveum.com/xml/ns/public/certification/handlers-3#direct-assignment</handlerUri>
  <scopeDefinition xsi:type="AccessCertificationAssignmentReviewScopeType">
    <name>Attributions des rôles $RolePrefix*</name>
    <objectType>UserType</objectType>
    <includeAssignments>true</includeAssignments><includeInducements>false</includeInducements>
    <includeResources>false</includeResources><includeRoles>true</includeRoles><includeOrgs>false</includeOrgs>
    <includeServices>false</includeServices><includeUsers>false</includeUsers><enabledItemsOnly>false</enabledItemsOnly>
    <itemSelectionExpression><script><code>
      def ref = assignment?.targetRef
      if (ref == null) return false
      def rel = ref.relation?.localPart
      return ref.oid in [$oids] &amp;&amp; (rel == null || rel == 'default')
    </code></script></itemSelectionExpression>
  </scopeDefinition>
  <remediationDefinition><style>automated</style></remediationDefinition>
  <stageDefinition>
    <number>1</number><name>Revue par le propriétaire</name><duration>P14D</duration>
    <notifyOnlyWhenNoDecision>true</notifyOnlyWhenNoDecision>
    <reviewerSpecification><useTargetOwner>true</useTargetOwner><defaultReviewerRef oid="00000000-0000-0000-0000-000000000002" type="UserType"/></reviewerSpecification>
  </stageDefinition>
  <reviewStrategy><outcomeStrategy>oneDenyDenies</outcomeStrategy></reviewStrategy>
</accessCertificationDefinition>
"@
    $null = Invoke-WebRequest @rest -Method Post -Uri "$BaseUrl/accessCertificationDefinitions" -ContentType 'application/xml; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($definition))
    Write-Host "Définition « $DefinitionName » : créée" -ForegroundColor Green
}

$open = @(Get-List 'cases' | Where-Object { $_.state -eq 'open' })
if ($open) { Write-Host "Dossiers d'approbation ouverts : $($open.Count) (à traiter par le propriétaire : Cas > Mes travaux)" -ForegroundColor Yellow }
Write-Host "`nPrêt. Interface : Certification > Définitions de campagne > « $DefinitionName » > Créer une campagne, puis la démarrer." -ForegroundColor Cyan
