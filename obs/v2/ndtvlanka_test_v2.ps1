# NDTV LANKA isolated V2 fixture tests. No credentials, OBS, network or public writes.
[CmdletBinding()] param()
$ErrorActionPreference = 'Stop'
$gen = Join-Path $PSScriptRoot 'ndtvlanka_generate_preview_v2.ps1'
$pub = Join-Path $PSScriptRoot 'ndtvlanka_publish_epg_v2.ps1'
if (Test-Path (Join-Path $PSScriptRoot 'production.enabled')) { throw 'Run tests in a non-activated stage only.' }
$dir = Join-Path ([IO.Path]::GetTempPath()) ('ndtvlanka-v2-test-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir | Out-Null
$snap = Join-Path $dir 'snapshot.json'
$xml = Join-Path $dir 'guide.xml'
$event = Join-Path $dir 'event.json'
$map = Join-Path $dir 'movie-map.json'
$utf8 = [Text.UTF8Encoding]::new($false)
function Save-Json($obj,[string]$path) { [IO.File]::WriteAllText($path,($obj | ConvertTo-Json -Depth 8),$utf8) }
function Assert($condition,[string]$label) {
    if (-not $condition) { throw "FAIL: $label" }
}
function New-Snapshot([string]$mode) {
    $now = [DateTimeOffset]::UtcNow
    $isMovie = $mode -ceq 'MOVIES'
    return @{
        schema_version=1; channel_id='NDTVLANKA.lk'; status='observed'; scene='Scene'
        mode=$mode; observed_epoch=$now.ToUnixTimeSeconds(); observed_utc=$now.ToString('o')
        active_onair=$(if($isMovie){''}else{$mode}); onair_visible=$true
        movies_visible=$isMovie; movie_state=$(if($isMovie){'playing'}else{'stopped'})
        movie_title='Fixture Movie (2027)'; duration_ms=7200000; cursor_ms=60000
        video_ad_visible=$false; announcement_detection='available'; announcement_visible=$false
    }
}
function Invoke-Preview($s) {
    Save-Json $s $snap
    & $gen -SnapshotPath $snap -OutputPath $xml -MovieTitlesPath $map -EventMetadataPath $event | Out-Null
    $d = New-Object System.Xml.XmlDocument
    $d.Load($xml)
    Assert ($d.SelectSingleNode('/tv/channel').GetAttribute('id') -ceq 'NDTVLANKA.lk') 'channel id'
    Assert ($d.SelectNodes('/tv/programme').Count -eq 1) 'one programme'
    return ,$d
}
function Verify-Titles($d,[string]$en,[string]$ta) {
    $p = $d.SelectSingleNode('/tv/programme')
    Assert ($p.SelectSingleNode("title[@lang='en']").InnerText -ceq $en) 'English title'
    Assert ($p.SelectSingleNode("title[@lang='ta']").InnerText -ceq $ta) 'Tamil title'
    Assert ($p.GetAttribute('start') -match '^\d{14} \+0000$') 'UTC start'
    Assert ($p.GetAttribute('stop') -match '^\d{14} \+0000$') 'UTC stop'
    Assert ([string]::CompareOrdinal($p.GetAttribute('stop'),$p.GetAttribute('start')) -gt 0) 'positive interval'
}
function Reject($s,[string]$label) {
    $before = (Get-FileHash -LiteralPath $xml).Hash
    $failed = $false
    try { $null = Invoke-Preview $s } catch { $failed = $true }
    Assert $failed "$label rejected"
    Assert ((Get-FileHash -LiteralPath $xml).Hash -eq $before) "$label preserves prior XML"
    Write-Host "PASS: $label"
}
try {
    Save-Json @{'Fixture Movie (2027)'='சோதனைத் திரைப்படம்'} $map
    $d = Invoke-Preview (New-Snapshot 'MOVIES')
    Verify-Titles $d 'Fixture Movie (2027)' 'சோதனைத் திரைப்படம்'
    Write-Host 'PASS: MOVIES bilingual mapping'
    $modes = @(
        @('LIVE','Live broadcast','நேரடி ஒளிபரப்பு'),
        @('DRONE LIVE','Drone live broadcast','வான்வழி நேரடி ஒளிபரப்பு'),
        @('LOOP','Repeat broadcast','மீள் ஒளிபரப்பு'),
        @('Stay Tuned','Stay Tuned','தொடர்ந்து இணைந்திருங்கள்')
    )
    foreach ($row in $modes) {
        $s = New-Snapshot $row[0]
        $d = Invoke-Preview $s
        Verify-Titles $d $row[1] $row[2]
        $p = $d.SelectSingleNode('/tv/programme')
        $stop = [DateTimeOffset]::FromUnixTimeSeconds($s.observed_epoch).AddMinutes(15).ToString('yyyyMMddHHmmss',[Globalization.CultureInfo]::InvariantCulture)+' +0000'
        Assert ($p.GetAttribute('stop') -ceq $stop) 'rolling expiry of 15 min'
        Write-Host "PASS: $($row[0])"
    }
    $now = [DateTimeOffset]::UtcNow
    $meta = @{enabled=$true; mode='LIVE'; title_en='Festival & Culture'; title_ta='திருவிழா & கலாச்சாரம்'; valid_from_utc=$now.AddMinutes(-2).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'"); valid_until_utc=$now.AddMinutes(8).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")}
    Save-Json $meta $event
    $d = Invoke-Preview (New-Snapshot 'LIVE')
    Verify-Titles $d $meta.title_en $meta.title_ta
    $stop = $now.AddMinutes(8).ToString('yyyyMMddHHmmss',[Globalization.CultureInfo]::InvariantCulture)+' +0000'
    Assert ($d.tv.programme.stop -ceq $stop) 'metadata expiry cap'
    Write-Host 'PASS: approved bilingual event, XML escaping and expiry'
    $d = Invoke-Preview (New-Snapshot 'DRONE LIVE')
    Verify-Titles $d 'Drone live broadcast' 'வான்வழி நேரடி ஒளிபரப்பு'
    $meta.valid_from_utc=$now.AddMinutes(-10).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
    $meta.valid_until_utc=$now.AddMinutes(-1).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
    Save-Json $meta $event
    $d = Invoke-Preview (New-Snapshot 'LIVE')
    Verify-Titles $d 'Live broadcast' 'நேரடி ஒளிபரப்பு'
    [IO.File]::WriteAllText($event,'{broken json',$utf8)
    $d = Invoke-Preview (New-Snapshot 'LIVE')
    Verify-Titles $d 'Live broadcast' 'நேரடி ஒளிபரப்பு'
    Write-Host 'PASS: wrong-mode, expired and malformed event fallback'
    foreach($mode in @('UNKNOWN','CONFLICT','AD_BREAK','TRANSITION','MOVIES_PAUSED')) { Reject (New-Snapshot $mode) $mode }
    $s = New-Snapshot 'LIVE'; $s.observed_epoch -= 120; Reject $s 'stale snapshot'
    $s = New-Snapshot 'LIVE'; $s.active_onair='LIVE | LOOP'; Reject $s 'multiple sources'
    $s = New-Snapshot 'LIVE'; $s.video_ad_visible=$true; Reject $s 'video ad'
    $s = New-Snapshot 'LIVE'; $s.announcement_visible=$true; Reject $s 'announcement'
    $s = New-Snapshot 'LIVE'; $s.announcement_detection='unverified'; Reject $s 'unverified announcement detection'
    $s = New-Snapshot 'MOVIES'; $s.cursor_ms=$s.duration_ms; Reject $s 'invalid movie timing'
    $blocked=$false
    try { & $pub -Publish } catch { $blocked=($_.Exception.Message -like 'V2 not activated*') }
    Assert $blocked 'publisher activation lock'
    Write-Host 'PASS: publisher activation lock'
    Write-Host 'ALL V2 FIXTURE TESTS PASSED' -ForegroundColor Green
} finally {
    Remove-Item -LiteralPath $dir -Recurse -Force
}
