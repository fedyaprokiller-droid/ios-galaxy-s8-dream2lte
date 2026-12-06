param([Parameter(Mandatory)][string]$Name)
# Pull the logs of the previous iOS boot from a Galaxy S8/S8+ in TWRP:
#  - the kernel's on-disk console ring (last 1025 blocks of USERDATA),
#    decoded with tools/sweet-log.py -> logs/sweetlog-NAME.txt
#  - the loader + early kernel text in ramoops pmsg -> logs/pmsg-NAME.txt
# Usage: tools\dreamlte\pull-sweetlog.ps1 v25
#
# dream2lte: USERDATA is sda28 (the S8 doc's sda24 is OMR on this phone), so the
# partition is resolved through /dev/block/by-name/USERDATA, never by number.
# The host is Windows: no WSL is assumed; python/python3 is used directly.
$ErrorActionPreference = 'Continue'
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$dir = Join-Path $repo 'logs'
New-Item -ItemType Directory -Force $dir | Out-Null
$bin = Join-Path $dir "sweetlog-$Name.bin"
$txt = Join-Path $dir "sweetlog-$Name.txt"
$pmsg = Join-Path $dir "pmsg-$Name.txt"

# adb is often not on PATH.
$adb = 'adb'
if (-not (Get-Command $adb -ErrorAction SilentlyContinue)) {
    $candidate = 'C:\platform-tools\adb.exe'
    if (Test-Path $candidate) { $adb = $candidate }
}

# /tmp is not always writable in TWRP; /sdcard worked on dream2lte.
# toybox `blockdev --getsize64` and its shell arithmetic overflow a 54 GB
# partition at 32 bits (it printed a negative skip), so read the size as a
# string and compute the block offset here, where Int64 is real.
$sizeText = (& $adb shell 'blockdev --getsize64 /dev/block/by-name/USERDATA' 2>&1 | Out-String).Trim()
$size = [Int64]$sizeText
$skip = [Int64]($size / 4096) - 1025
if ($size -le 0 -or $skip -lt 0) { throw "bad USERDATA size '$sizeText'" }
& $adb shell "dd if=/dev/block/by-name/USERDATA of=/sdcard/slog.bin bs=4096 skip=$skip count=1025"
& $adb pull /sdcard/slog.bin $bin | Out-Null
& $adb pull /sys/fs/pstore/pmsg-ramoops-0 $pmsg | Out-Null

$python = if (Get-Command python -ErrorAction SilentlyContinue) { 'python' } elseif (Get-Command python3 -ErrorAction SilentlyContinue) { 'python3' } else { $null }
if ($python) {
    & $python (Join-Path $repo 'tools\sweet-log.py') $bin $txt
} else {
    Write-Output 'python not found; pulled the raw area only'
}
Write-Output "kernel log: $txt"
Write-Output "pmsg log:   $pmsg"
