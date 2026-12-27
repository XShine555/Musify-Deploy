<#
.SYNOPSIS
Starts, stops and inspects the Musify development stack with Docker.

.DESCRIPTION
  musify up [local|lan|tunnel]   Start the infrastructure if needed, then Musify's API, worker,
                                 gateway, WebApp and development edge.
  musify down                    Stop Musify. Add -Infra to stop the infrastructure too.
  musify status                  Show the mode, the containers and the addresses.
  musify logs [service]          Follow the logs of one service or all of them.
  musify infra [up|down]         Start or stop only the infrastructure (VPS Services). When it is
                                 already running, `up` applies the changes in its files.

Modes:
  local   This computer only (127.0.0.1).
  lan     Also reachable from other devices on the local network, for example Native on a phone.
  tunnel  Also reachable from the internet through a Cloudflare Quick Tunnel (public, unauthenticated).

.PARAMETER NoBuild
Skip rebuilding the images on `up`.

.PARAMETER Infra
With `down`, also stop the infrastructure.

.PARAMETER LanAddress
With `up lan`, this computer's address on the local network. Detected when omitted.
#>
param(
    [Parameter(Position = 0)]
    [ValidateSet('up', 'down', 'status', 'logs', 'infra', 'help')]
    [string]$Command = 'help',

    [Parameter(Position = 1)]
    [string]$Target,

    [switch]$NoBuild,
    [switch]$Infra,
    [string]$LanAddress
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'stack-lib.ps1')
Set-Location $script:DeployRoot

function Write-Addresses {
    param([string]$Mode)

    $settings = Get-StackSettings
    Write-Output ''
    Write-Output "Mode: $Mode"
    switch ($Mode) {
        'lan' {
            $address = $settings['LAN_HOST_IP']
            Write-Output "  WebApp (this computer)  http://localhost:3000"
            Write-Output "  API                     http://${address}:5111/scalar/v1"
            Write-Output "  Gateway                 http://${address}:8081/health"
            Write-Output "  Identity issuer         http://${address}:8080"
            Write-Output '  Native on a phone: use the API and issuer addresses above.'
        }
        'tunnel' {
            $remote = Read-EnvironmentFile -Path (Join-Path $script:DeployRoot '.env.remote-url')
            Write-Output "  Public address          $($remote['PUBLIC_REMOTE_URL'])"
            Write-Output '  Anyone with that address reaches this stack. Run `musify down` when finished.'
        }
        default {
            Write-Output '  WebApp                  http://localhost:3000'
            Write-Output '  API reference           http://localhost:5111/scalar/v1'
            Write-Output '  Gateway health          http://localhost:8081/health'
            Write-Output '  Restricted dev proxy    http://localhost:8088/auth'
        }
    }

    Write-Output '  Identity console        http://host.docker.internal:8080/ui/console'
}

# Takes back what a mode changed outside Musify's own containers.
function Undo-Mode {
    param([string]$Mode)

    Stop-LanForwarder
    if ($Mode -eq 'tunnel') {
        & (Join-Path $PSScriptRoot 'tunnel.ps1') -Action Restore
    }

    if ($Mode -eq 'lan') {
        & (Join-Path $PSScriptRoot 'tunnel.ps1') -Action UntrustAddress -Address (Get-StackSettings)['LAN_HOST_IP']
    }
}

