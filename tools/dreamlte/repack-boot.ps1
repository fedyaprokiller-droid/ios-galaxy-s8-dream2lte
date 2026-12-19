param(
    [Parameter(Mandatory)][string]$Kernel,
    [Parameter(Mandatory)][string]$Cmdline,
    [Parameter(Mandatory)][string]$Out,
    [string]$Adt = 'out\dream2lte-1792m.adt',
    [string]$HeaderBoot = 'out\BOOT-dream2lte-0129-c8-1792m.img',
    [string]$Loader = 'shim\dreamlte\out\Image',
    [int]$AdtShift = 0
)
# Repack a Galaxy S8+ (SM-G955F, dream2lte) BOOT image on Windows, without WSL:
# tools\dreamlte\make-boot.sh needs bash, realpath and the cross loader build,
# but only the payload (kernel + ADT + cmdline) and the boot header change
# between kernel builds. This script reuses the already-built shim loader.
#
# $HeaderBoot may be any BOOT image that was itself built from the real stock
# BOOT: dreamlte_mkboot.py only copies the stock header fields (addresses,
# page size, os_version, name) and the DTBH section out of it.
#
# The pipeline is proven byte-identical: rebuilding payload-0129 and
# BOOT-dream2lte-0129 from the 0129 kernel reproduces both SHA-256 sums.
#
# Usage:
#   tools\dreamlte\repack-boot.ps1 -Kernel out\ci-xnu-RUN\kernel.development.a5xelte `
#       -Cmdline "debug=0xc serial=3 ... sweetfb_hz=30" -Out out\BOOT-dream2lte-0131-c8-1792m.img
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$python = if (Get-Command python -ErrorAction SilentlyContinue) { 'python' } elseif (Get-Command python3 -ErrorAction SilentlyContinue) { 'python3' } else { throw 'python not found' }
function Resolve-RepoPath([string]$p) {
    if ([System.IO.Path]::IsPathRooted($p)) { return $p }
    return (Join-Path $repo $p)
}
$Kernel = Resolve-RepoPath $Kernel
$Adt = Resolve-RepoPath $Adt
$HeaderBoot = Resolve-RepoPath $HeaderBoot
$Loader = Resolve-RepoPath $Loader
$Out = Resolve-RepoPath $Out
foreach ($f in @($Kernel, $Adt, $HeaderBoot, $Loader)) {
    if (-not (Test-Path $f)) { throw "missing input: $f" }
}
if ($Cmdline.Length -ge 608) { throw "cmdline is $($Cmdline.Length) bytes; the payload field holds at most 607" }
$work = Join-Path $repo 'shim\dreamlte\out'
New-Item -ItemType Directory -Force $work | Out-Null
$payload = Join-Path (Split-Path $Out -Parent) ((Split-Path $Out -Leaf) -replace '\.img$', '.bin')
if (-not $payload) { $payload = Join-Path $work 'payload.bin' }

& $python (Join-Path $repo 'tools\mkpayload.py') $Kernel $Adt $payload --cmdline $Cmdline --adt-shift $AdtShift
if ($LASTEXITCODE -ne 0) { throw 'mkpayload failed' }
& $python (Join-Path $repo 'tools\dreamlte_mkboot.py') $HeaderBoot $Loader $payload $Out
if ($LASTEXITCODE -ne 0) { throw 'mkboot failed' }
$payloadHash = (Get-FileHash $payload -Algorithm SHA256).Hash
$bootHash = (Get-FileHash $Out -Algorithm SHA256).Hash
$bootSize = (Get-Item $Out).Length
Write-Output "payload: $payload $((Get-Item $payload).Length) B $payloadHash"
Write-Output "boot:    $Out $bootSize B $bootHash"
