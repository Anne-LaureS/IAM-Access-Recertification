#requires -Version 5.1
<#
.SYNOPSIS
    Applique dans l'Active Directory les révocations décidées et hors délai. Simulation par défaut.

.DESCRIPTION
    Lit la vérification d'un relevé (Remediation_Verification.csv) et ne traite que les lignes
    « Hors délai » dont l'accès est direct (avec -Person, aussi celles « En attente » des personnes nommées). Pour chacune, le script retrouve dans l'annuaire le groupe du
    rôle et, parmi ses membres directs, la personne. Il n'agit que si les deux sont trouvés sans ambiguïté.

    Sans -Apply, rien n'est modifié : le script affiche ce qu'il retirerait.
    Avec -Apply, il retire la personne du groupe, relit le groupe, puis consigne l'exécution (date,
    auteur, ticket) dans le journal. Ce journal est une déclaration : la preuve reste un nouvel audit de
    l'annuaire, comparé par Test-RemediationApplied.ps1.

    Le journal est distinct de celui de la campagne close (à la racine), qui n'est pas modifié.

.PARAMETER VerificationCsv
    Vérification à traiter. Par défaut, celle du relevé daté le plus récent (releves\AAAA-MM-JJ).

.PARAMETER Person
    Personnes à traiter sans attendre l'échéance : leurs révocations décidées, « En attente » ou « Hors délai ».

.PARAMETER ExecutionLogCsv
    Journal cumulé des exécutions. Créé à partir de celui de la campagne s'il n'existe pas.

.PARAMETER Server
    Contrôleur de domaine.

.PARAMETER Credential
    Compte autorisé à retirer des membres des groupes. Demandé à l'écran s'il n'est pas fourni.

.PARAMETER Apply
    Effectue réellement les retraits.

.EXAMPLE
    .\Invoke-Revocation.ps1            # simulation : affiche les retraits prévus
.EXAMPLE
    .\Invoke-Revocation.ps1 -Apply     # retire, puis consigne
.EXAMPLE
    .\Invoke-Revocation.ps1 -Person 'Alice Durand'     # simulation, sans attendre l'échéance
#>
[CmdletBinding()]
param(
    [string]$VerificationCsv,
    [string]$ExecutionLogCsv,
    [string[]]$Person,
    [string]$Server = 'DC1.society.local',
    [System.Management.Automation.PSCredential]$Credential,
    [switch]$Apply
)

$ErrorActionPreference = 'Stop'
$releves = Join-Path $PSScriptRoot 'releves'
if (-not $VerificationCsv) {
    $last = @(Get-ChildItem -LiteralPath $releves -Directory | Where-Object Name -match '^\d{4}-\d{2}-\d{2}(-\d+)?$' | ForEach-Object Name | Sort-Object) | Select-Object -Last 1
    $VerificationCsv = Join-Path (Join-Path $releves $last) 'Remediation_Verification.csv'
}
if (-not $ExecutionLogCsv) { $ExecutionLogCsv = Join-Path $releves 'Remediation_Execution_Log.csv' }

$rows = @(Import-Csv -LiteralPath $VerificationCsv -Encoding UTF8)
Write-Host "Source : $VerificationCsv"
if ($Person) {
    $late = @($rows | Where-Object { $_.Status -in 'Hors délai', 'En attente' -and $_.Person -in $Person })
    # Un nom mal saisi ne doit pas passer pour « rien à faire ».
    foreach ($name in @($Person | Where-Object { $_ -notin $late.Person })) { Write-Warning "Aucune révocation à appliquer pour : $name" }
    Write-Host "$($late.Count) révocation(s) pour les personnes nommées."
}
else {
    $late = @($rows | Where-Object { $_.Status -eq 'Hors délai' })
    Write-Host "$($late.Count) révocation(s) hors délai."
}
if (-not $late.Count) { return }

if (-not (Get-Command Get-ADGroup -ErrorAction SilentlyContinue)) { Import-Module ActiveDirectory }
if (-not $Credential) { $Credential = Get-Credential -Message "Compte autorisé à modifier les groupes sur $Server" }
if (-not $Credential) { throw 'Aucun identifiant fourni : rien n''est fait.' }
$ad = @{ Server = $Server; Credential = $Credential }

