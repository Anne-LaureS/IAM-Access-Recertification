# Vérifie, une à une, les règles documentées dans le README, sur un petit annuaire expérimental construit
# pour l'occasion : chaque cas attendu y figure exactement une fois.
#
#   Paie      (impact financier)          Paie-Initiateur : Alice, Bruno ; Paie-Validateur : Alice, Chloé
#   Annuaire  (critères non déclarés)     Annuaire-Admin : Chloé
#   Dossiers  (données sensibles)         Dossiers-Lecture : Alice
#   Cantine   (aucun critère)             Cantine-Lecture : Bruno
#
#   Règles SoD : Initiateur + Validateur (Critique, Alice, dérogation demandée : non recevable) ;
#   Annuaire-Admin + Validateur (Élevé, Chloé, dérogation active) ; Cantine + Initiateur (Modéré sur
#   une application Très élevé, Bruno) ; Dossiers + Validateur (« À valider », Alice).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $D = Join-Path $TestDrive 'fixture'
    New-Item -ItemType Directory $D -Force | Out-Null
    Push-Location $D

    Write-Utf8 "$D\audit.csv" @'
"Application","AppDescription","Role","RoleDescription","MemberCount","Members"
"Paie","Virements","Paie-Initiateur","","2","Alice Martin;Bruno Petit"
"Paie","Virements","Paie-Validateur","","2","Alice Martin;Chloe Roy"
"Annuaire","Annuaire","Annuaire-Admin","","1","Chloe Roy"
"Dossiers","Dossiers RH","Dossiers-Lecture","","1","Alice Martin"
"Cantine","Réservations","Cantine-Lecture","","1","Bruno Petit"
"Cantine","Réservations","Cantine-Vide","","0",""
'@

    Write-Utf8 "$D\criteria.json" @'
{
  "Levels": { "Très élevé": "", "Élevé": "", "Non sensible": "" },
  "Applications": [
    { "Application": "Paie", "FinancialImpact": true, "Regulatory": "", "SensitiveData": false, "Note": "" },
    { "Application": "Dossiers", "FinancialImpact": false, "Regulatory": "", "SensitiveData": true, "Note": "" },
    { "Application": "Cantine", "FinancialImpact": false, "Regulatory": "", "SensitiveData": false, "Note": "" }
  ]
}
'@

    Write-Utf8 "$D\sod-rules.json" @'
[
  { "RuleName": "Paie : Initiateur + Validateur", "Access1": "Paie:Paie-Initiateur", "Access2": "Paie:Paie-Validateur", "Archetype": "A6", "Level": "Critique", "Status": "Validée" },
  { "RuleName": "Admin annuaire + Validateur paie", "Access1": "Annuaire:Annuaire-Admin", "Access2": "Paie:Paie-Validateur", "Archetype": "N2", "Level": "Élevé", "Status": "Validée" },
  { "RuleName": "Cantine + Initiateur paie", "Access1": "Cantine:Cantine-Lecture", "Access2": "Paie:Paie-Initiateur", "Archetype": "N3", "Level": "Modéré", "Status": "Validée" },
  { "RuleName": "Dossiers + Validateur paie", "Access1": "Dossiers:Dossiers-Lecture", "Access2": "Paie:Paie-Validateur", "Archetype": "N3", "Level": "Élevé", "Status": "À valider" }
]
'@

    Write-Utf8 "$D\exceptions.json" @'
