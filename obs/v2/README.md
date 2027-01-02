# NDTV LANKA Automatic EPG V2 — Windows staging (தமிழ்)

**இந்த branch சோதனைக்கு மட்டுமே.** main branch, OBS, V1 Publisher, credentials, Windows Scheduled Task, M3U மற்றும் பொது XMLTV feed எதையும் மாற்ற வேண்டாம். V2 ஐ production இல் இயக்க இந்த ஆவணம் அனுமதி வழங்கவில்லை.

## 1. கட்டமைப்பு

ஏற்கெனவே OBS இல் இயங்கும் `ndtvlanka_epg_snapshot.lua` schema 1 JSON-ஐ ஒவ்வொரு 5 வினாடிக்கும் எழுதுகிறது. புதிய Lua தேவையில்லை. `ndtvlanka_epg_snapshot.json` V1/V2 இரண்டிற்கும் ஒரே read-only input. V2 உள்ளூர் PowerShell 5.1 XMLTV generator, தனி publisher, fixture tests.

| OBS mode | Default English title | Default Tamil title |
|---|---|---|
| MOVIES | VLC title | Approved movie dictionary (இல்லாவிட்டால் original title) |
| LIVE | Live broadcast | நேரடி ஒளிபரப்பு |
| DRONE LIVE | Drone live broadcast | வான்வழி நேரடி ஒளிபரப்பு |
| LOOP | Repeat broadcast | மீள் ஒளிபரப்பு |
| Stay Tuned | Stay Tuned | தொடர்ந்து இணைந்திருங்கள் |

Live modes: 15-minute rolling XMLTV validity; actual event duration அல்ல. Same programme ஏற்கெனவே செல்லுபடியாக இருந்தால் 5 நிமிடங்களுக்குள் expiry வரும்போது மட்டும் refresh. OBS transition, advertisement, conflict, paused, unknown, stale snapshot ஆகியவை update செய்யாது. இது OBS visibility அடிப்படையிலானது; upstream stream தானாக உறுதிப்படுத்தப்படவில்லை. XMLTV UTC +0000; UTF-8 Tamil. Existing movie duration/cursor logic preserved.

## 2. Windows download, stage & backup (read-only production)

PowerShell-ஐ OBS இயங்கும் அதே Windows user account இல் திறக்கவும். GitHub இல் epg-v2-staging branch > obs/v2 இலிருந்து கீழுள்ள 3 .ps1 files-ஐ review செய்து Downloads இல் சேமிக்கவும். File names சரிபார்க்கவும். பழைய .ps1 files overwrite செய்ய வேண்டாம்.

```powershell
$root = Join-Path $env:LOCALAPPDATA 'NDTVLANKA\EPG'
$stage = Join-Path $root 'v2-stage'
if (Test-Path $stage) { throw 'Stage exists; inspect before reusing.' }
$files = @('ndtvlanka_generate_preview_v2.ps1',
           'ndtvlanka_publish_epg_v2.ps1',
           'ndtvlanka_test_v2.ps1')
foreach ($f in $files) {
    if (!(Test-Path (Join-Path "$env:USERPROFILE\Downloads" $f))) {
        throw "Download missing: $f"
    }
}
New-Item -ItemType Directory -Path $stage | Out-Null
foreach ($f in $files) {
    Copy-Item (Join-Path "$env:USERPROFILE\Downloads" $f) $stage
    Unblock-File (Join-Path $stage $f)
}
$backup = Join-Path $root ('backup-v1-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $backup | Out-Null
$stable = Join-Path $root 'scripts'
foreach ($f in @('ndtvlanka_generate_preview.ps1','ndtvlanka_publish_epg.ps1','ndtvlanka_run_epg_task.ps1')) {
    Copy-Item (Join-Path $stable $f) $backup -ErrorAction Stop
}
Export-ScheduledTask -TaskName 'NDTVLANKA EPG Publisher' |
    Set-Content (Join-Path $backup 'task-v1.xml') -Encoding Unicode
Get-ChildItem $backup -Filter '*.ps1' | Get-FileHash | Format-Table
Get-ChildItem $stage -Filter '*.ps1' | Get-FileHash | Format-Table
Write-Host "BACKUP: $backup"
Write-Host "STAGE: $stage"
```

Token/DPAPI file backup, read, copy செய்ய வேண்டாம். Task XML export மட்டும்; Task மாற்றப்படவில்லை. OBS streaming தொடர்ந்து இயங்கும். Backup folder path-ஐ பதிவு செய்யவும்.

## 3. Isolated fixture tests (no stream changes)

```powershell
$stage = Join-Path $env:LOCALAPPDATA 'NDTVLANKA\EPG\v2-stage'
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "$stage\ndtvlanka_test_v2.ps1"
```

