<#
.SYNOPSIS
    Traduit sod-rules.json en règles d'exclusion natives de midPoint, recalcule les
    utilisateurs, puis liste les violations que midPoint détecte lui-même.

.DESCRIPTION
    Pour chaque règle SoD (Access1 / Access2), ajoute au rôle midPoint de Access1 une règle de
    politique (policyRule) avec une contrainte d'exclusion vers le rôle de Access2. Le rôle
    midPoint est retrouvé par son nom, qui est le nom du rôle dans « Application:Rôle ».

    Actions de la règle :
      - « record », toujours : midPoint enregistre la situation de violation
        (exclusionViolation) sur chaque attribution en conflit (contrôle de détection) ;
      - plus une action préventive, au choix (-PreventiveAction) :
          Approval    (défaut) une nouvelle demande qui créerait le cumul ouvre un dossier
                      d'approbation ; le rôle n'est attribué qu'après accord de l'approbateur.
                      Les comptes déjà en violation restent recalculables.
          Enforcement la demande est refusée. Attention : un compte DÉJÀ en violation devient
                      impossible à modifier ou recalculer tant que le cumul n'est pas retiré
                      (y compris sa désactivation au départ) : retirer d'abord les cumuls existants.
          None        détection seule.
        L'action préventive ne s'applique qu'aux règles au statut « Validée » : une règle
        « À valider » reçoit seulement « record ».

    Le script est rejouable : une règle déjà présente sur un rôle (même nom) n'est pas ajoutée
    deux fois, mais ses actions sont remises à jour selon -PreventiveAction.

.PARAMETER SoDRulesJson
    Règles SoD du repo (../sod-rules.json par défaut).

.PARAMETER BaseUrl
    Racine de l'API REST de midPoint.

.PARAMETER Credential
    Compte midPoint autorisé à modifier les rôles (demandé si absent).

.PARAMETER PreventiveAction
    Approval (défaut), Enforcement ou None : voir la description.

.PARAMETER ApproverOid
    Utilisateur midPoint qui approuve les cumuls (administrator par défaut, qui tient ici le
    rôle du RSSI).

.PARAMETER Recompute
    Recalcule tous les utilisateurs après l'ajout des règles, pour que midPoint évalue les
    attributions existantes.

.PARAMETER ReportCsv
    Violations relevées par midPoint (une ligne par utilisateur et par règle).

.EXAMPLE
    ./Set-MidpointSoDPolicies.ps1 -Recompute
#>

[CmdletBinding()]
param(
    [string]$SoDRulesJson = (Join-Path $PSScriptRoot '../sod-rules.json'),
    [string]$BaseUrl = 'http://localhost:8888/midpoint/ws/rest',
    [pscredential]$Credential,
    [ValidateSet('Approval', 'Enforcement', 'None')]
    [string]$PreventiveAction = 'Approval',
    [string]$ApproverOid = '00000000-0000-0000-0000-000000000002',
    [switch]$Recompute,
    [string]$ReportCsv = (Join-Path $PSScriptRoot 'SoD_Violations_midPoint.csv')
)

$ErrorActionPreference = 'Stop'
if (-not $Credential) { $Credential = Get-Credential -UserName administrator -Message 'Compte midPoint' }

$situationUri = 'http://midpoint.evolveum.com/xml/ns/public/model/policy/situation#exclusionViolation'
$rest = @{ Authentication = 'Basic'; Credential = $Credential; AllowUnencryptedAuthentication = $true }

function Invoke-Mp {
    # Appel REST avec un message d'erreur lisible (URL + réponse de midPoint).
    param([string]$Uri, [string]$Method = 'Get', $Body, [string]$ContentType)
    $p = @{ Uri = $Uri; Method = $Method; Headers = @{ Accept = 'application/json' } }
    if ($Body) { $p.Body = $Body; $p.ContentType = $ContentType }
    # Jusqu'à 3 tentatives sur erreur 500 : après une mise en veille, l'horloge de la VM Docker
    # peut reculer de quelques secondes et midPoint rejette alors les requêtes un court instant
    # (« The time has moved back… » dans ses journaux).
    for ($try = 1; ; $try++) {
        try { return Invoke-RestMethod @rest @p }
        catch {
            $status = [int]$_.Exception.Response.StatusCode
            if ($status -eq 500 -and $try -lt 3) { Start-Sleep -Seconds 10; continue }
            $detail = "$($_.ErrorDetails.Message)"
            throw "midPoint $Method $Uri : $($_.Exception.Message) $($detail.Substring(0, [Math]::Min(800, $detail.Length)))"
        }
    }
}

