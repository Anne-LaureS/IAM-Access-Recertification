#requires -Version 5.1
# New-LabApplication.ps1 contre un annuaire factice : les commandes Active Directory sont remplacées.
BeforeAll {
    $script:Tool = Join-Path $PSScriptRoot '..\New-LabApplication.ps1'
    $script:Cred = New-Object System.Management.Automation.PSCredential('LAB\operateur', (New-Object System.Security.SecureString))

    function global:Get-ADUser { param($Filter, $Server, $Credential)
        $n = $Filter -replace "^SamAccountName -eq '(.*)'$", '$1'; if ($global:Users -contains $n) { [pscustomobject]@{ SamAccountName = $n } } }
    function global:Get-ADOrganizationalUnit { param($Filter, $SearchBase, $Server, $Credential)
        $n = $Filter -replace "^Name -eq '(.*)'$", '$1'; if ($global:Ous -contains $n) { [pscustomobject]@{ Name = $n } } }
    function global:New-ADOrganizationalUnit { param($Name, $Path, $Description, $ProtectedFromAccidentalDeletion, $Server, $Credential)
        $global:Ous += $Name; $global:Calls += "OU:$Name" }
    function global:Get-ADGroup { param($Filter, $Server, $Credential)
        $n = $Filter -replace "^Name -eq '(.*)'$", '$1'; if ($global:Groups.ContainsKey($n)) { [pscustomobject]@{ Name = $n } } }
    function global:New-ADGroup { param($Name, $SamAccountName, $GroupScope, $GroupCategory, $Path, $Description, $Server, $Credential)
        $global:Groups[$Name] = @(); $global:Calls += "G:$Name" }
    function global:Get-ADGroupMember { param($Identity, $Server, $Credential)
        foreach ($l in $global:Groups[$Identity]) { [pscustomobject]@{ SamAccountName = $l } } }
    function global:Add-ADGroupMember { param($Identity, $Members, $Server, $Credential)
        $global:Groups[$Identity] += $Members; $global:Calls += "M:$Members>$Identity" }

    function Invoke-Tool {
        param([switch]$Apply, [string]$Confirmation, [string]$Server = 'DC1.society.local', [string]$Owner = 'slopes', [string[]]$Members = @())
        & $Tool -Application Fidelite -Description 'Programme de fidélité' -OwnerLogin $Owner -OwnerName 'Sabrina Lopes' -BackupLogin droy -BackupName 'Damien Roy' `
            -Members $Members -FinancialImpact -CmdbDataJson $script:Cmdb -LogCsv $script:Log -Server $Server -Credential $Cred -Confirmation $Confirmation -Apply:$Apply 6> $null 3> $null
    }
}

AfterAll {
    Remove-Item function:Get-ADUser, function:Get-ADOrganizationalUnit, function:New-ADOrganizationalUnit, function:Get-ADGroup, function:New-ADGroup, function:Get-ADGroupMember, function:Add-ADGroupMember -ErrorAction SilentlyContinue
    Remove-Variable Users, Ous, Groups, Calls -Scope Global -ErrorAction SilentlyContinue
}

Describe 'Nouvelle application du lab' {
    BeforeEach {
        $global:Users = @('slopes', 'droy', 'jdupont'); $global:Ous = @(); $global:Groups = @{}; $global:Calls = @()
        $script:Cmdb = Join-Path $TestDrive 'cmdb-data.json'
        $script:Log = Join-Path $TestDrive 'journal.csv'
        Remove-Item $script:Log -ErrorAction SilentlyContinue
        '{"Comment":"x","Updated":"2026-11-29","Applications":[{"Name":"Achats","Description":"d","Status":"En production"}]}' | Set-Content $script:Cmdb -Encoding UTF8
    }

    It 'sans -Apply : aperçu, rien dans l''annuaire, la CMDB ni le journal' {
        $before = Get-Content $script:Cmdb -Raw
        Invoke-Tool
        $global:Calls | Should -BeNullOrEmpty
        Get-Content $script:Cmdb -Raw | Should -Be $before
        Test-Path $script:Log | Should -BeFalse
    }

    It 'avec -Apply sans la bonne confirmation : refus, rien de créé' {
        # Réponse vide à la question : même résultat en console interactive ou non (CI, -NonInteractive).
        Mock Read-Host { '' }
        { Invoke-Tool -Apply } | Should -Throw '*CREER Fidelite*'
        { Invoke-Tool -Apply -Confirmation 'creer fidelite' } | Should -Throw '*CREER Fidelite*'
        $global:Calls | Should -BeNullOrEmpty
    }

    It 'refuse un contrôleur qui n''est pas du lab expérimental' {
        { Invoke-Tool -Apply -Confirmation 'CREER Fidelite' -Server 'dc.entreprise.com' } | Should -Throw '*lab expérimental*'
        $global:Calls | Should -BeNullOrEmpty
    }

    It 'refuse, avant toute création, un propriétaire introuvable' {
        { Invoke-Tool -Apply -Confirmation 'CREER Fidelite' -Owner 'inconnu' } | Should -Throw '*introuvable*'
        $global:Calls | Should -BeNullOrEmpty
    }

    It 'crée l''OU, les groupes, les membres, la fiche CMDB et le journal' {
        Invoke-Tool -Apply -Confirmation 'CREER Fidelite' -Members 'jdupont:Lecture'
        $global:Ous | Should -Contain 'Fidelite'
        $global:Groups.Keys | Should -Contain 'Fidelite-Lecture'
        $global:Groups.Keys | Should -Contain 'Fidelite-Admin'
        $global:Groups['Fidelite-Lecture'] | Should -Be @('jdupont')
        $c = Get-Content $script:Cmdb -Raw -Encoding UTF8 | ConvertFrom-Json
        $app = @($c.Applications) | Where-Object Name -eq 'Fidelite'
        $app.Owner.Login | Should -Be 'slopes'
        $app.Backup.Email | Should -Be 'droy@society.local'
        $app.BusinessCriteria.FinancialImpact | Should -BeTrue
        @($c.Applications).Count | Should -Be 2 -Because 'les applications existantes restent'
        $j = @(Import-Csv $script:Log -Encoding UTF8)
        $j.Count | Should -Be 5
        ($j | Select-Object -First 1).CreatedBy | Should -Be 'LAB\operateur'
    }

    It 'inscrit la fiche en une insertion de texte : le reste du catalogue garde sa mise en forme' {
        $orig = "{`n  `"Comment`": `"L'équipe d'accès`",`n  `"Updated`": `"2026-11-29`",`n  `"Applications`": [`n    {`n      `"Name`": `"Achats`",`n      `"Description`": `"Dépenses de l'entreprise [x]`"`n    }`n  ],`n  `"AdminTools`": []`n}`n"
        [IO.File]::WriteAllText($script:Cmdb, $orig.Replace("`n", "`r`n"), (New-Object Text.UTF8Encoding($false)))
        Invoke-Tool -Apply -Confirmation 'CREER Fidelite'
        $new = [IO.File]::ReadAllText($script:Cmdb)
        $new | Should -Match "`r`n" -Because 'les fins de ligne du fichier sont conservées'
        $kept = ($orig.Replace("`n", "`r`n") -split "`r`n") | Where-Object { $_ -and $_ -notmatch 'Updated' }
        foreach ($l in $kept) { $new | Should -Match ([regex]::Escape($l)) -Because "ligne conservée : $l" }
        $new | Should -Match '"Updated": "\d{4}-\d{2}-\d{2}"'
        $c = $new | ConvertFrom-Json
        @($c.Applications).Name | Should -Be @('Achats', 'Fidelite')
        $c.AdminTools | Should -BeNullOrEmpty
    }

    It 'laisse tel quel un groupe qui existe déjà, sans le recréer' {
        $global:Groups['Fidelite-Lecture'] = @('jdupont'); $global:Ous = @('Fidelite')
        Invoke-Tool -Apply -Confirmation 'CREER Fidelite'
        $global:Calls | Should -Not -Contain 'G:Fidelite-Lecture'
        $global:Calls | Should -Not -Contain 'OU:Fidelite'
        $global:Calls | Should -Contain 'G:Fidelite-Admin'
        $global:Groups['Fidelite-Lecture'] | Should -Be @('jdupont')
    }

    It 'refuse une application déjà inscrite à la CMDB' {
        Invoke-Tool -Apply -Confirmation 'CREER Fidelite'
        $global:Calls = @()
        { Invoke-Tool -Apply -Confirmation 'CREER Fidelite' } | Should -Throw '*déjà inscrite*'
        $global:Calls | Should -BeNullOrEmpty
    }
}
