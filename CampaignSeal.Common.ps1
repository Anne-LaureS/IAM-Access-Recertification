# Fonctions communes au scellement et à la vérification d'une campagne (Seal-Campaign.ps1, Test-CampaignSeal.ps1).
# Ce fichier se charge avec « . » : il ne fait rien tout seul.

function Get-CampaignFileHash {
    # Empreinte SHA-256 d'un fichier. Les fins de ligne des fichiers texte sont normalisées (CRLF -> LF) :
    # la même campagne garde la même empreinte, que Git l'ait extraite sous Windows ou ailleurs.
    # Retourne l'empreinte (minuscules) et la taille normalisée.
    param([Parameter(Mandatory)][string]$Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    $ext = [IO.Path]::GetExtension($Path).ToLowerInvariant()
    if ('.csv', '.json', '.md', '.txt', '.ps1' -contains $ext) {
        $ms = New-Object IO.MemoryStream
        for ($i = 0; $i -lt $bytes.Length; $i++) {
            if ($bytes[$i] -eq 13 -and ($i + 1) -lt $bytes.Length -and $bytes[$i + 1] -eq 10) { continue }
            $ms.WriteByte($bytes[$i])
        }
        $bytes = $ms.ToArray()
    }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $hash = ($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') }) -join '' } finally { $sha.Dispose() }
    [pscustomobject]@{ sha256 = $hash; bytes = $bytes.Length }
}

function Get-CampaignManifest {
    # Liste ordonnée (ordre des octets) de tous les fichiers du dossier de campagne, SEAL.json exclu.
    param([Parameter(Mandatory)][string]$Folder)
    $root = (Resolve-Path -LiteralPath $Folder).Path.TrimEnd('\', '/')
    $items = foreach ($f in Get-ChildItem -LiteralPath $root -Recurse -File -Force) {
        $rel = $f.FullName.Substring($root.Length).TrimStart('\', '/').Replace('\', '/')
        if ($rel -eq 'SEAL.json') { continue }
        $h = Get-CampaignFileHash -Path $f.FullName
        [pscustomobject]@{ path = $rel; sha256 = $h.sha256; bytes = $h.bytes }
    }
    $list = @($items)
    if ($list.Count -gt 1) {
        $keys = [string[]]@($list | ForEach-Object { $_.path })
        [Array]::Sort($keys, $list, [StringComparer]::Ordinal)
    }
    $list    # appelant : @(Get-CampaignManifest ...)
}

function Get-TextSha256 {
    param([Parameter(Mandatory)][string]$Text)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text)) | ForEach-Object { $_.ToString('x2') }) -join '' } finally { $sha.Dispose() }
}

function Get-ManifestDigest {
    # Une seule empreinte pour toute la liste : un fichier ajouté, retiré ou modifié la change.
    param([Parameter(Mandatory)][AllowEmptyCollection()]$Files)
    Get-TextSha256 -Text ((@($Files) | ForEach-Object { "$($_.path):$($_.sha256)" }) -join "`n")
}