[
  { "Person": "Alice Martin", "RuleName": "Paie : Initiateur + Validateur", "StartDate": "2026-11-01", "EndDate": "2027-01-31",
    "CompensatingControl": "x", "ApprovedBy": "x", "Justification": "x" },
  { "Person": "Chloe Roy", "RuleName": "Admin annuaire + Validateur paie", "StartDate": "2026-11-01", "EndDate": "2026-12-20",
    "CompensatingControl": "x", "ApprovedBy": "x", "Justification": "x" }
]
'@

    Write-Utf8 "$D\owners.json" @'
{
  "AccessCommittee": "Comité des accès",
  "Applications": [
    { "Application": "Paie", "Owner": "Alice Martin", "Backup": "Bruno Petit" },
    { "Application": "Annuaire", "Owner": "Bruno Petit", "Backup": "" },
    { "Application": "Cantine", "Owner": "Bruno Petit", "Backup": "" }
  ]
}
'@

    # Outils d'administration des accès : héritage de la criticité de ce qu'ils administrent.
    Write-Utf8 "$D\tools.json" @'
{
  "Tools": [
    { "Tool": "IGA", "GrantsAccess": true, "Administers": ["*"], "SensitiveData": false, "Note": "attribue les rôles" },
    { "Tool": "Portail", "GrantsAccess": true, "Administers": ["Cantine"], "SensitiveData": false, "Note": "demandes d'accès à la cantine" },
    { "Tool": "SSO", "GrantsAccess": true, "Administers": ["IGA"], "SensitiveData": false, "Note": "connexion à l'IGA" },
    { "Tool": "Journal", "GrantsAccess": false, "Administers": [], "SensitiveData": true, "Note": "journaux de sécurité" },
    { "Tool": "Affichage", "GrantsAccess": false, "Administers": [], "SensitiveData": false, "Note": "écran d'accueil" }
  ]
}
'@

    Invoke-Quiet 'Update-AppCriticality.ps1' @{
        AuditCsv = "$D\audit.csv"; CriteriaJson = "$D\criteria.json"; SoDRulesJson = "$D\sod-rules.json"
        AdminToolsJson = "$D\tools.json"; OutputJson = 'criticality.json' }
    $critDoc = Get-Content "$D\criticality.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    $crit = @{}
    $critDoc.Applications | ForEach-Object { $crit[$_.Application] = $_ }
    $tool = @{}
    @($critDoc.AdminTools) | ForEach-Object { $tool[$_.Application] = $_ }

    Invoke-Quiet 'Find-SoDViolations.ps1' @{
        AuditCsv = "$D\audit.csv"; SoDRulesJson = "$D\sod-rules.json"; ExceptionsJson = "$D\exceptions.json"
        AppCriticalityJson = "$D\criticality.json"; AsOf = [datetime]'2026-11-28'; OutputCsv = 'sod.csv' }
    $sod = @(Import-Csv "$D\sod.csv" -Encoding UTF8)
    function Get-Violation($person, $rule) { @($sod | Where-Object { $_.Person -like "$person*" -and $_.RuleName -eq $rule }) }

    Invoke-Quiet 'New-CertificationCampaign.ps1' @{
        AuditCsv = "$D\audit.csv"; AppCriticalityJson = "$D\criticality.json"; AppOwnersJson = "$D\owners.json"
        SoDViolationsCsv = "$D\sod.csv"; OutputCsv = 'campaign.csv' }
    $campaign = @(Import-Csv "$D\campaign.csv" -Encoding UTF8)
    function Get-Line($person, $role) { $campaign | Where-Object { $_.Person -like "$person*" -and $_.Role -eq $role } }
}

AfterAll { Pop-Location }

Describe 'Criticité déduite des critères' {
    It 'Très élevé pour une application à impact financier' { $crit['Paie'].Criticality | Should -Be 'Très élevé' }
    It 'Élevé pour des données sensibles' { $crit['Dossiers'].Criticality | Should -Be 'Élevé' }
    It 'Élevé pour un rôle à privilèges, même sans critère déclaré, et signalé comme non déclaré' {
        $crit['Annuaire'].Criticality | Should -Be 'Élevé'
        $crit['Annuaire'].Criteria | Should -Match 'rôles à privilèges'
        $crit['Annuaire'].Note | Should -Be 'critères métier non déclarés'
    }
    It 'Élevé pour une application présente dans une règle SoD validée' {
        $crit['Cantine'].Criticality | Should -Be 'Élevé'
        $crit['Cantine'].Criteria | Should -Be 'règle SoD validée'
    }
    It 'une règle « À valider » ne rend pas une application critique' {
        $crit['Dossiers'].Criteria | Should -Not -Match 'SoD'
    }
}

Describe 'Criticité des outils d''administration des accès' {
    It 'un outil qui attribue des accès à toutes les applications hérite de la plus haute (Très élevé)' {
        $tool['IGA'].Criticality | Should -Be 'Très élevé'
        $tool['IGA'].Criteria | Should -Match 'Paie'
    }
    It 'un outil limité à une application Élevé est Élevé' { $tool['Portail'].Criticality | Should -Be 'Élevé' }
    It 'un outil qui ouvre l''accès à un autre outil hérite de sa criticité' { $tool['SSO'].Criticality | Should -Be 'Très élevé' }
    It 'un outil en lecture seule est classé sur ses critères déclarés' {
        $tool['Journal'].Criticality | Should -Be 'Élevé'
        $tool['Affichage'].Criticality | Should -Be 'Non sensible'
    }
    It 'les outils sont à part : la campagne et les applications n''en contiennent aucun' {
        $crit.Keys | Should -Not -Contain 'IGA'
        @($campaign | Where-Object Application -in $tool.Keys).Count | Should -Be 0
    }
    It 'refuse des outils qui s''administrent en boucle' {
        Write-Utf8 "$D\loop.json" '{ "Tools": [ { "Tool": "A", "GrantsAccess": true, "Administers": ["B"] }, { "Tool": "B", "GrantsAccess": true, "Administers": ["A"] } ] }'
        { & (Join-Path $script:RepoRoot 'Update-AppCriticality.ps1') -AuditCsv "$D\audit.csv" -CriteriaJson "$D\criteria.json" -SoDRulesJson "$D\sod-rules.json" -AdminToolsJson "$D\loop.json" -OutputJson 'loop-out.json' 6> $null } |
            Should -Throw '*boucle*'
    }
}

