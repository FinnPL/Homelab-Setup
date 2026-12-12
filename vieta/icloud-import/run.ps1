# iCloud Photos import on the iCloud VM, run every 5 minutes by the scheduled task that setup.ps1 registers
# Updates itself, Import-iCloudPhotos.ps1 and config.json from main; keeps the last good copies when GitHub is unreachable
# Pins the iCloud Photos folder so that every photo stays on disk
# Runs Import-iCloudPhotos.ps1 with config.json
# Writes the textfile metrics windows_exporter serves to Prometheus
$ErrorActionPreference = 'Stop'
$base = 'https://raw.githubusercontent.com/FinnPL/Homelab-Setup/main/vieta/icloud-import'
$state = 'C:\ProgramData\icloud-vm'
$metrics = "$state\metrics"
New-Item -ItemType Directory -Force -Path $metrics | Out-Null
Get-ChildItem "$state\logs\import-*.log" | Where-Object LastWriteTime -lt (Get-Date).AddDays(-14) | Remove-Item
Start-Transcript -Path "$state\logs\import-$(Get-Date -Format yyyyMMdd-HHmmss).log"

function Set-Metrics([string]$name, [string[]]$lines) {
    Set-Content -Path "$metrics\$name.tmp" -Value $lines -Encoding ASCII
    Move-Item -Force "$metrics\$name.tmp" "$metrics\$name.prom"
}
function Get-UnixTime([datetime]$t) { ([DateTimeOffset]$t.ToUniversalTime()).ToUnixTimeSeconds() }

# All three files or none, so a half-finished download never mixes versions
$files = 'run.ps1', 'Import-iCloudPhotos.ps1', 'config.json'
try {
    foreach ($f in $files) { Invoke-WebRequest -UseBasicParsing -OutFile "$state\$f.new" "$base/$f" }
    foreach ($f in $files) { Move-Item -Force "$state\$f.new" "$state\$f" }
    Set-Content -Path "$state\last-update" -Value (Get-UnixTime (Get-Date))
}
catch { Write-Warning "Update from GitHub failed, running the local copies: $_" }

$ok = 0
try {
    $config = Get-Content -Raw "$state\config.json" | ConvertFrom-Json
    $source = [Environment]::ExpandEnvironmentVariables($config.sourceRoot)

    # What a sign-out looks like: no iCloud process, no folder, or no new file for days
    $present = Test-Path $source
    $count = 0
    $newest = [datetime]::MinValue
    if ($present) {
        foreach ($f in Get-ChildItem -Recurse -File $source -ErrorAction SilentlyContinue) {
            $count++
            if ($f.CreationTimeUtc -gt $newest) { $newest = $f.CreationTimeUtc }
        }
    }
    $sync = @(
        "icloud_processes $(@(Get-Process -Name 'iCloud*' -ErrorAction SilentlyContinue).Count)",
        "icloud_photos_folder_present $([int]$present)",
        "icloud_photos_files $count"
    )
    if ($count -gt 0) { $sync += "icloud_photos_newest_file_timestamp_seconds $(Get-UnixTime $newest)" }
    Set-Metrics icloud_sync $sync
    if (-not $present) { throw "$source does not exist: signed in to iCloud with Photos on?" }

    # +P keeps files on disk, -U clears "free up space"; new files inherit the folder's pin
    attrib +P -U /S /D "$source\*"

    $params = @{ SourceRoot = $source; TargetRoot = $config.targetRoot; StatePath = $state }
    if ($config.mode -ne 'import') { $params.DryRun = $true }
    & "$state\Import-iCloudPhotos.ps1" @params

    Set-Content -Path "$state\last-success" -Value (Get-UnixTime (Get-Date))
    $ok = 1
}
finally {
    function Get-Stamp([string]$name) { if (Test-Path "$state\$name") { [int64](Get-Content "$state\$name") } else { 0 } }
    $run = @(
        "icloud_import_last_run_end_timestamp_seconds $(Get-UnixTime (Get-Date))",
        "icloud_import_last_run_success $ok",
        "icloud_import_last_success_timestamp_seconds $(Get-Stamp 'last-success')",
        "icloud_import_last_update_timestamp_seconds $(Get-Stamp 'last-update')"
    )
    # Counts of the last finished import (Import-iCloudPhotos.ps1 writes them)
    if (Test-Path "$state\import-summary.json") {
        $summary = Get-Content -Raw "$state\import-summary.json" | ConvertFrom-Json
        $run += "icloud_import_dry_run $([int][bool]$summary.dryRun)"
        foreach ($k in 'scanned', 'pending', 'known', 'duplicate', 'copied', 'nodate', 'errors') {
            $run += "icloud_import_files{result=`"$k`"} $($summary.$k)"
        }
    }
    Set-Metrics icloud_run $run
    Stop-Transcript
}