Expected: `ALL V2 FIXTURE TESTS PASSED`. Tests synthetic snapshots in a unique temp folder: movie mapping, four on-air modes, bilingual XML escaping, expiry, fallbacks, stale/conflict/ad/transition rejection, no overwrite on failure, Publish activation lock. Windows PowerShell test execution is required; repository creation alone is not a passing test.

## 4. Real snapshot dry-run only

```powershell
$stage = Join-Path $env:LOCALAPPDATA 'NDTVLANKA\EPG\v2-stage'
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "$stage\ndtvlanka_publish_epg_v2.ps1"
```

Expected: current actual programme XML plus `DRY RUN: no GitHub read or write, no token access.` If OBS is in advertisement/transition/unknown state, SKIP is expected; retry after normal programme resumes. Do not add -Publish. Do not switch live sources just for testing. During normal broadcast of LIVE, DRONE LIVE, LOOP, Stay Tuned, repeat dry-run and verify bilingual title. Check Task remains healthy:

```powershell
Get-ScheduledTaskInfo -TaskName 'NDTVLANKA EPG Publisher' |
    Format-List LastRunTime,LastTaskResult,NextRunTime
```

Expected LastTaskResult 0 (after a completed run). No new task is installed.

## 5. Optional approved event titles (after fixture pass)

Do not read or change legacy `live_title.txt` (NC Kiddu). Use new UTF-8 `%USERPROFILE%\ndtvlanka_live_event.json`. Sample `ndtvlanka_live_event.example.json` has disabled flag; replace sample titles and UTC validity with the actual approved event details, set enabled true, save as UTF-8. Validity maximum 48 hours; optional planned_end_utc within validity; wrong mode, expired or invalid metadata falls back to generic titles. Stay Tuned always uses generic titles. Do not place private details in the public guide. Only after approval of real scheduling details. All times UTC, Sri Lanka local time minus 5h30m.

## 6. Rollback & future production gate

**Current stage:** V1 has never been replaced. Rollback is simply stop using the stage (no production action needed). You may keep the V2 stage and backup. No production marker is created by download/test/dry-run. `-Publish` is blocked without an explicit `production.enabled` marker in the V2 folder. Do NOT create it now.

**Future cutover only after operator approval:** all fixture tests and real dry-runs pass. Verify stage file hashes and unchanged V1 backup; verify existing Task is not Running, plan an between-run atomic replacement of only V1 publisher entrypoint with a wrapper forwarding -Publish to V2. Keep V1 generator, task runner, task configuration, OBS and DPAPI credentials untouched. Do not run two publishers. A separate reviewed activation procedure will be supplied after tests; no activation instructions/marker executed in this stage.

**If a future cutover changes the V1 publisher:** restore the exact original backup publisher atomically while no task instance runs, after disabling the V2 marker; verify original SHA256, and wait for next scheduled run (no task re-registration). Example for future rollback ONLY (replace backup-path with previously recorded exact path):

```powershell
$root = Join-Path $env:LOCALAPPDATA 'NDTVLANKA\EPG'
$backup = 'REPLACE_WITH_RECORDED_BACKUP_PATH'
$task = Get-ScheduledTask -TaskName 'NDTVLANKA EPG Publisher'
if ($task.State -ne 'Ready') { throw 'Wait for task to be Ready; do not stop OBS.' }
$original = Join-Path $backup 'ndtvlanka_publish_epg.ps1'
$dest = Join-Path $root 'scripts\ndtvlanka_publish_epg.ps1'
if (!(Test-Path $original) -or !(Test-Path $dest)) { throw 'Publisher or backup missing.' }
$marker = Join-Path $root 'v2-stage\production.enabled'
if (Test-Path $marker) { Remove-Item -LiteralPath $marker -ErrorAction Stop }
$temp = $dest + '.rollback-' + [Guid]::NewGuid().ToString('N')
Copy-Item -LiteralPath $original -Destination $temp -ErrorAction Stop
[IO.File]::Replace($temp,$dest,[System.Management.Automation.Language.NullString]::Value)
if ((Get-FileHash $dest).Hash -ne (Get-FileHash $original).Hash) { throw 'Rollback hash mismatch.' }
Write-Host 'V1 PUBLISHER RESTORED'
```

Note: V1 does not publish the four live modes; after future rollback the public XMLTV may remain at its last published guide until V1 observes a valid movie. Do not restore a stale XMLTV programme blindly. Check fresh movie EPG and scheduler result. The production public endpoint remains `https://raw.githubusercontent.com/livendtv19-dot/ndtvlanka-iptv/main/epg/ndtvlanka-live.xml`. IPTV app caching may delay viewer updates.

## 7. Acceptance before cutover

- All fixture tests pass on Windows PowerShell 5.1.
- Actual movie dry-run agrees with V1; four modes tested during normal broadcasts.
- No private token displayed, no publish from staging, task result remains 0.
- Explicit approval of production cutover, backup verified, rollback plan agreed.
