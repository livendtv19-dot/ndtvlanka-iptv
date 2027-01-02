# Install the separate NDTV LANKA EPG publisher task for the current Windows user.
# Does not alter existing tasks, OBS, credentials or repository settings.
[CmdletBinding()] param()
$ErrorActionPreference = 'Stop'
$taskName = 'NDTVLANKA EPG Publisher'
$root = Join-Path $env:LOCALAPPDATA 'NDTVLANKA\EPG'
$stable = Join-Path $root 'scripts'
if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
    throw 'EPG task already exists. No changes made; inspect it instead.'
}
if (-not (Test-Path -LiteralPath (Join-Path $root 'github_token.dpapi') -PathType Leaf)) { throw 'Encrypted GitHub token file missing.' }
$files = @('ndtvlanka_generate_preview.ps1','ndtvlanka_publish_epg.ps1')
foreach ($name in $files) {
    if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $name) -PathType Leaf)) { throw "Required script missing: $name" }
}
New-Item -ItemType Directory -Path $stable -Force | Out-Null
foreach ($name in $files) {
    $src = Join-Path $PSScriptRoot $name
    $dest = Join-Path $stable $name
    if (Test-Path -LiteralPath $dest) {
        if ((Get-FileHash -LiteralPath $src).Hash -ne (Get-FileHash -LiteralPath $dest).Hash) { throw "Different existing script: $dest. Not overwritten." }
    } else { Copy-Item -LiteralPath $src -Destination $dest }
    Unblock-File -LiteralPath $dest
}
$runner = Join-Path $stable 'ndtvlanka_run_epg_task.ps1'
$runnerCode = @'
$ErrorActionPreference = 'Stop'
$log = Join-Path $PSScriptRoot 'epg_publisher.log'
if ((Test-Path -LiteralPath $log) -and (Get-Item -LiteralPath $log).Length -ge 1048576) {
    Move-Item -LiteralPath $log -Destination ($log + '.previous') -Force
}
Add-Content -LiteralPath $log -Encoding UTF8 -Value ("[{0:yyyy-MM-dd HH:mm:ss}] EPG task started" -f (Get-Date))
try {
    & (Join-Path $PSScriptRoot 'ndtvlanka_publish_epg.ps1') -Publish *>&1 |
        Out-String | Add-Content -LiteralPath $log -Encoding UTF8
    Add-Content -LiteralPath $log -Encoding UTF8 -Value 'Completed'
    exit 0
} catch {
    Add-Content -LiteralPath $log -Encoding UTF8 -Value 'FAILED: publisher error; run manually for diagnostics. No token logged.'
    exit 1
}
'@
if (Test-Path -LiteralPath $runner) {
    if ((Get-Content -LiteralPath $runner -Raw).TrimEnd() -cne $runnerCode.TrimEnd()) { throw "Different existing runner: $runner. Not overwritten." }
} else {
    Set-Content -LiteralPath $runner -Encoding ASCII -Value $runnerCode
}
$who = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$arg = '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "' + $runner + '"'
$action = New-ScheduledTaskAction -Execute $exe -Argument $arg -WorkingDirectory $stable
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 1)
$principal = New-ScheduledTaskPrincipal -UserId $who -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 2)
Register-ScheduledTask -TaskName $taskName -Description 'Check current OBS movie EPG every minute; publish only meaningful changes.' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -ErrorAction Stop | Out-Null
Write-Host "TASK REGISTERED: $taskName" -ForegroundColor Green
Write-Host "USER: $who"
Write-Host "SCRIPTS: $stable"
Write-Host "LOG: $(Join-Path $stable 'epg_publisher.log')"
Get-ScheduledTask -TaskName $taskName | Select-Object TaskName, State
