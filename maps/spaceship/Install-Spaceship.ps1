#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess = $true)]
param([string]$DD2Path)

$ErrorActionPreference = 'Stop'
$utf8 = [System.Text.UTF8Encoding]::new($false)
$manifestPath = 'reframework/data/concept_zones/manifest.json'
$spaceshipId = 'myproject2_spaceship'

function Get-SafePath([string]$Root, [string]$RelativePath) {
    $current = $Root
    foreach ($part in ($RelativePath -split '/')) {
        if ($part -notmatch '^[A-Za-z0-9_.-]+$' -or $part.EndsWith('.')) {
            throw "Invalid package path '$RelativePath'."
        }
        $current = Join-Path $current $part
        if ((Test-Path -LiteralPath $current) -and
            ((Get-Item -LiteralPath $current -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Path contains a Windows junction or symbolic link. $current"
        }
    }
    return $current
}

function Get-FileDigest([string]$Path) {
    if ([IO.File]::Exists($Path)) {
        $file = [IO.File]::OpenRead($Path)
        try {
            $hash = [Security.Cryptography.SHA256]::Create()
            try { return [BitConverter]::ToString($hash.ComputeHash($file)).Replace('-', '') }
            finally { $hash.Dispose() }
        } finally { $file.Dispose() }
    }
}

function Assert-GameClosed {
    if (Get-Process -Name 'DD2' -ErrorAction SilentlyContinue) {
        throw 'Close Dragon''s Dogma 2 before installing Spaceship.'
    }
}

function Merge-SpaceshipManifest($Package, [string]$Destination) {
    $existing = Get-Content -LiteralPath $Destination -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($null -eq $existing.maps -or $null -eq $existing.entries) {
        throw 'The installed Concept Zones manifest could not be merged.'
    }
    $existing.maps | Add-Member -MemberType NoteProperty -Name $spaceshipId -Value $Package.maps.$spaceshipId -Force
    $otherEntries = @($existing.entries | Where-Object { $_.map -ne $spaceshipId })
    $existing.entries = $otherEntries + @($Package.entries | Where-Object { $_.map -eq $spaceshipId })
    return (ConvertTo-Json -InputObject $existing -Depth 100) + "`n"
}

if ([string]::IsNullOrWhiteSpace($DD2Path)) {
    $DD2Path = Read-Host 'Enter the Steam game folder containing DD2.exe'
}
$game = Get-Item -LiteralPath $DD2Path.Trim().Trim('"')
if (!$game.PSIsContainer -or !(Test-Path -LiteralPath (Join-Path $game.FullName 'DD2.exe') -PathType Leaf)) {
    throw 'Choose the Dragon''s Dogma 2 installation folder containing DD2.exe.'
}
$gameRoot = $game.FullName
if (!$WhatIfPreference) { Assert-GameClosed }

$required = @(
    'dinput8.dll',
    'reframework/autorun/_SharedCore/Functions.lua',
    'reframework/plugins/DD2MethodLibrary.dll',
    'reframework/plugins/reframework-io-extend.dll'
)
$missing = @($required | Where-Object { !(Test-Path -LiteralPath (Join-Path $gameRoot $_) -PathType Leaf) })
if ($missing.Count) {
    throw ('Install the dependencies listed in INSTALL.md. Missing files ' + ($missing -join ', '))
}

$payloadPattern = '^(reframework/autorun/(concept_zones\.lua|ConceptZones/(collision|spaceship_[a-z0-9_]+)\.lua)|reframework/data/concept_zones/(manifest|spaceship[-_][a-z0-9_-]+)\.json|natives/stm/concept_zones/myproject2_spaceship(?:_blue_deck|_public(?:_foliage_[a-z0-9_]+)?)?/(?:[a-z0-9_.-]+/)*[a-z0-9_.-]+\.(?:mesh|mdf2|tex|mcol)\.\d+|natives/stm/vfx/effects/concept_zones/spaceship_rex_planter_neutral\.efx\.5965310|pak_mods/(?:ConceptZones_myproject2_spaceship_(?:blue_deck|public)_Floor|DDON_Reborn_Rex_Elementa_Probe)\.pak)$'
$expected = @{}
$plan = @{}
foreach ($line in (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'files.sha256') -Encoding UTF8)) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    if ($line -notmatch '^([a-f0-9]{64}) [ *]payload/(.+)$') { throw 'Invalid files.sha256 entry.' }
    $digest, $relative = $Matches[1], $Matches[2]
    if ($relative -notmatch $payloadPattern -or $expected.ContainsKey($relative)) {
        throw "Unexpected or duplicate package file '$relative'."
    }
    $expected[$relative] = $digest
    $source = Get-SafePath $PSScriptRoot "payload/$relative"
    if ((Get-FileDigest $source) -ne $digest) { throw "Package file is missing or damaged. $relative" }

    $destination = Get-SafePath $gameRoot $relative
    if ([IO.Directory]::Exists($destination)) { throw "Expected a file at $destination." }
    $installed = Get-FileDigest $destination
    if ($installed -eq $digest) { continue }
    $plan[$relative] = [PSCustomObject]@{
        Source = $source
        Destination = $destination
        Installed = $installed
        Digest = $digest
    }
}

