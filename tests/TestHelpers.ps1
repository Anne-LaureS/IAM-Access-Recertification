# Fonctions communes aux tests (chargées par BeforeAll).

$script:RepoRoot = Split-Path $PSScriptRoot -Parent

function Get-RowSet {
    # Contenu d'un CSV sous forme d'ensemble de lignes, indépendant de l'ordre : Windows PowerShell 5.1
    # (NLS) et PowerShell 7 (ICU) ne trient pas les chaînes à égalité de la même façon (« IT-Standard »
    # et « ITSM-Deploiement », par exemple). Le contenu doit être identique ; l'ordre est vérifié à part.
    param([string]$Path, [string[]]$Exclude = @())
    $rows = @(Import-Csv $Path -Encoding UTF8 | ForEach-Object {
        $r = $_
        (@($r.PSObject.Properties | Where-Object { $_.Name -notin $Exclude } | ForEach-Object { "$($_.Name)=$($_.Value)" })) -join '|'
    })
    [string[]]$sorted = $rows
    [Array]::Sort($sorted, [StringComparer]::Ordinal)
    $sorted -join "`n"
}

function Get-FirstDifference {
    # Première ligne qui diffère entre deux ensembles (pour un message d'échec lisible).
    param([string]$Actual, [string]$Expected)
    $a = $Actual -split "`n"; $e = $Expected -split "`n"
    for ($i = 0; $i -lt [Math]::Max($a.Count, $e.Count); $i++) {
        if ($a[$i] -cne $e[$i]) { return "ligne $i`n  obtenu  : $($a[$i])`n  attendu : $($e[$i])" }
    }
    ''
}

function Assert-SameRows {
    param([string]$ActualCsv, [string]$ExpectedCsv)
    $a = Get-RowSet $ActualCsv; $e = Get-RowSet $ExpectedCsv
    Get-FirstDifference $a $e | Should -BeNullOrEmpty -Because "$([IO.Path]::GetFileName($ExpectedCsv)) doit être reproduit"
}

function Get-JsonText {
    # JSON normalisé (compact) : l'indentation diffère entre Windows PowerShell 5.1 et PowerShell 7.
    param([string]$Path, [int]$Depth = 10)
    Get-Content $Path -Raw -Encoding UTF8 | ConvertFrom-Json | ConvertTo-Json -Depth $Depth -Compress
}

function Invoke-Quiet {
    # Lance un script du dépôt sans afficher sa sortie console (Write-Host compris).
    param([string]$Script, [hashtable]$Parameters)
    & (Join-Path $script:RepoRoot $Script) @Parameters *> $null
}

function Write-Utf8 {
    param([string]$Path, [string]$Content)
    [IO.File]::WriteAllText($Path, $Content, (New-Object Text.UTF8Encoding $true))
}