# Journal cumulé : il repart de celui de la campagne, pour que la vérification suivante voie tout.
$logSource = if (Test-Path -LiteralPath $ExecutionLogCsv) { $ExecutionLogCsv } else { Join-Path $PSScriptRoot 'Remediation_Execution_Log.csv' }
$log = @()
if (Test-Path -LiteralPath $logSource) { $log = @(Import-Csv -LiteralPath $logSource -Encoding UTF8) }
$ticket = [int](@($log | ForEach-Object { if ($_.Ticket -match '-(\d+)$') { [int]$Matches[1] } }) | Measure-Object -Maximum).Maximum
$csvEncoding = if ($PSVersionTable.PSVersion.Major -ge 6) { 'utf8BOM' } else { 'UTF8' }

function Find-Member($Members, [string]$Person) {
    # La personne est écrite « Prénom Nom », login, ou « Prénom Nom (login) » : le login prime.
    $login = if ($Person -match '\(([^)]+)\)\s*$') { $Matches[1].Trim() } else { $null }
    if ($login) { return @($Members | Where-Object { $_.SamAccountName -eq $login }) }
    $found = @($Members | Where-Object { $_.SamAccountName -eq $Person })
    if ($found.Count) { return $found }
    @($Members | Where-Object { $_.Name -eq $Person })
}

$counts = @{ retire = 0; prevu = 0; ignore = 0; echec = 0 }
foreach ($line in $late) {
    $what = "$($line.Person) / $($line.Role)"
    try {
        if ($line.AccessPath -ne 'Direct') {
            Write-Host "  IGNORÉ  $what : accès $($line.AccessPath), à retirer du groupe imbriqué" -ForegroundColor Yellow
            $counts.ignore++; continue
        }
        $groups = @(Get-ADGroup -Filter "Name -eq '$($line.Role)'" @ad)
        if ($groups.Count -ne 1) {
            Write-Host "  IGNORÉ  $what : $($groups.Count) groupe(s) nommé(s) $($line.Role)" -ForegroundColor Yellow
            $counts.ignore++; continue
        }
        $member = @(Find-Member @(Get-ADGroupMember -Identity $groups[0].DistinguishedName @ad) $line.Person)
        if ($member.Count -ne 1) {
            Write-Host "  IGNORÉ  $what : $($member.Count) membre(s) direct(s) correspondant(s)" -ForegroundColor Yellow
            $counts.ignore++; continue
        }
        $account = $member[0].SamAccountName
        if (-not $Apply) {
            Write-Host "  PRÉVU   $what : retirer $account du groupe $($groups[0].Name)"
            $counts.prevu++; continue
        }
        Remove-ADGroupMember -Identity $groups[0].DistinguishedName -Members $member[0].DistinguishedName -Confirm:$false @ad
        if (@(Find-Member @(Get-ADGroupMember -Identity $groups[0].DistinguishedName @ad) $line.Person).Count) {
            throw 'toujours membre après le retrait'
        }
        $ticket++
        $entry = [pscustomobject][ordered]@{
            Person = $line.Person; Application = $line.Application; Role = $line.Role
            ExecutedOn = (Get-Date).ToString('yyyy-MM-dd'); ExecutedBy = $Credential.UserName
            Ticket = 'REM-2026-{0:D3}' -f $ticket
        }
        # Écrit après chaque retrait : une interruption ne laisse aucun retrait sans trace.
        $log += $entry
        $log | Export-Csv -LiteralPath $ExecutionLogCsv -NoTypeInformation -Encoding $csvEncoding
        Write-Host "  RETIRÉ  $what : $account ($($entry.Ticket))" -ForegroundColor Green
        $counts.retire++
    }
    catch {
        Write-Host "  ÉCHEC   $what : $($_.Exception.Message)" -ForegroundColor Red
        $counts.echec++
    }
}

if ($Apply) {
    Write-Host "Retirés : $($counts.retire), ignorés : $($counts.ignore), échecs : $($counts.echec). Journal : $ExecutionLogCsv"
}
else {
    Write-Host "SIMULATION : $($counts.prevu) retrait(s) prévu(s), $($counts.ignore) ignoré(s), $($counts.echec) échec(s). Rien n'a été modifié. Relancer avec -Apply."
}
if ($counts.echec) { exit 1 }