if (!$expected.ContainsKey($manifestPath)) { throw "The package is missing $manifestPath." }
$packageManifest = Get-Content -LiteralPath (Get-SafePath $PSScriptRoot "payload/$manifestPath") -Raw -Encoding UTF8 |
    ConvertFrom-Json
$shipMap = $packageManifest.maps.$spaceshipId
if (!$shipMap -or !@($packageManifest.entries | Where-Object { $_.map -eq $spaceshipId }).Count) {
    throw 'The package manifest is missing its Spaceship map or entry.'
}
if ($shipMap.floor_prefab -notmatch '^concept_zones/(myproject2_spaceship_(?:blue_deck|public))/\1-floor\.pfb$') {
    throw 'The package manifest has an unexpected Spaceship floor prefab.'
}
$floorArchive = 'pak_mods/ConceptZones_' + $Matches[1] + '_Floor.pak'
foreach ($relative in @('reframework/autorun/concept_zones.lua', "natives/stm/$($shipMap.collision)", $floorArchive)) {
    if (!$expected.ContainsKey($relative)) { throw "The package is missing $relative." }
}

$merged = $null
$manifestUpdate = $plan[$manifestPath]
if ($manifestUpdate -and $manifestUpdate.Installed) {
    $merged = Merge-SpaceshipManifest $packageManifest $manifestUpdate.Destination
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $mergedHash = [BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes($merged))).Replace('-', '') }
    finally { $sha.Dispose() }
    if ($mergedHash -eq $manifestUpdate.Installed) { $plan.Remove($manifestPath) }
    else { $manifestUpdate.Digest = $mergedHash }
}

if ($plan.Count -eq 0) {
    Write-Output 'Spaceship is already installed. All package files were verified.'
    return
}
if (!$PSCmdlet.ShouldProcess($gameRoot, "Install $($plan.Count) verified Spaceship files")) { return }

# Keep the staging files on the game's drive for atomic file moves.
$transaction = 'spaceship-install-' + [Guid]::NewGuid().ToString('N')
$transactionRoot = Get-SafePath $gameRoot $transaction
if (Test-Path -LiteralPath $transactionRoot) { throw 'The installer staging directory already exists.' }
$stage = Join-Path $transactionRoot 'stage'
$backup = Join-Path $transactionRoot 'backup'
$applied = [Collections.Generic.List[object]]::new()
$ordered = @($plan.Keys | Where-Object { $_ -ne $manifestPath } | Sort-Object)
if ($plan.ContainsKey($manifestPath)) { $ordered += $manifestPath }

try {
    [void][IO.Directory]::CreateDirectory($stage)
    $fileNumber = 0
    foreach ($relative in $ordered) {
        $item = $plan[$relative]
        $temporaryName = $fileNumber.ToString('D4')
        $fileNumber++
        $staged = Join-Path $stage $temporaryName
        $saved = Join-Path $backup $temporaryName
        $item | Add-Member -NotePropertyMembers @{ Staged = $staged; Saved = $saved }
        if ($relative -eq $manifestPath -and $null -ne $merged) {
            [IO.File]::WriteAllText($staged, $merged, $utf8)
        } else {
            [IO.File]::Copy($item.Source, $staged)
        }
        if ((Get-FileDigest $staged) -ne $item.Digest) { throw "Staging failed to verify $relative." }
    }
    $backupPaths = @($ordered | Where-Object { $plan[$_].Installed } | ForEach-Object {
        [PSCustomObject]@{ File = Split-Path -Leaf $plan[$_].Saved; RestoreTo = $_ }
    })
    if ($backupPaths.Count) {
        [void][IO.Directory]::CreateDirectory($backup)
        [IO.File]::WriteAllText((Join-Path $backup 'files.json'), (ConvertTo-Json -InputObject $backupPaths), $utf8)
    }

    Assert-GameClosed
    foreach ($relative in $ordered) {
        $item = $plan[$relative]
        $destination = Get-SafePath $gameRoot $relative
        if ((Get-FileDigest $destination) -ne $item.Installed) { throw "A file changed during installation. $relative" }
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $destination))
        if ($item.Installed) {
            [IO.File]::Replace($item.Staged, $destination, $item.Saved)
        } else {
            [IO.File]::Move($item.Staged, $destination)
        }
        $applied.Add($relative)
    }
} catch {
    $installError = $_
    $rollbackFailed = @()
    for ($index = $applied.Count - 1; $index -ge 0; $index--) {
        $relative = $applied[$index]
        try {
            $destination = Get-SafePath $gameRoot $relative
            if ($plan[$relative].Installed) {
                [IO.File]::Copy($plan[$relative].Saved, $destination, $true)
            } else {
                [IO.File]::Delete($destination)
            }
        } catch { $rollbackFailed += $relative }
    }
    if ($rollbackFailed.Count) {
        Write-Warning "Could not restore $($rollbackFailed -join ', '). Installer files are at $transactionRoot."
    }
    throw $installError
} finally {
    $cleanup = Get-SafePath $gameRoot "$transaction/stage"
    if ([IO.Directory]::Exists($cleanup)) {
        Remove-Item -LiteralPath $cleanup -Recurse -Force -ErrorAction Continue
    }
}

Write-Output 'Spaceship installed. In REFramework, open Script Generated UI > Concept Zones > MyProject2 - Spaceship.'
if ([IO.Directory]::Exists($backup)) { Write-Output "Previous versions of replaced files are in $backup." }
