# NDTV LANKA V2 local XMLTV preview from the OBS JSON snapshot.
# Windows PowerShell 5.1. No network, token, OBS changes or GitHub publication.
[CmdletBinding()]
param(
    [string]$SnapshotPath = (Join-Path $env:USERPROFILE 'ndtvlanka_epg_snapshot.json'),
    [string]$OutputPath = (Join-Path $env:USERPROFILE 'ndtvlanka_epg_preview_v2.xml'),
    [string]$MovieTitlesPath = (Join-Path $env:USERPROFILE 'ndtvlanka_movie_titles.json'),
    [string]$EventMetadataPath = (Join-Path $env:USERPROFILE 'ndtvlanka_live_event.json')
)
$ErrorActionPreference = 'Stop'
$invariant = [Globalization.CultureInfo]::InvariantCulture
function Read-JsonFile([string]$Path) {
    for ($i = 0; $i -lt 5; $i++) {
        try { return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop) }
        catch {
            if ($i -eq 4) { throw }
            Start-Sleep -Milliseconds 200
        }
    }
}
function XmlTvTime([DateTimeOffset]$Time) {
    return $Time.ToUniversalTime().ToString('yyyyMMddHHmmss', $invariant) + ' +0000'
}
function Write-LangElement($Writer, [string]$Name, [string]$Lang, [string]$Value) {
    if ([string]::IsNullOrWhiteSpace($Value)) { return }
    $Writer.WriteStartElement($Name)
    $Writer.WriteAttributeString('lang', $Lang)
    $Writer.WriteString($Value)
    $Writer.WriteEndElement()
}
function Parse-Utc([string]$Value) {
    return [DateTimeOffset]::ParseExact($Value, "yyyy-MM-dd'T'HH:mm:ss'Z'", $invariant, [Globalization.DateTimeStyles]::AssumeUniversal)
}
$data = Read-JsonFile $SnapshotPath
if ($data.schema_version -ne 1 -or $data.channel_id -cne 'NDTVLANKA.lk') { throw 'Unexpected snapshot schema or channel.' }
if ($data.status -ne 'observed' -or $data.announcement_detection -cne 'available' -or $data.announcement_visible -ne $false -or $data.video_ad_visible -ne $false) { throw 'OBS snapshot is invalid or programme is obscured.' }
$observed = [DateTimeOffset]::FromUnixTimeSeconds([long]$data.observed_epoch)
$age = ([DateTimeOffset]::UtcNow - $observed).TotalSeconds
if ($age -gt 30 -or $age -lt -10) { throw "OBS snapshot is stale or system clock is incorrect (age: $age seconds)." }

