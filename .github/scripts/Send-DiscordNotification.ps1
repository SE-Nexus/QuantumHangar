<#
.SYNOPSIS
    Posts a Discord embed about a Build workflow run: a publish (plugin and/or mod), a failure, or (optionally) a passing build.

.DESCRIPTION
    Runs in the workflow's "notify" job. Everything comes from environment variables:

      DISCORD_WEBHOOK_URL   webhook URL (secret). Nothing is sent when it is empty.
      DISCORD_USERNAME      optional bot name; defaults to the name set on the webhook in Discord
      DISCORD_AVATAR_URL    optional bot picture (public image URL); defaults to the webhook's picture
      NOTIFY_BUILDS         "true" to also post passing builds; failures and publishes are always posted.
      BUILD_RESULT          needs.build.result    (success, failure, cancelled, skipped)
      PLUGIN_RESULT, PLUGIN_STATUS, PLUGIN_MESSAGE, PLUGIN_PREV_TAG    from the publish-plugin job
      MOD_RESULT, MOD_STATUS, MOD_MESSAGE, MOD_PREV_TAG                from the publish-mod job
      PLUGIN_VERSION, PLUGIN_SIZE, WORKSHOP_ID, MOD_VERSION, MOD_SIZE, MOD_FILES, GAME_BUILD
      BEFORE_SHA            github.event.before, start of the commit list for a push
      GITHUB_TOKEN          to look up commit authors and failed steps (needs actions: read)
    plus the standard GITHUB_* variables.

    A failure to post never fails the workflow; it is reported as a warning.
#>
$ErrorActionPreference = 'Stop'

if (-not $env:DISCORD_WEBHOOK_URL) { Write-Host 'DISCORD_WEBHOOK_URL is not set, skipping Discord notification.'; exit 0 }

$repo = $env:GITHUB_REPOSITORY
$server = $env:GITHUB_SERVER_URL
$runUrl = "$server/$repo/actions/runs/$($env:GITHUB_RUN_ID)"
$sha = $env:GITHUB_SHA
$short = $sha.Substring(0, 7)
$branch = $env:GITHUB_REF_NAME
$workshopUrl = if ($env:WORKSHOP_ID) { "https://steamcommunity.com/sharedfiles/filedetails/?id=$($env:WORKSHOP_ID)" } else { $null }

$Name = 'QuantumHangar'
$Green = 0x2ECC71; $Red = 0xE74C3C; $Blue = 0x3498DB; $Grey = 0x95A5A6

# ---------------- Decide what to post ----------------
$pluginRan = $env:PLUGIN_RESULT -in 'success', 'failure'
$modRan = $env:MOD_RESULT -in 'success', 'failure'
$kind = $null
if ($pluginRan -or $modRan) {
    $kind = if ($env:PLUGIN_RESULT -eq 'failure' -or $env:MOD_RESULT -eq 'failure') { 'publish-failed' }
            elseif ($env:PLUGIN_STATUS -eq 'uploaded' -or $env:MOD_STATUS -eq 'uploaded') { 'published' }
            else { 'unchanged' }
} elseif ($env:BUILD_RESULT -eq 'failure') {
    $kind = 'build-failed'
} elseif ($env:BUILD_RESULT -eq 'success' -and $env:NOTIFY_BUILDS -eq 'true') {
    $kind = 'build-passed'
}
if (-not $kind) { Write-Host "Nothing to post (build: $($env:BUILD_RESULT), plugin: $($env:PLUGIN_RESULT), mod: $($env:MOD_RESULT))."; exit 0 }

# ---------------- Commits ----------------
# git writes notices to stderr; with ErrorActionPreference Stop, Windows PowerShell 5.1 turns that into an error.
function Invoke-Git {
    $ErrorActionPreference = 'Continue'
    $out = & git @args 2>$null
    $script:GitExit = $LASTEXITCODE
    $out
}

function Get-Commits([string] $Range, [int] $Max) {
    $sep = [char]0x1f
    $lines = @(Invoke-Git log --no-merges "--format=%H$sep%h$sep%s" $Range)
    if ($script:GitExit -ne 0) { return @() }
    $lines | Where-Object { $_ } | ForEach-Object {
        $p = $_ -split $sep
        [pscustomobject]@{ Sha = $p[0]; Short = $p[1]; Subject = $p[2] }
    } | Select-Object -First $Max
}

$apiHeaders = @{ Authorization = "Bearer $($env:GITHUB_TOKEN)"; Accept = 'application/vnd.github+json' }

