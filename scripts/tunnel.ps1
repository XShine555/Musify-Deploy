<#
.SYNOPSIS
Connects the development stack to a Cloudflare Quick Tunnel, or disconnects it.

.DESCRIPTION
Used by musify.ps1. Actions:

  Sync            Start the tunnel, register its hostname on the existing Musify Web OIDC application,
                  point the shared identity provider's issuer and Login V2 URL at it, write the public
                  addresses to .env.stack and recreate Musify's services. Runs Restore if it fails.
  Restore         Undo Sync: remove the tunnel, restore the identity provider's own addresses, remove
                  every tunnel callback and, only when all of that worked, the generated files.
  TrustAddress    Add an address to the identity provider's trusted domains (used by the lan mode).
  UntrustAddress  Remove it.

A Quick Tunnel address is public and unauthenticated, and the issuer change affects every project
that shares the development identity provider. Run it against a development VPS Services only.
Administrative requests stay on loopback, and no PAT value is printed or copied.
#>
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Sync', 'Restore', 'TrustAddress', 'UntrustAddress')]
    [string]$Action,

    [string]$Address
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'stack-lib.ps1')
Set-Location $script:DeployRoot
Add-Type -AssemblyName System.Net.Http

$remoteStatePath = Join-Path $script:DeployRoot '.env.remote-url'
$managementUrl = 'http://127.0.0.1:8080'
$tunnelOriginPattern = 'https://[a-z0-9-]+\.trycloudflare\.com'

function Get-ZitadelContext {
    $inspected = & docker inspect infra-zitadel | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) {
        throw 'The shared identity container infra-zitadel is not available.'
    }

    $environment = @{}
    foreach ($entry in $inspected[0].Config.Env) {
        $parts = $entry -split '=', 2
        $environment[$parts[0]] = $parts[1]
    }

    $hostName = $environment['ZITADEL_EXTERNALDOMAIN']
    if ($environment['ZITADEL_EXTERNALPORT'] -ne '443') {
        $hostName += ':' + $environment['ZITADEL_EXTERNALPORT']
    }

    $protocol = 'http'
    if ($environment['ZITADEL_EXTERNALSECURE'] -eq 'true') {
        $protocol = 'https'
    }

    return @{ Host = $hostName; Protocol = $protocol }
}

function Read-Pat {
    param([hashtable]$Infra, [string]$RelativePath)

    $path = Join-Path (Join-Path $Infra.Absolute 'zitadel\.output') $RelativePath
    if (!(Test-Path -LiteralPath $path)) {
        throw "Missing $path. Start VPS Services so that its provision job writes it."
    }

    return (Get-Content -LiteralPath $path -Raw).Trim()
}

function Get-LoginBaseUrl {
    param([hashtable]$Infra)

    $url = (Read-EnvironmentFile -Path (Join-Path $Infra.Absolute '.env'))['ZITADEL_LOGIN_BASE_URL']
    if (!$url) {
        throw "ZITADEL_LOGIN_BASE_URL is missing in $($Infra.Absolute)\.env. It is the login address to go back to."
    }

    return $url
}

# Runs the identity services with their own configuration plus the given overlay, and waits for them.
function Start-Identity {
    param([hashtable]$Infra, [string[]]$ExtraFiles = @(), [string[]]$ExtraEnvFiles = @())

    $compose = Get-InfraComposeArguments -Infra $Infra -ExtraFiles $ExtraFiles -ExtraEnvFiles $ExtraEnvFiles
    Invoke-Docker -DockerArguments ($compose + @('up', '-d', '--wait', '--wait-timeout', '180', '--no-deps', 'zitadel', 'zitadel-login'))
}

function Set-LoginBaseUrl {
    param([hashtable]$Context, [string]$Pat, [string]$Url)

    Invoke-ZitadelApi -Method PUT -Path '/v2/features/instance' -Context $Context -Pat $Pat -Body @{
        loginV2 = @{ required = $true; baseUri = $Url }
    } | Out-Null
}

function Invoke-ZitadelApi {
    param([string]$Method, [string]$Path, [hashtable]$Context, [string]$Pat, $Body = $null)

    $client = New-Object System.Net.Http.HttpClient
    try {
        $request = New-Object System.Net.Http.HttpRequestMessage ((New-Object System.Net.Http.HttpMethod $Method), "$managementUrl$Path")
        $request.Headers.Host = $Context.Host
        $request.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue ('Bearer', $Pat)
        $request.Headers.Add('X-Forwarded-Proto', $Context.Protocol)
        if ($null -ne $Body) {
            $json = $Body | ConvertTo-Json -Depth 20
            $request.Content = New-Object System.Net.Http.StringContent ($json, [System.Text.Encoding]::UTF8, 'application/json')
        }

        $response = $client.SendAsync($request).GetAwaiter().GetResult()
        $text = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        if ($response.IsSuccessStatusCode) {
            if ($text) {
                return $text | ConvertFrom-Json
            }

            return $null
        }

        # What was asked for is already so.
        if ($text -match 'No changes|AlreadyExists|already exists|Domain\.NotFound') {
            return $null
        }

        throw "Identity request $Method $Path failed with $([int]$response.StatusCode): $text"
    } finally {
        $client.Dispose()
    }
}

