<#
.SYNOPSIS
    Vérifie qu'une campagne scellée n'a pas changé depuis son scellement (Seal-Campaign.ps1).

.DESCRIPTION
    Recalcule l'empreinte SHA-256 de chaque fichier du dossier et la compare à SEAL.json. Signale :
      - les fichiers modifiés ;
      - les fichiers retirés ;
      - les fichiers ajoutés (une correction après clôture passe par un additif daté, qui doit alors
        être enregistré par un nouveau scellement de l'additif, pas glissé dans le dossier) ;
      - un SEAL.json lui-même incohérent (la liste de fichiers ne correspond plus à son empreinte).

    Les fins de ligne ne comptent pas (CRLF et LF donnent la même empreinte).
    Retourne un objet (Ok, Changed, Missing, Added, SealIntact) ; le code de sortie vaut 1 si la
    campagne a changé, pour une utilisation en intégration continue.

.PARAMETER CampaignFolder
    Dossier de la campagne scellée.

.EXAMPLE
    .\Test-CampaignSeal.ps1 -CampaignFolder .\campagne-2
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$CampaignFolder)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'CampaignSeal.Common.ps1')

$folder = (Resolve-Path -LiteralPath $CampaignFolder).Path.TrimEnd('\', '/')
$sealFile = Join-Path $folder 'SEAL.json'
if (-not (Test-Path -LiteralPath $sealFile)) {
    Write-Host "Campagne non scellée : $folder (rien à vérifier)."
    return [pscustomobject]@{ Folder = $folder; Sealed = $false; Ok = $true; Changed = @(); Missing = @(); Added = @(); SealIntact = $true }
}
$seal = Get-Content -LiteralPath $sealFile -Raw -Encoding UTF8 | ConvertFrom-Json
$expected = @($seal.files)
$actual = @(Get-CampaignManifest -Folder $folder)

$byPath = @{}; foreach ($a in $actual) { $byPath[$a.path] = $a }
$known = @{}; foreach ($e in $expected) { $known[$e.path] = $true }
$changed = @(); $missing = @()
foreach ($e in $expected) {
    if (-not $byPath.ContainsKey($e.path)) { $missing += $e.path }
    elseif ($byPath[$e.path].sha256 -ne $e.sha256) { $changed += $e.path }
}
$added = @($actual | Where-Object { -not $known.ContainsKey($_.path) } | ForEach-Object { $_.path })
$intact = ((Get-ManifestDigest -Files $expected) -eq $seal.manifestSha256)
$ok = ($changed.Count -eq 0 -and $missing.Count -eq 0 -and $added.Count -eq 0 -and $intact)

if ($ok) { Write-Host "Campagne intacte : $($seal.campaign), scellée le $($seal.sealedOn) ($($expected.Count) fichiers)." }
else {
    Write-Host "CAMPAGNE MODIFIÉE depuis son scellement ($($seal.sealedOn)) : $($seal.campaign)"
    foreach ($p in $changed) { Write-Host "  modifié  : $p" }
    foreach ($p in $missing) { Write-Host "  retiré   : $p" }
    foreach ($p in $added) { Write-Host "  ajouté   : $p" }
    if (-not $intact) { Write-Host "  SEAL.json : sa liste de fichiers ne correspond plus à son empreinte" }
}
$result = [pscustomobject]@{ Folder = $folder; Sealed = $true; Ok = $ok; Changed = $changed; Missing = $missing; Added = $added; SealIntact = $intact }
if (-not $ok) { $global:LASTEXITCODE = 1 } else { $global:LASTEXITCODE = 0 }
$result
