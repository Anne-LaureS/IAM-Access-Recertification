# Nouvelle campagne avec ses propres règles, et série de mesures en ajout seulement.
# Sous Windows PowerShell 5.1 et sous PowerShell 7.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:R = $script:RepoRoot
    $script:Audit = Join-Path $script:R 'campagne-2\..\releves\2026-12-19-2\Audit_ResolveNested.csv'
    $script:Make = {
        param([string]$Name, [int]$Numero = 3)
        $root = Join-Path $TestDrive $Name; New-Item -ItemType Directory $root | Out-Null
        & (Join-Path $script:R 'New-Campaign.ps1') -Numero $Numero -AsOf '2027-01-11' -AuditCsv $script:Audit -OutputRoot $root *> $null
        $root
    }
}

Describe 'New-Campaign.ps1' {
    It 'crée campagne-N avec sa feuille, ses cumuls SoD et une copie des règles' {
        $root = & $script:Make 'a'
        $d = Join-Path $root 'campagne-3'
        foreach ($f in 'CertificationCampaign.csv', 'SoD_Violations.csv', 'regles\sod-rules.json', 'regles\sod-exceptions.json', 'regles\app-criteria.json',
            'regles\app-owners.json', 'regles\admin-tools.json', 'regles\app-criticality.json', 'regles\LISEZ-MOI.md') { Test-Path (Join-Path $d $f) | Should -BeTrue -Because $f }
        @(Import-Csv (Join-Path $d 'CertificationCampaign.csv') -Encoding UTF8).Count | Should -BeGreaterThan 0
    }

    It 'copie les règles telles quelles et note leur empreinte' {
        $root = & $script:Make 'b'
        $d = Join-Path $root 'campagne-3'
        (Get-FileHash (Join-Path $d 'regles\sod-rules.json')).Hash | Should -Be (Get-FileHash (Join-Path $script:R 'sod-rules.json')).Hash
        $md = Get-Content (Join-Path $d 'regles\LISEZ-MOI.md') -Raw -Encoding UTF8
        $md | Should -Match 'campagne 3'
        $md | Should -Match (Get-FileHash (Join-Path $d 'regles\sod-rules.json')).Hash.ToLowerInvariant()
    }

    It 'lit les règles du dossier indiqué, copiées dans la campagne : une règle non validée n''apparaît pas comme validée' {
        $rules = Join-Path $TestDrive 'rules'; New-Item -ItemType Directory $rules | Out-Null
        foreach ($f in 'sod-rules.json', 'sod-exceptions.json', 'app-criteria.json', 'app-owners.json', 'admin-tools.json') { Copy-Item (Join-Path $script:R $f) $rules }
        $r = Get-Content (Join-Path $rules 'sod-rules.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $r | ForEach-Object { $_.Status = 'À valider' }
        [IO.File]::WriteAllText((Join-Path $rules 'sod-rules.json'), ($r | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
        $root = Join-Path $TestDrive 'c'; New-Item -ItemType Directory $root | Out-Null
        & (Join-Path $script:R 'New-Campaign.ps1') -Numero 3 -AsOf '2027-01-11' -AuditCsv $script:Audit -RulesFolder $rules -OutputRoot $root *> $null
        $d = Join-Path $root 'campagne-3'
        (Get-FileHash (Join-Path $d 'regles\sod-rules.json')).Hash | Should -Be (Get-FileHash (Join-Path $rules 'sod-rules.json')).Hash
        @(Import-Csv (Join-Path $d 'SoD_Violations.csv') -Encoding UTF8 | Where-Object Status -eq 'Validée').Count | Should -Be 0
    }

    It 'refuse d''écraser une campagne existante et ne touche à rien' {
        $root = & $script:Make 'd'
        $d = Join-Path $root 'campagne-3'
        $h = (Get-FileHash (Join-Path $d 'CertificationCampaign.csv')).Hash
        { & (Join-Path $script:R 'New-Campaign.ps1') -Numero 3 -AsOf '2027-01-11' -AuditCsv $script:Audit -OutputRoot $root } | Should -Throw '*existe déjà*'
        (Get-FileHash (Join-Path $d 'CertificationCampaign.csv')).Hash | Should -Be $h
    }

    It 'ne laisse pas de campagne à moitié créée quand une étape échoue' {
        $root = Join-Path $TestDrive 'e'; New-Item -ItemType Directory $root | Out-Null
        { & (Join-Path $script:R 'New-Campaign.ps1') -Numero 4 -AsOf '2027-01-11' -AuditCsv (Join-Path $TestDrive 'absent.csv') -OutputRoot $root } | Should -Throw
        Test-Path (Join-Path $root 'campagne-4') | Should -BeFalse
    }
}

Describe 'Add-CampaignMetrics.ps1' {
    BeforeAll {
        $script:Add = { param($Folder, $Csv, $Name, $Annotation = '') & (Join-Path $script:R 'Add-CampaignMetrics.ps1') -CampaignFolder $Folder -Name $Name -AsOf '2027-01-11' -Annotation $Annotation -MetricsCsv $Csv *> $null }
    }

    It 'écrit une ligne par campagne, avec ses décomptes, et ajoute sans rien changer aux lignes précédentes' {
        $root = & $script:Make 'm'
        $csv = Join-Path $TestDrive 'm.csv'
        & $script:Add (Join-Path $root 'campagne-3') $csv 'campagne-3' 'nouvelle application'
        $first = Get-Content $csv -Raw -Encoding UTF8
        $lines = @(Import-Csv (Join-Path $root 'campagne-3\CertificationCampaign.csv') -Encoding UTF8)
        $m = @(Import-Csv $csv -Encoding UTF8)
        $m.Count | Should -Be 1
        [int]$m[0].Lines | Should -Be $lines.Count
        [int]$m[0].Untreated | Should -Be $lines.Count
        $m[0].Event | Should -Be 'nouvelle application'
        $m[0].TreatmentRate | Should -Match '^\d+(\.\d+)?$' -Because 'séparateur décimal indépendant de la langue du poste'
        $root2 = & $script:Make 'm2' 4
        & $script:Add (Join-Path $root2 'campagne-4') $csv 'campagne-4'
        @(Import-Csv $csv -Encoding UTF8).Count | Should -Be 2
        (Get-Content $csv -Raw -Encoding UTF8).StartsWith($first) | Should -BeTrue -Because 'les points anciens ne bougent jamais'
    }

    It 'refuse d''ajouter deux fois la même campagne' {
        $root = & $script:Make 'n'
        $csv = Join-Path $TestDrive 'n.csv'
        & $script:Add (Join-Path $root 'campagne-3') $csv 'campagne-3'
        { & (Join-Path $script:R 'Add-CampaignMetrics.ps1') -CampaignFolder (Join-Path $root 'campagne-3') -AsOf '2027-01-11' -MetricsCsv $csv } | Should -Throw '*déjà*'
    }

    It 'la série publiée contient les campagnes 1 et 2 avec l''empreinte de scellement de la campagne 2' {
        $m = @(Import-Csv (Join-Path $script:R 'mesures\Campaign_Metrics.csv') -Encoding UTF8)
        $m.Campaign | Should -Contain 'campagne-1'
        $m.Campaign | Should -Contain 'campagne-2'
        $seal = Get-Content (Join-Path $script:R 'campagne-2\SEAL.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        ($m | Where-Object Campaign -eq 'campagne-2').SealManifestSha256 | Should -Be $seal.manifestSha256
    }
}
