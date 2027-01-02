# NDTV LANKA: V2 publisher: validated movies and live modes to the existing live feed.
# Windows PowerShell 5.1. No OBS controls, no other repositories or schedule changes.
[CmdletBinding()]
param([switch]$Publish)
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:LOCALAPPDATA 'NDTVLANKA\EPG'
$snapshot = Join-Path $env:USERPROFILE 'ndtvlanka_epg_snapshot.json'
$generator = Join-Path $PSScriptRoot 'ndtvlanka_generate_preview_v2.ps1'
$secretFile = Join-Path $root 'github_token.dpapi'
$eventPath = Join-Path $env:USERPROFILE 'ndtvlanka_live_event.json'
if ($Publish -and -not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'production.enabled') -PathType Leaf)) { throw 'V2 not activated. Run dry-run tests first; no GitHub write.' }
$repo = 'livendtv19-dot/ndtvlanka-iptv'
$api = 'https://api.github.com/repos/' + $repo + '/contents/epg/ndtvlanka-live.xml'
$token = $null; $headers = $null; $secret = $null; $ptr = [IntPtr]::Zero
if (-not (Test-Path -LiteralPath $generator -PathType Leaf)) { throw 'Preview generator must be in the same folder as this script.' }

function Get-Snapshot {
    for ($i=0; $i -lt 5; $i++) {
        try {
            $raw = Get-Content -LiteralPath $snapshot -Raw -Encoding UTF8
            $d = $raw | ConvertFrom-Json -ErrorAction Stop
            $age = ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - [long]$d.observed_epoch)
            if ($d.schema_version -ne 1 -or $d.channel_id -cne 'NDTVLANKA.lk' -or $d.status -ne 'observed' -or $age -gt 30 -or $age -lt -10) { throw 'Snapshot not valid or fresh.' }
            return @{ Raw=$raw; Data=$d }
        } catch {
            if ($i -eq 4) { throw }
            Start-Sleep -Milliseconds 200
        }
    }
}
function Test-Mode($d) {
    if ($d.announcement_detection -cne 'available' -or $d.announcement_visible -ne $false -or $d.video_ad_visible -ne $false) { return $false }
    if ($d.mode -ceq 'MOVIES') { return ($d.movies_visible -eq $true -and $d.movie_state -ceq 'playing' -and $d.active_onair -ceq '') }
    if (@('LIVE','DRONE LIVE','LOOP','Stay Tuned') -ccontains $d.mode) {
        return ($d.onair_visible -eq $true -and $d.active_onair -ceq $d.mode)
    }
    return $false
}
function Get-OptionalHash([string]$Path) {
    if (Test-Path -LiteralPath $Path -PathType Leaf) { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
    return ''
}
function Read-Xml([string]$XmlText) {
    if ($XmlText -match '<!DOCTYPE') { throw 'Unexpected XML DTD.' }
    $doc = New-Object System.Xml.XmlDocument
    $doc.XmlResolver = $null
    $doc.LoadXml($XmlText)
    return ,$doc
}
function Read-Time([string]$Value) {
    if ($Value -notmatch '^(\d{14}) \+0000$') { throw 'Invalid UTC XMLTV timestamp.' }
    return [DateTime]::ParseExact($Matches[1], 'yyyyMMddHHmmss', [Globalization.CultureInfo]::InvariantCulture, ([Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal))
}
function Get-Programme($doc) {
    $nodes = $doc.SelectNodes('/tv/programme')
    if ($nodes.Count -ne 1 -or $nodes.Item(0).GetAttribute('channel') -cne 'NDTVLANKA.lk') { throw 'Expected exactly one matching programme.' }
    $p = $nodes.Item(0)
    $start = Read-Time ($p.GetAttribute('start'))
    $stop = Read-Time ($p.GetAttribute('stop'))
    if ($stop -le $start) { throw 'Invalid programme interval.' }
    return @{ Node=$p; Start=$start; Stop=$stop }
}
function Invoke-GitHub([string]$Method,[string]$Uri,[string]$Body) {
    try {
        $argsMap = @{ Method=$Method; Uri=$Uri; Headers=$headers; TimeoutSec=30; ErrorAction='Stop'; UseBasicParsing=$true }
        if ($Body) { $argsMap.Body=$Body; $argsMap.ContentType='application/json' }
        return Invoke-RestMethod @argsMap
    } catch {
        $response = $_.Exception.Response
        $status = if ($response) { [int]$response.StatusCode } else { 0 }
        if ($Method -eq 'GET' -and $status -eq 404) { return $null }
        throw "GitHub API request failed (HTTP $status). No token displayed. Retry only after checking status."
    }
}
$work = Join-Path $root ('v2-run-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work -Force | Out-Null
try {
    $capture = Get-Snapshot
    $d = $capture.Data
    if (-not (Test-Mode $d)) {
        Write-Host "SKIP: mode $($d.mode); retain the previous programme during ambiguous or interrupted playback."
        return
    }
    $frozen = Join-Path $work 'snapshot.json'
    $candidate = Join-Path $work 'candidate.xml'
    [IO.File]::WriteAllText($frozen,$capture.Raw,[System.Text.UTF8Encoding]::new($false))
    $eventCopy = Join-Path $work 'event.json'
    $eventHash = Get-OptionalHash $eventPath
    if ($eventHash) {
        Copy-Item -LiteralPath $eventPath -Destination $eventCopy
        if ((Get-OptionalHash $eventCopy) -cne $eventHash) { Write-Host 'SKIP: event metadata changed during read.'; return }
    }
    & $generator -SnapshotPath $frozen -OutputPath $candidate -EventMetadataPath $eventCopy
    $bytes = [IO.File]::ReadAllBytes($candidate)
    $xmlText = [System.Text.Encoding]::UTF8.GetString($bytes)
    $doc = Read-Xml $xmlText
    $new = Get-Programme $doc
    if ($new.Stop -le [DateTime]::UtcNow) { throw 'Programme end is already in the past.' }
    $entitle = $new.Node.SelectSingleNode("title[@lang='en']")
    $tatitle = $new.Node.SelectSingleNode("title[@lang='ta']")
    if ($null -eq $entitle -or [string]::IsNullOrWhiteSpace($entitle.InnerText)) { throw 'English title validation failed.' }
    if ($d.mode -ceq 'MOVIES' -and $entitle.InnerText -cne [string]$d.movie_title) { throw 'Movie title validation failed.' }
    if ($d.mode -cne 'MOVIES' -and ($null -eq $tatitle -or [string]::IsNullOrWhiteSpace($tatitle.InnerText))) { throw 'Tamil title validation failed.' }
    Write-Host "READY: $($entitle.InnerText) | epg/ndtvlanka-live.xml"
    if (-not $Publish) { Write-Host $xmlText; Write-Host 'DRY RUN: no GitHub read or write, no token access.'; return }

    $secret = (Get-Content -LiteralPath $secretFile -Raw -Encoding ASCII).Trim() | ConvertTo-SecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)
    $token = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
    if ($token -notmatch '^github_pat_[A-Za-z0-9_]+$') { throw 'Invalid stored token format.' }
    $headers = @{Authorization="Bearer $token"; Accept='application/vnd.github+json'; 'X-GitHub-Api-Version'='2026-03-10'}
    $remote = Invoke-GitHub 'GET' ($api + '?ref=main') ''
    if ($remote) {
        if ($remote.type -ne 'file' -or -not $remote.sha -or $remote.encoding -ne 'base64') { throw 'Unexpected GitHub content response.' }
        $oldText = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([string]$remote.content))
        try {
            $oldDoc = Read-Xml $oldText
            $old = Get-Programme $oldDoc
            $sameChannel = $oldDoc.SelectSingleNode('/tv/channel').OuterXml -ceq $doc.SelectSingleNode('/tv/channel').OuterXml
            $sameProgramme = $old.Node.InnerXml -ceq $new.Node.InnerXml
            if ($d.mode -ceq 'MOVIES') {
                $sameTimes = [Math]::Abs(($old.Start - $new.Start).TotalSeconds) -lt 120 -and [Math]::Abs(($old.Stop - $new.Stop).TotalSeconds) -lt 120
                if ($sameChannel -and $sameProgramme -and $sameTimes -and $old.Stop -gt [DateTime]::UtcNow) {
                    Write-Host 'NO CHANGE: current public guide is already up to date.'
                    return
                }
            } elseif ($sameChannel -and $sameProgramme -and $old.Stop -gt [DateTime]::UtcNow -and $old.Start -le $new.Start) {
                # Preserve first observed start while the same valid programme is published.
                # Refresh rolling end only once fewer than 5 minutes remain or a shorter
                # metadata deadline requires an earlier expiry.
                if (($old.Stop - [DateTime]::UtcNow).TotalMinutes -gt 5 -and $old.Stop -le $new.Stop) {
                    Write-Host 'NO CHANGE: live guide remains valid.'
                    return
                }
                $new.Node.SetAttribute('start', $old.Node.GetAttribute('start'))
                $bytes = [System.Text.Encoding]::UTF8.GetBytes($doc.OuterXml)
            }
        } catch { Write-Host 'Existing EPG needs replacement with validated current programme data.' }
    }
    # Recheck observation before PUT: a programme may have changed during the API call.
    $latest = (Get-Snapshot).Data
    if (-not (Test-Mode $latest) -or $latest.mode -cne $d.mode) {
        Write-Host 'SKIP: broadcast mode changed during preparation.'
        return
    }
    if ($d.mode -ceq 'MOVIES' -and ($latest.movie_title -cne $d.movie_title -or [long]$latest.cursor_ms -lt [long]$d.cursor_ms -or [long]$latest.duration_ms -ne [long]$d.duration_ms)) {
        Write-Host 'SKIP: playback changed during preparation.'
        return
    }
    if ($d.mode -cne 'MOVIES' -and ((Get-OptionalHash $eventPath) -cne $eventHash)) {
        Write-Host 'SKIP: event metadata changed during preparation.'
        return
    }
    if ($new.Stop -le [DateTime]::UtcNow) { Write-Host 'SKIP: candidate expired during preparation.'; return }
    $body = @{message='Update NDTV LANKA current programme EPG'; content=[Convert]::ToBase64String($bytes); branch='main'}
    if ($remote) { $body.sha = $remote.sha }
    $result = Invoke-GitHub 'PUT' $api ($body | ConvertTo-Json -Compress)
    if (-not $result.commit.sha) { throw 'GitHub did not return a commit SHA; verify before retrying.' }
    Write-Host "PUBLISHED: $($result.commit.sha)" -ForegroundColor Green
    Write-Host "https://raw.githubusercontent.com/$repo/main/epg/ndtvlanka-live.xml"
} finally {
    $headers = $null
    $token = $null
    if ($ptr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    if ($secret) { $secret.Dispose() }
    # Remove only this invocation's own uniquely named temporary files/directory.
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
