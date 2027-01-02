# NDTV LANKA – Viewer Analytics V1 (staging, Tamil)

இது OBS Automatic EPG V2 வசதியிலிருந்து தனியான read-only CDN Analytics collector. GitHub public link watch என்பது ChatGPT இல் தனியாக அமைக்கப்பட்டுள்ளது. இங்கு தனிப்பட்ட CDN reports அல்லது API keys GitHub-க்கு ஏற்றப்படுவதில்லை.

## செயல்பாடு
- CDN Traffic Resources, Traffic Summary, Country, Device, Referrer ஆகிய documented analytics query endpoints மட்டும். Provider POST பயன்படுத்தினாலும் இவை read-only analytics queries; playback, configuration, security, stream management endpoints பயன்படுத்தப்படாது.
- தேர்வு செய்யப்பட்ட ஒரே livestream resource-க்கான முடிந்த முந்தைய UTC மணி நேரம். UTC மணி நேரம் இலங்கையில் +05:30. API reporting lag இருக்கலாம்.
- JSON: bandwidth bytes, CDN requests, distinct visitor pairs, top 20 country/device/referrer rows. Referrer domain only; path/query/IP address சேமிக்காது. ஒரே domain க்கு அதிக requests உள்ள வரி மட்டும்; unique counts சேர்க்கப்படாது. Optional breakdown failure = null + warning; missing summary fails, fabricated zero இல்லை.
- Unique visitors = distinct IP & user-agent pairs, not identified people or concurrent viewership. Requests = CDN file requests, not plays. Do not sum unique pairs across hourly windows. Public search discovers indexed mentions, not private apps or actual view counts.
- Private output: %LOCALAPPDATA%\NDTVLANKA\ViewerAnalytics\reports. No public upload. Reports remain local. Set retention policy later; do not publish private metrics.

## 1. Download & safe stage

GitHub viewer-analytics-staging branch > analytics folder. Download ndtvlanka_viewer_analytics.ps1 and README.md, inspect files. Save backup under Desktop\NDTVLANKA_MASTER_BACKUP_2027\Automation\ViewerAnalytics_V1. Copy just the reviewed script into a separate local folder:

```powershell
$desktop = [Environment]::GetFolderPath('Desktop')
$src = Join-Path $desktop 'NDTVLANKA_MASTER_BACKUP_2027\Automation\ViewerAnalytics_V1'
$root = Join-Path $env:LOCALAPPDATA 'NDTVLANKA\ViewerAnalytics'
$stage = Join-Path $root 'scripts'
New-Item -ItemType Directory -Path $stage -Force | Out-Null
$dest = Join-Path $stage 'ndtvlanka_viewer_analytics.ps1'
if (Test-Path $dest) { throw 'Existing collector; inspect before replacing.' }
Copy-Item -LiteralPath (Join-Path $src 'ndtvlanka_viewer_analytics.ps1') -Destination $dest -ErrorAction Stop
Unblock-File -LiteralPath $dest
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $dest -Mode SelfTest
```

Expected: ALL ANALYTICS FIXTURE TESTS PASSED. SelfTest does not read credentials or use network. PowerShell execution in Windows is required; cloud authoring is not runtime validation.

## 2. Create a NEW read-only API key (operator only)

5centsCDN Dashboard > Settings > Integration > API > Add New. Name: NDTVLANKA-ViewerAnalytics-ReadOnly. Permission: Read only. Do not select Create, Update, Delete. Do not change existing streaming or GitHub credentials. Do not send key in chat, screenshot or public file. If dashboard requires broader permissions, stop and investigate; do not widen them. Configure IP allowlist only if operator confirms a stable authorized IP.

Store API key with Windows DPAPI under same account (interactive, masked input); no key in history or code.

```powershell
$root = Join-Path $env:LOCALAPPDATA 'NDTVLANKA\ViewerAnalytics'
New-Item -ItemType Directory -Path $root -Force | Out-Null
$keyPath = Join-Path $root 'cdn_key.dpapi'
if (Test-Path $keyPath) { throw 'Existing key; do not overwrite.' }
Read-Host 'Paste NEW read-only CDN key in masked prompt' -AsSecureString |
    ConvertFrom-SecureString |
    Set-Content -LiteralPath $keyPath -Encoding ASCII
```

## 3. Resource discovery (no reports or streaming changes)

```powershell
$script = "$env:LOCALAPPDATA\NDTVLANKA\ViewerAnalytics\scripts\ndtvlanka_viewer_analytics.ps1"
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $script -Mode Discover
```

Match resource ID to the NDTV LANKA stream in the control panel. Do not guess a hash from HLS URL. If multiple streams or ID unclear, stop and verify the selected stream. Only resource hashes/IDs shown; no credentials.

## 4. Private report dry run / actual read-only query

```powershell
$script = "$env:LOCALAPPDATA\NDTVLANKA\ViewerAnalytics\scripts\ndtvlanka_viewer_analytics.ps1"
$hash = 'REPLACE_WITH_CONFIRMED_LIVESTREAM_RESOURCE_HASH'
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $script -Mode Collect -ResourceHash $hash
```

Expected PRIVATE REPORT and COLLECTION COMPLETE. No paid reports, stream playback, changes or GitHub writes. Inspect aggregate values only; share a screenshot only after excluding private data. Compare time window and stream selection with CDN dashboard. Some endpoints may be unavailable for your account; no invented metrics. If 401/403, verify key scope; never widen to write. If no data, API may have reporting latency; retry later.

## 5. Hourly scheduler after validation (separate task ONLY)

Only after self-test, verified resource mapping and collection success, explicitly approve registering separate task named NDTVLANKA Viewer Analytics. It must run under same interactive Windows user (DPAPI). Existing NDTVLANKA EPG Publisher task must remain untouched. A scheduler activation command will be supplied after validation. Do not schedule before approval. No extra paid scheduled reports required.

Rollback: no task is installed in staging. Stop running collector, retain private reports, and revoke the NEW read-only analytics API key via account control panel if no longer needed (not the EPG token). Later task may be disabled or removed by exact viewer analytics task name only, never the EPG task. Keep original CDN configuration.

## Official API references
- https://developer.5centscdn.net/quickstart
- https://developer.5centscdn.net/api-reference/post-analytics-traffic-resources
- https://developer.5centscdn.net/api-reference/post-analytics-traffic-summary
- https://developer.5centscdn.net/api-reference/post-analytics-traffic-country
- https://developer.5centscdn.net/api-reference/post-analytics-traffic-device
- https://developer.5centscdn.net/api-reference/post-analytics-traffic-referrer