Describe 'Violations SoD : détection, dérogations, échéances' {
    It 'détecte exactement les 4 cumuls du jeu de test' { $sod.Count | Should -Be 4 }

    It 'Critique : échéance à 1 jour, dérogation non recevable' {
        $v = @(Get-Violation 'Alice Martin' 'Paie : Initiateur + Validateur')
        $v.Count | Should -Be 1
        $v = $v[0]
        $v.Level | Should -Be 'Critique'
        $v.DueDate | Should -Be '2026-11-29'
        $v.Exception | Should -Be 'Non recevable (règle Critique)'
    }

    It 'Élevé avec dérogation active : échéance à la fin de la dérogation' {
        $v = Get-Violation 'Chloe Roy' 'Admin annuaire + Validateur paie'
        $v.Exception | Should -BeLike 'Active*'
        $v.DueDate | Should -Be '2026-12-20'
    }

    It 'Modéré sur une application Très élevé : échéance à 15 jours' {
        $v = Get-Violation 'Bruno Petit' 'Cantine + Initiateur paie'
        $v.AppCriticality | Should -Be 'Très élevé'
        $v.DueDate | Should -Be '2026-12-13'
    }

    It 'règle « À valider » : remontée sans échéance' {
        $v = Get-Violation 'Alice Martin' 'Dossiers + Validateur paie'
        $v.Status | Should -Be 'À valider'
        $v.DueDate | Should -BeNullOrEmpty
    }

    It 'une violation devient hors délai après son échéance (-AsOf)' {
        Invoke-Quiet 'Find-SoDViolations.ps1' @{
            AuditCsv = "$D\audit.csv"; SoDRulesJson = "$D\sod-rules.json"; ExceptionsJson = "$D\exceptions.json"
            AppCriticalityJson = "$D\criticality.json"; OutputCsv = 'sod.csv'; Cumulate = $true; AsOf = [datetime]'2026-12-01' }
        $later = @(Import-Csv "$D\sod.csv" -Encoding UTF8)
        $v = $later | Where-Object { $_.Person -like 'Alice Martin*' -and $_.RuleName -eq 'Paie : Initiateur + Validateur' }
        $v.DetectedOn | Should -Be '2026-11-28' -Because 'avec -Cumulate, la date de première détection est conservée'
        $v.Overdue | Should -Be 'Oui'
        # Remet le fichier dans l'état attendu par les tests suivants.
        Invoke-Quiet 'Find-SoDViolations.ps1' @{
            AuditCsv = "$D\audit.csv"; SoDRulesJson = "$D\sod-rules.json"; ExceptionsJson = "$D\exceptions.json"
            AppCriticalityJson = "$D\criticality.json"; AsOf = [datetime]'2026-11-28'; OutputCsv = 'sod.csv' }
    }
}

