<#
.SYNOPSIS
Connects the development stack to a Cloudflare Quick Tunnel, or disconnects it.

.DESCRIPTION
Used by musify.ps1. Actions:

  Sync          Read the tunnel hostname, register it on the existing Musify Web OIDC application,
                point the shared identity provider's issuer and Login V2 URL at it, write the public
                addresses to .env.stack and recreate Musify's services.
  Restore       Undo Sync: remove the tunnel, restore the identity provider's own addresses and
                delete the generated overrides.
  TrustAddress  Add an address to the identity provider's trusted domains (used by the lan mode).

A Quick Tunnel address is public and unauthenticated, and the issuer change affects every project
that shares the development identity provider. Run it against a development VPS Services only.
Administrative requests stay on loopback, and no PAT value is printed or copied.
#>
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Sync', 'Restore', 'TrustAddress')]
    [string]$Action,

    [string]$Address
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'stack-lib.ps1')
Set-Location $script:DeployRoot
Add-Type -AssemblyName System.Net.Http

$remoteStatePath = Join-Path $script:DeployRoot '.env.remote-url'
$managementUrl = 'http://127.0.0.1:8080'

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

        if ($text -match 'No changes' -or $text -match 'AlreadyExists' -or $text -match 'already exists') {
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
    param([hashtable]$Context, [string]$Pat, [hashtable]$Found, [string]$PreviousOrigin, [string]$NewOrigin)

    $configuration = $Found.Application.oidcConfig
    $body = @{}
    foreach ($field in @('responseTypes', 'grantTypes', 'appType', 'authMethodType', 'version', 'devMode', 'accessTokenType', 'accessTokenRoleAssertion', 'idTokenRoleAssertion', 'idTokenUserinfoAssertion', 'clockSkew', 'additionalOrigins', 'skipNativeAppSuccessPage', 'backChannelLogoutUri', 'loginVersion')) {
        if ($configuration.PSObject.Properties[$field]) {
            $body[$field] = $configuration.$field
        }
    }

    $redirects = @($configuration.redirectUris | Where-Object { !$PreviousOrigin -or $_ -ne "$PreviousOrigin/auth/callback" })
    $logouts = @($configuration.postLogoutRedirectUris | Where-Object { !$PreviousOrigin -or $_ -ne "$PreviousOrigin/" })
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
        $matched = [regex]::Matches($logs, 'https://[a-z0-9-]+\.trycloudflare\.com')
        if ($matched.Count -gt 0) {
            return $matched[$matched.Count - 1].Value
        }

        Start-Sleep -Seconds 2
    }

    throw 'The tunnel did not publish a public address. Check: docker logs musify-development-tunnel'
}

