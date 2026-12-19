<#
.SYNOPSIS
    Zips the Release plugin output with a versioned name.

.DESCRIPTION
    Reads the version from Quantumhangar\bin\Release\net48\manifest.xml and writes Build\QuantumHangar_<version>.zip with
    the plugin DLL, its dependencies and manifest.xml. In GitHub Actions plugin_version, plugin_zip and plugin_size
    are written to GITHUB_OUTPUT.
#>
param([string] $RepoRoot = (Get-Location).Path)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem

$binDir = Join-Path $RepoRoot 'Quantumhangar\bin\Release\net48'
$outputDir = Join-Path $RepoRoot 'Build'
if (-not (Test-Path (Join-Path $binDir 'QuantumHangar.dll'))) { throw "$binDir\QuantumHangar.dll not found. Build the plugin in Release first." }

$version = ([xml](Get-Content (Join-Path $binDir 'manifest.xml') -Raw)).PluginManifest.Version
if (-not $version) { throw 'Plugin version missing from manifest.xml.' }

New-Item -ItemType Directory -Force $outputDir | Out-Null
$zipPath = Join-Path $outputDir "QuantumHangar_$version.zip"
if (Test-Path $zipPath) { Remove-Item $zipPath -Force }

# Same files as the csproj PackagePlugin target: top-level output only, no symbols or earlier zips.
$files = @(Get-ChildItem $binDir -File | Where-Object { $_.Extension -notin '.pdb', '.zip' })
$zip = [IO.Compression.ZipFile]::Open($zipPath, [IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($f in $files) {
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f.FullName, $f.Name, [IO.Compression.CompressionLevel]::Optimal)
    }
} finally { $zip.Dispose() }

Write-Host "Plugin $version -> $zipPath ($($files.Count) files: $(($files | ForEach-Object Name) -join ', '))"

if ($env:GITHUB_OUTPUT) {
    @(
        "plugin_version=$version"
        "plugin_zip=$zipPath"
        "plugin_size=$((Get-Item $zipPath).Length)"
    ) | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
}
