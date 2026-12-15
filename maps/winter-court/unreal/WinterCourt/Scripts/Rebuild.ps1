[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)]
    [string]$UnrealEditorCmd,
    [switch]$VerifyOnly
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$project = Join-Path $root 'WinterCourt.uproject'
if (-not (Test-Path -LiteralPath (Join-Path $root 'SourceArt/scene.json'))) {
    throw 'Copy the SourceArt folder from the released WinterCourt project next to WinterCourt.uproject.'
}
if (-not (Test-Path -LiteralPath $UnrealEditorCmd -PathType Leaf)) {
    throw 'Pass the full path to UnrealEditor-Cmd.exe in the Unreal Engine 5.8 installation.'
}

function Invoke-WinterCourtStep([string]$ScriptName) {
    $file = Join-Path $PSScriptRoot $ScriptName
    & $UnrealEditorCmd $project '-run=pythonscript' "-script=$file" '-NullRHI' '-unattended' '-nop4' '-nosplash' '-NoSound' '-NoShaderCompile' '-NoLiveCoding' '-NoCrashDialog' '-NoDialog' '-ddc=NoZenLocalFallback'
    if ($LASTEXITCODE -ne 0) { throw "Unreal reported a failure in $ScriptName. Check Saved/Logs." }
}
if (-not $VerifyOnly) {
    if (Test-Path -LiteralPath (Join-Path $root 'Content/WinterCourt/Maps/WinterCourt.umap')) {
        throw 'Build in a fresh project copy with an empty Content folder. The packaged level can be checked with -VerifyOnly.'
    }
    Invoke-WinterCourtStep 'import_geometry.py'
    Invoke-WinterCourtStep 'build_level.py'
}
Invoke-WinterCourtStep 'verify.py'
