<#
.SYNOPSIS
    Prépare les relances d'une campagne de recertification : un dossier par reviewer avec ses
    lignes à traiter (les plus risquées d'abord) et le message à lui envoyer, selon le temps qui
    reste avant l'échéance.

.DESCRIPTION
    Le message est écrit dans un fichier. Avec -Send, il est aussi envoyé par SMTP au reviewer
    (copie aux destinataires de l'escalade), avec ses lignes en pièce jointe. Les adresses viennent
    d'app-owners.json (OwnerEmail, BackupEmail, AccessCommitteeEmail), régénéré depuis la CMDB par
    Sync-FromCmdb.ps1. Un reviewer sans adresse connue n'est pas relancé par courrier : il est
    signalé.

    Niveau de relance, selon les jours restants avant -Deadline à la date -AsOf :
      Lancement        plus de 7 jours : ouverture de la campagne ;
      Rappel           7 jours ou moins ;
      Dernier rappel   2 jours ou moins ;
      Escalade         échéance dépassée : le message part aussi au suppléant ou au comité des
                       accès (app-owners.json), et rappelle la règle de clôture (révocation par
                       défaut pour les lignes sensibles).
    Un reviewer qui a tout décidé ne reçoit rien.

    Produit, dans -OutputFolder :
      Reminders.csv                 une ligne par reviewer : lignes restantes, dont priorité Haute,
                                    niveau, destinataires, fichiers ;
      <reviewer>.csv                ses lignes non décidées, triées par score de risque ;
      <reviewer>.txt                le message.

.PARAMETER CampaignCsv
    Campagne en cours (New-CertificationCampaign.ps1, avec Reviewer et, si possible, Priority).

.PARAMETER Deadline
    Échéance des décisions.

.PARAMETER AsOf
    Date de la relance (aujourd'hui par défaut).

.PARAMETER AppOwnersJson
    (Facultatif) Propriétaires et suppléants : destinataires de l'escalade.

.PARAMETER OutputFolder
    Dossier des relances (relances par défaut).

.PARAMETER Send
    Envoie les messages par SMTP (sinon, fichiers seulement).

.PARAMETER SmtpServer
    Serveur SMTP (localhost par défaut : la boîte de test MailHog de cmdb-lab).

.PARAMETER SmtpPort
    Port SMTP (1025 par défaut, MailHog).

.PARAMETER From
    Expéditeur (iam-recertification@society.local par défaut).

.EXAMPLE
    .\New-ReviewReminders.ps1 -CampaignCsv .\campagne-2\CertificationCampaign.csv -Deadline 2026-12-28 -OutputFolder .\campagne-2\relances

.EXAMPLE
    # Envoi réel vers la boîte de test (cmdb-lab/docker-compose.yml)
    .\New-ReviewReminders.ps1 -CampaignCsv .\campagne-2\CertificationCampaign.csv -Deadline 2026-12-28 -AppOwnersJson .\app-owners.json -Send
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$CampaignCsv,

    [Parameter(Mandatory)]
    [datetime]$Deadline,

    [datetime]$AsOf = (Get-Date),

    [string]$AppOwnersJson,

    [string]$OutputFolder = "relances",

    [switch]$Send,

    [string]$SmtpServer = 'localhost',

    [int]$SmtpPort = 1025,

    [string]$From = 'iam-recertification@society.local'
)

foreach ($f in @($CampaignCsv, $AppOwnersJson)) {
    if ($f -and -not (Test-Path $f)) { Write-Host "Fichier introuvable : $f" -ForegroundColor Red; exit 1 }
}
$csvEncoding = if ($PSVersionTable.PSVersion.Major -ge 6) { 'utf8BOM' } else { 'UTF8' }
function Get-PersonKeys {
    param([string]$Person)
    $p = "$Person".Trim()
    $keys = @($p)
    if ($p -match '^(.*?)\s*\(([^)]+)\)\s*$') { $keys += $Matches[1].Trim(); $keys += $Matches[2].Trim() }
    $keys | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() }
}
function Test-SamePerson { param([string]$A, [string]$B)
    [bool](@(Get-PersonKeys $A) | Where-Object { $_ -in @(Get-PersonKeys $B) })
}

$owners = @{}; $committee = 'Comité des accès'
if ($AppOwnersJson) {
    $o = Get-Content $AppOwnersJson -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($o.AccessCommittee) { $committee = $o.AccessCommittee }
    foreach ($a in $o.Applications) { $owners[$a.Application] = $a }
}
# Annuaire des adresses : propriétaires, suppléants et comité (app-owners.json, issu de la CMDB).
$emailOf = @{}
if ($AppOwnersJson) {
    if ($o.AccessCommitteeEmail) { $emailOf[$committee] = $o.AccessCommitteeEmail }
    foreach ($a in $o.Applications) {
        if ($a.OwnerEmail)  { $emailOf[$a.Owner]  = $a.OwnerEmail }
        if ($a.BackupEmail) { $emailOf[$a.Backup] = $a.BackupEmail }
    }
}
if ($Send -and -not $emailOf.Count) {
    Write-Host "-Send demande des adresses : -AppOwnersJson avec OwnerEmail / BackupEmail (Sync-FromCmdb.ps1)." -ForegroundColor Red
    exit 1
}
$smtp = $null
if ($Send) { $smtp = New-Object System.Net.Mail.SmtpClient($SmtpServer, $SmtpPort) }

$daysLeft = ($Deadline.Date - $AsOf.Date).Days
$level = if ($daysLeft -lt 0) { 'Escalade' } elseif ($daysLeft -le 2) { 'Dernier rappel' } elseif ($daysLeft -le 7) { 'Rappel' } else { 'Lancement' }
New-Item -ItemType Directory -Force $OutputFolder | Out-Null
$outDir = (Resolve-Path $OutputFolder).Path
$deadlineText = $Deadline.ToString('dd/MM/yyyy')

$rows = @(Import-Csv $CampaignCsv)
$pending = @($rows | Where-Object { -not "$($_.Decision)".Trim() -and $_.Reviewer })

$summary = foreach ($g in ($pending | Group-Object Reviewer | Sort-Object Name)) {
    $reviewer = $g.Name
    $lines = @($g.Group | Sort-Object @{ Expression = { [int]("0$($_.RiskScore)") }; Descending = $true }, Application, Person)
    $high = @($lines | Where-Object Priority -eq 'Haute').Count
    $total = @($rows | Where-Object Reviewer -eq $reviewer).Count
    $file = ($reviewer -replace '[^\p{L}\p{Nd}\-]+', '_').Trim('_')

    # Escalade : suppléant de chaque application concernée (s'il n'est pas le reviewer), sinon comité.
    $cc = @()
    if ($level -eq 'Escalade') {
        $cc = @($lines | ForEach-Object {
            $own = $owners[$_.Application]
            # Jamais vers le titulaire de l'accès : le suppléant concerné passe la main au comité.
            if ($own -and $own.Backup -and $own.Backup -ne $reviewer -and -not (Test-SamePerson $own.Backup $_.Person)) { $own.Backup } else { $committee }
        } | Sort-Object -Unique)
    }

    $lines | Select-Object Person, Application, Role, AppCriticality, Priority, RiskFlags, Recommendation, Decision, DecidedOn, Comment |
        Export-Csv (Join-Path $outDir "$file.csv") -NoTypeInformation -Encoding $csvEncoding

    $intro = switch ($level) {
        'Lancement'      { "La campagne de recertification des accès est ouverte. Merci de décider chacune des lignes ci-jointes avant le $deadlineText." }
        'Rappel'         { "Rappel : il reste $daysLeft jour(s) avant l'échéance du $deadlineText." }
        'Dernier rappel' { "Dernier rappel : l'échéance est le $deadlineText ($daysLeft jour(s))." }
        'Escalade'       { "L'échéance du $deadlineText est dépassée de $(-$daysLeft) jour(s). Cette relance est aussi adressée à : $($cc -join ', ')." }
    }
    $closure = if ($level -eq 'Escalade') { "À la clôture, une ligne non décidée sur une application Très élevé, un rôle à privilèges ou de priorité Haute sera révoquée par défaut ; les autres seront décidées par le suppléant ou le comité." }
               else { "Sans décision à l'échéance, les lignes sensibles (application Très élevé, rôle à privilèges, priorité Haute) seront révoquées par défaut." }
    $top = @($lines | Where-Object Priority -eq 'Haute' | Select-Object -First 5 | ForEach-Object {
        "  - $($_.Person) / $($_.Role) : $($_.Recommendation)" })
    $msg = @(
        "À : $reviewer"
        if ($cc) { "Copie : $($cc -join ', ')" }
        "Objet : [$level] Recertification des accès : $($lines.Count) ligne(s) à décider avant le $deadlineText"
        ""
        "Bonjour,"
        ""
        $intro
        ""
        "Lignes à décider : $($lines.Count) sur $total, dont $high de priorité Haute (à traiter en premier)."
        if ($top) { "Priorité Haute :"; $top; "" }
        "Pour chaque ligne : Decision = Approve ou Revoke, DecidedOn = date de la décision, Comment si l'accès est maintenu malgré une recommandation de révocation."
        "Vous ne pouvez pas décider de vos propres accès : ils ont été confiés à un autre reviewer."
        $closure
        ""
        "Fichier : $file.csv"
    ) -join "`r`n"
    [IO.File]::WriteAllText((Join-Path $outDir "$file.txt"), $msg, (New-Object Text.UTF8Encoding $true))

    # --- Envoi ---
    $to = $emailOf[$reviewer]
    $ccMail = @($cc | ForEach-Object { $emailOf[$_] } | Where-Object { $_ } | Sort-Object -Unique)
    $sent = if (-not $Send) { 'Non demandé' } elseif (-not $to) { 'Adresse inconnue' } else {
        $mail = New-Object System.Net.Mail.MailMessage
        try {
            $mail.From = $From
            $mail.To.Add($to)
            foreach ($c in $ccMail) { $mail.CC.Add($c) }
            $mail.Subject = "[$level] Recertification des accès : $($lines.Count) ligne(s) à décider avant le $deadlineText"
            $mail.SubjectEncoding = [Text.Encoding]::UTF8
            $mail.Body = (($msg -split "`r`n") | Select-Object -Skip $(if ($cc) { 4 } else { 3 })) -join "`r`n"
            $mail.BodyEncoding = [Text.Encoding]::UTF8
            $mail.Attachments.Add((New-Object System.Net.Mail.Attachment((Join-Path $outDir "$file.csv"))))
            $smtp.Send($mail)
            'Envoyé'
        } catch { "Erreur : $($_.Exception.InnerException.Message) $($_.Exception.Message)" }
        finally { $mail.Dispose() }
    }

    [PSCustomObject][ordered]@{
        Reviewer     = $reviewer
        Level        = $level
        Pending      = $lines.Count
        Total        = $total
        HighPriority = $high
        Cc           = $cc -join '; '
        Email        = $to
        CcEmail      = $ccMail -join '; '
        Sent         = $sent
        LinesFile    = "$file.csv"
        MessageFile  = "$file.txt"
    }
}
if ($smtp) { $smtp.Dispose() }
$summary = @($summary)
$summary | Sort-Object @{ Expression = 'HighPriority'; Descending = $true }, @{ Expression = 'Pending'; Descending = $true } |
    Export-Csv (Join-Path $outDir 'Reminders.csv') -NoTypeInformation -Encoding $csvEncoding

$done = @($rows | Where-Object Reviewer | Select-Object -ExpandProperty Reviewer -Unique).Count - $summary.Count
Write-Host "=== Relances au $($AsOf.ToString('dd/MM/yyyy')) ($level, échéance le $deadlineText, $daysLeft jour(s)) -> $OutputFolder ===" -ForegroundColor Green
Write-Host ("  {0} reviewer(s) à relancer, {1} ligne(s) en attente dont {2} de priorité Haute ; {3} reviewer(s) à jour" -f $summary.Count, $pending.Count, @($pending | Where-Object Priority -eq 'Haute').Count, $done)
if ($Send) {
    $summary | Group-Object { ($_.Sent -split ' :')[0] } | ForEach-Object {
        Write-Host ("  Courrier {0} : {1}" -f $_.Name.ToLower(), $_.Count) -ForegroundColor $(if ($_.Name -eq 'Envoyé') { 'Green' } else { 'Red' }) }
}
$summary | Sort-Object HighPriority, Pending -Descending | Select-Object -First 5 |
    ForEach-Object { Write-Host ("  {0,-20} {1,3} ligne(s), {2} Haute" -f $_.Reviewer, $_.Pending, $_.HighPriority) }
