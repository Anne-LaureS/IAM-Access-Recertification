# Revue des identités non humaines (Get-NonHumanIdentityReview.ps1) : chaque règle de nhi-policy.json
# sur un petit jeu expérimental où chaque cas figure une fois, au 2026-11-29.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $Root = $script:RepoRoot
    $D = Join-Path $TestDrive 'nhi'
    New-Item -ItemType Directory $D -Force | Out-Null

    Write-Utf8 "$D\accounts.csv" @'
"SamAccountName","Name","OU","Enabled","WhenCreated","LastLogon","PasswordLastSet","Description","Department","GroupCount"
"svc-ok","Service OK","OU=Services","True","2026-01-01","2026-11-28","2026-10-30","","","1"
"svc-equipe","Service Equipe","OU=Services","True","2026-01-01","2026-11-28","2026-10-30","","","1"
"svc-parti","Service Parti","OU=Services","True","2026-01-01","2026-11-28","2026-10-30","","","1"
"svc-orphelin","Service Orphelin","OU=Services","True","2026-01-01","2026-11-28","2026-10-30","","","1"
"svc-inconnu","Service Inconnu","OU=Services","True","2026-01-01","2026-11-28","2026-10-30","","","1"
"svc-vieux","Service Vieux","OU=Services","True","2026-01-01","2026-11-28","2026-07-01","","","1"
"svc-horscoffre","Service Hors coffre","OU=Services","True","2026-01-01","2026-11-28","2026-10-30","","","1"
"svc-jamais","Service Jamais","OU=Services","True","2026-01-01","","2026-10-30","","","1"
"svc-dormant","Service Dormant","OU=Services","True","2026-01-01","2026-07-01","2026-10-30","","","1"
"svc-paie","Service Paie","OU=Services","True","2026-01-01","2026-11-28","2026-10-30","","","1"
"svc-dc","Service DC","OU=Services","True","2026-01-01","2026-11-28","2026-07-01","","","1"
"test-actif","Test Actif","OU=Tests","True","2026-01-01","2026-11-28","2026-10-30","","","0"
"test-off","Test Désactivé","OU=Tests","False","2026-01-01","","2026-01-01","","","0"
"amartin","Alice Martin","OU=Utilisateurs","True","2026-01-01","2026-11-28","2026-01-01","","Paie","2"
'@
    Write-Utf8 "$D\register.csv" @'
