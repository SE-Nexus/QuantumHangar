<#
.SYNOPSIS
    Updates an existing Space Engineers Steam Workshop item with SteamCMD.

.DESCRIPTION
    Only the item's files and change note are updated. Title, description, preview image, tags and visibility
    are left out of the item file, so Steam keeps what is already set on the Workshop page.

    Settings come from environment variables so secrets never appear in the workflow or on a command line:

      STEAM_USERNAME        Steam account that owns the item (or is a contributor on it)
      STEAM_PASSWORD        its password                                                     (secret, optional)
      STEAM_SHARED_SECRET   Steam Guard shared_secret, base64, to generate the login code   (secret, optional)

    Without STEAM_PASSWORD, SteamCMD uses the login it saved in SteamCmdDir the last time someone logged in there
    by hand. Without STEAM_SHARED_SECRET, a login that needs a Steam Guard code fails instead of waiting for one.

    The login and item files are written under RUNNER_TEMP, readable only by the runner account, and deleted
    afterwards. SteamCMD exit codes are unreliable, so the result is read from its output.
#>
param(
    [Parameter(Mandatory)] [string] $ContentDir,
    [Parameter(Mandatory)] [string] $ItemId,
    [string] $ChangeNote = 'Automated upload from GitHub Actions',
    [string] $SteamCmdDir = 'C:\ci\steamcmd-workshop',
    [int] $TimeoutMinutes = 20
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$AppId = 244850 # Space Engineers (the game, not the dedicated server)

if (-not $env:STEAM_USERNAME) { throw 'Environment variable STEAM_USERNAME is not set.' }
if ($ItemId -notmatch '^\d+$' -or $ItemId -eq '0') { throw "Invalid Workshop item id '$ItemId'." }
$ContentDir = (Resolve-Path $ContentDir).Path

$tempRoot = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$work = Join-Path $tempRoot ('workshop-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $work | Out-Null

function Set-OwnerOnly([string] $Path) {
    # Grant by SID: a runner service running as Local System or Network Service reports a machine
    # account name (e.g. "HOST$") that icacls cannot resolve.
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $out = icacls $Path /inheritance:r /grant:r "*$($sid):F" 2>&1
    if ($LASTEXITCODE -ne 0) { throw "Could not restrict permissions on ${Path}: $out" }
}

function Write-TextFile([string] $Path, [string] $Content) {
    [IO.File]::WriteAllText($Path, $Content, (New-Object Text.UTF8Encoding($false)))
}

# SteamCMD scripts group quoted words but have no escape character, so a value may not contain a double quote.
function ConvertTo-Quoted([string] $Value, [string] $Name) {
    if ($Value.Contains('"')) { throw "$Name may not contain a double quote." }
    '"' + $Value + '"'
}

# Steam Guard mobile code (TOTP over HMAC-SHA1, 5 characters from Steam's own alphabet).
function Get-SteamGuardCode([string] $SharedSecret) {
    $key = [Convert]::FromBase64String($SharedSecret.Trim())
    $counter = [long][math]::Floor([DateTimeOffset]::UtcNow.ToUnixTimeSeconds() / 30)
    $msg = [BitConverter]::GetBytes($counter)
    if ([BitConverter]::IsLittleEndian) { [Array]::Reverse($msg) }
    $hmac = New-Object Security.Cryptography.HMACSHA1 -ArgumentList (, $key)
    $hash = $hmac.ComputeHash($msg)
    $o = $hash[19] -band 0x0F
    [long] $code = (([long]($hash[$o] -band 0x7F)) -shl 24) -bor ([long]$hash[$o + 1] -shl 16) -bor ([long]$hash[$o + 2] -shl 8) -bor [long]$hash[$o + 3]
    $alphabet = '23456789BCDFGHJKMNPQRTVWXY'
    $result = ''
    for ($i = 0; $i -lt 5; $i++) { $result += $alphabet[[int]($code % 26)]; $code = [math]::Floor($code / 26) }
    $result
}

# Runs SteamCMD with stdin closed and a time limit, so a prompt (password, Steam Guard) fails instead of hanging.
function Invoke-SteamCmd([string[]] $Arguments, [string] $LogName) {
    $log = Join-Path $work "$LogName.log"
    $errLog = Join-Path $work "$LogName.err.log"
    $stdin = Join-Path $work 'stdin.txt'
    if (-not (Test-Path $stdin)) { Write-TextFile $stdin '' }
    $p = Start-Process -FilePath $steamCmd -ArgumentList $Arguments -NoNewWindow -PassThru `
        -RedirectStandardOutput $log -RedirectStandardError $errLog -RedirectStandardInput $stdin
    if (-not $p.WaitForExit($TimeoutMinutes * 60 * 1000)) {
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        Get-Process steamcmd -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $steamCmd } | Stop-Process -Force -ErrorAction SilentlyContinue
        $script:TimedOut = $true
    } else { $script:TimedOut = $false; $script:SteamExit = $p.ExitCode }
    $text = ((Get-Content $log -Raw -ErrorAction SilentlyContinue), (Get-Content $errLog -Raw -ErrorAction SilentlyContinue)) -join "`n"
    $text
}

$status = 'failed'
$message = ''
try {
    # ---------------- SteamCMD ----------------
    $steamCmd = Join-Path $SteamCmdDir 'steamcmd.exe'
    if (-not (Test-Path $steamCmd)) {
        Write-Host "Downloading SteamCMD to $SteamCmdDir"
        New-Item -ItemType Directory -Force $SteamCmdDir | Out-Null
        $scZip = Join-Path $SteamCmdDir 'steamcmd.zip'
        Invoke-WebRequest -Uri 'https://steamcdn-a.akamaihd.net/client/installer/steamcmd.zip' -OutFile $scZip -UseBasicParsing
        Expand-Archive -Path $scZip -DestinationPath $SteamCmdDir -Force
        Remove-Item $scZip -Force
    }
    # Let SteamCMD update itself first; on a fresh install the first run does nothing else.
    Invoke-SteamCmd @('+quit') 'selfupdate' | Out-Null

    # ---------------- Item file ----------------
    $vdf = Join-Path $work 'workshop_item.vdf'
    Write-TextFile $vdf (@(
        '"workshopitem"'
        '{'
        "  `"appid`" `"$AppId`""
        "  `"publishedfileid`" `"$ItemId`""
        # Forward slashes and no double quotes or backslashes, so nothing needs escaping in the VDF.
        "  `"contentfolder`" `"$($ContentDir -replace '\\', '/')`""
        "  `"changenote`" `"$($ChangeNote -replace '\\', '/' -replace '"', "'")`""
        '}'
    ) -join "`r`n")

    # ---------------- Login script ----------------
    $login = 'login ' + (ConvertTo-Quoted $env:STEAM_USERNAME 'STEAM_USERNAME')
    if ($env:STEAM_PASSWORD) {
        $login += ' ' + (ConvertTo-Quoted $env:STEAM_PASSWORD 'STEAM_PASSWORD')
        if ($env:STEAM_SHARED_SECRET) { $login += ' ' + (Get-SteamGuardCode $env:STEAM_SHARED_SECRET) }
        Write-Host "Logging in as $($env:STEAM_USERNAME) with password$(if ($env:STEAM_SHARED_SECRET) { ' and generated Steam Guard code' })"
    } else {
        Write-Host "Logging in as $($env:STEAM_USERNAME) with the login saved in $SteamCmdDir"
    }
    $script = Join-Path $work 'upload.txt'
    Write-TextFile $script (@(
        '@ShutdownOnFailedCommand 1'
        '@NoPromptForPassword 1'
        $login
        "workshop_build_item `"$($vdf -replace '\\', '/')`""
        'quit'
    ) -join "`r`n")
    Set-OwnerOnly $script

    Write-Host "Uploading $ContentDir to Workshop item $ItemId"
    $out = Invoke-SteamCmd @('+runscript', "`"$script`"") 'upload'
    # Never echo the login line; GitHub masks secrets, but this also covers local runs.
    if ($env:STEAM_PASSWORD) { $out = $out.Replace($env:STEAM_PASSWORD, '***') }
    Write-Host $out

    # ---------------- Result ----------------
    $hints = [ordered]@{
        'Two-factor|Steam Guard|AccountLogonDenied|Account Logon Denied|need two-factor' = "Steam Guard code needed. Log in once by hand on the runner: `"$steamCmd`" +login $($env:STEAM_USERNAME) (enter password and code), or set STEAM_SHARED_SECRET."
        'Invalid Password|InvalidPassword' = 'Steam rejected the password. Check STEAM_PASSWORD, or remove it to use the saved login.'
        'Cached credentials not found|password not set|No cached credentials' = "No saved login in $SteamCmdDir. Log in once by hand on the runner: `"$steamCmd`" +login $($env:STEAM_USERNAME)"
        'Rate Limit|RateLimitExceeded' = 'Steam is rate limiting logins from this machine. Wait about 30 minutes and retry.'
        'Access Denied|AccessDenied' = "Account $($env:STEAM_USERNAME) may not update item $ItemId. It must own the item or be a contributor on it."
        'File Not Found|FileNotFound' = "Workshop item $ItemId was not found for app $AppId."
    }
    if ($script:TimedOut) {
        $message = "SteamCMD did not finish within $TimeoutMinutes minutes (likely waiting for a Steam Guard code)."
    } elseif ($out -match 'Committing update[.\s]*Success' -and $out -cnotmatch 'ERROR!') {
        $status = 'uploaded'
    } else {
        foreach ($pattern in $hints.Keys) { if ($out -match $pattern) { $message = $hints[$pattern]; break } }
        if (-not $message) {
            $err = ($out -split "`n" | Where-Object { $_ -cmatch 'ERROR|FAILED' -and $_ -notmatch '^\s*"?@' } | Select-Object -Last 1)
            $message = if ($err) { $err.Trim() } else { "SteamCMD finished without reporting success (exit $($script:SteamExit))." }
        }
    }
}
catch {
    $message = $_.Exception.Message
}
finally {
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}

$url = "https://steamcommunity.com/sharedfiles/filedetails/?id=$ItemId"
if ($status -eq 'uploaded') {
    Write-Host "Workshop item updated: $url"
} else {
    Write-Host "::error::Workshop upload failed: $message"
}
if ($env:GITHUB_OUTPUT) {
    @("status=$status", "message=$($message -replace '[\r\n]+', ' ')", "url=$url") |
        Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
}
if ($env:GITHUB_STEP_SUMMARY) {
    $line = if ($status -eq 'uploaded') { "- Updated [Workshop item $ItemId]($url)" } else { "- **Failed:** $message" }
    @('### Workshop', $line) | Out-File $env:GITHUB_STEP_SUMMARY -Append -Encoding utf8
}
if ($status -ne 'uploaded') { exit 1 }