$en = ''; $ta = ''; $catEn = ''; $catTa = ''; $descEn = ''; $descTa = ''
$start = $observed; $stop = $null; $programme = $false
switch -CaseSensitive ([string]$data.mode) {
    'MOVIES' {
        if ($data.movies_visible -ne $true -or $data.active_onair -ne '') { throw 'Movie visibility is inconsistent.' }
        $duration = [long]$data.duration_ms
        $cursor = [long]$data.cursor_ms
        if ($data.movie_state -ne 'playing' -or $duration -le 0 -or $cursor -lt 0 -or $cursor -ge $duration -or [string]::IsNullOrWhiteSpace($data.movie_title)) {
            throw 'Movie metadata unavailable or playback timing invalid.'
        }
        $en = [string]$data.movie_title
        # Optional approved Tamil title dictionary: keys exactly equal VLC title.
        if (Test-Path -LiteralPath $MovieTitlesPath -PathType Leaf) {
            $mapping = Read-JsonFile $MovieTitlesPath
            $match = $mapping.PSObject.Properties | Where-Object { $_.Name -ceq $en } | Select-Object -First 1
            if ($null -ne $match -and $match.Value -is [string]) { $ta = $match.Value }
        }
        $start = $observed.AddSeconds(-[Math]::Ceiling($cursor / 1000.0))
        $stop = $observed.AddSeconds([Math]::Ceiling(($duration - $cursor) / 1000.0))
        $catEn = 'Movie'; $catTa = 'திரைப்படம்'
        $descEn = 'Estimated times from VLC playback. Pauses and interruptions may change the broadcast times.'
        $descTa = 'VLC ஒளிபரப்புத் தகவலை அடிப்படையாகக் கொண்ட மதிப்பீட்டு நேரம். இடைவேளைகளால் நேரம் மாறலாம்.'
        $programme = $true
    }
    'LIVE' { $en='Live broadcast'; $ta='நேரடி ஒளிபரப்பு'; $catEn='Live'; $catTa='நேரலை'; $programme=$true }
    'DRONE LIVE' { $en='Drone live broadcast'; $ta='வான்வழி நேரடி ஒளிபரப்பு'; $catEn='Drone Live'; $catTa='வான்வழி நேரலை'; $programme=$true }
    'LOOP' { $en='Repeat broadcast'; $ta='மீள் ஒளிபரப்பு'; $catEn='Repeat'; $catTa='மீள் ஒளிபரப்பு'; $programme=$true }
    'Stay Tuned' { $en='Stay Tuned'; $ta='தொடர்ந்து இணைந்திருங்கள்'; $catEn='Intermission'; $catTa='இடைவேளை'; $programme=$true }
    'AD_BREAK' { throw 'Advertisement break: retain the previous programme; retry after the break.' }
    'TRANSITION' { throw 'Announcement transition: retain the previous programme; retry after the transition.' }
    'MOVIES_PAUSED' { throw 'Movie paused: retain previous programme; retry after playback resumes.' }
    default { throw "Unsupported or ambiguous mode: $($data.mode)" }
}
if ($programme -and $data.mode -ne 'MOVIES') {
    if ($data.onair_visible -ne $true -or $data.active_onair -cne $data.mode) {
        throw 'ONAIR mode is not uniquely visible.'
    }
    # A rolling 15-minute guide validity window, NOT an asserted event duration.
    $stop = $observed.AddMinutes(15)
    $descEn = "OBS mode: $($data.mode). Start is first observed in the guide; stop is a rolling guide validity estimate, not the actual event end."
    $descTa = 'OBS மூலம் கண்டறியப்பட்ட ஒளிபரப்பு. ஆரம்பம் EPG கண்டறிந்த நேரம்; முடிவு EPG செல்லுபடியாகும் மதிப்பீடு மட்டுமே, உண்மையான நிகழ்ச்சி முடிவு அல்ல.'
    # Only explicitly approved, time-limited metadata for the exact active mode.
    if ($data.mode -cne 'Stay Tuned' -and (Test-Path -LiteralPath $EventMetadataPath -PathType Leaf)) {
        try {
            $event = Read-JsonFile $EventMetadataPath
            if ($event.enabled -is [bool] -and $event.enabled -eq $true -and $event.mode -ceq $data.mode) {
                $from = Parse-Utc ([string]$event.valid_from_utc)
                $until = Parse-Utc ([string]$event.valid_until_utc)
                if ($until -le $from -or ($until-$from).TotalHours -gt 48) { throw 'Event title validity must be within 48 hours.' }
                if ($observed -ge $from -and $observed -lt $until) {
                    if ($event.title_en -isnot [string] -or $event.title_ta -isnot [string] -or [string]::IsNullOrWhiteSpace($event.title_en) -or [string]::IsNullOrWhiteSpace($event.title_ta) -or $event.title_en.Length -gt 300 -or $event.title_ta.Length -gt 300) { throw 'Both approved event titles are required (max 300 chars each).' }
                    [void][System.Xml.XmlConvert]::VerifyXmlChars($event.title_en)
                    [void][System.Xml.XmlConvert]::VerifyXmlChars($event.title_ta)
                    $planned = $null
                    if (-not [string]::IsNullOrWhiteSpace($event.planned_end_utc)) {
                        $planned = Parse-Utc ([string]$event.planned_end_utc)
                        if ($planned -le $from -or $planned -gt $until) { throw 'Planned end must lie within metadata validity.' }
                    }
                    $en = $event.title_en.Trim(); $ta = $event.title_ta.Trim()
                    if ($until -lt $stop) { $stop = $until }
                    # Do not claim the planned end is the actual end.
                    if ($null -ne $planned -and $planned -gt $observed -and $planned -lt $stop) { $stop = $planned }
                    $descEn += ' Event title supplied by the broadcaster.'
                    $descTa += ' நிகழ்ச்சிப் பெயர் ஒளிபரப்பாளரால் வழங்கப்பட்டது.'
                }
            }
        } catch {
            Write-Warning 'Optional event metadata is invalid; using generic bilingual mode title.'
        }
    }
}


