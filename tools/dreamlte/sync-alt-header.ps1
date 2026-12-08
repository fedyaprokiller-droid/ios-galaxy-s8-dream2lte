# Copy the primary HFS+ volume header over the stale alternate one.
#
#   tools\dreamlte\sync-alt-header.ps1 -Image E:\hakios\ios16-s8bench.img
#
# The primary header is the 512 bytes at offset 1024, the alternate is the 512
# bytes at (image size - 1024). Linux writes only the primary on mount; 7-Zip
# then reports a header mismatch, so re-run this after the last helper-VM mount.
param(
	[Parameter(Mandatory)][string]$Image,
	[switch]$Check
)
$ErrorActionPreference = 'Stop'

function Fail([string]$m) { Write-Host "sync-alt-header: $m" -ForegroundColor Red; exit 1 }

if (-not (Test-Path $Image)) { Fail "no image at $Image" }
$Image = (Resolve-Path $Image).Path
$len = (Get-Item $Image).Length
if ($len % 512 -or $len -lt 4096) { Fail "$Image is $len bytes, not a valid whole-disk image" }

$fs = [IO.File]::Open($Image, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::ReadWrite)
try {
	$primary = New-Object byte[] 512
	$alternate = New-Object byte[] 512
	$fs.Position = 1024
	[void]$fs.Read($primary, 0, 512)
	$fs.Position = $len - 1024
	[void]$fs.Read($alternate, 0, 512)
	$same = -not (Compare-Object $primary $alternate -SyncWindow 0)
	if ($same) { Write-Host "sync-alt-header: headers already match"; exit 0 }
	if ($Check) { Fail 'headers differ (run without -Check to fix)' }
	$fs.Position = $len - 1024
	$fs.Write($primary, 0, 512)
	$fs.Flush($true)
	Write-Host "sync-alt-header: alternate header overwritten from the primary"
} finally {
	$fs.Dispose()
}
