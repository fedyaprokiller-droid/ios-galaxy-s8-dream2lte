# Restore the original Apple system binaries that the Procursus overlay
# overwrote, from the pristine image, offline, in the ASoftware helper VM.
#
#   tools\dreamlte\restore-system.ps1 -Image E:\hakios\ios16-s8bench.img `
#       -Reference E:\hakios\ios16-root.img
#
# The image is mounted read-write inside the helper VM, the two files are
# copied with `cp -a` from the reference (mounted read-only), the volume is
# fsck'd clean. Only the changed chunks then need to be flashed with
# tools\dreamlte\flash-chunks.ps1 (TWRP has no HFS+ driver).
param(
	[Parameter(Mandatory)][string]$Image,
	[Parameter(Mandatory)][string]$Reference,
	[string]$Helper = 'E:\ASoftware\installer\helper\out',
	[string]$Qemu = 'E:\ASoftware\work\qemu\qemu-system-aarch64.exe',
	[switch]$KeepJob,
	[switch]$DryRun
)
$ErrorActionPreference = 'Stop'

# Known-good pristine originals (extracted from E:\hakios\ios16-root.img).
$manifest = @(
	@{ Path = 'usr/libexec/dirs_cleaner'; Sha256 = 'F9EE81F822C5577CF013182D11CFD730C4E7C803B5945D91DCCC44661934E10F' },
	@{ Path = 'usr/bin/ltop';             Sha256 = '964570207F59C0ADBBF976949803AA803E4F1424760925C3AAD8FBCB52E166F2' }
)

function Fail([string]$m) { Write-Host "restore-system: $m" -ForegroundColor Red; exit 1 }
function Say([string]$m) { Write-Host "restore-system: $m" }

foreach ($p in @($Image, $Reference)) { if (-not (Test-Path $p)) { Fail "no image at $p" } }
$Image = (Resolve-Path $Image).Path
$Reference = (Resolve-Path $Reference).Path
if ($Image -eq $Reference) { Fail 'the target and the reference are the same file' }
foreach ($p in @($Image, $Reference)) {
	$len = (Get-Item $p).Length
	if ($len % 512) { Fail "$p is $len bytes, not a whole number of sectors" }
	Say "disk: $p ($([math]::Round($len/1GB,2)) GiB)"
}
foreach ($t in @("$Helper\Image.gz", "$Helper\initrd.gz")) { if (-not (Test-Path $t)) { Fail "helper VM file missing: $t" } }
if (-not (Test-Path $Qemu)) { Fail "qemu missing: $Qemu" }
if (-not (Get-Command tar.exe -ErrorAction SilentlyContinue)) { Fail 'tar.exe not found (Windows 10 1803+ has it)' }

$job = Join-Path ([IO.Path]::GetTempPath()) ("s8fix-job-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force (Join-Path $job '.job') | Out-Null
New-Item -ItemType Directory -Force (Join-Path $job 'expected') | Out-Null

$utf8 = New-Object System.Text.UTF8Encoding $false
foreach ($e in $manifest) {
	$name = Split-Path $e.Path -Leaf
	[IO.File]::WriteAllText((Join-Path $job "expected\$name.sha256"), $e.Sha256 + "`n", $utf8)
}

$guest = Join-Path $PSScriptRoot 'restore-system.sh'
if (-not (Test-Path $guest)) { Fail "guest script missing: $guest" }
$sh = ([IO.File]::ReadAllText($guest)) -replace "`r`n", "`n"
[IO.File]::WriteAllText((Join-Path $job 'restore-system.sh'), $sh, $utf8)
[IO.File]::WriteAllText((Join-Path $job 'run.sh'), "#!/bin/bash`nset -eu`nDISK=/work/disk BASE=/work/base MNT=/ios SRC=/src bash /work/restore-system.sh`n", $utf8)
[IO.File]::WriteAllText((Join-Path $job '.job\run'), "run.sh`n", $utf8)
[IO.File]::WriteAllText((Join-Path $job '.job\disks'), "d0 disk`nd1 base`n", $utf8)

$tar = Join-Path ([IO.Path]::GetTempPath()) ("s8fix-job-" + [guid]::NewGuid().ToString('N').Substring(0, 8) + ".tar")
$ea = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& tar.exe -cf $tar -C $job . 2>&1 | ForEach-Object { Write-Host $_ }
$tarRc = $LASTEXITCODE
$ErrorActionPreference = $ea
if ($tarRc) { Fail "tar could not pack the job ($tarRc)" }
Say "job tar: $([math]::Round((Get-Item $tar).Length/1MB,1)) MiB"

function Esc([string]$p) { $p -replace ',', ',,' }
$argl = @(
	'-M', 'virt', '-cpu', 'cortex-a76', '-smp', "$([Math]::Min(8, [Environment]::ProcessorCount))", '-m', '4G',
	'-kernel', (Join-Path $Helper 'Image.gz'), '-initrd', (Join-Path $Helper 'initrd.gz'),
	'-append', 'console=ttyAMA0 loglevel=4 asoft.job=run',
	'-display', 'none', '-monitor', 'none', '-serial', 'stdio', '-no-reboot', '-nic', 'none',
	'-drive', "file=$(Esc $tar),format=raw,if=none,id=in,readonly=on",
	'-device', 'virtio-blk-device,drive=in,serial=in',
	'-drive', "file=$(Esc $Image),format=raw,if=none,id=d0,cache=writeback",
	'-device', 'virtio-blk-device,drive=d0,serial=d0',
	'-drive', "file=$(Esc $Reference),format=raw,if=none,id=d1,readonly=on",
	'-device', 'virtio-blk-device,drive=d1,serial=d1'
)
if ($DryRun) {
	Say 'dry run, would execute:'
	Write-Host ("& '{0}' {1}" -f $Qemu, ($argl -join ' '))
	exit 0
}

$rc = $null
$script:last = ''
$ErrorActionPreference = 'Continue'
& $Qemu @argl 2>&1 | ForEach-Object {
	$l = "$(if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { $_ })".TrimEnd()
	if ($l) { Write-Host $l }
	if ($l -match 'ASOFT: done (-?\d+)') { $rc = [int]$Matches[1] }
	if ($l -cmatch '^FIX: (.*)') { $script:last = $Matches[1] }
}
$ErrorActionPreference = 'Stop'
if (-not $KeepJob) {
	Remove-Item -Recurse -Force $job -ErrorAction SilentlyContinue
	Remove-Item -Force $tar -ErrorAction SilentlyContinue
}
if ($null -eq $rc) { Fail 'the helper VM did not report a job exit code (see the output above)' }
if ($rc -ne 0) { Fail "the guest job failed with exit code $rc (last message: $last)" }
Say "done: $last"
Say "next: re-sync the alternate volume header, then chunk-manifest.py / diff-manifests.py"