Describe 'Campagne : reviewer, score, priorité' {
    It 'une ligne par titulaire et par rôle (rôles vides ignorés)' { $campaign.Count | Should -Be 7 }

    It 'le propriétaire revoit les accès des autres' {
        $l = Get-Line 'Bruno Petit' 'Paie-Initiateur'
        $l.Reviewer | Should -Be 'Alice Martin'
        $l.ReviewerRole | Should -Be 'Propriétaire'
    }

    It 'le propriétaire titulaire de l''accès passe la main à son suppléant' {
        $l = Get-Line 'Alice Martin' 'Paie-Validateur'
        $l.Reviewer | Should -Be 'Bruno Petit'
        $l.ReviewerRole | Should -Be 'Suppléant (auto-revue évitée)'
    }

    It 'sans suppléant disponible, la ligne va au comité des accès' {
        $l = Get-Line 'Bruno Petit' 'Cantine-Lecture'
        $l.Reviewer | Should -Be 'Comité des accès'
        $l.ReviewerRole | Should -Be 'Comité (auto-revue évitée)'
    }

    It 'une application sans propriétaire déclaré va au comité' {
        (Get-Line 'Alice Martin' 'Dossiers-Lecture').ReviewerRole | Should -Be 'Comité (propriétaire non déclaré)'
    }

    It 'score : criticité 3 + SoD Critique sans dérogation 5 = 8, priorité Haute, révocation recommandée' {
        $l = Get-Line 'Alice Martin' 'Paie-Validateur'
        [int]$l.RiskScore | Should -Be 8
        $l.Priority | Should -Be 'Haute'
        $l.Recommendation | Should -Match "Révoquer l'un des deux rôles"
    }

    It 'score : Élevé 2 + SoD sous dérogation active 1 + rôle à privilèges 2 = 5, priorité Moyenne' {
        $l = Get-Line 'Chloe Roy' 'Annuaire-Admin'
        [int]$l.RiskScore | Should -Be 5
        $l.Priority | Should -Be 'Moyenne'
        $l.Recommendation | Should -Match 'Maintenir sous dérogation'
        $l.RiskFlags | Should -Match 'Rôle à privilèges'
    }

    It 'fréquence de revue : semestrielle pour Très élevé et Élevé' {
        ($campaign | Where-Object AppCriticality -in 'Très élevé', 'Élevé').ReviewFrequency | Sort-Object -Unique | Should -Be 'Semestrielle'
    }
}

Describe 'Clôture : échéances des révocations et lignes non traitées' {
    BeforeAll {
        $filled = foreach ($l in $campaign) {
            $c = $l.PSObject.Copy()
            switch -Wildcard ("$($l.Person)|$($l.Role)") {
                'Alice Martin*|Paie-Validateur' { $c.Decision = 'Revoke' }
                'Chloe Roy*|Annuaire-Admin'     { $c.Decision = 'Revoke' }
                'Alice Martin*|Dossiers-Lecture' { $c.Decision = 'Revoke' }
                'Bruno Petit*|Cantine-Lecture'  { $c.Decision = '' }
                default                         { $c.Decision = 'Approve' }
            }
            if ($c.Decision) { $c.DecidedOn = '2026-11-20' }
            $c
        }
        $filled | Export-Csv "$D\filled.csv" -NoTypeInformation -Encoding UTF8
        Invoke-Quiet 'Complete-CertificationCampaign.ps1' @{
            CampaignCsv = "$D\filled.csv"; AppOwnersJson = "$D\owners.json"; SoDViolationsCsv = "$D\sod.csv"
            ClosedOn = [datetime]'2026-11-28'; ReviewDeadline = [datetime]'2026-11-28'
            OutputCsv = 'remediation.csv'; QualityCsv = 'quality.csv'; UntreatedCsv = 'untreated.csv'; EvidenceJson = 'evidence.json' }
        $rem = @(Import-Csv "$D\remediation.csv" -Encoding UTF8)
        function Get-Rem($person, $role) { $rem | Where-Object { $_.Person -like "$person*" -and $_.Role -eq $role } }
    }

    It 'une révocation par décision Revoke' { $rem.Count | Should -Be 3 }
    It 'application Très élevé : 15 jours' { (Get-Rem 'Alice Martin' 'Paie-Validateur').DueDate | Should -Be '2026-12-13' }
    It 'rôle à privilèges : 15 jours' { (Get-Rem 'Chloe Roy' 'Annuaire-Admin').DueDate | Should -Be '2026-12-13' }
    It 'autres : 30 jours' { (Get-Rem 'Alice Martin' 'Dossiers-Lecture').DueDate | Should -Be '2026-12-28' }

    It 'la ligne laissée sans décision est remontée' {
        $u = @(Import-Csv "$D\untreated.csv" -Encoding UTF8)
        $u.Count | Should -Be 1
        $u[0].Role | Should -Be 'Cantine-Lecture'
    }

    It 'la preuve d''audit compte les décisions et porte l''empreinte de la campagne revue' {
        $e = Get-Content "$D\evidence.json" -Raw -Encoding UTF8 | ConvertFrom-Json
        $e.counts.approved | Should -Be 3
        $e.counts.revoked | Should -Be 3
        $e.counts.untreated | Should -Be 1
        ($e.files | Where-Object role -eq 'campagne revue').sha256 | Should -Be (Get-FileHash "$D\filled.csv" -Algorithm SHA256).Hash.ToLower()
    }
}
