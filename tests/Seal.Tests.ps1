# Scellement des campagnes : une campagne close ne change plus, et toute modification se voit.
# Sous Windows PowerShell 5.1 et sous PowerShell 7.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:R = $script:RepoRoot
    $script:New = {
        # Fausse campagne : une campagne décidée, des règles copiées, des relances.
        param([string]$Name)
        $d = Join-Path $TestDrive $Name
        New-Item -ItemType Directory (Join-Path $d 'regles'), (Join-Path $d 'relances') -Force | Out-Null
        Write-Utf8 (Join-Path $d 'CertificationCampaign.csv') ("Person,Application,Role,Decision`r`nAnne,CRM,CRM-Lecture,Approve`r`nBob,CRM,CRM-Admin,Revoke`r`nCathy,ERP,ERP-Lecture,`r`n")
        Write-Utf8 (Join-Path $d 'regles\sod-rules.json') '[{"RuleName":"Règle é","Status":"Validée"}]'
        Write-Utf8 (Join-Path $d 'relances\Anne.txt') "Bonjour`r`nAnne`r`n"
        $d
    }
    $script:Seal = { param($d) & (Join-Path $script:R 'Seal-Campaign.ps1') -CampaignFolder $d -SealedBy 'test' *> $null }
    $script:Check = { param($d) & (Join-Path $script:R 'Test-CampaignSeal.ps1') -CampaignFolder $d 6>$null }
}

Describe 'Scellement d''une campagne' {

    It 'écrit SEAL.json avec les décomptes et une empreinte par fichier' {
        $d = & $script:New 'a'
        & $script:Seal $d
        $s = Get-Content (Join-Path $d 'SEAL.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $s.counts.lines | Should -Be 3
        $s.counts.approved | Should -Be 1
        $s.counts.revoked | Should -Be 1
        $s.counts.untreated | Should -Be 1
        $s.fileCount | Should -Be 3
        @($s.files).path | Should -Contain 'regles/sod-rules.json'
        $s.rulesSha256 | Should -Match '^[0-9a-f]{64}$'
        $s.manifestSha256 | Should -Match '^[0-9a-f]{64}$'
    }

    It 'confirme une campagne intacte' {
        $d = & $script:New 'b'
        & $script:Seal $d
        $r = & $script:Check $d
        $r.Ok | Should -BeTrue
        $r.Sealed | Should -BeTrue
    }

    It 'ne tient pas compte des fins de ligne (CRLF ou LF)' {
        $d = & $script:New 'c'
        & $script:Seal $d
        $f = Join-Path $d 'relances\Anne.txt'
        [IO.File]::WriteAllText($f, ([IO.File]::ReadAllText($f)).Replace("`r`n", "`n"), (New-Object Text.UTF8Encoding($true)))
        [IO.File]::WriteAllText($f, ([IO.File]::ReadAllText($f)), (New-Object Text.UTF8Encoding($true)))
        (& $script:Check $d).Ok | Should -BeTrue
    }

    It 'repère un fichier modifié (une décision réécrite)' {
        $d = & $script:New 'd'
        & $script:Seal $d
        $f = Join-Path $d 'CertificationCampaign.csv'
        Write-Utf8 $f ((Get-Content $f -Raw -Encoding UTF8).Replace('Bob,CRM,CRM-Admin,Revoke', 'Bob,CRM,CRM-Admin,Approve'))
        $r = & $script:Check $d
        $r.Ok | Should -BeFalse
        $r.Changed | Should -Contain 'CertificationCampaign.csv'
    }

    It 'repère un fichier retiré et un fichier ajouté' {
        $d = & $script:New 'e'
        & $script:Seal $d
        Remove-Item (Join-Path $d 'relances\Anne.txt')
        Write-Utf8 (Join-Path $d 'relances\Autre.txt') 'nouveau'
        $r = & $script:Check $d
        $r.Ok | Should -BeFalse
        $r.Missing | Should -Contain 'relances/Anne.txt'
        $r.Added | Should -Contain 'relances/Autre.txt'
    }

    It 'repère une règle copiée qui a changé' {
        $d = & $script:New 'f'
        & $script:Seal $d
        Write-Utf8 (Join-Path $d 'regles\sod-rules.json') '[{"RuleName":"Règle é","Status":"À valider"}]'
        (& $script:Check $d).Changed | Should -Contain 'regles/sod-rules.json'
    }

    It 'repère un SEAL.json dont la liste a été retouchée' {
        $d = & $script:New 'g'
        & $script:Seal $d
        $p = Join-Path $d 'SEAL.json'
        $s = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json
        $s.files[0].sha256 = ('0' * 64)
        [IO.File]::WriteAllText($p, ($s | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
        $r = & $script:Check $d
        $r.Ok | Should -BeFalse
        $r.SealIntact | Should -BeFalse
    }

    It 'refuse de sceller deux fois la même campagne' {
        $d = & $script:New 'h'
        & $script:Seal $d
        { & (Join-Path $script:R 'Seal-Campaign.ps1') -CampaignFolder $d *> $null } | Should -Throw '*déjà scellée*'
    }

    It 'refuse de sceller un dossier qui n''est pas une campagne' {
        $d = Join-Path $TestDrive 'vide'; New-Item -ItemType Directory $d | Out-Null
        { & (Join-Path $script:R 'Seal-Campaign.ps1') -CampaignFolder $d *> $null } | Should -Throw '*CertificationCampaign.csv*'
    }

    It 'considère une campagne non scellée comme sans objet' {
        $d = & $script:New 'i'
        $r = & $script:Check $d
        $r.Sealed | Should -BeFalse
        $r.Ok | Should -BeTrue
    }
}

# Les campagnes réellement scellées du dépôt ne doivent plus bouger : c'est la garantie d'historique.
$script:sealedFolders = @(Get-ChildItem (Join-Path (Split-Path $PSScriptRoot -Parent) '*') -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path (Join-Path $_.FullName 'SEAL.json') } | ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } })

Describe 'Campagnes scellées du dépôt' {
    It 'aucune campagne n''est scellée pour l''instant' -Skip:($script:sealedFolders.Count -gt 0) { $true | Should -BeTrue }
    It '<Name> est intacte' -ForEach $script:sealedFolders -AllowNullOrEmptyForEach {
        $r = & (Join-Path $script:RepoRoot 'Test-CampaignSeal.ps1') -CampaignFolder $Path 6>$null
        $r.Ok | Should -BeTrue -Because "$Name est scellée : $(@($r.Changed + $r.Missing + $r.Added) -join ', ')"
    }
}
