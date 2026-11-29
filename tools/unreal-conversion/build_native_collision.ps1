# Run in PowerShell 7 after building the Concept compiler.
param(
    [Parameter(Mandatory)][string]$Build,
    [Parameter(Mandatory)][ValidatePattern('^[a-z][a-z0-9_]{0,47}$')][string]$MapId,
    [Parameter(Mandatory)][string]$CompilerDirectory
)

$ErrorActionPreference = 'Stop'
$library = (Resolve-Path -LiteralPath $CompilerDirectory).Path
foreach ($dll in 'Standart.Hash.xxHash.dll', 'ZstdSharp.dll', 'REE-Lib.dll') {
    Add-Type -Path (Join-Path $library $dll)
}
$schema = Join-Path $PSScriptRoot 'native_floor_rsz.json'
$options = [ReeLib.RszFileOption]::new([ReeLib.GameName]::dd2, [ReeLib.RszParser]::new($schema))
$writer = [ReeLib.PakWriter]::new()
$archivePaths = [Collections.Generic.Dictionary[string, string]]::new()

function Write-TerrainMesh([string]$Source, [string]$Destination) {
    # Preserve the prebuilt BVH and triangle bytes. Both MCOL string tables
    # must carry the two identical names found in DD2's terrain meshes.
    [IO.File]::Copy($Source, $Destination, $true)
    $stream = [IO.File]::Open($Destination, 'Open', 'ReadWrite', 'None')
    $reader = [IO.BinaryReader]::new($stream, [Text.Encoding]::Unicode, $true)
    $output = [IO.BinaryWriter]::new($stream, [Text.Encoding]::Unicode, $true)
    try {
        if ($reader.ReadUInt32() -ne 0x4c4f434d) { throw "Invalid MCOL $Source" }
        $stream.Position = 8
        if ($reader.ReadUInt32() -ne 1) { throw "Expected a single collision profile in $Source" }
        $stream.Position = 16
        $outerTable = $reader.ReadInt64()
        $stream.Position = 48
        if ($reader.ReadUInt32() -ne 1) { throw "Expected a single BVH collision profile in $Source" }
        $stream.Position = 112
        $innerTable = 32 + $reader.ReadInt64()
        $old = [Text.Encoding]::Unicode.GetBytes("TerrainDefault`0")
        $name = [byte[]]::new($old.Length)
        [Text.Encoding]::Unicode.GetBytes("cpt_Default`0").CopyTo($name, 0)
        foreach ($table in @(@{Start=$innerTable; Base=32}, @{Start=$outerTable; Base=0})) {
            $stream.Position = $table.Start
            $relativeName = $reader.ReadInt64()
            if ($reader.ReadInt64() -ne 0) { throw "Unexpected secondary collision profile in $Source" }
            $target = $table.Base + $relativeName
            if ($target -lt $table.Start + 16 -or $target + $old.Length -gt $stream.Length) {
                throw "Invalid collision profile offset in $Source"
            }
            $stream.Position = $target
            if ([Convert]::ToHexString($reader.ReadBytes($old.Length)) -ne [Convert]::ToHexString($old)) {
                throw "Unexpected collision profile in $Source"
            }
            $stream.Position = $table.Start + 8
            $output.Write([long]$relativeName)
            $stream.Position = $target
            $output.Write($name)
        }
    } finally {
        $output.Dispose()
        $reader.Dispose()
        $stream.Dispose()
    }
}

