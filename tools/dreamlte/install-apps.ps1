# Install a shell + coreutils, NewTerm, Filza and S8Games into an iOS 16 HFS+
# root image, offline, in the ASoftware helper VM.
#
#   tools\dreamlte\install-apps.ps1 -Image E:\hakios\ios16-s8bench.img `
#       -S8GamesIpa out\apps\S8Games.ipa
#
# The image is mounted read-write inside the helper VM, everything is copied,
# the volume is fsck'd clean, then only the changed chunks need to be flashed
# with tools\dreamlte\flash-chunks.ps1 (TWRP has no HFS+ driver).
param(
	[Parameter(Mandatory)][string]$Image,
	[string]$S8GamesIpa = '',
	[string]$S8GamesApp = '',
	[switch]$SkipGames,
	[string]$Helper = 'E:\ASoftware\installer\helper\out',
	[string]$Qemu = 'E:\ASoftware\work\qemu\qemu-system-aarch64.exe',
	[switch]$KeepJob,
	[switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent

function Fail([string]$m) { Write-Host "install-apps: $m" -ForegroundColor Red; exit 1 }
function Say([string]$m) { Write-Host "install-apps: $m" }

if (-not (Test-Path $Image)) { Fail "no image at $Image" }
$Image = (Resolve-Path $Image).Path
$len = (Get-Item $Image).Length
if ($len % 512) { Fail "$Image is $len bytes, not a whole number of sectors" }
Say "target: $Image ($([math]::Round($len/1GB,2)) GiB)"

$procursus = Join-Path $repo 'out\apps\overlay\procursus.tar'
$newterm = Join-Path $repo 'out\apps\newterm3\data\var\jb\Applications\NewTerm.app'
$filza = Join-Path $repo 'out\apps\filza\extract\Applications\Filza.app'
$filzaLibexec = Join-Path $repo 'out\apps\filza\extract\usr\libexec\filza'
$filzaDaemons = Join-Path $repo 'out\apps\filza\extract\Library\LaunchDaemons'
$neofetchDir = Join-Path $repo 'out\apps\neofetch'
$nfScript = Join-Path $neofetchDir 'neofetch_7.1.0+20220216.ccd5d9f_iphoneos-arm64\root\var\jb\usr\bin\neofetch'
$nfGawk = Join-Path $neofetchDir 'gawk_5.3.0_iphoneos-arm64\root\var\jb\usr\bin\gawk'
$nfMpfr = Join-Path $neofetchDir 'libmpfr6_4.1.0_iphoneos-arm64\root\var\jb\usr\lib\libmpfr.6.dylib'

foreach ($p in @($procursus, $newterm, $filza, $filzaLibexec, $filzaDaemons, $nfScript, $nfGawk, $nfMpfr)) {
	if (-not (Test-Path $p)) { Fail "missing $p" }
}
foreach ($t in @("$Helper\Image.gz", "$Helper\initrd.gz")) { if (-not (Test-Path $t)) { Fail "helper VM file missing: $t" } }
if (-not (Test-Path $Qemu)) { Fail "qemu missing: $Qemu" }
if (-not (Get-Command tar.exe -ErrorAction SilentlyContinue)) { Fail 'tar.exe not found (Windows 10 1803+ has it)' }

$gamesSrc = ''
if (-not $SkipGames) {
	if ($S8GamesApp) {
		$gamesSrc = $S8GamesApp
	} elseif ($S8GamesIpa) {
		$tmp = Join-Path ([IO.Path]::GetTempPath()) ("s8games-ipa-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
		New-Item -ItemType Directory -Force $tmp | Out-Null
		& tar.exe -xf (Resolve-Path $S8GamesIpa).Path -C $tmp
		if ($LASTEXITCODE) { Fail "could not unpack $S8GamesIpa" }
		$gamesSrc = Join-Path $tmp 'Payload\S8Games.app'
		if (-not (Test-Path $gamesSrc)) { $gamesSrc = Join-Path $tmp 'S8Games.app' }
		if (-not (Test-Path $gamesSrc)) { Fail "$S8GamesIpa has no S8Games.app" }
	} else {
		Fail 'pass -S8GamesIpa/-S8GamesApp or -SkipGames'
	}
	if (-not (Test-Path (Join-Path $gamesSrc 'Info.plist'))) { Fail "$gamesSrc has no Info.plist" }
}

$job = Join-Path ([IO.Path]::GetTempPath()) ("s8apps-job-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force (Join-Path $job '.job') | Out-Null
New-Item -ItemType Directory -Force (Join-Path $job 'apps') | Out-Null

Say 'staging the Procursus toolset'
Copy-Item $procursus (Join-Path $job 'procursus.tar')

function StageApp([string]$src, [string]$name) {
	Say "staging $name"
	$dst = Join-Path $job "apps\$name"
	robocopy $src $dst /E /NFL /NDL /NJH /NJS /NP /R:2 /W:1 | Out-Null
	if ($LASTEXITCODE -ge 8) { Fail "robocopy failed ($LASTEXITCODE) copying $src" }
}
StageApp $newterm 'NewTerm.app'
StageApp $filza 'Filza.app'
if (-not $SkipGames) { StageApp $gamesSrc 'S8Games.app' }

Say 'staging the Filza helper'
New-Item -ItemType Directory -Force (Join-Path $job 'filza\libexec') | Out-Null
New-Item -ItemType Directory -Force (Join-Path $job 'filza\daemons') | Out-Null
robocopy $filzaLibexec (Join-Path $job 'filza\libexec') /E /NFL /NDL /NJH /NJS /NP /R:2 /W:1 | Out-Null
if ($LASTEXITCODE -ge 8) { Fail 'robocopy failed copying the Filza helper' }
robocopy $filzaDaemons (Join-Path $job 'filza\daemons') /E /NFL /NDL /NJH /NJS /NP /R:2 /W:1 | Out-Null
if ($LASTEXITCODE -ge 8) { Fail 'robocopy failed copying the Filza daemons' }

Say 'staging neofetch'
New-Item -ItemType Directory -Force (Join-Path $job 'neofetch') | Out-Null
Copy-Item $nfScript (Join-Path $job 'neofetch\neofetch')
Copy-Item $nfGawk (Join-Path $job 'neofetch\gawk')
Copy-Item $nfMpfr (Join-Path $job 'neofetch\libmpfr.6.dylib')

$guest = Join-Path $PSScriptRoot 'install-apps.sh'
if (-not (Test-Path $guest)) { Fail "guest script missing: $guest" }
$sh = ([IO.File]::ReadAllText($guest)) -replace "`r`n", "`n"
[IO.File]::WriteAllText((Join-Path $job 'install-apps.sh'), $sh, (New-Object System.Text.UTF8Encoding $false))
$utf8 = New-Object System.Text.UTF8Encoding $false
[IO.File]::WriteAllText((Join-Path $job 'run.sh'), "#!/bin/bash`nset -eu`nDISK=/work/disk MNT=/ios bash /work/install-apps.sh`n", $utf8)
[IO.File]::WriteAllText((Join-Path $job '.job\run'), "run.sh`n", $utf8)
[IO.File]::WriteAllText((Join-Path $job '.job\disks'), "d0 disk`n", $utf8)

$tar = Join-Path ([IO.Path]::GetTempPath()) ("s8apps-job-" + [guid]::NewGuid().ToString('N').Substring(0, 8) + ".tar")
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
	'-device', 'virtio-blk-device,drive=d0,serial=d0'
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
	if ($l -cmatch '^APPS: (.*)') { $script:last = $Matches[1] }
}
$ErrorActionPreference = 'Stop'
if (-not $KeepJob) {
	Remove-Item -Recurse -Force $job -ErrorAction SilentlyContinue
	Remove-Item -Force $tar -ErrorAction SilentlyContinue
}
if ($null -eq $rc) { Fail 'the helper VM did not report a job exit code (see the output above)' }
if ($rc -ne 0) { Fail "the guest job failed with exit code $rc (last message: $last)" }
Say "done: $last"
Say "next: tools\dreamlte\chunk-manifest.py `"$Image`" manifest.json 32"
Say "then: tools\dreamlte\flash-chunks.ps1 -Image `"$Image`" -Manifest manifest.json"