# Prevent accidental replacement of the snapshot or title-map inputs.
$dest = [IO.Path]::GetFullPath($OutputPath)
foreach ($inputPath in @($SnapshotPath, $MovieTitlesPath, $EventMetadataPath)) {
    if ($dest -ieq [IO.Path]::GetFullPath($inputPath)) { throw 'Output path must differ from the inputs.' }
}
if ([IO.Path]::GetExtension($dest) -ine '.xml') { throw 'Output must have an .xml extension.' }
$tmp = $dest + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
$settings = New-Object System.Xml.XmlWriterSettings
$settings.Encoding = [System.Text.UTF8Encoding]::new($false)
$settings.Indent = $true
$settings.CloseOutput = $true
try {
    $writer = [System.Xml.XmlWriter]::Create($tmp, $settings)
    try {
        $writer.WriteStartDocument()
        $writer.WriteStartElement('tv')
        $writer.WriteAttributeString('generator-info-name','NDTV LANKA OBS EPG V2')
        $writer.WriteStartElement('channel')
        $writer.WriteAttributeString('id','NDTVLANKA.lk')
        Write-LangElement $writer 'display-name' 'en' 'NDTV LANKA'
        Write-LangElement $writer 'display-name' 'ta' 'NDTV LANKA தொலைக்காட்சி'
        $writer.WriteStartElement('icon')
        $writer.WriteAttributeString('src','https://www.ndtvlanka.lk/wp-content/uploads/2026/10/NDTVLANKA-LOGO-PNG-1.png')
        $writer.WriteEndElement()
        $writer.WriteEndElement()
        if ($programme) {
            $writer.WriteStartElement('programme')
            $writer.WriteAttributeString('channel','NDTVLANKA.lk')
            $writer.WriteAttributeString('start',(XmlTvTime $start))
            if ($null -ne $stop) { $writer.WriteAttributeString('stop',(XmlTvTime $stop)) }
            Write-LangElement $writer 'title' 'ta' $ta
            Write-LangElement $writer 'title' 'en' $en
            Write-LangElement $writer 'desc' 'ta' $descTa
            Write-LangElement $writer 'desc' 'en' $descEn
            Write-LangElement $writer 'category' 'ta' $catTa
            Write-LangElement $writer 'category' 'en' $catEn
            $writer.WriteEndElement()
        }
        $writer.WriteEndElement()
        $writer.WriteEndDocument()
    } finally { $writer.Dispose() }
    # Validate the complete document before replacing the output.
    $check = New-Object System.Xml.XmlDocument
    $check.Load($tmp)
    if ($check.tv.channel.id -ne 'NDTVLANKA.lk' -or $check.tv.programme.channel -ne 'NDTVLANKA.lk') { throw 'XMLTV check failed.' }
    if ([IO.File]::Exists($dest)) { [IO.File]::Replace($tmp,$dest,[System.Management.Automation.Language.NullString]::Value) }
    else { [IO.File]::Move($tmp,$dest) }
} finally {
    if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) }
}
Write-Host "XMLTV preview created: $dest"
Write-Host "Mode: $($data.mode) | Title: $en"
if ($data.mode -eq 'MOVIES' -and [string]::IsNullOrWhiteSpace($ta)) { Write-Host 'Tamil movie title not mapped; original title retained.' }
Write-Host 'Local preview only. Nothing uploaded.'
