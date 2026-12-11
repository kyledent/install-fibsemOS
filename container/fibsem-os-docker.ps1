<#
.SYNOPSIS
  Run fibsemOS from the Docker image on Windows 11 with Docker Desktop.
  EXPERIMENTAL: not yet tested on Windows (docs/containers.md).

.DESCRIPTION
  Start it through fibsem-os-docker.cmd (double-click, or from a prompt).
  The window appears through WSLg, Windows' built-in display server for
  Linux programs. fibsemOS's config, logs and experiments are kept in
  %USERPROFILE%\.fibsem.

    fibsem-os-docker.cmd                      AutoLamella
    fibsem-os-docker.cmd --quickstart         AutoLamella, connected at start
    fibsem-os-docker.cmd fibsem               the fibsemOS UI
    fibsem-os-docker.cmd verify --check-network
    fibsem-os-docker.cmd poll --host 192.168.0.1
    fibsem-os-docker.cmd shell                a shell inside the image

  Environment: FIBSEM_OS_IMAGE (default fibsem-os:latest), FIBSEM_OS_STATE
  (default %USERPROFILE%\.fibsem), FIBSEM_OS_GPU=wsl to try GPU rendering
  (software rendering otherwise), FIBSEM_OS_DOCKER_ARGS for extra options.

.NOTES
  Works in Windows PowerShell 5.1 and PowerShell 7. No param() block, so
  options such as --quickstart reach fibsemOS as they are.
#>

$ErrorActionPreference = 'Stop'

function Fail([string]$Message) { Write-Host "[fibsem-os] $Message" -ForegroundColor Red; exit 1 }

$image = if ($env:FIBSEM_OS_IMAGE) { $env:FIBSEM_OS_IMAGE } else { 'fibsem-os:latest' }
$state = if ($env:FIBSEM_OS_STATE) { $env:FIBSEM_OS_STATE } else { Join-Path $env:USERPROFILE '.fibsem' }

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Fail "Docker is not installed (Docker Desktop: https://docs.docker.com/desktop/)."
}
& docker image inspect $image *> $null
if ($LASTEXITCODE -ne 0) {
    Fail ("No image $image. Is Docker Desktop running? Load a saved image with " +
          "'docker load -i fibsem-os.tar', or build one (docs\containers.md).")
}
New-Item -ItemType Directory -Force -Path (Join-Path $state 'home') | Out-Null

# The daemon runs in Docker Desktop's VM, which sees WSLg at this path.
$wslg = '/run/desktop/mnt/host/wslg'
$opts = @(
    'run', '--rm', '--init',
    '-v', "${state}:/fibsem-state", '-e', 'FIBSEM_HOME=/fibsem-state',
    '-e', 'HOME=/fibsem-state/home',
    '-v', "${wslg}/.X11-unix:/tmp/.X11-unix", '-v', "${wslg}:/mnt/wslg",
    '-e', 'DISPLAY=:0', '-e', 'WAYLAND_DISPLAY=wayland-0',
    '-e', 'XDG_RUNTIME_DIR=/mnt/wslg/runtime-dir', '-e', 'PULSE_SERVER=/mnt/wslg/PulseServer'
)
if (-not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected) { $opts += '-it' }

if ($env:FIBSEM_OS_GPU -eq 'wsl') {
    # Mesa's d3d12 driver over /dev/dxg, using the Windows GPU driver.
    $opts += @('--device', '/dev/dxg', '-v', '/usr/lib/wsl:/usr/lib/wsl:ro',
               '-e', 'LD_LIBRARY_PATH=/usr/lib/wsl/lib')
} else {
    $opts += @('-e', 'LIBGL_ALWAYS_SOFTWARE=1')
}

foreach ($name in 'LIBGL_ALWAYS_SOFTWARE', 'GALLIUM_DRIVER', 'QT_QPA_PLATFORM') {
    $value = [Environment]::GetEnvironmentVariable($name)
    if ($value) { $opts += @('-e', "$name=$value") }
}
if ($env:FIBSEM_OS_DOCKER_ARGS) { $opts += ($env:FIBSEM_OS_DOCKER_ARGS -split '\s+' | Where-Object { $_ }) }

$rest = @($args | ForEach-Object { [string]$_ })
if ($rest.Count -gt 0 -and $rest[0] -eq 'exec') {
    if ($rest.Count -lt 2) { Fail "exec needs a command." }
    $opts += @('--entrypoint', $rest[1], $image)
    if ($rest.Count -gt 2) { $opts += $rest[2..($rest.Count - 1)] }
} else {
    $opts += $image
    $opts += $rest
}

& docker @opts
exit $LASTEXITCODE