function Get-MusifyWebApplication {
    param([hashtable]$Context, [string]$Pat, [string]$ExpectedClientId)

    $projects = Invoke-ZitadelApi -Method POST -Path '/management/v1/projects/_search' -Context $Context -Pat $Pat -Body @{
        queries = @(@{ nameQuery = @{ name = 'Musify'; method = 'TEXT_QUERY_METHOD_EQUALS' } })
    }
    $project = $projects.result | Where-Object name -EQ 'Musify' | Select-Object -First 1
    if (!$project) {
        throw 'The existing Musify project was not found. No project is created.'
    }

    $applications = Invoke-ZitadelApi -Method POST -Path "/management/v1/projects/$($project.id)/apps/_search" -Context $Context -Pat $Pat -Body @{}
    $application = $applications.result | Where-Object name -EQ 'Musify Web' | Select-Object -First 1
    if (!$application -or $application.oidcConfig.clientId -ne $ExpectedClientId) {
        throw 'The existing Musify Web client does not match WEB_CLIENT_ID in .env.'
    }

    return @{ ProjectId = $project.id; Application = $application }
}

function Update-WebApplicationOrigins {
    param([hashtable]$Context, [string]$Pat, [hashtable]$Found, [string]$NewOrigin)

    $configuration = $Found.Application.oidcConfig
    $body = @{}
    foreach ($field in @('responseTypes', 'grantTypes', 'appType', 'authMethodType', 'version', 'devMode', 'accessTokenType', 'accessTokenRoleAssertion', 'idTokenRoleAssertion', 'idTokenUserinfoAssertion', 'clockSkew', 'additionalOrigins', 'skipNativeAppSuccessPage', 'backChannelLogoutUri', 'loginVersion')) {
        if ($configuration.PSObject.Properties[$field]) {
            $body[$field] = $configuration.$field
        }
    }

    # A Quick Tunnel name belongs to someone else once the tunnel closes, so none of them stays.
    $redirects = @($configuration.redirectUris | Where-Object { $_ -notmatch "^$tunnelOriginPattern/" })
    $logouts = @($configuration.postLogoutRedirectUris | Where-Object { $_ -notmatch "^$tunnelOriginPattern/" })
    if ($NewOrigin) {
        $redirects += "$NewOrigin/auth/callback"
        $logouts += "$NewOrigin/"
    }

    $body['redirectUris'] = @($redirects | Select-Object -Unique)
    $body['postLogoutRedirectUris'] = @($logouts | Select-Object -Unique)
    Invoke-ZitadelApi -Method PUT -Path "/management/v1/projects/$($Found.ProjectId)/apps/$($Found.Application.id)/oidc_config" -Context $Context -Pat $Pat -Body $body | Out-Null
}

function Get-TunnelOrigin {
    for ($attempt = 0; $attempt -lt 30; $attempt++) {
        $logs = (cmd.exe /c "docker logs $($script:TunnelContainer) 2>&1" | Out-String)
        $matched = [regex]::Matches($logs, $tunnelOriginPattern)
        if ($matched.Count -gt 0) {
            return $matched[$matched.Count - 1].Value
        }

        Start-Sleep -Seconds 2
    }

    throw 'The tunnel did not publish a public address. Check: docker logs musify-development-tunnel'
}

function Invoke-Sync {
    # Whatever Restore will need is checked before the tunnel opens.
    $infra = Resolve-InfraDirectory
    $settings = Read-EnvironmentFile -Path (Join-Path $script:DeployRoot '.env')
    $projectPat = Read-Pat -Infra $infra -RelativePath 'musify\zitadel.pat'
    $adminPat = Read-Pat -Infra $infra -RelativePath 'admin-sa.pat'
    Get-LoginBaseUrl -Infra $infra | Out-Null

    $completed = $false
    try {
        $stack = Get-StackComposeArguments -Mode 'tunnel' -WithTunnel
        # A container kept from an earlier run would still have its old address in the logs.
        Invoke-Docker -DockerArguments ($stack + @('up', '-d', '--no-deps', '--force-recreate', $script:TunnelContainer))
        $publicOrigin = Get-TunnelOrigin
        $publicHost = ([uri]$publicOrigin).Host

        Set-Content -LiteralPath $remoteStatePath -Value @("PUBLIC_REMOTE_URL=$publicOrigin", "PUBLIC_REMOTE_HOST=$publicHost")
        Set-StackFile -Mode 'tunnel' -Values @{
            PUBLIC_WEB_URL           = $publicOrigin
            PUBLIC_AUTH_URL          = $publicOrigin
            PUBLIC_STREAM_URL        = $publicOrigin
            S3_PUBLIC_URL            = $publicOrigin
            S3_USE_HTTP              = 'false'
            AUTH_REQUIRE_HTTPS       = 'true'
            AUTH_ALLOW_INSECURE_HTTP = 'false'
        }

        $context = Get-ZitadelContext
        $found = Get-MusifyWebApplication -Context $context -Pat $projectPat -ExpectedClientId $settings['WEB_CLIENT_ID']
        Update-WebApplicationOrigins -Context $context -Pat $projectPat -Found $found -NewOrigin $publicOrigin
        Set-LoginBaseUrl -Context $context -Pat $adminPat -Url "$publicOrigin/ui/v2/login/"
        Start-Identity -Infra $infra -ExtraFiles @('compose/overlays/remote-identity.yml') -ExtraEnvFiles @('.env.remote-url')
        Invoke-Docker -DockerArguments @('exec', 'musify-development-edge', 'nginx', '-s', 'reload')
        Confirm-PublicDiscovery -PublicOrigin $publicOrigin -PublicHost $publicHost

        Invoke-Docker -DockerArguments ($stack + @('up', '-d', '--no-deps', '--build', 'musify-api', 'musify-worker', 'musify-gateway', 'musify-web-player'))
        Invoke-Docker -DockerArguments @('exec', 'musify-development-edge', 'nginx', '-s', 'reload')
        $completed = $true
    } finally {
        # Not a catch: this also runs on Ctrl+C, and the original error still reaches the caller.
        if (!$completed) {
            Undo-FailedSync
        }
    }

    Write-Output "Tunnel address: $publicOrigin"
}

