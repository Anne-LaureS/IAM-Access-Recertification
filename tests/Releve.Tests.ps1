#requires -Version 5.1
# New-Releve.ps1 avec des outils d'audit factices : aucun annuaire n'est contacté.
BeforeAll {
    $script:Tool = Join-Path $PSScriptRoot '..\New-Releve.ps1'
    $script:Cred = New-Object System.Management.Automation.PSCredential('LAB\lecteur', (New-Object System.Security.SecureString))
    $script:Fake = Join-Path $TestDrive 'audit'
    New-Item -ItemType Directory $Fake | Out-Null

    @'
param($LdapServer, $Port, $UseTls, $BaseDN, $AppObjectClass, $AppNameAttribute, $RoleObjectClass, $MemberAttribute, $Credential, $AppIds, [switch]$ResolveNested, $OutputCsv)
$AppIds | Where-Object { $_ -ne 'Absente' } | ForEach-Object { [pscustomobject]@{ Application = $_; Role = "$_-Admin"; Members = 'Alice Durand (adurand)' } } |
    Export-Csv $OutputCsv -NoTypeInformation -Encoding UTF8
'@ | Set-Content (Join-Path $Fake 'Get-LdapAppRoleAudit.ps1') -Encoding UTF8
    @'
param($LdapServer, $Credential, $OutputCsv)
[pscustomobject]@{ SamAccountName = 'actif'; Enabled = 'True' }, [pscustomobject]@{ SamAccountName = 'parti'; Enabled = 'False' } |
    Export-Csv $OutputCsv -NoTypeInformation -Encoding UTF8
'@ | Set-Content (Join-Path $Fake 'Get-LdapAccountInventory.ps1') -Encoding UTF8

    $script:Actions = Join-Path $TestDrive 'actions.csv'
    [pscustomobject]@{ Person = 'Alice Durand'; Application = 'App'; Role = 'App-Admin'; Decision = 'Révoquer'; DueDate = '2026-01-31'; Ticket = '' } |
        Export-Csv $Actions -NoTypeInformation -Encoding UTF8

    function Invoke-Releve([string]$Root, [string[]]$Apps = @('App')) {
        & $Tool -Credential $Cred -ReleveRoot $Root -AuditToolPath $Fake -RemediationCsv $Actions -AppIds $Apps -AsOf '2026-02-01' 6> $null
    }
}

Describe 'Relevé daté' {
    It 'crée le relevé et ne garde que les comptes désactivés' {
        $root = Join-Path $TestDrive 'a'
        Invoke-Releve $root
        $folder = Join-Path $root '2026-02-01'
        @(Get-ChildItem $folder | ForEach-Object Name | Sort-Object) |
            Should -Be @('Accounts_Inventory.csv', 'Audit_Direct.csv', 'Audit_ResolveNested.csv', 'Remediation_Verification.csv')
        @((Import-Csv (Join-Path $folder 'Accounts_Inventory.csv')).SamAccountName) | Should -Be @('parti')
        (Import-Csv (Join-Path $folder 'Remediation_Verification.csv') -Encoding UTF8).Status | Should -Be 'Hors délai'
    }

    It 'n''écrase pas un relevé du même jour' {
        $root = Join-Path $TestDrive 'b'
        Invoke-Releve $root
        Invoke-Releve $root
        @(Get-ChildItem $root -Directory | ForEach-Object Name | Sort-Object) | Should -Be @('2026-02-01', '2026-02-01-2')
    }

    It 'sans -AppIds, audite les applications du catalogue (une application intégrée au lab entre dans le relevé)' {
        $root = Join-Path $TestDrive 'd'
        $owners = Join-Path $TestDrive 'app-owners.json'
        '{"Applications":[{"Application":"Ancienne"},{"Application":"HealthSide"}]}' | Set-Content $owners -Encoding UTF8
        & $Tool -Credential $Cred -ReleveRoot $root -AuditToolPath $Fake -RemediationCsv $Actions -AppOwnersJson $owners -AsOf '2026-02-01' 6> $null
        @((Import-Csv (Join-Path $root '2026-02-01\Audit_Direct.csv') -Encoding UTF8).Application | Sort-Object) | Should -Be @('Ancienne', 'HealthSide')
    }

    It 'supprime le dossier si l''audit est incomplet' {
        $root = Join-Path $TestDrive 'c'
        { Invoke-Releve $root @('App', 'Absente') } | Should -Throw '*Audit incomplet*'
        @(Get-ChildItem $root -Directory).Count | Should -Be 0
    }
}
