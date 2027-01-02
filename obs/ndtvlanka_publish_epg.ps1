# NDTV LANKA: publish a validated current-movie XMLTV preview to a separate public file.
# Windows PowerShell 5.1. No OBS controls, no other repositories or schedule changes.
[CmdletBinding()]
param([switch]$Publish)
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:LOCALAPPDATA 'NDTVLANKA\EPG'
$snapshot = Join-Path $env:USERPROFILE 'ndtvlanka_epg_snapshot.json'
$generator = Join-Path $PSScriptRoot 'ndtvlanka_generate_preview.ps1'
$secretFile = Join-Path $root 'github_token.dpapi'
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
$work = Join-Path $root ('run-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work -Force | Out-Null
try {
    $capture = Get-Snapshot
    $d = $capture.Data
    if ($d.mode -cne 'MOVIES' -or $d.movie_state -cne 'playing' -or $d.announcement_detection -cne 'available' -or $d.announcement_visible -or $d.video_ad_visible) {
        Write-Host "SKIP: mode $($d.mode); only confirmed movie playback is enabled during this pilot."
        return
    }
    $frozen = Join-Path $work 'snapshot.json'
    $candidate = Join-Path $work 'candidate.xml'
    [IO.File]::WriteAllText($frozen,$capture.Raw,[System.Text.UTF8Encoding]::new($false))
    & $generator -SnapshotPath $frozen -OutputPath $candidate
    $bytes = [IO.File]::ReadAllBytes($candidate)
    $xmlText = [System.Text.Encoding]::UTF8.GetString($bytes)
    $doc = Read-Xml $xmlText
    $new = Get-Programme $doc
    if ($new.Stop -le [DateTime]::UtcNow) { throw 'Programme end is already in the past.' }
    $entitle = $new.Node.SelectSingleNode("title[@lang='en']")
    if ($null -eq $entitle -or $entitle.InnerText -cne [string]$d.movie_title) { throw 'Movie title validation failed.' }
    Write-Host "READY: $($entitle.InnerText) | epg/ndtvlanka-live.xml"
    if (-not $Publish) { Write-Host 'DRY RUN: no GitHub write.'; return }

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
            $sameTimes = [Math]::Abs(($old.Start - $new.Start).TotalSeconds) -lt 120 -and [Math]::Abs(($old.Stop - $new.Stop).TotalSeconds) -lt 120
            if ($sameChannel -and $sameProgramme -and $sameTimes -and $old.Stop -gt [DateTime]::UtcNow) {
                Write-Host 'NO CHANGE: current public guide is already up to date.'
                return
            }
        } catch { Write-Host 'Existing EPG needs replacement with validated current movie data.' }
    }
    # Recheck observation before PUT: a programme may have changed during the API call.
    $latest = (Get-Snapshot).Data
    if ($latest.mode -cne 'MOVIES' -or $latest.movie_state -cne 'playing' -or $latest.announcement_detection -cne 'available' -or $latest.announcement_visible -or $latest.video_ad_visible -or $latest.movie_title -cne $d.movie_title -or [long]$latest.cursor_ms -lt [long]$d.cursor_ms -or [long]$latest.duration_ms -ne [long]$d.duration_ms) {
        Write-Host 'SKIP: playback changed during preparation.'
        return
    }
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
