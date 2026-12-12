# Copies iCloud Photos from the iCloud VM's local library to the photo archive.
# Sorted by date taken: <TargetRoot>\YYYY\YYYY-MM\YYYY-MM-DD_HH-MM-SS_<name>.<ext>.
# Copy only

# _ledger.jsonl in the target holds the SHA-256 of every imported file
# So a hash in it is never copied again, so photos moved or deleted in the archive stay gone, and old photos that reach iCloud late still come in
param(
    [Parameter(Mandatory)] [string]$SourceRoot,
    [Parameter(Mandatory)] [string]$TargetRoot,
    [switch]$DryRun,
    [string]$StatePath = 'C:\ProgramData\icloud-vm'
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

if (-not (Test-Path -LiteralPath $SourceRoot)) { throw "Source $SourceRoot does not exist" }
if (-not (Test-Path -LiteralPath $TargetRoot)) {
    if ($DryRun) { Write-Host "Target $TargetRoot does not exist yet (dry run)" }
    else { New-Item -ItemType Directory -Force -Path $TargetRoot | Out-Null }
}

$utf8 = New-Object System.Text.UTF8Encoding $false
$ledgerPath = Join-Path $TargetRoot '_ledger.jsonl'
$logPath = if ($DryRun) { Join-Path $StatePath "logs\dryrun-$(Get-Date -Format yyyyMMdd-HHmmss).jsonl" } else { Join-Path $TargetRoot '_import.jsonl' }
$cachePath = Join-Path $StatePath 'hash-cache.jsonl'
New-Item -ItemType Directory -Force -Path (Join-Path $StatePath 'logs') | Out-Null

function Read-Jsonl([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    $lines = @([IO.File]::ReadAllLines($path, $utf8) | Where-Object { $_.Trim() })
    if ($lines.Count -eq 0) { return @() }
    # Windows PowerShell emits a JSON array as one object; ForEach-Object unrolls it
    return @(('[' + ($lines -join ',') + ']') | ConvertFrom-Json | ForEach-Object { $_ })
}
function Add-Jsonl([string]$path, $record) {
    [IO.File]::AppendAllText($path, (($record | ConvertTo-Json -Compress) + "`n"), $utf8)
}
function Get-Sha256([string]$path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($path)
    try { return -join ($sha.ComputeHash($stream) | ForEach-Object { $_.ToString('x2') }) }
    finally { $stream.Dispose(); $sha.Dispose() }
}

# Ledger: hash -> archive path (relative to the target)
$ledger = @{}
foreach ($r in Read-Jsonl $ledgerPath) { $ledger[$r.sha256] = $r.path }
# Cache: "relative path|size|mtime ticks" -> hash
$cache = @{}
foreach ($r in Read-Jsonl $cachePath) { $cache[$r.key] = $r.sha256 }

function Get-FileHashCached($file, [string]$rel) {
    $key = '{0}|{1}|{2}' -f $rel, $file.Length, $file.LastWriteTimeUtc.Ticks
    if ($cache.ContainsKey($key)) { return $cache[$key] }
    $h = Get-Sha256 $file.FullName
    $cache[$key] = $h
    Add-Jsonl $cachePath ([ordered]@{ key = $key; sha256 = $h })
    return $h
}

# Placeholders iCloud has not downloaded yet: OFFLINE, RECALL_ON_OPEN, RECALL_ON_DATA_ACCESS
$notLocal = 0x1000 -bor 0x40000 -bor 0x400000
$images = '.heic', '.heif', '.jpg', '.jpeg', '.png', '.dng', '.tif', '.tiff', '.gif', '.webp'

$counts = [ordered]@{ scanned = 0; pending = 0; known = 0; duplicate = 0; copied = 0; nodate = 0; errors = 0 }
$files = @(Get-ChildItem -LiteralPath $SourceRoot -Recurse -File -Force |
        Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::Hidden) -and -not ($_.Attributes -band [IO.FileAttributes]::System) })
$counts.scanned = $files.Count

$local = New-Object System.Collections.Generic.List[object]
foreach ($f in $files) {
    if ([int]$f.Attributes -band $notLocal) { $counts.pending++ } else { $local.Add($f) }
}