function Confirm-PublicDiscovery {
    param([string]$PublicOrigin, [string]$PublicHost)

    $discovery = $null
    for ($attempt = 0; $attempt -lt 6 -and !$discovery; $attempt++) {
        try {
            $discovery = Invoke-RestMethod -Uri "$PublicOrigin/.well-known/openid-configuration" -TimeoutSec 15
        } catch {
            Start-Sleep -Seconds 5
        }
    }

    if (!$discovery) {
        Write-Warning 'The tunnel name does not resolve from this computer yet; checking through the local edge instead.'
        $discovery = Invoke-RestMethod -Uri 'http://127.0.0.1:8088/.well-known/openid-configuration' -TimeoutSec 30 -Headers @{ Host = $PublicHost; 'X-Forwarded-Proto' = 'https' }
    }

    if (!$discovery -or $discovery.issuer -ne $PublicOrigin) {
        throw 'Public discovery does not match the tunnel address.'
    }
}

function Undo-FailedSync {
    Write-Warning 'The tunnel could not be set up. Putting the local addresses back.'
    try {
        Invoke-Restore
        Write-Warning 'Done. Run `musify up` to use Musify on this computer again.'
    } catch {
        Write-Warning "They could not be put back: $($_.Exception.Message) Run ``musify down`` to try again."
    }
}

function Invoke-Restore {
    Invoke-Docker -DockerArguments @('rm', '-f', $script:TunnelContainer)

    Start-Infra
    $infra = Resolve-InfraDirectory
    $loginBase = Get-LoginBaseUrl -Infra $infra
    $settings = Read-EnvironmentFile -Path (Join-Path $script:DeployRoot '.env')
    $projectPat = Read-Pat -Infra $infra -RelativePath 'musify\zitadel.pat'
    $adminPat = Read-Pat -Infra $infra -RelativePath 'admin-sa.pat'

    Start-Identity -Infra $infra
    $context = Get-ZitadelContext
    Set-LoginBaseUrl -Context $context -Pat $adminPat -Url "$loginBase/"
    $found = Get-MusifyWebApplication -Context $context -Pat $projectPat -ExpectedClientId $settings['WEB_CLIENT_ID']
    Update-WebApplicationOrigins -Context $context -Pat $projectPat -Found $found -NewOrigin ''

    Remove-Item -LiteralPath $remoteStatePath -ErrorAction SilentlyContinue
    Remove-StackFile
}

function Invoke-TrustAddress {
    try {
        $infra = Resolve-InfraDirectory
        Invoke-ZitadelApi -Method POST -Path '/admin/v1/trusted_domains' -Context (Get-ZitadelContext) -Pat (Read-Pat -Infra $infra -RelativePath 'admin-sa.pat') -Body @{ domain = $Address } | Out-Null
    } catch {
        Write-Warning "Could not add $Address to the identity provider's trusted domains: $($_.Exception.Message)"
    }
}

function Invoke-UntrustAddress {
    Start-Infra
    $infra = Resolve-InfraDirectory
    Invoke-ZitadelApi -Method DELETE -Path "/admin/v1/trusted_domains/$Address" -Context (Get-ZitadelContext) -Pat (Read-Pat -Infra $infra -RelativePath 'admin-sa.pat') | Out-Null
}

if ($Action -like '*TrustAddress' -and !$Address) {
    throw 'Pass -Address.'
}

switch ($Action) {
    'Sync' { Invoke-Sync }
    'Restore' { Invoke-Restore }
    'TrustAddress' { Invoke-TrustAddress }
    'UntrustAddress' { Invoke-UntrustAddress }
}
