<#
.SYNOPSIS
    Uploads the plugin zip to torchapi.com.

.DESCRIPTION
    Settings come from environment variables so secrets never appear in the workflow file or on a command line:

      TORCH_API_USERNAME     torchapi.com plugin author name
      TORCH_API_SECRET       torchapi.com upload secret       (secret)

    The secret is written to a file under RUNNER_TEMP for the duration of the upload and deleted afterwards.
    A version that is already on torchapi.com is reported as skipped, not failed.
#>
param(
    [Parameter(Mandatory)] [string] $PluginZip,
    [string] $UpdateNote = 'Automated upload from GitHub Actions'
)

$ErrorActionPreference = 'Stop'

foreach ($name in 'TORCH_API_USERNAME', 'TORCH_API_SECRET') {
    if (-not [Environment]::GetEnvironmentVariable($name)) { throw "Environment variable $name is not set." }
}
if (-not (Test-Path $PluginZip)) { throw "$PluginZip not found." }

$tempRoot = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$work = Join-Path $tempRoot ("publish-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $work | Out-Null

function Set-OwnerOnly([string] $Path) {
    # Grant by SID: a runner service running as Local System or Network Service reports a machine
    # account name (e.g. "HOST$") that icacls cannot resolve.
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $out = icacls $Path /inheritance:r /grant:r "*$($sid):F" 2>&1
    if ($LASTEXITCODE -ne 0) { throw "Could not restrict permissions on ${Path}: $out" }
}

$status = 'failed'
$message = ''
$summary = ''
try {
    $secretFile = Join-Path $work 'torch-secret.txt'
    [IO.File]::WriteAllText($secretFile, $env:TORCH_API_SECRET.Trim(), (New-Object Text.UTF8Encoding($false)))
    Set-OwnerOnly $secretFile
    $responseFile = Join-Path $work 'torch-response.txt'

    Write-Host "Uploading $(Split-Path $PluginZip -Leaf) to torchapi.com"
    # --form-string sends values literally; "secret=<file" reads the value from a file so it is not on the command line.
    $http = & "$env:SystemRoot\System32\curl.exe" -sS -o $responseFile -w '%{http_code}' `
        -F "uploadZip=@$PluginZip;type=application/zip" `
        --form-string "updateNote=$UpdateNote" `
        --form-string "username=$env:TORCH_API_USERNAME" `
        --form-string 'action=update' `
        -F "secret=<$secretFile" `
        'https://torchapi.com/api/plugins/upload'
    $body = if (Test-Path $responseFile) { (Get-Content $responseFile -Raw) } else { '' }
    $errorMessage = ''
    try { $errorMessage = [string](($body | ConvertFrom-Json).error_message) } catch { $errorMessage = ($body -replace '\s+', ' ').Trim() }
    Write-Host "torchapi.com HTTP $http $errorMessage"

    if ($http -match '^2' -and $errorMessage -match 'not greater than current version') {
        # This version is already on torchapi.com; bump the version in manifest.xml to publish a new one.
        $status = 'skipped'; $message = $errorMessage
        $summary = "- Plugin ``$(Split-Path $PluginZip -Leaf)`` already on torchapi.com, skipped ($errorMessage)"
    } elseif ($http -notmatch '^2' -or $errorMessage.Trim()) {
        $message = "HTTP $http $errorMessage"
        $summary = "- Plugin upload to torchapi.com **failed** (HTTP $http): $errorMessage"
    } else {
        $status = 'uploaded'
        $summary = "- Plugin uploaded to torchapi.com: ``$(Split-Path $PluginZip -Leaf)``"
    }
}
catch {
    $message = $_.Exception.Message
    $summary = "- **Error:** $message"
}
finally {
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}

if ($status -eq 'failed') { Write-Host "::error::Plugin upload failed: $message" }
Write-Host $summary
if ($env:GITHUB_OUTPUT) {
    @("status=$status", "message=$($message -replace '[\r\n]+', ' ')") | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
}
if ($env:GITHUB_STEP_SUMMARY) { @('### Plugin', $summary) | Out-File $env:GITHUB_STEP_SUMMARY -Append -Encoding utf8 }
if ($status -eq 'failed') { exit 1 }
