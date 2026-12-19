# Rejoue la chaîne complète sur les données d'exemple et vérifie que les fichiers versionnés du dépôt
# en sont exactement le résultat. Ces fichiers alimentent le dashboard d'IAM-Governance-Roadmap :
# si un script change de comportement, ce test le dit avant que les chiffres publiés ne divergent.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $R = $script:RepoRoot
    $Audit = Join-Path $R 'sample-data\LDAP_Applications_Roles_Audit.csv'
    $Out = Join-Path $TestDrive 'replay'
    New-Item -ItemType Directory $Out -Force | Out-Null
    Push-Location $Out
}

AfterAll { Pop-Location }

Describe 'Chaîne de recertification rejouée sur les données d''exemple' {

    It 'Update-AppCriticality reproduit app-criticality.json' {
        Invoke-Quiet 'Update-AppCriticality.ps1' @{
            AuditCsv = $Audit; CriteriaJson = "$R\app-criteria.json"; SoDRulesJson = "$R\sod-rules.json"; AdminToolsJson = "$R\admin-tools.json" }
        Get-JsonText "$Out\app-criticality.json" | Should -BeExactly (Get-JsonText "$R\app-criticality.json")
    }

    It 'Find-SoDViolations reproduit SoD_Violations.csv (au 2026-11-28)' {
        Invoke-Quiet 'Find-SoDViolations.ps1' @{
            AuditCsv = $Audit; SoDRulesJson = "$R\sod-rules.json"; ExceptionsJson = "$R\sod-exceptions.json"
            AppCriticalityJson = "$R\app-criticality.json"; AsOf = [datetime]'2026-11-28' }
        Assert-SameRows "$Out\SoD_Violations.csv" "$R\SoD_Violations.csv"
    }

    It 'Find-AlibiRoles reproduit Alibi_Roles_Candidates.csv' {
        Invoke-Quiet 'Find-AlibiRoles.ps1' @{ AuditCsv = $Audit }
        Assert-SameRows "$Out\Alibi_Roles_Candidates.csv" "$R\Alibi_Roles_Candidates.csv"
    }

    It 'Find-DormantAccounts reproduit Dormant_Accounts.csv (relevé du 2026-09-24)' {
        Invoke-Quiet 'Find-DormantAccounts.ps1' @{
            AccountsCsv = "$R\sample-data\Accounts_Inventory.csv"; AuditCsv = $Audit
            ReferentialCsv = "$R\sample-data\HR_Referential.csv"; AsOf = [datetime]'2026-09-24' }
        Assert-SameRows "$Out\Dormant_Accounts.csv" "$R\Dormant_Accounts.csv"
    }

    It 'Find-CrossAppAdminOverlap reproduit les règles candidates et leurs preuves' {
        Invoke-Quiet 'Find-CrossAppAdminOverlap.ps1' @{ AuditCsv = $Audit }
        Assert-SameRows "$Out\Candidate_SoD_Rules_Evidence.csv" "$R\Candidate_SoD_Rules_Evidence.csv"
        $expected = @(Get-Content "$R\Candidate_SoD_Rules.json" -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ } | ForEach-Object { $_.RuleName })
        $actual = @(Get-Content "$Out\Candidate_SoD_Rules.json" -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ } | ForEach-Object { $_.RuleName })
        ($actual | Sort-Object) -join "`n" | Should -BeExactly (($expected | Sort-Object) -join "`n")
    }

    Context 'Campagne' {
        BeforeAll {
            # Les décisions de la campagne versionnée sont reprises (-PreviousCampaignCsv) : tout le reste
            # (reviewer, criticité, drapeaux de risque, score, priorité, recommandation) est recalculé.
            Invoke-Quiet 'New-CertificationCampaign.ps1' @{
                AuditCsv = $Audit; AppCriticalityJson = "$R\app-criticality.json"; AppOwnersJson = "$R\app-owners.json"
                SoDViolationsCsv = "$R\SoD_Violations.csv"; DormantAccountsCsv = "$R\Dormant_Accounts.csv"
                PreviousCampaignCsv = "$R\CertificationCampaign.csv"; OutputCsv = 'CertificationCampaign.csv' }
            $campaign = @(Import-Csv "$Out\CertificationCampaign.csv" -Encoding UTF8)
        }

        It 'New-CertificationCampaign reproduit CertificationCampaign.csv' {
            Assert-SameRows "$Out\CertificationCampaign.csv" "$R\CertificationCampaign.csv"
        }

        It 'trie par reviewer, puis par score décroissant' {
            for ($i = 1; $i -lt $campaign.Count; $i++) {
                $a = $campaign[$i - 1]; $b = $campaign[$i]
                if ($a.Reviewer -eq $b.Reviewer) {
                    [int]$a.RiskScore | Should -BeGreaterOrEqual ([int]$b.RiskScore) -Because "$($a.Person) / $($a.Role) avant $($b.Person) / $($b.Role)"
                }
            }
            # Les lignes d'un même reviewer forment un seul bloc : autant de blocs que de reviewers.
            $blocks = 1
            for ($i = 1; $i -lt $campaign.Count; $i++) { if ($campaign[$i].Reviewer -ne $campaign[$i - 1].Reviewer) { $blocks++ } }
            $blocks | Should -Be @($campaign.Reviewer | Sort-Object -Unique).Count
        }

        It 'n''attribue aucune ligne à son propre titulaire' {
            $self = @($campaign | Where-Object { $_.Person -eq $_.Reviewer -or $_.Person -like "$($_.Reviewer) (*" })
            $self.Count | Should -Be 0
        }
    }

    Context 'Clôture de la campagne' {
        BeforeAll {
            Invoke-Quiet 'Complete-CertificationCampaign.ps1' @{
                CampaignCsv = "$R\CertificationCampaign.csv"; AppOwnersJson = "$R\app-owners.json"
                SoDViolationsCsv = "$R\SoD_Violations.csv"; ClosedOn = [datetime]'2026-11-28'; ReviewDeadline = [datetime]'2026-11-28' }
        }

        It 'reproduit <_>' -ForEach 'Remediation_Actions.csv', 'Untreated_Actions.csv' {
            Assert-SameRows "$Out\$_" "$R\$_"
        }

        It 'ne relève aucun défaut de qualité, comme le fichier versionné' {
            @(Import-Csv "$Out\Review_Quality.csv").Count | Should -Be @(Import-Csv "$R\Review_Quality.csv").Count
        }

        It 'produit la même preuve d''audit (comptes, reviewers, empreintes des fichiers)' {
            $e = Get-Content "$Out\Campaign_Evidence.json" -Raw -Encoding UTF8 | ConvertFrom-Json
            $v = Get-Content "$R\Campaign_Evidence.json" -Raw -Encoding UTF8 | ConvertFrom-Json
            # Valeurs comparées comme des nombres : PowerShell 7 écrit 0.0 là où 5.1 écrit 0.
            $flat = { param($o) @($o | ForEach-Object { $x = $_; ($x.PSObject.Properties | ForEach-Object {
                $val = $_.Value; if ($val -is [ValueType] -and $val -isnot [bool]) { $val = [double]$val }; "$($_.Name)=$val" }) -join '|' } | Sort-Object) -join "`n" }
            & $flat $e.counts | Should -BeExactly (& $flat $v.counts)
            & $flat $e.reviewers | Should -BeExactly (& $flat $v.reviewers)
            & $flat $e.policy | Should -BeExactly (& $flat $v.policy)
            # Empreinte de la campagne revue : la preuve désigne bien le fichier versionné.
            ($e.files | Where-Object role -eq 'campagne revue').sha256 | Should -BeExactly ($v.files | Where-Object role -eq 'campagne revue').sha256
        }
    }
}

