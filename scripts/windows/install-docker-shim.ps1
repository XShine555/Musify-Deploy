<#
.SYNOPSIS
Makes `docker` work from Windows when Docker Engine runs inside a WSL distribution.

.DESCRIPTION
Creates docker.cmd in a per-user folder and adds that folder to the user PATH.
The shim runs `docker` inside the distribution, in the same directory, so
relative paths in compose commands keep working. Nothing is installed in WSL.

.PARAMETER Distro
WSL distribution that runs Docker. Defaults to the default distribution.

.PARAMETER InstallDirectory
Where docker.cmd is written. It must be on the PATH.
#>
param(
    [string]$Distro,
    [string]$InstallDirectory = (Join-Path $env:LOCALAPPDATA 'DockerWsl\bin')
)

$ErrorActionPreference = 'Stop'

function Get-DefaultDistribution {
    $listing = (& wsl.exe --list --quiet) -join "`n"
    $names = @(($listing -replace "`0", '') -split "`r?`n" | Where-Object { $_.Trim() })
    if (!$names) {
        throw 'No WSL distribution is installed.'
    }

    return $names[0].Trim()
}

if (!$Distro) {
    $Distro = Get-DefaultDistribution
}

& wsl.exe -d $Distro --exec docker --version
if ($LASTEXITCODE -ne 0) {
    throw "Docker is not available in the WSL distribution '$Distro'."
}

New-Item -ItemType Directory -Force -Path $InstallDirectory | Out-Null
$shimPath = Join-Path $InstallDirectory 'docker.cmd'
Set-Content -LiteralPath $shimPath -Encoding ASCII -Value @(
    '@echo off',
    "wsl.exe -d $Distro --exec docker %*",
    'exit /b %ERRORLEVEL%'
)

$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$entries = @($userPath -split ';' | Where-Object { $_ })
if ($entries -notcontains $InstallDirectory) {
    [Environment]::SetEnvironmentVariable('Path', (($entries + $InstallDirectory) -join ';'), 'User')
    Write-Output "Added $InstallDirectory to the user PATH. Open a new terminal to pick it up."
}

Write-Output "docker.cmd -> WSL distribution '$Distro' ($shimPath)"
