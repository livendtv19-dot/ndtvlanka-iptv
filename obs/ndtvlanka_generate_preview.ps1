# NDTV LANKA local XMLTV preview from the OBS JSON snapshot.
# Windows PowerShell 5.1. No network, token, OBS changes or GitHub publication.
[CmdletBinding()]
param(
    [string]$SnapshotPath = (Join-Path $env:USERPROFILE 'ndtvlanka_epg_snapshot.json'),
    [string]$OutputPath = (Join-Path $env:USERPROFILE 'ndtvlanka_epg_preview.xml'),
    [string]$MovieTitlesPath = (Join-Path $env:USERPROFILE 'ndtvlanka_movie_titles.json')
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
$data = Read-JsonFile $SnapshotPath
if ($data.schema_version -ne 1 -or $data.channel_id -cne 'NDTVLANKA.lk') { throw 'Unexpected snapshot schema or channel.' }
if ($data.status -ne 'observed') { throw 'OBS snapshot is not a valid observation.' }
$observed = [DateTimeOffset]::FromUnixTimeSeconds([long]$data.observed_epoch)
$age = ([DateTimeOffset]::UtcNow - $observed).TotalSeconds
if ($age -gt 30 -or $age -lt -10) { throw "OBS snapshot is stale or system clock is incorrect (age: $age seconds)." }

$en = ''; $ta = ''; $catEn = ''; $catTa = ''; $descEn = ''; $descTa = ''
$start = $observed; $stop = $null; $programme = $false
switch -CaseSensitive ([string]$data.mode) {
    'MOVIES' {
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
    'DRONE LIVE' { $en='Drone live broadcast'; $ta='வான்வழி நேரடி ஒளிபரப்பு'; $catEn='Live'; $catTa='நேரலை'; $programme=$true }
    'LOOP' { $en='Repeat broadcast'; $ta='மீள் ஒளிபரப்பு'; $catEn='Repeat'; $catTa='மீள் ஒளிபரப்பு'; $programme=$true }
    'Stay Tuned' { $en='Stay Tuned'; $ta='காத்திருங்கள்'; $programme=$true }
    'AD_BREAK' { throw 'Advertisement break: retain the previous programme; retry after the break.' }
    'TRANSITION' { throw 'Announcement transition: retain the previous programme; retry after the transition.' }
    'MOVIES_PAUSED' { throw 'Movie paused: retain previous programme; retry after playback resumes.' }
    default { throw "Unsupported or ambiguous mode: $($data.mode)" }
}
if ($programme -and $data.mode -ne 'MOVIES') {
    $descEn = 'Current mode observed by OBS. Exact event title and broadcast start/end are not available.'
    $descTa = 'OBS இல் தற்போது கண்டறியப்பட்ட ஒளிபரப்பு வகை. நிகழ்ச்சியின் துல்லியமான பெயரும் ஆரம்ப, முடிவு நேரமும் கிடைக்கவில்லை.'
}

# Prevent accidental replacement of the snapshot or title-map inputs.
$dest = [IO.Path]::GetFullPath($OutputPath)
foreach ($inputPath in @($SnapshotPath, $MovieTitlesPath)) {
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
        $writer.WriteAttributeString('generator-info-name','NDTV LANKA local OBS preview')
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