Describe 'Revue des identités non humaines rejouée sur le relevé du 2026-11-29' -Skip:(-not ((Test-Path (Join-Path $PSScriptRoot '..\..\IAM-JIT-PAM\Vault_Inventory.csv')) -and (Test-Path (Join-Path $PSScriptRoot '..\..\Okta-SSO-Debug-Lab\identites-non-humaines\Okta_NHI_Inventory.csv')))) {
    It 'Get-NonHumanIdentityReview reproduit nhi/NHI_Review.csv' {
        $out = Join-Path $TestDrive 'NHI_Review.csv'
        Invoke-Quiet 'Get-NonHumanIdentityReview.ps1' @{ AsOf = [datetime]'2026-11-29'; OutputCsv = $out }
        Assert-SameRows $out (Join-Path $script:RepoRoot 'nhi\NHI_Review.csv')
    }
}

Describe 'Campagne 2 rejouée avec ses propres règles (campagne-2/regles)' {
    BeforeAll {
        $R = $script:RepoRoot; $G = "$R\campagne-2\regles"
        $Audit2 = Join-Path $R 'sample-data\apres-remediation\Audit_ResolveNested.csv'
        $Out2 = Join-Path $TestDrive 'campagne2'; New-Item -ItemType Directory $Out2 -Force | Out-Null
        Push-Location $Out2
        Invoke-Quiet 'Find-SoDViolations.ps1' @{
            AuditCsv = $Audit2; SoDRulesJson = "$G\sod-rules.json"; ExceptionsJson = "$G\sod-exceptions.json"
            AppCriticalityJson = "$G\app-criticality.json"; AsOf = [datetime]'2026-11-28' }
        Invoke-Quiet 'New-CertificationCampaign.ps1' @{
            AuditCsv = $Audit2; AppCriticalityJson = "$G\app-criticality.json"; AppOwnersJson = "$G\app-owners.json"
            SoDViolationsCsv = "$Out2\SoD_Violations.csv"; DormantAccountsCsv = "$R\Dormant_Accounts.csv"
            PreviousCampaignCsv = "$R\campagne-2\CertificationCampaign.csv"; OutputCsv = "$Out2\CertificationCampaign.csv" }
        Pop-Location
    }
    It 'reproduit campagne-2/SoD_Violations.csv' { Assert-SameRows "$Out2\SoD_Violations.csv" "$R\campagne-2\SoD_Violations.csv" }
    It 'reproduit campagne-2/CertificationCampaign.csv, décisions comprises' { Assert-SameRows "$Out2\CertificationCampaign.csv" "$R\campagne-2\CertificationCampaign.csv" }
    It 'garde dans son dossier les règles validées le 2026-12-19' {
        @(Import-Csv "$R\campagne-2\SoD_Violations.csv" -Encoding UTF8 | Where-Object Status -ne 'Validée').Count | Should -Be 2
    }
}