foreach ($zone in $MapId) {
    $label = $zone.ToLowerInvariant()
    $directory = (Resolve-Path (Join-Path $Build $zone)).Path
    $meshPath = Join-Path $directory "$label.mcol.29030"
    $terrainPath = Join-Path $directory "$label-floor-terrain.mcol.29030"
    $nativePath = "concept_zones/$label/$label-floor-terrain.mcol"
    $cocoPath = Join-Path $directory "$label-floor.coco.11"
    $prefabPath = Join-Path $directory "$label-floor.pfb.18"

    # Read the overall bounds from the MCOL's first BVH entry.
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($meshPath))
    try {
        if ($reader.ReadUInt32() -ne 0x4c4f434d) { throw "Invalid collision mesh $meshPath" }
        $reader.BaseStream.Position = 80
        $treeOffset = $reader.ReadInt64()
        if ($treeOffset -lt 144 -or $treeOffset + 80 -gt $reader.BaseStream.Length) {
            throw "Invalid collision tree $meshPath"
        }
        $reader.BaseStream.Position = 48 + $treeOffset
        $min = [Numerics.Vector3]::new($reader.ReadSingle(), $reader.ReadSingle(), $reader.ReadSingle())
        $null = $reader.ReadInt32()
        $max = [Numerics.Vector3]::new($reader.ReadSingle(), $reader.ReadSingle(), $reader.ReadSingle())
        if ($min.X -ge $max.X -or $min.Z -ge $max.Z -or $min.Y -gt $max.Y) {
            throw "Invalid collision bounds $meshPath"
        }
    } finally {
        $reader.Dispose()
    }

    Write-TerrainMesh $meshPath $terrainPath
    $coco = [ReeLib.CocoFile]::new([ReeLib.FileHandler]::new([IO.MemoryStream]::new(), $cocoPath))
    $coco.CollisionMeshPaths.Add($nativePath)
    # The shipped field COCOs put walkable terrain in tree 1.
    $tree = [ReeLib.Coco.CocoTree]::new()
    $tree.ukn = 1
    $node = [ReeLib.Coco.McolCompositeCollider]::new()
    $node.nodeType = 6
    $node.treeIndex = 0
    $node.mcolFile = $nativePath
    $node.matrix = [ReeLib.via.mat4]::Identity
    $tree.Nodes.Add($node)
    $entry = [ReeLib.Bvh.Entry]::new()
    $entry.boundMin = $min
    $entry.boundMax = $max
    $entry.SetLeafIndex(0)
    $tree.Tree.entries.Add($entry)
    $coco.Trees.Add($tree)
    if (-not $coco.WriteTo($cocoPath)) { throw "Could not write $cocoPath" }
    $check = [ReeLib.CocoFile]::new([ReeLib.FileHandler]::new($cocoPath))
    if (-not $check.Read() -or $check.Trees.Count -ne 1 -or
        $check.Trees[0].ukn -ne 1 -or $check.Trees[0].Nodes[0].mcolFile -ne $nativePath) {
        throw "Collision tree read-back failed for $cocoPath"
    }

    $prefab = [ReeLib.PfbFile]::new($options, [ReeLib.FileHandler]::new([IO.MemoryStream]::new(), $prefabPath))
    $object = [ReeLib.Pfb.PfbGameObject]::new()
    $object.Instance = $prefab.RSZ.CreateInstance('via.GameObject')
    $object.Instance.SetFieldValue(0, "ConceptZonesFloor_$label")
    $object.Instance.SetFieldValue(2, $true)
    $object.Instance.SetFieldValue(3, $false)
    $object.Instance.SetFieldValue(4, [single]1)
    $transform = $prefab.RSZ.CreateInstance('via.Transform')
    $transform.SetFieldValue(1, [Numerics.Quaternion]::Identity)
    $transform.SetFieldValue(2, [Numerics.Vector3]::One)
    $object.Components.Add($transform)
    $component = $prefab.RSZ.CreateInstance('via.physics.CompositeColliderSet')
    $component.SetFieldValue(0, $true)
    $component.Values[4].Add("concept_zones/$label/$label-floor.coco")
    $object.Components.Add($component)
    $null = $prefab.AddGameObject($object, $null, -1)
    if (-not $prefab.WriteTo($prefabPath)) { throw "Could not write $prefabPath" }
    $checkPrefab = [ReeLib.PfbFile]::new($options, [ReeLib.FileHandler]::new($prefabPath))
    if (-not $checkPrefab.Read()) { throw "Could not read $prefabPath" }
    $checkPrefab.SetupGameObjects()
    if ($checkPrefab.Root.Components.Count -ne 2 -or
        $checkPrefab.Root.Components[1].Values[4][0] -ne "concept_zones/$label/$label-floor.coco") {
        throw "Native prefab read-back failed for $prefabPath"
    }
    foreach ($file in $terrainPath, $cocoPath, $prefabPath) {
        $archiveName = "natives/stm/concept_zones/$label/$([IO.Path]::GetFileName($file))"
        $writer.AddFile($archiveName, $file)
        $archivePaths.Add($archiveName, $file)
    }
    Write-Output "$zone native floor prefab verified"
}

$archive = Join-Path (Resolve-Path -LiteralPath $Build).Path "ConceptZones_${MapId}_Floor.pak"
$writer.SaveTo($archive)
$reader = [ReeLib.CachedMemoryPakReader]::new()
try {
    $reader.EnableConsoleLogging = $false
    $reader.PakFilePriority.Add($archive)
    $reader.AddFiles([string[]]@($archivePaths.Keys))
    $reader.CacheEntries($false)
    foreach ($item in $archivePaths.GetEnumerator()) {
        $expected = (Get-Item -LiteralPath $item.Value).Length
        if ($reader.GetSize($item.Key) -ne $expected) {
            throw "The native floor archive is missing or truncated $($item.Key)"
        }
    }
} finally {
    $reader.Dispose()
}
Write-Output "Verified $($archivePaths.Count) files in $archive"