# GitHub username of a commit's author. The git author name (user.name) is often a real name, so it is never posted.
$loginCache = @{}
function Get-GitHubLogin([string] $Sha) {
    if (-not $env:GITHUB_TOKEN) { return $null }
    if ($loginCache.ContainsKey($Sha)) { return $loginCache[$Sha] }
    $login = $null
    try {
        $c = Invoke-RestMethod -Uri "$($env:GITHUB_API_URL)/repos/$repo/commits/$Sha" -Headers $apiHeaders -UseBasicParsing
        if ($c.author -and $c.author.login) { $login = $c.author.login }
    } catch { }
    $loginCache[$Sha] = $login
    $login
}

function Format-Commits($Commits, [int] $Total) {
    if (-not $Commits) { return '_No commits._' }
    $text = ($Commits | ForEach-Object {
        $subject = $_.Subject -replace '([\\*_`~|>\[\]])', '\$1'
        if ($subject.Length -gt 90) { $subject = $subject.Substring(0, 87) + '...' }
        $login = Get-GitHubLogin $_.Sha
        "[``$($_.Short)``]($server/$repo/commit/$($_.Sha)) $subject" + $(if ($login) { " - [$login]($server/$login)" } else { '' })
    }) -join "`n"
    if ($Total -gt @($Commits).Count) { $text += "`n...and $($Total - @($Commits).Count) more" }
    $text
}

# Publishes list commits since the previous tag of whichever target ran (plugin first).
$prevTag = if ($pluginRan -and $env:PLUGIN_PREV_TAG) { $env:PLUGIN_PREV_TAG } elseif ($modRan -and $env:MOD_PREV_TAG) { $env:MOD_PREV_TAG } else { $null }
$range = $null
if ($kind -in 'published', 'unchanged', 'publish-failed') {
    if ($prevTag) { $range = "$prevTag..$sha" }
} elseif ($env:BEFORE_SHA -and $env:BEFORE_SHA -notmatch '^0+$') {
    Invoke-Git cat-file -e "$($env:BEFORE_SHA)^{commit}" | Out-Null
    if ($script:GitExit -eq 0) { $range = "$($env:BEFORE_SHA)..$sha" }
}
if ($range) {
    $total = @(Invoke-Git rev-list --no-merges $range).Count
    $commits = @(Get-Commits -Range $range -Max 10)
} else {
    $commits = @(Get-Commits -Range $sha -Max $(if ($kind -like 'build-*') { 1 } else { 10 }))
    $total = $commits.Count
}

# ---------------- Helpers ----------------
function Get-FailedSteps {
    if (-not $env:GITHUB_TOKEN) { return $null }
    try {
        $jobs = Invoke-RestMethod -Uri "$($env:GITHUB_API_URL)/repos/$repo/actions/runs/$($env:GITHUB_RUN_ID)/jobs" -Headers $apiHeaders -UseBasicParsing
        $failed = foreach ($j in $jobs.jobs | Where-Object conclusion -eq 'failure') {
            $steps = @($j.steps | Where-Object conclusion -eq 'failure' | ForEach-Object name)
            "[$($j.name)]($($j.html_url))" + $(if ($steps) { ': ' + ($steps -join ', ') } else { '' })
        }
        if ($failed) { return ($failed -join "`n") }
    } catch { Write-Warning "Could not read job details: $($_.Exception.Message)" }
    return $null
}

function Format-Size([string] $Bytes) {
    if (-not $Bytes) { return $null }
    $b = [double]$Bytes
    if ($b -ge 1MB) { return '{0:N1} MB' -f ($b / 1MB) }
    '{0:N0} KB' -f ($b / 1KB)
}

function Get-RunDuration {
    if (-not $env:GITHUB_TOKEN) { return $null }
    try {
        $run = Invoke-RestMethod -Uri "$($env:GITHUB_API_URL)/repos/$repo/actions/runs/$($env:GITHUB_RUN_ID)" -Headers $apiHeaders -UseBasicParsing
        $span = (Get-Date).ToUniversalTime() - ([datetime]$run.run_started_at).ToUniversalTime()
        if ($span.TotalHours -ge 1) { return '{0}h {1}m' -f [int][math]::Floor($span.TotalHours), $span.Minutes }
        return '{0}m {1}s' -f [int][math]::Floor($span.TotalMinutes), $span.Seconds
    } catch { Write-Warning "Could not read run start time: $($_.Exception.Message)" }
    $null
}

# Parts joined by middle dots; built from its code point because Windows PowerShell 5.1 reads this BOM-less file as ANSI.
$dot = " $([char]0x00B7) "

function Get-StatusText([string] $Result, [string] $Status, [string] $Message) {
    $text = switch ($Status) {
        'uploaded'  { 'uploaded' }
        'skipped'   { 'skipped, version already published' }
        'unchanged' { 'skipped, files unchanged' }
        default     { 'failed' }
    }
    if ($Result -eq 'failure' -and $Message) { $text += "`n``$Message``" }
    $text
}

