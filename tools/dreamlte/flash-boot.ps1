param(
    [Parameter(Mandatory)][string]$Image
)
# Write a Samsung BOOT image (Galaxy S8+ SM-G955F, dream2lte) from TWRP over adb and
# verify the readback byte-for-byte.
#
# Only by-name/BOOT (sda7) is written. The image must be one of the
# tools/dreamlte/repack-boot.ps1 or make-boot.sh outputs; the phone has to be
# in TWRP (adb state "recovery").
#
# Usage: tools\dreamlte\flash-boot.ps1 -Image out\BOOT-dream2lte-0131-c8-1792m.img
# adb prints its progress on stderr, which Windows PowerShell would turn into
# a terminating error under 'Stop'; every step checks $LASTEXITCODE instead.
$ErrorActionPreference = 'Continue'
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
if (-not [System.IO.Path]::IsPathRooted($Image)) { $Image = Join-Path $repo $Image }
if (-not (Test-Path $Image)) { throw "missing image: $Image" }
$size = (Get-Item $Image).Length
$expect = (Get-FileHash $Image -Algorithm SHA256).Hash

$adb = 'adb'
if (-not (Get-Command $adb -ErrorAction SilentlyContinue)) {
    $candidate = 'C:\platform-tools\adb.exe'
    if (Test-Path $candidate) { $adb = $candidate } else { throw 'adb not found' }
}
$state = (& $adb get-state 2>&1 | Out-String).Trim()
if ($state -ne 'recovery') { throw "adb state is '$state', expected 'recovery' (TWRP)" }
$boot = (& $adb shell 'readlink -f /dev/block/by-name/BOOT' 2>&1 | Out-String).Trim()
if ($boot -ne '/dev/block/sda7') { throw "by-name/BOOT resolves to '$boot', expected /dev/block/sda7" }

Write-Output "image:  $Image $size B $expect"
& $adb push $Image /sdcard/boot-new.img | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'adb push failed' }
& $adb shell 'dd if=/sdcard/boot-new.img of=/dev/block/by-name/BOOT bs=4096 conv=fsync; sync'
if ($LASTEXITCODE -ne 0) { throw 'dd write failed' }
# Read back ceil(size/4096) blocks, then compare the first $size bytes.
$blocks = [int][Math]::Ceiling($size / 4096.0)
& $adb shell "dd if=/dev/block/by-name/BOOT of=/sdcard/boot-back.img bs=4096 count=$blocks"
if ($LASTEXITCODE -ne 0) { throw 'dd readback failed' }
$back = Join-Path $env:TEMP 'boot-back.img'
& $adb pull /sdcard/boot-back.img $back | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'adb pull failed' }
$bytes = [System.IO.File]::ReadAllBytes($back)
if ($bytes.Length -lt $size) { throw "readback short: $($bytes.Length) < $size" }
$sha = [System.Security.Cryptography.SHA256]::Create()
$got = ($sha.ComputeHash($bytes[0..($size - 1)])) | ForEach-Object { $_.ToString('X2') }
$got = $got -join ''
Write-Output "back:   $got"
if ($got -ne $expect) { throw "readback mismatch (expected $expect)" }
& $adb shell 'rm -f /sdcard/boot-new.img /sdcard/boot-back.img'
Write-Output 'BOOT written and verified'