function Invoke-Sync {
    $infra = Resolve-InfraDirectory
    $settings = Read-EnvironmentFile -Path (Join-Path $script:DeployRoot '.env')
    $publicOrigin = Get-TunnelOrigin
    $publicHost = ([uri]$publicOrigin).Host
    $previousOrigin = (Read-EnvironmentFile -Path $remoteStatePath)['PUBLIC_REMOTE_URL']

    $context = Get-ZitadelContext
    $found = Get-MusifyWebApplication -Context $context -Pat (Read-Pat -Infra $infra -RelativePath 'musify\zitadel.pat') -ExpectedClientId $settings['WEB_CLIENT_ID']
    Update-WebApplicationOrigins -Context $context -Pat (Read-Pat -Infra $infra -RelativePath 'musify\zitadel.pat') -Found $found -PreviousOrigin $previousOrigin -NewOrigin $publicOrigin

    $rootPat = Read-Pat -Infra $infra -RelativePath 'admin-sa.pat'
    Invoke-ZitadelApi -Method PUT -Path '/v2/features/instance' -Context $context -Pat $rootPat -Body @{
        loginV2 = @{ required = $true; baseUri = "$publicOrigin/ui/v2/login/" }
    } | Out-Null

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

    $identity = Get-InfraComposeArguments -Infra $infra -ExtraFiles @('compose/overlays/remote-identity.yml') -ExtraEnvFiles @('.env.remote-url')
    Invoke-Docker -DockerArguments ($identity + @('up', '-d', '--no-deps', 'zitadel', 'zitadel-login'))
    Invoke-Docker -DockerArguments @('exec', 'musify-development-edge', 'nginx', '-s', 'reload')

    $discovery = $null
    for ($attempt = 0; $attempt -lt 6 -and !$discovery; $attempt++) {
        try {
            $discovery = Invoke-RestMethod -Uri "$publicOrigin/.well-known/openid-configuration" -TimeoutSec 15
        } catch {
            Start-Sleep -Seconds 5
        }
    }

    if (!$discovery) {
        Write-Warning 'The tunnel name does not resolve from this computer yet; checking through the local edge instead.'
        $discovery = Invoke-RestMethod -Uri 'http://127.0.0.1:8088/.well-known/openid-configuration' -TimeoutSec 30 -Headers @{ Host = $publicHost; 'X-Forwarded-Proto' = 'https' }
    }

    if (!$discovery -or $discovery.issuer -ne $publicOrigin) {
        throw 'Public discovery does not match the tunnel address.'
    }

    $stack = Get-StackComposeArguments -Mode 'tunnel' -WithTunnel
    Invoke-Docker -DockerArguments ($stack + @('up', '-d', '--no-deps', '--build', 'musify-api', 'worker', 'musify-gateway', 'musify-web-player'))
    Invoke-Docker -DockerArguments @('exec', 'musify-development-edge', 'nginx', '-s', 'reload')
    Write-Output "Tunnel address: $publicOrigin"
}

function Invoke-Restore {
    $previousOrigin = (Read-EnvironmentFile -Path $remoteStatePath)['PUBLIC_REMOTE_URL']
    $null = cmd.exe /c "docker rm -f $($script:TunnelContainer) >nul 2>nul"

    if ($previousOrigin) {
        $infra = Resolve-InfraDirectory
        $infraSettings = Read-EnvironmentFile -Path (Join-Path $infra.Absolute '.env')
        $localSettings = Read-EnvironmentFile -Path (Join-Path $script:DeployRoot '.env')

        Invoke-Docker -DockerArguments ((Get-InfraComposeArguments -Infra $infra) + @('up', '-d', '--no-deps', 'zitadel', 'zitadel-login'))
        $context = Get-ZitadelContext
        $loginBase = $infraSettings['ZITADEL_LOGIN_BASE_URL']
        Invoke-ZitadelApi -Method PUT -Path '/v2/features/instance' -Context $context -Pat (Read-Pat -Infra $infra -RelativePath 'admin-sa.pat') -Body @{
            loginV2 = @{ required = $true; baseUri = "$loginBase/" }
        } | Out-Null

        $projectPat = Read-Pat -Infra $infra -RelativePath 'musify\zitadel.pat'
        $found = Get-MusifyWebApplication -Context $context -Pat $projectPat -ExpectedClientId $localSettings['WEB_CLIENT_ID']
        Update-WebApplicationOrigins -Context $context -Pat $projectPat -Found $found -PreviousOrigin $previousOrigin -NewOrigin ''
    }

    Remove-Item -LiteralPath $remoteStatePath -ErrorAction SilentlyContinue
    Remove-StackFile
}

function Invoke-TrustAddress {
    if (!$Address) {
        throw 'Pass -Address.'
    }

    try {
        $infra = Resolve-InfraDirectory
        $context = Get-ZitadelContext
        Invoke-ZitadelApi -Method POST -Path '/admin/v1/trusted_domains' -Context $context -Pat (Read-Pat -Infra $infra -RelativePath 'admin-sa.pat') -Body @{ domain = $Address } | Out-Null
    } catch {
        Write-Warning "Could not add $Address to the identity provider's trusted domains: $($_.Exception.Message)"
    }
}

switch ($Action) {
    'Sync' { Invoke-Sync }
    'Restore' { Invoke-Restore }
    'TrustAddress' { Invoke-TrustAddress }
}