function Get-MpList([string]$type) {
    # La réponse JSON de midPoint enveloppe la liste : { "object": { "object": [ ... ] } }.
    $r = Invoke-Mp -Uri "$BaseUrl/$type"
    $list = if ($r.object.object) { $r.object.object } else { $r.object }
    @($list)
}
function Get-Orig($v) { if ($v -is [string]) { $v } else { $v.orig } }

# --- 1. Règles d'exclusion ---
$rules = Get-Content $SoDRulesJson -Raw | ConvertFrom-Json
$roleOid = @{}
foreach ($r in (Get-MpList 'roles')) { $roleOid[(Get-Orig $r.name)] = $r.oid }
Write-Host "Règles SoD : $($rules.Count) ; rôles midPoint : $($roleOid.Count)"

$preventive = switch ($PreventiveAction) {
    'Approval'    { "<c:approval><c:name>Approbation du cumul</c:name><c:approverRef oid=`"$ApproverOid`" type=`"c:UserType`"/></c:approval>" }
    'Enforcement' { '<c:enforcement><c:name>Blocage du cumul</c:name></c:enforcement>' }
    default       { '' }
}
$actionsValidated = "$preventive<c:record/>"
$actionsPending   = '<c:record/>'   # règle « À valider » : détection seule tant qu'elle n'est pas validée
$ns = 'xmlns="http://midpoint.evolveum.com/xml/ns/public/common/api-types-3" xmlns:c="http://midpoint.evolveum.com/xml/ns/public/common/common-3" xmlns:t="http://prism.evolveum.com/xml/ns/public/types-3" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"'
Write-Host "Action préventive : $PreventiveAction"

$added = 0; $updated = 0
foreach ($rule in $rules) {
    $roleA = $rule.Access1.Split(':', 2)[1]
    $roleB = $rule.Access2.Split(':', 2)[1]
    if (-not $roleOid[$roleA] -or -not $roleOid[$roleB]) {
        Write-Warning "Rôle absent de midPoint, règle ignorée : $($rule.RuleName)"
        continue
    }

    $actionsXml = if (-not $rule.Status -or $rule.Status -eq 'Validée') { $actionsValidated } else { $actionsPending }
    $role = Invoke-Mp -Uri "$BaseUrl/roles/$($roleOid[$roleA])"
    $existing = @($role.role.assignment) | Where-Object { $_.policyRule.name -eq $rule.RuleName } | Select-Object -First 1
    if ($existing) {
        # Règle déjà en place : on remet seulement ses actions à jour.
        $body = @"
<objectModification $ns>
  <itemDelta>
    <t:modificationType>replace</t:modificationType>
    <t:path>c:assignment[$($existing.'@id')]/c:policyRule/c:policyActions</t:path>
    <t:value xsi:type="c:PolicyActionsType">$actionsXml</t:value>
  </itemDelta>
</objectModification>
"@
        Invoke-Mp -Method Patch -Uri "$BaseUrl/roles/$($roleOid[$roleA])" `
            -ContentType 'application/xml; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) | Out-Null
        $updated++
        continue
    }

    $esc = [System.Security.SecurityElement]
    $description = "Niveau : $($rule.Level) ; archétype : $($rule.Archetype) ; statut : $($rule.Status). $($rule.Comment)"
    $body = @"
<objectModification $ns>
  <itemDelta>
    <t:modificationType>add</t:modificationType>
    <t:path>c:assignment</t:path>
    <t:value xsi:type="c:AssignmentType">
      <c:description>$($esc::Escape($description))</c:description>
      <c:policyRule>
        <c:name>$($esc::Escape($rule.RuleName))</c:name>
        <c:policyConstraints>
          <c:exclusion>
            <c:targetRef oid="$($roleOid[$roleB])" type="c:RoleType"/>
          </c:exclusion>
        </c:policyConstraints>
        <c:policyActions>$actionsXml</c:policyActions>
      </c:policyRule>
    </t:value>
  </itemDelta>
</objectModification>
"@
    Invoke-Mp -Method Patch -Uri "$BaseUrl/roles/$($roleOid[$roleA])" `
        -ContentType 'application/xml; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) | Out-Null
    $added++
    Write-Host "  + $roleA exclut $roleB  ($($rule.RuleName))"
}
Write-Host "Règles d'exclusion ajoutées : $added ; déjà présentes (actions mises à jour) : $updated"

# --- 2. Recalcul des utilisateurs ---
if ($Recompute) {
    # midPoint 4.10 n'expose pas de recalcul unitaire en REST : on crée une tâche de
    # recalcul (activité « recomputation » sur les utilisateurs) et on attend sa fin.
    $taskXml = @"
<task xmlns="http://midpoint.evolveum.com/xml/ns/public/common/common-3">
  <name>Recalcul des utilisateurs (règles SoD) $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')</name>
  <ownerRef oid="00000000-0000-0000-0000-000000000002" type="UserType"/>
  <executionState>runnable</executionState>
  <activity>
    <work>
      <recomputation>
        <objects><type>UserType</type></objects>
      </recomputation>
    </work>
  </activity>
</task>
"@
    $resp = Invoke-WebRequest @rest -Method Post -Uri "$BaseUrl/tasks" -ContentType 'application/xml; charset=utf-8' `
        -Body ([Text.Encoding]::UTF8.GetBytes($taskXml))
    $taskOid = ("$($resp.Headers.Location)" -split '/')[-1]
    Write-Host "Tâche de recalcul lancée : $taskOid"
    $deadline = (Get-Date).AddMinutes(10)
    do {
        Start-Sleep -Seconds 5
        $task = (Invoke-Mp -Uri "$BaseUrl/tasks/$taskOid").task
    } while ($task.executionState -notin 'closed', 'suspended' -and (Get-Date) -lt $deadline)
    Write-Host "Tâche : état $($task.executionState), résultat $($task.resultStatus)"
    if ($task.executionState -ne 'closed' -or $task.resultStatus -eq 'fatal_error') {
        Write-Warning "Le recalcul n'a pas abouti : consulter la tâche $taskOid dans midPoint (Serveur > Tâches). Les violations ci-dessous peuvent être incomplètes."
    }
}
$users = Get-MpList 'users'

# --- 3. Violations vues par midPoint ---
$ruleNames = @($rules.RuleName)
$report = foreach ($u in $users) {
    # midPoint enregistre la situation sur chaque attribution de rôle en conflit
    # (assignment.policySituation), avec la règle déclenchée (triggeredPolicyRule.ruleName).
    $triggered = foreach ($a in @($u.assignment)) {
        if (@($a.policySituation) -notcontains $situationUri) { continue }
        foreach ($t in @($a.triggeredPolicyRule)) { if ($t.ruleName -in $ruleNames) { $t.ruleName } }
    }
    $name = Get-Orig $u.name
    $full = Get-Orig $u.fullName
    foreach ($rn in ($triggered | Sort-Object -Unique)) {
        [PSCustomObject]@{ Person = if ($full) { $full } else { $name }; Login = $name; RuleName = $rn }
    }
}
$report = @($report)
$report | Sort-Object Person, RuleName | Export-Csv $ReportCsv -NoTypeInformation -Encoding utf8BOM
Write-Host ""
Write-Host "=== midPoint signale $($report.Count) violation(s) SoD sur $(@($report.Login | Sort-Object -Unique).Count) utilisateur(s) -> $ReportCsv ===" -ForegroundColor Yellow