# Hash everything local; keep only what the ledger does not know
$todo = New-Object System.Collections.Generic.List[object]
foreach ($f in $local) {
    $rel = $f.FullName.Substring($SourceRoot.TrimEnd('\', '/').Length).TrimStart('\', '/')
    try { $h = Get-FileHashCached $f $rel }
    catch { $counts.errors++; Write-Warning "Hash failed: $rel ($_)"; continue }
    $entry = [pscustomobject]@{ File = $f; Rel = $rel; Sha = $h; Date = $null; DateOnly = $false; Target = $null }
    if ($ledger.ContainsKey($h)) { $counts.known++ } else { $todo.Add($entry) }
}

# Dates taken from ExifTool, one call for all new files; only date tags are requested
function Get-ExifTool {
    $cmd = Get-Command exiftool -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    foreach ($p in "$env:LOCALAPPDATA\Programs\ExifTool\ExifTool.exe", "$env:ProgramFiles\ExifTool\exiftool.exe") {
        if ($p -and (Test-Path $p)) { return $p }
    }
    throw 'exiftool not found'
}
$exif = @{}
if ($todo.Count -gt 0) {
    $argFile = Join-Path $StatePath 'exiftool-args.txt'
    $exifArgs = @('-json', '-charset', 'filename=utf8', '-api', 'QuickTimeUTC', '-d', '%Y-%m-%d %H:%M:%S',
        '-DateTimeOriginal', '-CreateDate', '-MediaCreateDate') + @($todo | ForEach-Object { $_.File.FullName })
    [IO.File]::WriteAllLines($argFile, [string[]]$exifArgs, $utf8)
    $prev = [Console]::OutputEncoding
    [Console]::OutputEncoding = [Text.Encoding]::UTF8
    $ErrorActionPreference = 'Continue'
    try {
        $out = & (Get-ExifTool) -@ $argFile 2>&1
        $json = ($out | Where-Object { $_ -is [string] }) -join "`n"
        $out | Where-Object { $_ -isnot [string] } | ForEach-Object { Write-Warning "exiftool: $_" }
    }
    finally { $ErrorActionPreference = 'Stop'; [Console]::OutputEncoding = $prev }
    if ($json.Trim()) { foreach ($r in @($json | ConvertFrom-Json | ForEach-Object { $_ })) { $exif[[IO.Path]::GetFullPath($r.SourceFile)] = $r } }
}

function Get-TakenDate($entry) {
    $r = $exif[[IO.Path]::GetFullPath($entry.File.FullName)]
    foreach ($tag in 'DateTimeOriginal', 'CreateDate', 'MediaCreateDate') {
        if ($r -and $r.PSObject.Properties[$tag]) {
            $d = [datetime]::MinValue
            if ([datetime]::TryParseExact([string]$r.$tag, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$d) -and $d.Year -ge 1900) {
                return @($d, $false)
            }
        }
    }
    # No tag: a date in the file name (IMG_20250314_..., 2025-03-14 ...), day only
    $m = [regex]::Match($entry.File.Name, '(19|20)\d{2}[-_.]?(0[1-9]|1[0-2])[-_.]?(0[1-9]|[12]\d|3[01])')
    if ($m.Success) {
        $digits = $m.Value -replace '[-_.]', ''
        $d = [datetime]::MinValue
        if ([datetime]::TryParseExact($digits, 'yyyyMMdd', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$d)) { return @($d, $true) }
    }
    return $null
}

# Script-safe name: spaces -> _, no ()[]{}'"`!$&;#,~^%@+=, no doubled _
function ConvertTo-SafeName([string]$name) {
    $n = $name -replace ' ', '_'
    $n = $n -replace '\((\d+)\)', '_$1'   # iCloud's copy suffix: IMG_1717(1) -> IMG_1717_1, not IMG_17171
    $n = $n -replace '[()\[\]{}''"`!$&;#,~^%@+=]', ''
    $n = $n -replace '_{2,}', '_'
    return $n
}

function Get-TargetStem($entry) {
    $base = [IO.Path]::GetFileNameWithoutExtension($entry.File.Name)
    if ($null -eq $entry.Date) { return @('_NoDate', $base) }
    $d = $entry.Date
    $dir = Join-Path $d.ToString('yyyy') $d.ToString('yyyy-MM')
    $safe = ConvertTo-SafeName $base
    $day = $d.ToString('yyyy-MM-dd')
    if ($safe.StartsWith($day) -or $safe.StartsWith($d.ToString('yyyyMMdd'))) { return @($dir, $safe) }
    if ($entry.DateOnly) { return @($dir, "${day}_$safe") }
    return @($dir, ('{0}_{1}' -f $d.ToString('yyyy-MM-dd_HH-mm-ss'), $safe))
}

# Names reserved this run (a dry run writes nothing, so the target alone does not show them)
$reserved = @{}
# First free stem in $dir for every (extension -> hash): a name holding the same content counts as
# free (that file is a duplicate), a name holding other content is a collision -> _2, _3, ...
function Resolve-Stem([string]$dir, [string]$stem, [hashtable]$want) {
    for ($n = 1; $n -lt 1000; $n++) {
        $s = if ($n -eq 1) { $stem } else { "${stem}_$n" }
        $ok = $true
        foreach ($ext in $want.Keys) {
            $rel = Join-Path $dir ($s + $ext)
            $abs = Join-Path $TargetRoot $rel
            if ($reserved.ContainsKey($rel.ToLowerInvariant())) {
                if ($reserved[$rel.ToLowerInvariant()] -ne $want[$ext]) { $ok = $false }
            }
            elseif (Test-Path -LiteralPath $abs) {
                if ((Get-Sha256 $abs) -ne $want[$ext]) { $ok = $false }
            }
        }
        if ($ok) { return $s }
    }
    throw "No free name for $stem in $dir"
}

function Copy-Verified([string]$src, [string]$dst, [string]$sha) {
    $tmp = "$dst.partial"
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp }   # left by an interrupted run
    New-Item -ItemType Directory -Force -Path (Split-Path $dst) | Out-Null
    $hash = [Security.Cryptography.SHA256]::Create()
    $in = [IO.File]::OpenRead($src)
    $out = [IO.File]::Open($tmp, 'CreateNew')
    try {
        $buf = New-Object byte[] (4MB)
        while (($read = $in.Read($buf, 0, $buf.Length)) -gt 0) {
            [void]$hash.TransformBlock($buf, 0, $read, $null, 0)
            $out.Write($buf, 0, $read)
        }
        [void]$hash.TransformFinalBlock($buf, 0, 0)
    }
    finally { $in.Dispose(); $out.Dispose() }
    $got = -join ($hash.Hash | ForEach-Object { $_.ToString('x2') })
    $hash.Dispose()
    if ($got -ne $sha) { Remove-Item -LiteralPath $tmp; throw "Source changed while copying: $src" }
    $item = Get-Item -LiteralPath $src
    [IO.File]::SetCreationTimeUtc($tmp, $item.CreationTimeUtc)
    [IO.File]::SetLastWriteTimeUtc($tmp, $item.LastWriteTimeUtc)
    [IO.File]::Move($tmp, $dst)   # fails if $dst exists: never overwrite
}

function Import-Entry($entry, [string]$dir, [string]$stem) {
    $ext = $entry.File.Extension
    $rel = Join-Path $dir ($stem + $ext)
    $abs = Join-Path $TargetRoot $rel
    $record = [ordered]@{
        sha256 = $entry.Sha; path = $rel; source = $entry.Rel; size = $entry.File.Length
        taken = if ($entry.Date) { $entry.Date.ToString('s') } else { $null }; at = (Get-Date).ToString('o')
    }
    $reserved[$rel.ToLowerInvariant()] = $entry.Sha
    if (Test-Path -LiteralPath $abs) {
        $counts.duplicate++
        $record.result = 'duplicate'
    }
    else {
        if (-not $DryRun) { Copy-Verified $entry.File.FullName $abs $entry.Sha }
        $counts.copied++
        $record.result = if ($DryRun) { 'would-copy' } else { 'copied' }
    }
    if ($null -eq $entry.Date) { $counts.nodate++ }
    Add-Jsonl $logPath $record
    if (-not $DryRun) {
        Add-Jsonl $ledgerPath ([ordered]@{ sha256 = $entry.Sha; path = $rel; source = $entry.Rel; at = $record.at })
    }
    $ledger[$entry.Sha] = $rel
}

# Live Photos: a MOV next to a photo with the same base name takes the photo's name
$byBase = @{}
foreach ($e in $local) {
    $key = (Join-Path $e.DirectoryName ([IO.Path]::GetFileNameWithoutExtension($e.Name))).ToLowerInvariant()
    if (-not $byBase.ContainsKey($key)) { $byBase[$key] = @() }
    $byBase[$key] += $e
}
$pendingBase = @{}
foreach ($f in $files) {
    if ([int]$f.Attributes -band $notLocal) {
        $pendingBase[(Join-Path $f.DirectoryName ([IO.Path]::GetFileNameWithoutExtension($f.Name))).ToLowerInvariant()] = $true
    }
}
function Get-PartnerPhoto($entry) {
    $key = (Join-Path $entry.File.DirectoryName ([IO.Path]::GetFileNameWithoutExtension($entry.File.Name))).ToLowerInvariant()
    if ($byBase.ContainsKey($key)) {
        foreach ($p in $byBase[$key]) { if ($images -contains $p.Extension.ToLowerInvariant()) { return $p } }
    }
    return $null
}

$byFile = @{}
foreach ($e in $todo) { $byFile[$e.File.FullName] = $e }
$done = @{}
foreach ($e in $todo) {
    if ($done.ContainsKey($e.File.FullName)) { continue }
    if ($ledger.ContainsKey($e.Sha)) { $counts.known++; continue }   # same content imported earlier this run
    try {
        $isMov = $e.File.Extension -ieq '.mov'
        $photo = if ($isMov) { Get-PartnerPhoto $e } else { $null }
        if ($isMov -and $null -eq $photo) {
            $key = (Join-Path $e.File.DirectoryName ([IO.Path]::GetFileNameWithoutExtension($e.File.Name))).ToLowerInvariant()
            if ($pendingBase.ContainsKey($key)) { $counts.pending++; continue }   # its photo is still downloading
        }
        if ($photo -and -not $byFile.ContainsKey($photo.FullName)) {
            # Photo imported in an earlier run: the MOV follows the name the ledger gave it
            $photoSha = Get-FileHashCached $photo ($photo.FullName.Substring($SourceRoot.TrimEnd('\', '/').Length).TrimStart('\', '/'))
            if (-not $ledger.ContainsKey($photoSha)) { $counts.pending++; continue }   # photo not imported yet
            $photoRel = $ledger[$photoSha]
            $dir = Split-Path $photoRel
            $stem = Resolve-Stem $dir ([IO.Path]::GetFileNameWithoutExtension($photoRel)) @{ $e.File.Extension = $e.Sha }
            $e.Date = $null
            Import-Entry $e $dir $stem
            $done[$e.File.FullName] = $true
            continue
        }
        $lead = if ($photo) { $byFile[$photo.FullName] } else { $e }
        $movie = $null
        if (-not $isMov) {
            $key = (Join-Path $e.File.DirectoryName ([IO.Path]::GetFileNameWithoutExtension($e.File.Name))).ToLowerInvariant()
            if ($images -contains $e.File.Extension.ToLowerInvariant() -and $byBase.ContainsKey($key)) {
                foreach ($p in $byBase[$key]) { if ($p.Extension -ieq '.mov' -and $byFile.ContainsKey($p.FullName)) { $movie = $byFile[$p.FullName] } }
            }
        }
        elseif ($photo) { $movie = $e }

        $taken = Get-TakenDate $lead
        if ($taken) { $lead.Date = $taken[0]; $lead.DateOnly = $taken[1] }
        $dir, $stem = Get-TargetStem $lead
        $want = @{ $lead.File.Extension = $lead.Sha }
        if ($movie -and $movie -ne $lead) { $want[$movie.File.Extension] = $movie.Sha }
        $stem = Resolve-Stem $dir $stem $want
        Import-Entry $lead $dir $stem
        $done[$lead.File.FullName] = $true
        if ($movie -and $movie -ne $lead) {
            $movie.Date = $lead.Date
            Import-Entry $movie $dir $stem
            $done[$movie.File.FullName] = $true
        }
    }
    catch { $counts.errors++; Write-Warning "Import failed: $($e.Rel) ($_)" }
}

$summary = [ordered]@{ dryRun = [bool]$DryRun; finished = (Get-Date).ToString('o') }
foreach ($k in $counts.Keys) { $summary[$k] = $counts[$k] }
[IO.File]::WriteAllText((Join-Path $StatePath 'import-summary.json'), ($summary | ConvertTo-Json -Compress), $utf8)
$counts.GetEnumerator() | ForEach-Object { Write-Host ('{0,-10} {1}' -f $_.Key, $_.Value) }
if ($counts.errors -gt 0) { throw "$($counts.errors) files failed" }