"SamAccountName","Name","Type","Owner","Description","Privileges"
"svc-ok","Service OK","Service","Alice Martin","conforme",""
"svc-equipe","Service Equipe","Service","IT","équipe",""
"svc-parti","Service Parti","Service","Bruno Petit","propriétaire parti",""
"svc-orphelin","Service Orphelin","Service","","sans propriétaire",""
"svc-vieux","Service Vieux","Service","Alice Martin","secret ancien",""
"svc-horscoffre","Service Hors coffre","Service","Alice Martin","hors coffre",""
"svc-jamais","Service Jamais","Service","Alice Martin","jamais utilisé",""
"svc-dormant","Service Dormant","Service","Alice Martin","inutilisé",""
"svc-paie","Service Paie","Service","Alice Martin","accès Très élevé",""
"svc-dc","Service DC","Service","Alice Martin","privilégié","Admins du domaine"
"test-actif","Test Actif","Test","Alice Martin","compte de test",""
"test-off","Test Désactivé","Test","IT","compte de test désactivé",""
"amartin","Alice Martin","Employee","","humain",""
"jeton-ok","jeton-ok","Okta","Alice Martin","jeton conforme",""
"app-ok","app-ok","Okta","Alice Martin","application conforme",""
'@
    $vaulted = 'svc-ok', 'svc-equipe', 'svc-parti', 'svc-orphelin', 'svc-inconnu', 'svc-vieux', 'svc-jamais', 'svc-dormant', 'svc-paie', 'svc-dc'
    Write-Utf8 "$D\vault.csv" ((@('"SecretName","SamAccountName","LastRotated","Checkouts","LastCheckout"') + ($vaulted | ForEach-Object { "`"$_`",`"$_`",`"2026-10-30 10:00:00`",`"0`",`"`"" })) -join "`n")
    Write-Utf8 "$D\okta.csv" @'
"Kind","Name","Id","OwnerAccount","OwnerRole","Created","LastUsed","ExpiresAt","Network","AuthMethod","ActiveKeys","OldestKey","ActiveSecrets","OldestSecret"
"Jeton d'API Okta","jeton-ok","t1","compte Okta u1","READ_ONLY_ADMIN","2026-11-01","2026-11-28","2026-12-28","ZONE","","","","",""
"Jeton d'API Okta","jeton-admin","t2","compte Okta u2","SUPER_ADMIN","2026-11-01","2026-11-28","2026-12-28","ANYWHERE","","","","",""
"Application de service Okta","app-ok","a1","","","2026-06-01","","","","private_key_jwt","1","2026-06-01","0",""
"Application de service Okta","app-secret","a2","","","2026-06-01","","","","client_secret_basic","0","","1","2026-06-01"
"Application de service Okta","app-cles","a3","","","2025-01-01","","","","private_key_jwt","2","2025-06-01","0",""
'@
    Write-Utf8 "$D\audit.csv" @'
"Application","AppDescription","Role","RoleDescription","MemberCount","Members"
"Paie","Virements","Paie-Initiateur","","1","Service Paie (svc-paie)"
"Wiki","Wiki","Wiki-Lecture","","1","Service OK (svc-ok)"
'@
    Write-Utf8 "$D\hr.csv" @'
"SamAccountName","Name","Status","Type","Owner","Department","LeaveDate"
"amartin","Alice Martin","Active","Employee","","Paie",""
"bpetit","Bruno Petit","Left","Employee","","Paie","2026-10-01"
'@
    Write-Utf8 "$D\criticality.json" '{ "Applications": [ { "Application": "Paie", "Criticality": "Très élevé" }, { "Application": "Wiki", "Criticality": "Non sensible" } ] }'
    Write-Utf8 "$D\owners.json" '{ "AccessCommittee": "Comité des accès", "Applications": [] }'

    Invoke-Quiet 'Get-NonHumanIdentityReview.ps1' @{
        AccountsCsv = "$D\accounts.csv"; RegisterCsv = "$D\register.csv"; VaultInventoryCsv = "$D\vault.csv"; OktaInventoryCsv = "$D\okta.csv"
        AuditCsv = "$D\audit.csv"; HrReferentialCsv = "$D\hr.csv"; AppCriticalityJson = "$D\criticality.json"; AppOwnersJson = "$D\owners.json"
        PolicyJson = "$Root\nhi-policy.json"; AsOf = [datetime]'2026-11-29'; OutputCsv = "$D\review.csv" }
    $review = @(Import-Csv "$D\review.csv" -Encoding UTF8)
    function Get-Review($id) { $review | Where-Object Identity -eq $id }
}

Describe 'Périmètre' {
    It 'revoit les comptes de service et de test, et les identités Okta, jamais les humains' {
        $review.Identity | Should -Not -Contain 'amartin'
        $review.Count | Should -Be 18
    }
}

Describe 'Comptes de l''annuaire' {
    It 'conforme : propriétaire présent, sous coffre, secret récent, utilisé' {
        $r = Get-Review 'svc-ok'
        $r.Risk | Should -Be 'Conforme'
        $r.Reviewer | Should -Be 'Alice Martin'
        $r.Recommendation | Should -Be 'Conserver'
    }
    It 'propriétaire « IT » : non nominatif, revu par le comité' {
        $r = Get-Review 'svc-equipe'
        $r.Findings | Should -Be 'Propriétaire non nominatif (« IT »)'
        $r.Reviewer | Should -Be 'Comité des accès'
    }
    It 'propriétaire parti : risque élevé' {
        $r = Get-Review 'svc-parti'
        $r.Findings | Should -Be 'Propriétaire parti (Bruno Petit)'
        $r.Risk | Should -Be 'Élevé'
    }
    It 'sans propriétaire : risque élevé' { (Get-Review 'svc-orphelin').Risk | Should -Be 'Élevé' }
    It 'au nom de compte de service mais absent du registre' {
        (Get-Review 'svc-inconnu').Findings | Should -Match 'Absent du registre des comptes techniques'
        (Get-Review 'svc-inconnu').Findings | Should -Match 'Sans propriétaire'
    }
    It 'secret de plus de 90 jours' { (Get-Review 'svc-vieux').Findings | Should -Be 'Secret de 151 jours (maximum 90)' }
    It 'compte de service hors coffre' { (Get-Review 'svc-horscoffre').Findings | Should -Be 'Secret hors coffre' }
    It 'jamais utilisé, ou inutilisé depuis plus de 90 jours' {
        (Get-Review 'svc-jamais').Findings | Should -Be 'Jamais utilisé'
        (Get-Review 'svc-dormant').Findings | Should -Be 'Inutilisé depuis 151 jours'
        (Get-Review 'svc-jamais').Recommendation | Should -Match '^Désactiver'
    }
    It 'compte de test actif' { (Get-Review 'test-actif').Findings | Should -Match 'Compte de test actif' }
    It 'compte désactivé : classé à part, sans autre contrôle, à supprimer après la quarantaine' {
        $r = Get-Review 'test-off'
        $r.Risk | Should -Be 'Désactivé'
        $r.Findings | Should -Be 'Désactivé : à supprimer après la quarantaine'
    }
    It 'accès à une application Très élevé : sensible, et sans constat reste conforme' {
        $r = Get-Review 'svc-paie'
        $r.Sensitivity | Should -Be 'accès à Paie (Très élevé)'
        $r.Risk | Should -Be 'Conforme'
    }
    It 'privilèges déclarés et un constat : risque élevé' {
        $r = Get-Review 'svc-dc'
        $r.Sensitivity | Should -Be 'privilèges : Admins du domaine'
        $r.Risk | Should -Be 'Élevé'
    }
    It 'une identité moins sensible avec un constat : risque moyen' { (Get-Review 'svc-vieux').Risk | Should -Be 'Moyen' }
}

Describe 'Okta' {
    It 'jeton conforme : rôle minimal, zone réseau, déclaré' { (Get-Review 'jeton-ok').Risk | Should -Be 'Conforme' }
    It 'jeton d''un super administrateur, utilisable de partout, non déclaré : risque élevé' {
        $r = Get-Review 'jeton-admin'
        $r.Findings | Should -Match 'super administrateur'
        $r.Findings | Should -Match 'n''importe quel réseau'
        $r.Risk | Should -Be 'Élevé'
    }
    It 'application de service par clé, déclarée : conforme' { (Get-Review 'app-ok').Risk | Should -Be 'Conforme' }
    It 'application de service par secret client' { (Get-Review 'app-secret').Findings | Should -Match 'Secret client \(client_secret_basic\)' }
    It 'application de service avec deux clés, dont une de plus d''un an' {
        $f = (Get-Review 'app-cles').Findings
        $f | Should -Match '2 clés actives'
        $f | Should -Match 'Clé de 546 jours'
    }
}

Describe 'Feuille de recertification' {
    It 'trie du risque le plus élevé au plus faible, avec les colonnes de décision vides' {
        $order = @{ 'Élevé' = 0; 'Moyen' = 1; 'Conforme' = 2; 'Désactivé' = 3 }
        for ($i = 1; $i -lt $review.Count; $i++) { $order[$review[$i - 1].Risk] | Should -BeLessOrEqual $order[$review[$i].Risk] }
        ($review | Where-Object { $_.Decision -or $_.DecidedOn }).Count | Should -Be 0
    }
}
