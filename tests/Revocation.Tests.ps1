#requires -Version 5.1
# Invoke-Revocation.ps1 contre un annuaire factice : les commandes Active Directory sont remplacées.
BeforeAll {
    $script:Tool = Join-Path $PSScriptRoot '..\Invoke-Revocation.ps1'
    $script:Cred = New-Object System.Management.Automation.PSCredential('LAB\operateur', (New-Object System.Security.SecureString))

    function global:Get-ADGroup { param($Filter, $Server, $Credential)
        $name = $Filter -replace "^Name -eq '(.*)'$", '$1'
        if ($global:Directory.ContainsKey($name)) { [pscustomobject]@{ Name = $name; DistinguishedName = $name } } }
    function global:Get-ADGroupMember { param($Identity, $Server, $Credential)
        foreach ($login in $global:Directory[$Identity]) { [pscustomobject]@{ SamAccountName = $login; Name = $global:Names[$login]; DistinguishedName = $login } } }
    function global:Remove-ADGroupMember { param($Identity, $Members, $Server, $Credential, [switch]$Confirm)
        $global:Directory[$Identity] = @($global:Directory[$Identity] | Where-Object { $_ -ne $Members }) }

    function Invoke-Tool([switch]$Apply, [string[]]$Person) {
        & $Tool -VerificationCsv $script:Verification -ExecutionLogCsv $script:Log -Credential $Cred -Apply:$Apply -Person $Person 6> $null
    }
}

AfterAll {
    Remove-Item function:Get-ADGroup, function:Get-ADGroupMember, function:Remove-ADGroupMember -ErrorAction SilentlyContinue
    Remove-Variable Directory, Names -Scope Global
}

Describe 'Révocations hors délai' {
    BeforeEach {
        $global:Names = @{ adurand = 'Alice Durand'; bmartin = 'Bruno Martin'; h1 = 'Paul Petit'; h2 = 'Paul Petit' }
        $global:Directory = @{ 'App-Admin' = @('adurand', 'bmartin'); 'App-Lecture' = @('h1', 'h2') }
        $script:Verification = Join-Path $TestDrive 'verification.csv'
        $script:Log = Join-Path $TestDrive 'journal.csv'
        Remove-Item $Log -ErrorAction SilentlyContinue
        @(
            [pscustomobject]@{ Person = 'Alice Durand'; Application = 'App'; Role = 'App-Admin'; Status = 'Hors délai'; AccessPath = 'Direct' }
            [pscustomobject]@{ Person = 'Bruno Martin'; Application = 'App'; Role = 'App-Admin'; Status = 'En attente'; AccessPath = 'Direct' }
            [pscustomobject]@{ Person = 'Paul Petit'; Application = 'App'; Role = 'App-Lecture'; Status = 'Hors délai'; AccessPath = 'Direct' }
        ) | Export-Csv $Verification -NoTypeInformation -Encoding UTF8
    }

    It 'avec -Person, retire aussi un accès en attente, et lui seul' {
        Invoke-Tool -Apply -Person 'Bruno Martin'
        $global:Directory['App-Admin'] | Should -Be @('adurand')
        @(Import-Csv $Log -Encoding UTF8 | Where-Object Person -eq 'Bruno Martin').Count | Should -Be 1
    }

    It 'ne modifie rien sans -Apply' {
        Invoke-Tool
        $global:Directory['App-Admin'] | Should -Be @('adurand', 'bmartin')
        Test-Path $Log | Should -BeFalse
    }

    It 'retire seulement les lignes hors délai et les consigne' {
        Invoke-Tool -Apply
        $global:Directory['App-Admin'] | Should -Be @('bmartin')
        $last = @(Import-Csv $Log -Encoding UTF8)[-1]
        $last.Person | Should -Be 'Alice Durand'
        $last.ExecutedBy | Should -Be 'LAB\operateur'
        $last.Ticket | Should -Match '^REM-2026-\d{3}$'
    }

    It 'ne choisit pas entre deux homonymes' {
        Invoke-Tool -Apply
        $global:Directory['App-Lecture'] | Should -Be @('h1', 'h2')
    }
}

Describe 'Compte orphelin' {
    BeforeAll {
        $script:Orphan = Join-Path $PSScriptRoot '..\Disable-OrphanAccount.ps1'
        function global:Get-ADUser { param($Identity, $Properties, $Server, $Credential)
            [pscustomobject]@{ Enabled = $true; DistinguishedName = $Identity; MemberOf = @('CN=App-Admin,OU=App,OU=Applications,DC=lab', 'CN=Autre,CN=Users,DC=lab') } }
        function global:Remove-ADGroupMember { param($Identity, $Members, $Server, $Credential, [switch]$Confirm) $global:Removed += @($Identity) }
        function global:Disable-ADAccount { param($Identity, $Server, $Credential) $global:Disabled += @($Identity) }
    }
    AfterAll {
        Remove-Item function:Get-ADUser, function:Remove-ADGroupMember, function:Disable-ADAccount
        Remove-Variable Removed, Disabled -Scope Global
    }
    BeforeEach {
        $global:Removed = @(); $global:Disabled = @()
        $script:OrphanLog = Join-Path $TestDrive 'orphelin.csv'
        Remove-Item $OrphanLog -ErrorAction SilentlyContinue
    }

    It 'ne modifie rien sans -Apply' {
        & $Orphan -SamAccountName 'x' -Credential $Cred -ExecutionLogCsv $OrphanLog 6> $null
        $global:Removed.Count + $global:Disabled.Count | Should -Be 0
    }

    It 'retire les seuls rôles applicatifs, désactive et consigne' {
        & $Orphan -SamAccountName 'x' -Credential $Cred -ExecutionLogCsv $OrphanLog -Apply 6> $null
        $global:Removed | Should -Be @('CN=App-Admin,OU=App,OU=Applications,DC=lab')
        $global:Disabled | Should -Be @('x')
        @(Import-Csv $OrphanLog -Encoding UTF8).Role | Should -Be 'App-Admin'
    }
}
