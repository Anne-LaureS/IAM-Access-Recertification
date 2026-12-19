<#
.SYNOPSIS
    Scelle une campagne close : écrit SEAL.json, qui fige l'empreinte SHA-256 de tous ses fichiers.

.DESCRIPTION
    Une campagne close est une preuve d'audit : ses décisions, ses règles et ses chiffres ne doivent
    plus changer. Ce script enregistre dans SEAL.json, à la racine du dossier de campagne :
      - l'empreinte SHA-256 et la taille de chaque fichier du dossier (règles copiées comprises) ;
      - une empreinte globale de la liste, et une empreinte propre aux règles (dossier regles/) ;
      - les décompte de la campagne (lignes, approuvées, révoquées, non traitées) ;
      - la date, l'opérateur et, si Git est disponible, le commit du dépôt.

    Test-CampaignSeal.ps1 recalcule ces empreintes et signale tout fichier modifié, retiré ou ajouté.
    Une correction après clôture se fait par un nouveau fichier daté (additif), jamais en modifiant
    un fichier scellé.

    Le scellement est une décision : il ne se déclenche jamais tout seul. Une campagne déjà scellée
    est refusée (pas de nouveau scellement, pas d'écrasement).

.PARAMETER CampaignFolder
    Dossier de la campagne (contient CertificationCampaign.csv), par exemple .\campagne-2.

.PARAMETER SealedBy
    Qui scelle (affiché dans la preuve). Par défaut : le compte Windows courant.

.PARAMETER SealedOn
    Date de scellement. Par défaut : maintenant.

.EXAMPLE
    .\Seal-Campaign.ps1 -CampaignFolder .\campagne-2
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$CampaignFolder,
    [string]$SealedBy = $env:USERNAME,
    [datetime]$SealedOn = (Get-Date)
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'CampaignSeal.Common.ps1')

if (-not (Test-Path -LiteralPath $CampaignFolder -PathType Container)) { throw "Dossier de campagne introuvable : $CampaignFolder" }
$folder = (Resolve-Path -LiteralPath $CampaignFolder).Path.TrimEnd('\', '/')
$campaignCsv = Join-Path $folder 'CertificationCampaign.csv'
if (-not (Test-Path -LiteralPath $campaignCsv)) { throw "CertificationCampaign.csv est absent de $folder : ce n'est pas un dossier de campagne." }
$sealFile = Join-Path $folder 'SEAL.json'
if (Test-Path -LiteralPath $sealFile) { throw "Cette campagne est déjà scellée ($sealFile). Une campagne scellée ne se modifie pas : utilise un additif." }

$files = @(Get-CampaignManifest -Folder $folder)
$rules = @($files | Where-Object { $_.path -like 'regles/*' })
$lines = @(Import-Csv -LiteralPath $campaignCsv -Encoding UTF8)

$commit = $null; $dirty = $null
if (Get-Command git -ErrorAction SilentlyContinue) {
    # Hors dépôt Git, git écrit sur la sortie d'erreur : ce n'est pas une panne (Windows PowerShell 5.1 en ferait une).
    $previousPreference = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $c = (& git -C $folder rev-parse HEAD 2>$null)
        if ($LASTEXITCODE -eq 0 -and $c) {
            $commit = "$c".Trim()
            $dirty = [bool](& git -C $folder status --porcelain -- . 2>$null)
        }
    } finally { $ErrorActionPreference = $previousPreference }
}

$seal = [ordered]@{
    schema         = 1
    campaign       = Split-Path $folder -Leaf
    sealedOn       = $SealedOn.ToString('yyyy-MM-dd HH:mm:ss')
    sealedBy       = $SealedBy
    gitCommit      = $commit
    workingTreeDirty = $dirty
    counts         = [ordered]@{
        lines     = $lines.Count
        approved  = @($lines | Where-Object Decision -eq 'Approve').Count
        revoked   = @($lines | Where-Object Decision -eq 'Revoke').Count
        untreated = @($lines | Where-Object { -not $_.Decision }).Count
    }
    rulesSha256    = $(if ($rules.Count) { Get-ManifestDigest -Files $rules } else { $null })
    manifestSha256 = Get-ManifestDigest -Files $files
    fileCount      = $files.Count
    files          = @($files | ForEach-Object { [ordered]@{ path = $_.path; sha256 = $_.sha256; bytes = $_.bytes } })
}
$json = $seal | ConvertTo-Json -Depth 6
[IO.File]::WriteAllText($sealFile, $json + "`n", (New-Object Text.UTF8Encoding($false)))

Write-Host "=== Campagne scellée : $($seal.campaign) ($($files.Count) fichiers) -> $sealFile ==="
Write-Host "  Lignes $($seal.counts.lines) : approuvées $($seal.counts.approved), révoquées $($seal.counts.revoked), non traitées $($seal.counts.untreated)"
Write-Host "  Empreinte de la liste : $($seal.manifestSha256)"
if ($dirty) { Write-Warning "Des changements non commités existent dans ce dossier : commite-les avant de publier le scellement." }
[pscustomobject]$seal
