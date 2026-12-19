<#
.SYNOPSIS
    Gives the plugin zip built by the project a versioned name.

.DESCRIPTION
    Quantumhangar.csproj's PackagePlugin target writes Build\QuantumHangar.zip on every build, the same zip a local
    Visual Studio build makes. This copies it to Build\QuantumHangar_<version>.zip, with the version read from the
    manifest.xml inside it. In GitHub Actions plugin_version, plugin_zip and plugin_size are written to GITHUB_OUTPUT.
#>
param([string] $RepoRoot = (Get-Location).Path)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$builtZip = Join-Path $RepoRoot 'Build\QuantumHangar.zip'
if (-not (Test-Path $builtZip)) { throw "$builtZip not found. Build the solution in Release first." }

$zip = [IO.Compression.ZipFile]::OpenRead($builtZip)
try {
    $entry = $zip.Entries | Where-Object FullName -eq 'manifest.xml' | Select-Object -First 1
    if (-not $entry) { throw "No manifest.xml in $builtZip." }
    $reader = New-Object IO.StreamReader($entry.Open())
    try { $version = ([xml]$reader.ReadToEnd()).PluginManifest.Version } finally { $reader.Dispose() }
    $names = ($zip.Entries | ForEach-Object FullName) -join ', '
} finally { $zip.Dispose() }
if (-not $version) { throw 'Plugin version missing from manifest.xml.' }

$zipPath = Join-Path $RepoRoot "Build\QuantumHangar_$version.zip"
Copy-Item $builtZip $zipPath -Force
Write-Host "Plugin $version -> $zipPath ($names)"

if ($env:GITHUB_OUTPUT) {
    @(
        "plugin_version=$version"
        "plugin_zip=$zipPath"
        "plugin_size=$((Get-Item $zipPath).Length)"
    ) | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
}