function Invoke-Up {
    $mode = if ($Target) { $Target } else { 'local' }
    if ($mode -notin @('local', 'lan', 'tunnel')) {
        throw "Unknown mode '$mode'. Use local, lan or tunnel."
    }

    if ($mode -ne 'local') {
        Assert-NoTemplateSecrets
    }

    Confirm-Docker
    Undo-Mode -Mode (Get-StackMode)
    Start-Infra
    Assert-StorageNetwork

    $values = @{}
    if ($mode -eq 'lan') {
        if (!$LanAddress) {
            $LanAddress = Get-LanAddress
        }

        $values['LAN_HOST_IP'] = $LanAddress
    }

    # Written before anything changes, so `down` knows what to undo if this run stops halfway.
    Set-StackFile -Mode $mode -Values $values
    if ($mode -eq 'lan') {
        & (Join-Path $PSScriptRoot 'tunnel.ps1') -Action TrustAddress -Address $LanAddress
    }

    $compose = Get-StackComposeArguments -Mode $mode
    $build = @()
    if (!$NoBuild) {
        $build = @('--build')
    }

    $initial = Get-StackSettings
    if (!$initial['WEB_CLIENT_ID'] -or !$initial['AUTH_CLIENT_ID']) {
        Write-Output 'First run: creating keys, database schema, bucket and identity applications'
        $infra = Resolve-InfraDirectory
        $values['ZITADEL_ADMIN_PAT_DIR'] = "$($infra.Relative)/zitadel/.output"
        Set-StackFile -Mode $mode -Values $values
        Invoke-Docker -DockerArguments ($compose + @('up', '--build', '--abort-on-container-failure', 'keys-init', 'migrate', 'seaweedfs-init'))
        # Last and alone: the client ids it writes are what tells the next run that all of this is done.
        Invoke-Docker -DockerArguments ($compose + @('up', '--exit-code-from', 'zitadel-init', 'zitadel-init'))
    }

    Remove-RenamedWorker
    Write-Output "Starting Musify ($mode)"
    Invoke-Docker -DockerArguments ($compose + @('up', '-d') + $build + $script:StackServices)

    if ($mode -eq 'lan') {
        Start-LanForwarder -Address $LanAddress
    }

    if ($mode -eq 'tunnel') {
        & (Join-Path $PSScriptRoot 'tunnel.ps1') -Action Sync
    }

    foreach ($check in @(@('API', 'http://127.0.0.1:5111/config/playback'), @('Gateway', 'http://127.0.0.1:8081/health'), @('WebApp', 'http://127.0.0.1:3000/health'))) {
        if (Wait-Http -Url $check[1]) {
            Write-Output "  ready: $($check[0])"
        } else {
            Write-Warning "$($check[0]) did not answer at $($check[1]). Run: musify logs"
        }
    }

    Write-Addresses -Mode $mode
}

function Invoke-Down {
    Confirm-Docker
    $mode = Get-StackMode
    $undoError = $null
    try {
        Undo-Mode -Mode $mode
    } catch {
        $undoError = $_.Exception.Message
    }

    $compose = Get-StackComposeArguments -Mode $mode -WithTunnel
    Invoke-Docker -DockerArguments ($compose + @('down', '--remove-orphans'))
    if ($undoError) {
        # .env.stack stays: it is what makes the next `down` try again. The infrastructure stays up for it.
        throw "Musify is stopped, but the $mode mode is not fully undone: $undoError Run ``musify down`` again."
    }

    Remove-StackFile
    if ($Infra) {
        Stop-Infra
    }
}

function Invoke-Status {
    Confirm-Docker
    $mode = Get-StackMode
    docker ps --filter 'name=^musify-' --filter 'name=^infra-' --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
    Write-Addresses -Mode $mode
}

function Invoke-Logs {
    Confirm-Docker
    $mode = Get-StackMode
    $services = @()
    if ($Target) {
        $services = @($Target)
    }

    $compose = Get-StackComposeArguments -Mode $mode -WithTunnel
    Invoke-Docker -DockerArguments ($compose + @('logs', '--follow', '--tail', '100') + $services)
}

function Invoke-InfraCommand {
    Confirm-Docker
    switch ($Target) {
        'down' { Stop-Infra }
        default {
            if ((Get-StackMode) -eq 'tunnel') {
                throw 'The identity provider is using the tunnel address. Run `musify down` first.'
            }

            Start-Infra -ApplyChanges
        }
    }
}

switch ($Command) {
    'up' { Invoke-Up }
    'down' { Invoke-Down }
    'status' { Invoke-Status }
    'logs' { Invoke-Logs }
    'infra' { Invoke-InfraCommand }
    default { Get-Help $PSCommandPath -Detailed }
}
