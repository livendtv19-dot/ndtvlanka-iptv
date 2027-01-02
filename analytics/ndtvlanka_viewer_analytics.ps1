# NDTV LANKA: private aggregate viewer analytics, Windows PowerShell 5.1.
# No OBS, EPG, playlist, GitHub, stream management or raw viewer identifiers.
[CmdletBinding()]
param(
    [ValidateSet('SelfTest','Discover','Collect')][string]$Mode='SelfTest',
    [string]$ResourceHash=''
)
$ErrorActionPreference='Stop'
$root=Join-Path $env:LOCALAPPDATA 'NDTVLANKA\ViewerAnalytics'
$keyPath=Join-Path $root 'cdn_key.dpapi'
$apiBase='https://api.5centscdn.com/v2/analytics/traffic/'
function Get-Count($value,[string]$label) {
    if ($null -eq $value -or $value -is [bool] -or $value -is [array] -or $value -is [pscustomobject]) { throw "Missing or invalid metric: $label" }
    $n=[decimal]0
    if (-not [decimal]::TryParse([string]$value,[Globalization.NumberStyles]::Number,[Globalization.CultureInfo]::InvariantCulture,[ref]$n) -or $n -lt 0 -or $n -gt [long]::MaxValue -or $n -ne [Math]::Truncate($n)) { throw "Invalid metric: $label" }
    return [long]$n
}
function Convert-Metrics($obj) {
    return [ordered]@{
        bandwidth_bytes=(Get-Count $obj.traffic.bytes 'traffic.bytes')
        requests=(Get-Count $obj.requests.count 'requests.count')
        unique_visitors=(Get-Count $obj.unique_visitors.count 'unique_visitors.count')
    }
}
function Referrer-Domain([string]$value) {
    $value=$value.Trim()
    if ($value -in @('','-','direct','unknown','none','(direct)','(none)')) { return '(direct/unknown)' }
    $uri=$null
    if (-not [Uri]::TryCreate($value,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -notin @('http','https')) {
        if ($value -notmatch '^[A-Za-z0-9.-]+$') { return $null }
        if (-not [Uri]::TryCreate(('https://'+$value),[UriKind]::Absolute,[ref]$uri)) { return $null }
    }
    if ($uri.HostNameType -ne [UriHostNameType]::Dns -or $uri.Host -notmatch '\.' -or $uri.UserInfo) { return $null }
    return $uri.IdnHost.ToLowerInvariant()
}
function Convert-Rows($response,[string]$dimension) {
    if ($null -eq $response.PSObject.Properties['data'] -or $null -eq $response.data) { throw "Missing breakdown: $dimension" }
    $rows=@()
    foreach ($row in @($response.data)) {
        if ($row.key -isnot [string]) { continue }
        $label=([string]$row.key).Trim()
        if ($dimension -eq 'referrer') { $label=Referrer-Domain $label }
        elseif ($label -notmatch '^[\p{L}\p{M}\p{N} ._()/-]{1,100}$') { continue }
        if (-not $label) { continue }
        $m=Convert-Metrics $row
        $rows += [pscustomobject]@{label=$label; bandwidth_bytes=$m.bandwidth_bytes; requests=$m.requests; unique_visitors=$m.unique_visitors}
    }
    # Referrer rows can share a domain; do not sum unique-visitor values.
    # Keep the highest-request row per domain after stripping path/query.
    return @($rows | Sort-Object requests -Descending | Group-Object label | ForEach-Object {$_.Group | Select-Object -First 1} | Sort-Object requests -Descending | Select-Object -First 20)
}
function Assert($ok,[string]$name) { if(-not $ok){throw "FAIL: $name"}; Write-Host "PASS: $name" }
if ($Mode -eq 'SelfTest') {
    $fixture='{"summary":{"traffic":{"bytes":1550000000},"requests":{"count":4300},"unique_visitors":{"count":400}},"data":[{"key":"https://example.org/player?q=secret","traffic":{"bytes":500},"requests":{"count":20},"unique_visitors":{"count":3}},{"key":"https://192.0.2.10/path","traffic":{"bytes":100},"requests":{"count":4},"unique_visitors":{"count":1}}]}'
    $d=$fixture | ConvertFrom-Json
    $m=Convert-Metrics $d.summary
    Assert ($m.bandwidth_bytes -eq 1550000000 -and $m.requests -eq 4300 -and $m.unique_visitors -eq 400) 'aggregate numeric metrics'
    $rows=@(Convert-Rows $d 'referrer')
    Assert ($rows.Count -eq 1 -and $rows[0].label -eq 'example.org') 'domain only; discard IP and URL query'
    $blocked=$false
    try { $null=Get-Count $null 'missing' } catch {$blocked=$true}
    Assert $blocked 'missing metric rejected, never replaced with zero'
    Write-Host 'ALL ANALYTICS FIXTURE TESTS PASSED' -ForegroundColor Green
    return
}
if (!(Test-Path -LiteralPath $keyPath -PathType Leaf)) { throw 'Private CDN key file missing. Use local secure setup; do not paste a key in command text.' }
if ($Mode -eq 'Collect' -and $ResourceHash -notmatch '^[A-Za-z0-9_-]{4,128}$') { throw 'Select an exact resource hash from Discover before collecting.' }
$secret=$null; $ptr=[IntPtr]::Zero; $plain=$null; $headers=$null
function Invoke-Analytics([string]$Endpoint,$Body) {
    if ($Endpoint -cnotin @('resources','summary','country','device','referrer')) { throw 'Endpoint not permitted.' }
    try {
        # Provider documents these POST methods as read-only analytics queries.
        return Invoke-RestMethod -Uri ($apiBase+$Endpoint) -Method Post -Headers $headers -ContentType 'application/json' -Body ($Body|ConvertTo-Json -Depth 6 -Compress) -TimeoutSec 30 -MaximumRedirection 0 -UseBasicParsing -ErrorAction Stop
    } catch {
        $status=0
        if ($_.Exception.Response) { $status=[int]$_.Exception.Response.StatusCode }
        throw "CDN analytics request failed: $Endpoint (HTTP $status). No key or response body logged."
    }
}
try {
    $secret=(Get-Content -LiteralPath $keyPath -Raw -Encoding ASCII).Trim() | ConvertTo-SecureString
    $ptr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)
    $plain=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
    if ([string]::IsNullOrWhiteSpace($plain)) { throw 'Empty stored API key.' }
    $headers=@{'X-API-Key'=$plain;Accept='application/json'}
    [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
    $resources=Invoke-Analytics 'resources' @{resource_type='livestream'}
    $entries=@($resources.PSObject.Properties | Where-Object {$_.Name -match '^[A-Za-z0-9_-]{4,128}$' -and [string]$_.Value -match '^\d+$'})
    if ($entries.Count -eq 0) { throw 'No valid livestream resource map returned. Check API access and schema.' }
    if ($Mode -eq 'Discover') {
        $entries | ForEach-Object {[pscustomobject]@{ResourceHash=$_.Name;ResourceId=$_.Value}} | Format-Table -AutoSize
        Write-Host 'DISCOVERY COMPLETE: confirm the NDTV LANKA stream resource before collection.'
        return
    }
    if (@($entries | Where-Object {$_.Name -ceq $ResourceHash}).Count -ne 1) { throw 'Selected hash not found in livestream resources.' }
    $utc=[DateTimeOffset]::UtcNow
    $end=[DateTimeOffset]::new($utc.Year,$utc.Month,$utc.Day,$utc.Hour,0,0,[TimeSpan]::Zero)
    # Last fully completed UTC hour. Never sum unique visitors across hours as people.
    $start=$end.AddHours(-1)
    $fmt='yyyy-MM-dd HH:mm:ss'
    $culture=[Globalization.CultureInfo]::InvariantCulture
    $body=@{r=($start.ToString($fmt,$culture)+' - '+$end.AddSeconds(-1).ToString($fmt,$culture));resource_type='livestream';resource_hashes=@($ResourceHash);granularity='1h'}
    $summary=Invoke-Analytics 'summary' $body
    $metrics=Convert-Metrics $summary.summary
    $breakdowns=[ordered]@{}
    $warnings=@()
    foreach ($dim in @('country','device','referrer')) {
        try { $breakdowns[$dim]=@(Convert-Rows (Invoke-Analytics $dim $body) $dim) }
        catch { $warnings+=("Breakdown unavailable: "+$dim); $breakdowns[$dim]=$null }
    }
    $report=[ordered]@{
        schema_version=1
        channel_id='NDTVLANKA.lk'
        scope='selected livestream resource'
        resource_id=[string](($entries | Where-Object {$_.Name -ceq $ResourceHash}).Value)
        window_start_utc=$start.ToString('o')
        window_end_exclusive_utc=$end.ToString('o')
        collected_utc=$utc.ToString('o')
        metrics=$metrics
        breakdowns=$breakdowns
        warnings=$warnings
        note='CDN distinct IP and user-agent pairs are not identifiable humans or concurrent viewers. Referrer rows are top observed domains; not proof of authorization or playback. Partial breakdowns are null.'
    }
    $reports=Join-Path $root 'reports'
    New-Item -ItemType Directory -Path $reports -Force | Out-Null
    $dest=Join-Path $reports ('hour-'+$report.resource_id+'-'+$start.ToString('yyyyMMdd-HH')+'-UTC.json')
    $tmp=$dest+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
    try {
        [IO.File]::WriteAllText($tmp,($report|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($dest)) { [IO.File]::Replace($tmp,$dest,[System.Management.Automation.Language.NullString]::Value) }
        else { [IO.File]::Move($tmp,$dest) }
    } finally { if(Test-Path -LiteralPath $tmp){Remove-Item -LiteralPath $tmp} }
    Write-Host "PRIVATE REPORT: $dest" -ForegroundColor Green
    Write-Host "Requests: $($metrics.requests) | Unique visitor pairs: $($metrics.unique_visitors) | Bytes: $($metrics.bandwidth_bytes)"
    foreach($warning in $warnings){Write-Warning $warning}
    Write-Host 'COLLECTION COMPLETE. No changes to streaming or EPG.'
} finally {
    $headers=$null; $plain=$null
    if ($ptr -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)}
    if ($secret){$secret.Dispose()}
}
