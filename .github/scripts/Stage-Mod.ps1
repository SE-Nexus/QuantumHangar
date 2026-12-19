<#
.SYNOPSIS
    Copies the files that make up the Workshop item into a clean folder.

.DESCRIPTION
    Data, Models, Textures, Audio and metadata.mod from HangarMarket. modinfo.sbmi is left out; it is the game's
    local record of the Workshop id and is not part of the published item. Files outside those folders (the csproj,
    BeaconDetection.cs) never reach the Workshop.
    Writes content_dir, workshop_id, mod_version, size and files to GITHUB_OUTPUT.
#>
param(
    [string] $ModDir = (Join-Path $PSScriptRoot '..\..\HangarMarket'),
    [string] $OutDir = (Join-Path $PSScriptRoot '..\..\WorkshopContent')
)

$ErrorActionPreference = 'Stop'
$ModDir = (Resolve-Path $ModDir).Path

if (Test-Path $OutDir) { Remove-Item $OutDir -Recurse -Force }
New-Item -ItemType Directory $OutDir | Out-Null
$OutDir = (Resolve-Path $OutDir).Path

foreach ($folder in 'Data', 'Models', 'Textures', 'Audio') {
    $src = Join-Path $ModDir $folder
    if (Test-Path $src) { Copy-Item $src -Destination $OutDir -Recurse }
}
$metadata = Join-Path $ModDir 'metadata.mod'
if (Test-Path $metadata) { Copy-Item $metadata -Destination $OutDir }

# Build leftovers and editor files that must never reach the Workshop.
Get-ChildItem $OutDir -Recurse -Force -Include 'bin', 'obj', '.vs' -Directory | Remove-Item -Recurse -Force
Get-ChildItem $OutDir -Recurse -Force -File -Include '*.user', '*.suo', '*.pdb', '*.dll', 'Thumbs.db', 'desktop.ini' | Remove-Item -Force

if (-not (Test-Path (Join-Path $OutDir 'Data'))) { throw "No Data folder in $ModDir." }

# The Workshop id comes from modinfo.sbmi, written by the game when the mod was first published.
$workshopId = $null
$modinfo = Join-Path $ModDir 'modinfo.sbmi'
if (Test-Path $modinfo) {
    $xml = [xml](Get-Content $modinfo -Raw)
    $workshopId = @($xml.MyObjectBuilder_ModInfo.WorkshopIds.WorkshopId | Where-Object { $_.ServiceName -eq 'Steam' } | ForEach-Object Id)[0]
    if (-not $workshopId -or $workshopId -eq '0') { $workshopId = $xml.MyObjectBuilder_ModInfo.WorkshopId }
}
if (-not $workshopId -or $workshopId -eq '0') { throw "No Steam Workshop id in $modinfo." }

$modVersion = ''
if (Test-Path $metadata) { $modVersion = ([xml](Get-Content $metadata -Raw)).ModMetadata.ModVersion }

$files = @(Get-ChildItem $OutDir -Recurse -File)
$size = ($files | Measure-Object Length -Sum).Sum
Write-Host "Staged $($files.Count) files ($([math]::Round($size / 1MB, 1)) MB) for Workshop item $workshopId in $OutDir"

if ($env:GITHUB_OUTPUT) {
    @(
        "content_dir=$OutDir"
        "workshop_id=$workshopId"
        "mod_version=$modVersion"
        "size=$size"
        "files=$($files.Count)"
    ) | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
}
