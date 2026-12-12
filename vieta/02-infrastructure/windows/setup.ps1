# First logon of the iCloud VM, run once from the answer ISO as the local admin "icloud".
# Leaves a Windows that logs itself on at boot, runs iCloud for Windows and imports
# iCloud Photos to Apollo every 5 minutes.
# The only steps left by hand: sign in to iCloud and turn on Photos.
$ErrorActionPreference = 'Stop'
$state = 'C:\ProgramData\icloud-vm'
New-Item -ItemType Directory -Force -Path $state, "$state\logs" | Out-Null
Start-Transcript -Path "$state\logs\setup.log" -Append
if (Test-Path "$state\setup-done") { Write-Host 'Setup already ran'; exit 0 }

function Find-Media([string]$file) {
    foreach ($d in Get-PSDrive -PSProvider FileSystem) {
        if (Test-Path (Join-Path $d.Root $file)) { return $d.Root }
    }
    throw "No drive holds $file"
}

$media = Find-Media 'secrets.json'
$secrets = Get-Content (Join-Path $media 'secrets.json') -Raw | ConvertFrom-Json
$settings = Get-Content (Join-Path $media 'settings.json') -Raw | ConvertFrom-Json

# QEMU guest agent, balloon and the remaining VirtIO drivers
$virtio = Find-Media 'virtio-win-guest-tools.exe'
Start-Process -Wait -FilePath (Join-Path $virtio 'virtio-win-guest-tools.exe') -ArgumentList '/install', '/quiet', '/norestart'

if ($secrets.productKey) {
    cscript.exe //nologo "$env:windir\System32\slmgr.vbs" /ipk $secrets.productKey
    cscript.exe //nologo "$env:windir\System32\slmgr.vbs" /ato
}

# RDP for the iCloud sign-in
Set-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 0
Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28752'

# A server: never sleep, no hibernation
powercfg /change standby-timeout-ac 0
powercfg /change monitor-timeout-ac 0
powercfg /hibernate off

# Debloat with Win11Debloat, pinned to a release and its checksum.
$debloatVersion = '2026.12.09'
$debloatSha256 = '6bf14f2dbb1a243ced370064f99a7f5505a5b31f05c7e9903611e475d0e2ed45'
$zip = "$env:TEMP\Win11Debloat.zip"
Invoke-WebRequest -UseBasicParsing -OutFile $zip "https://github.com/Raphire/Win11Debloat/releases/download/$debloatVersion/Win11Debloat.zip"
if ((Get-FileHash -Algorithm SHA256 $zip).Hash -ne $debloatSha256) { throw 'Win11Debloat.zip checksum mismatch' }
Expand-Archive -Force $zip "$env:TEMP\Win11Debloat"
$debloat = Get-ChildItem -Recurse -Filter Win11Debloat.ps1 "$env:TEMP\Win11Debloat" | Select-Object -First 1
& $debloat.FullName -CLI -Silent -SkipExplorerRestart `
    -RemoveApps -RemoveGamingApps `
    -DisableTelemetry -DisableBing -DisableSuggestions -DisableLockscreenTips -DisableDesktopSpotlight `
    -DisableWidgets -HideChat -DisableCopilot -DisableRecall -DisableAISvcAutoStart `
    -DisablePaintAI -DisableNotepadAI -DisableEdgeAI -DisableEdgeAds -DisableSettings365Ads `
    -DisableStartRecommended -DisableStoreSearchSuggestions -DisableDeviceAutoAppDownload `
    -DisableFastStartup -DisableBitlockerAutoEncryption -DisableStorageSense `
    -DisableDeliveryOptimization -DisableLocationServices -DisableFindMyDevice `
    -DisableDVR -DisableGameBarIntegration -ClearStartAllUsers

# winget registers itself some minutes after the first logon
$deadline = (Get-Date).AddMinutes(15)
while (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    if ((Get-Date) -gt $deadline) { throw 'winget did not appear' }
    Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 20
}
function Install-Package([string]$id, [string]$source, [string[]]$extra = @()) {
    winget install --id $id --source $source -e --accept-package-agreements --accept-source-agreements --disable-interactivity @extra
    # -1978335189: already installed
    if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) { throw "winget install $id failed ($LASTEXITCODE)" }
}
Install-Package 9PKTQ5699M62 msstore   # iCloud
Install-Package OliverBetz.ExifTool winget
Install-Package Microsoft.Sysinternals.Autologon winget
# Metrics for Prometheus (icloud-alerts): the import's textfile metrics, port 9182 open to the Kubernetes nodes only
New-Item -ItemType Directory -Force -Path "$state\metrics" | Out-Null

$exporterVersion = '0.32.2'
$exporterSha256 = '03978be4ba62fcc3577e8c30e7dedc6f97fdae0dc2d65cd09aba5b1db8b26719'
$msi = "$env:TEMP\windows_exporter.msi"
Invoke-WebRequest -UseBasicParsing -OutFile $msi "https://github.com/prometheus-community/windows_exporter/releases/download/v$exporterVersion/windows_exporter-$exporterVersion-amd64.msi"
if ((Get-FileHash -Algorithm SHA256 $msi).Hash -ne $exporterSha256) { throw 'windows_exporter.msi checksum mismatch' }
$p = Start-Process -Wait -PassThru msiexec.exe -ArgumentList '/i', "`"$msi`"", '/quiet', '/norestart', 'ADDLOCAL=FirewallException',
    "REMOTE_ADDR=$($settings.metricsAllowFrom)", 'ENABLED_COLLECTORS=cpu,cs,logical_disk,memory,net,os,system,textfile', "TEXTFILE_DIRS=$state\metrics"
if ($p.ExitCode -ne 0) { throw "windows_exporter install failed ($($p.ExitCode))" }
winget uninstall --id Microsoft.OneDrive -e --disable-interactivity

# Permanent autologon, password kept as an LSA secret (not in the registry)
$autologon = Get-ChildItem -Recurse -Filter Autologon64.exe -ErrorAction SilentlyContinue `
    "$env:LOCALAPPDATA\Microsoft\WinGet\Packages", "$env:ProgramFiles\WinGet\Packages" | Select-Object -First 1
if (-not $autologon) { throw 'Autologon64.exe not found' }
& $autologon.FullName icloud $env:COMPUTERNAME $secrets.adminPassword /accepteula

# Credential for the import share, stored for this user in Credential Manager
cmdkey /add:$($secrets.apolloHost) /user:$($secrets.apolloUser) /pass:$($secrets.apolloPassword)

# Import every 5 minutes; a run still going makes the next one skip. run.ps1 updates itself and its
# files from main (changes need no reinstall) and keeps the last good copies while GitHub is down.
Invoke-WebRequest -UseBasicParsing -OutFile "$state\run.ps1" 'https://raw.githubusercontent.com/FinnPL/Homelab-Setup/main/vieta/icloud-import/run.ps1'
$import = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$state\run.ps1`""
$every5min = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 5)
$settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Days 3) -StartWhenAvailable
$principal = New-ScheduledTaskPrincipal -UserId icloud -LogonType Interactive -RunLevel Highest
Register-ScheduledTask -Force -TaskName 'iCloud Photos import' -Action $import -Trigger $every5min -Settings $settings -Principal $principal

New-Item -ItemType File -Force "$state\setup-done" | Out-Null
Stop-Transcript
Restart-Computer -Force
