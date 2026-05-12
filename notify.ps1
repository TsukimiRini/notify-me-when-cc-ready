#Requires -Version 5.1
$ErrorActionPreference = 'Continue'

function Get-Config {
    $topic  = $env:NTFY_TOPIC
    $server = $env:NTFY_SERVER
    $configPath = Join-Path $PSScriptRoot 'config.json'
    if ((-not $topic -or -not $server) -and (Test-Path $configPath)) {
        try {
            $cfg = Get-Content $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if (-not $topic  -and $cfg.topic)  { $topic  = $cfg.topic }
            if (-not $server -and $cfg.server) { $server = $cfg.server }
        } catch {}
    }
    if (-not $server) { $server = 'https://ntfy.sh' }
    return @{ topic = $topic; server = $server }
}

function Get-LastUserPrompt($transcriptPath) {
    if (-not $transcriptPath -or -not (Test-Path $transcriptPath)) { return $null }
    try {
        $lines = Get-Content $transcriptPath -Encoding UTF8
        for ($i = $lines.Count - 1; $i -ge 0; $i--) {
            $line = $lines[$i]
            if (-not $line) { continue }
            try { $entry = $line | ConvertFrom-Json } catch { continue }
            if ($entry.type -ne 'user') { continue }
            if (-not $entry.message -or $entry.message.role -ne 'user') { continue }
            $content = $entry.message.content
            if ($content -is [string]) { return $content }
            if ($content -is [System.Array]) {
                $textPart = $content | Where-Object { $_.type -eq 'text' } | Select-Object -First 1
                if ($textPart) { return $textPart.text }
                # Skip tool_result-only turns; keep walking back for a real prompt.
                continue
            }
        }
    } catch {}
    return $null
}

$cfg = Get-Config
if (-not $cfg.topic) {
    [Console]::Error.WriteLine('[notify] NTFY_TOPIC not set and config.json missing topic; skipping.')
    exit 0
}

# Force stdin reader to UTF-8 so non-ASCII content (e.g. Chinese prompts) survives
# .NET Console's default Windows codepage (often GBK), which would otherwise mojibake
# every non-ASCII character before ConvertFrom-Json sees it.
try { [Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false) } catch {}

$raw = [Console]::In.ReadToEnd()
$hook = $null
if ($raw) { try { $hook = $raw | ConvertFrom-Json } catch {} }

# Avoid loops: Claude Code re-fires Stop with this flag set when the previous Stop hook continued the turn.
if ($hook -and $hook.stop_hook_active) { exit 0 }

$device = $env:COMPUTERNAME
if (-not $device) { $device = [System.Net.Dns]::GetHostName() }

$cwd = if ($hook -and $hook.cwd) { $hook.cwd } else { (Get-Location).Path }
$project = Split-Path $cwd -Leaf

$eventName = if ($hook -and $hook.hook_event_name) { $hook.hook_event_name } else { 'Stop' }

# Body depends on event type: Notification carries its own message ("Claude needs
# permission to use Bash" etc.); Stop falls back to the last user prompt.
$priority = $null
$extraTag = $null
if ($eventName -eq 'Notification') {
    # Skip idle_prompt — that fires N seconds after Stop and just duplicates it on the
    # watch. Only permission_prompt is actually-blocking and worth the extra buzz.
    if ($hook.notification_type -eq 'idle_prompt') { exit 0 }
    $summary = if ($hook.message) { $hook.message } else { 'Waiting for your input' }
    $extraTag = 'warning'
    $priority = 4
} else {
    $summary = Get-LastUserPrompt $hook.transcript_path
    if (-not $summary) { $summary = 'Task complete' }
}
$summary = ($summary -replace '\s+', ' ').Trim()
if ($summary.Length -gt 240) { $summary = $summary.Substring(0, 237) + '...' }

# Per-session emoji: hash session_id into a fixed palette so the same session always
# gets the same icon and concurrent sessions are visually distinguishable on the watch.
$emojis = @(
    'rocket','dolphin','octopus','owl','penguin','fox_face','panda_face','koala',
    'unicorn_face','dragon_face','crab','whale','butterfly','bee','mushroom','cactus',
    'cherries','pineapple','avocado','peach','coffee','beer','cake','pizza',
    'balloon','crown','gem','comet','rainbow','volcano','ferris_wheel','tent'
)
$tags = @()
if ($hook -and $hook.session_id) {
    $hex = ($hook.session_id -replace '-','').Substring(0, 8)
    $idx = [Convert]::ToUInt32($hex, 16) % $emojis.Length
    $tags += $emojis[$idx]
}
if ($extraTag) { $tags += $extraTag }

$payloadObj = @{
    topic   = $cfg.topic
    title   = "[$device] $project"
    message = $summary
    click   = "file:///$($cwd -replace '\\','/')"
}
if ($tags.Count -gt 0) { $payloadObj.tags = $tags }
if ($priority)         { $payloadObj.priority = $priority }
$payload = $payloadObj | ConvertTo-Json -Compress

try {
    Invoke-RestMethod -Uri $cfg.server -Method Post -Body $payload `
        -ContentType 'application/json; charset=utf-8' -TimeoutSec 5 | Out-Null
} catch {
    [Console]::Error.WriteLine("[notify] push failed: $($_.Exception.Message)")
}
exit 0
