# Install S8Bench.app into an iOS 16 HFS+ root image and reset the stuck
# Accessibility / text-size preferences, offline, in the ASoftware helper VM.
#
#   tools\dreamlte\install-s8bench.ps1 -From E:\hakios\ios16-root.img `
#       -Image E:\hakios\ios16-s8bench.img
#
# With -SetupDone and no app/CLI/IPA it only rewrites
# /var/mobile/Library/Preferences/com.apple.purplebuddy.plist so Setup.app is
# skipped on the next boot:
#
#   tools\dreamlte\install-s8bench.ps1 -Image E:\hakios\ios16-s8bench.img -SetupDone
#
# -From is the pristine image (never written): it is copied to -Image first, so
# the base root stays intact. -Image is then mounted read-write inside the
# helper VM, the app is placed in /Applications, the prefs are deleted and the
# volume is fsck'd clean. Flash -Image to USERDATA afterwards with
# tools\dreamlte\flash-chunks.ps1 (TWRP has no HFS+ driver, so it cannot be
# installed live).
param(
	[Parameter(Mandatory)][string]$Image,
	[string]$From,
	[string]$Ipa = '',
	[string]$App = '',
	[string]$AppName = '',
	[string]$Cli = '',
	[string]$IpaCopy = '',
	[string]$IpaDir = 'IPA',
	[switch]$SetupDone,
	[string]$Helper = 'E:\ASoftware\installer\helper\out',
	[string]$Qemu = 'E:\ASoftware\work\qemu\qemu-system-aarch64.exe',
	[switch]$ResetPrefs = $true,
	[switch]$KeepJob,
	[switch]$DryRun,
	[switch]$Force
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
if (-not $Ipa -and -not $App -and -not $Cli -and -not $IpaCopy -and -not $SetupDone) { $Ipa = Join-Path $repo 'out\apps\S8Bench.ipa' }
if ($Ipa) { $App = ''; if (-not $AppName) { $AppName = [IO.Path]::GetFileNameWithoutExtension($Ipa) + '.app' } }
elseif ($App) { if (-not $AppName) { $AppName = Split-Path $App -Leaf } }
else { $AppName = '' }
if ($AppName -and $AppName -notmatch '^[A-Za-z0-9 .-]+\.app$') { throw "app name '$AppName' is not a simple .app name" }

function Fail([string]$m) { Write-Host "install-s8bench: $m" -ForegroundColor Red; exit 1 }
function Say([string]$m) { Write-Host "install-s8bench: $m" }

if ($Ipa) {
	if (-not (Test-Path $Ipa)) { Fail "no ipa at $Ipa (build it with .github/workflows/build-s8bench.yml)" }
} elseif ($App -and -not (Test-Path (Join-Path $App 'Info.plist'))) { Fail "$App has no Info.plist" }
if ($Cli -and -not (Test-Path $Cli)) { Fail "no CLI binary at $Cli (build it with .github/workflows/build-gputool.yml)" }
if ($IpaCopy -and -not (Test-Path $IpaCopy)) { Fail "no ipa to copy at $IpaCopy" }
if ($IpaDir -and $IpaDir -notmatch '^[A-Za-z0-9 .-]+$') { Fail "ipa dir '$IpaDir' is not a simple name" }
foreach ($t in @("$Helper\Image.gz", "$Helper\initrd.gz")) { if (-not (Test-Path $t)) { Fail "helper VM file missing: $t" } }
if (-not (Test-Path $Qemu)) { Fail "qemu missing: $Qemu" }
if (-not (Get-Command tar.exe -ErrorAction SilentlyContinue)) { Fail 'tar.exe not found (Windows 10 1803+ has it)' }
$guest = Join-Path $PSScriptRoot 'install-s8bench.sh'
if (-not (Test-Path $guest)) { Fail "guest script missing: $guest" }

# The target: copy the pristine image once, never edit -From itself.
if ($From) {
	$From = (Resolve-Path $From).Path
	if ((Test-Path $Image) -and -not $Force) { Fail "$Image exists; pass -Force to overwrite it from $From" }
	if ((Test-Path $Image) -and $Force) { Remove-Item -Force $Image }
	$full = [IO.Path]::GetFullPath($Image)
	$root = [IO.Path]::GetPathRoot($full)
	$free = (Get-PSDrive ($root.TrimEnd('\').TrimEnd(':'))).Free
	$need = (Get-Item $From).Length
	if ($free -lt $need + 512MB) { Fail "only $([math]::Round($free/1GB,1)) GiB free where $Image goes, need $([math]::Round(($need + 512MB)/1GB,1)) GiB" }
	Say "copying $([math]::Round($need/1GB,1)) GiB: $From -> $Image"
	Copy-Item $From $Image
} elseif (-not (Test-Path $Image)) { Fail "no image at $Image (and no -From to copy)" }
$Image = (Resolve-Path $Image).Path
$len = (Get-Item $Image).Length
if ($len % 512) { Fail "$Image is $len bytes, not a whole number of sectors" }
if ($len -ne (Get-Item $Image).Length) { Fail "$Image changed while it was being checked" }
Say "target: $Image ($([math]::Round($len/1GB,2)) GiB)"

# The job: the guest script, the app, and the .job control files, in a tar the
# helper VM unpacks into /work. Disk d0 is the image.
$job = Join-Path ([IO.Path]::GetTempPath()) ("s8bench-job-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force (Join-Path $job '.job') | Out-Null
# The working tree may have CRLF (core.autocrlf=true); bash in the guest cannot
# run a CRLF script, so write an LF copy into the job.
$sh = ([IO.File]::ReadAllText($guest)) -replace "`r`n", "`n"
[IO.File]::WriteAllText((Join-Path $job 'install-s8bench.sh'), $sh, (New-Object System.Text.UTF8Encoding $false))
if ($Ipa) {
	Say "staging $(Split-Path $Ipa -Leaf)"
	Copy-Item $Ipa (Join-Path $job 'app.ipa')
} elseif ($AppName) {
	New-Item -ItemType Directory -Force (Join-Path $job 'app') | Out-Null
	Say "staging $AppName"
	robocopy $App (Join-Path $job "app\$AppName") /E /NFL /NDL /NJH /NJS /NP /R:2 /W:1 | Out-Null
	if ($LASTEXITCODE -ge 8) { Fail "robocopy failed ($LASTEXITCODE) copying $App" }
}
$cliName = ''
if ($Cli) {
	$cliName = Split-Path $Cli -Leaf
	Say "staging $cliName"
	Copy-Item $Cli (Join-Path $job 'dreamgpu')
}
if ($IpaCopy) {
	Say "staging ipa copy $(Split-Path $IpaCopy -Leaf)"
	Copy-Item $IpaCopy (Join-Path $job 'ipa-copy.ipa')
}
$utf8 = New-Object System.Text.UTF8Encoding $false
$vars = "DISK=/work/disk RESET_PREFS=$(if ($ResetPrefs) { 1 } else { 0 }) SETUP_DONE=$(if ($SetupDone) { 1 } else { 0 })"
if ($AppName) { $vars = "APPNAME='$AppName' $vars" }
if ($Ipa) { $vars += " WORK_IPA=/work/app.ipa" }
if ($Cli) { $vars += " CLI_SRC=/work/dreamgpu CLI_NAME='$cliName'" }
if ($IpaCopy) { $vars += " IPA_COPY=/work/ipa-copy.ipa IPA_DIR='$IpaDir'" }
[IO.File]::WriteAllText((Join-Path $job 'run.sh'), "#!/bin/bash`nset -eu`n$vars bash /work/install-s8bench.sh`n", $utf8)
[IO.File]::WriteAllText((Join-Path $job '.job\run'), "run.sh`n", $utf8)
[IO.File]::WriteAllText((Join-Path $job '.job\disks'), "d0 disk`n", $utf8)

$tar = Join-Path ([IO.Path]::GetTempPath()) ("s8bench-job-" + [guid]::NewGuid().ToString('N').Substring(0, 8) + ".tar")
$ea = $ErrorActionPreference
$ErrorActionPreference = 'Continue'   # tar writes its warnings to stderr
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
$fail = $null
$ErrorActionPreference = 'Continue'
& $Qemu @argl 2>&1 | ForEach-Object {
	$l = "$(if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { $_ })".TrimEnd()
	if ($l) { Write-Host $l }
	if ($l -match 'ASOFT: done (-?\d+)') { $rc = [int]$Matches[1] }
	if ($l -cmatch '^S8BENCH: (.*)') { $script:last = $Matches[1] }
}
$ErrorActionPreference = 'Stop'
if (-not $KeepJob) { Remove-Item -Recurse -Force $job -ErrorAction SilentlyContinue; Remove-Item -Force $tar -ErrorAction SilentlyContinue }
if ($null -eq $rc) { Fail 'the helper VM did not report a job exit code (see the output above)' }
if ($rc -ne 0) { Fail "the guest job failed with exit code $rc (last message: $last)" }
if ($SetupDone) { Say 'done: the Setup assistant is marked finished in purplebuddy.plist' }
if ($AppName) { Say "done: $AppName is in /Applications and the prefs are reset" }
Say "flash it: tools\dreamlte\chunk-manifest.py `"$Image`" manifest.json 32; tools\dreamlte\flash-chunks.ps1 -Image `"$Image`" -Manifest manifest.json"
