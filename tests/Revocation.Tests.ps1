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

    function Invoke-Tool([switch]$Apply) {
        & $Tool -VerificationCsv $script:Verification -ExecutionLogCsv $script:Log -Credential $Cred -Apply:$Apply 6> $null
    }
}

AfterAll {
    Remove-Item function:Get-ADGroup, function:Get-ADGroupMember, function:Remove-ADGroupMember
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