# ---------------- Embed ----------------
$fields = @()
$trigger = if ($env:GITHUB_EVENT_NAME -eq 'workflow_dispatch') { 'manual run' } else { $env:GITHUB_EVENT_NAME }
$footer = "$branch @ $short | $trigger"

$pluginParts = @()
if ($env:PLUGIN_VERSION) { $pluginParts += "``$($env:PLUGIN_VERSION)``" }
$s = Format-Size $env:PLUGIN_SIZE; if ($s) { $pluginParts += $s }
if ($pluginRan) { $pluginParts += (Get-StatusText $env:PLUGIN_RESULT $env:PLUGIN_STATUS $env:PLUGIN_MESSAGE) }
if ($pluginParts) { $fields += @{ name = 'Plugin'; value = ($pluginParts -join $dot); inline = $true } }

$modParts = @()
if ($env:MOD_VERSION) { $modParts += "``v$($env:MOD_VERSION)``" }
$s = Format-Size $env:MOD_SIZE; if ($s) { $modParts += $s }
if ($env:MOD_FILES) { $modParts += "$($env:MOD_FILES) files" }
if ($modRan) { $modParts += (Get-StatusText $env:MOD_RESULT $env:MOD_STATUS $env:MOD_MESSAGE) }
if ($modParts) { $fields += @{ name = 'Mod'; value = ($modParts -join $dot); inline = $true } }

switch ($kind) {
    'published' {
        $what = @()
        if ($env:PLUGIN_STATUS -eq 'uploaded') { $what += 'torchapi.com' }
        if ($env:MOD_STATUS -eq 'uploaded') { $what += 'the Workshop' }
        $title = "$Name published to $($what -join ' and ')"
        $color = $Green
        $header = if ($prevTag) { "**Changes since ``$prevTag``**" } else { '**Recent changes**' }
        $description = "$header`n$(Format-Commits $commits $total)"
        if ($env:MOD_STATUS -eq 'uploaded' -and $workshopUrl) { $description += "`n`n[Workshop page]($workshopUrl) | [Change notes](https://steamcommunity.com/sharedfiles/filedetails/changelog/$($env:WORKSHOP_ID))" }
    }
    'unchanged' {
        $title = "$Name publish ran, nothing new"
        $color = $Grey
        $description = 'Bump the version in manifest.xml to publish the plugin, or tick **force_mod** to upload unchanged mod files.'
    }
    'publish-failed' {
        $title = "$Name publish failed"
        $color = $Red
        $description = "[Open the run log]($runUrl)"
    }
    'build-failed' {
        $title = "$Name build failed on $branch"
        $color = $Red
        $failedSteps = Get-FailedSteps
        if ($failedSteps) { $fields += @{ name = 'Failed'; value = $failedSteps; inline = $false } }
        $description = "$(Format-Commits $commits $total)`n`n[Open the run log]($runUrl)"
    }
    'build-passed' {
        $title = "$Name build passed on $branch"
        $color = $Blue
        $description = Format-Commits $commits $total
    }
}

if ($env:GAME_BUILD) { $fields += @{ name = 'Built against'; value = "SE DS build ``$($env:GAME_BUILD)``"; inline = $true } }
$duration = Get-RunDuration
if ($duration) { $fields += @{ name = 'Duration'; value = $duration; inline = $true } }
if ($description.Length -gt 4000) { $description = $description.Substring(0, 3997) + '...' }

$payload = @{
    embeds = @(@{
        author      = @{ name = $env:GITHUB_ACTOR; url = "$server/$($env:GITHUB_ACTOR)"; icon_url = "$server/$($env:GITHUB_ACTOR).png?size=64" }
        title       = $title
        url         = $runUrl
        color       = $color
        description = $description
        fields      = $fields
        footer      = @{ text = $footer }
        timestamp   = (Get-Date).ToUniversalTime().ToString('o')
    })
}
if ($env:DISCORD_USERNAME) { $payload.username = $env:DISCORD_USERNAME }
if ($env:DISCORD_AVATAR_URL) { $payload.avatar_url = $env:DISCORD_AVATAR_URL }

$json = $payload | ConvertTo-Json -Depth 6
try {
    Invoke-RestMethod -Uri $env:DISCORD_WEBHOOK_URL -Method Post -ContentType 'application/json; charset=utf-8' `
        -Body ([Text.Encoding]::UTF8.GetBytes($json)) -UseBasicParsing | Out-Null
    Write-Host "Posted '$title' to Discord."
} catch {
    Write-Host "::warning::Discord notification failed: $($_.Exception.Message)"
}
exit 0
