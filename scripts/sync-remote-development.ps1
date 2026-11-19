param(
    [Parameter(Mandatory = $true)]
    [string]$InfrastructurePath
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$composeRoot = Join-Path $projectRoot 'compose'
$overlayRoot = Join-Path $composeRoot 'overlays'
$infrastructureRoot = (Resolve-Path -LiteralPath $InfrastructurePath).Path
$environmentPath = Join-Path $projectRoot '.env'
$remoteStatePath = Join-Path $projectRoot '.env.remote-url'

function Invoke-Docker {
    param([string[]]$DockerArguments)

    & docker @DockerArguments
    if ($LASTEXITCODE -ne 0) {
        throw 'Docker operation failed. See the preceding diagnostics.'
    }
}

function Read-Environment {
    param([string]$Path)

    $values = @{}
    foreach ($line in Get-Content -LiteralPath $Path) {
        if ($line -match '^([A-Z0-9_]+)=(.*)$') {
            $values[$matches[1]] = $matches[2]
        }
    }

    return $values
}

function Update-ZitadelConfiguration {
    param([string]$Uri, [hashtable]$Headers, [hashtable]$Body)

    try {
        Invoke-RestMethod -Uri $Uri -Method Put -Headers $Headers -ContentType 'application/json' -Body ($Body | ConvertTo-Json -Depth 20) | Out-Null
    } catch {
        $response = $_.ErrorDetails.Message | ConvertFrom-Json -ErrorAction SilentlyContinue
        if ($response.code -ne 9 -or $response.message -ne 'No changes (COMMAND-1m88i)') {
            throw
        }
    }
}

$tunnelLogs = (& docker logs musify-development-tunnel 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0) {
    throw 'Start the development tunnel before synchronizing its origin.'
}
$tunnelUrls = [regex]::Matches($tunnelLogs, 'https://[a-z0-9-]+\.trycloudflare\.com')
if ($tunnelUrls.Count -eq 0) {
    throw 'The running tunnel has not published a public hostname.'
}
$publicOrigin = $tunnelUrls[$tunnelUrls.Count - 1].Value
$publicHost = ([uri]$publicOrigin).Host
$previousOrigin = (Read-Environment -Path $remoteStatePath)['PUBLIC_REMOTE_URL']
$environment = Read-Environment -Path $environmentPath

# Administrative requests stay on loopback. Never print or copy PAT values.
$identityContainer = (& docker inspect infra-zitadel | ConvertFrom-Json)[0]
if ($LASTEXITCODE -ne 0) {
    throw 'The existing shared identity container is unavailable.'
}
$identityEnvironment = @{}
foreach ($entry in $identityContainer.Config.Env) {
    $parts = $entry -split '=', 2
    $identityEnvironment[$parts[0]] = $parts[1]
}
$identityHost = $identityEnvironment['ZITADEL_EXTERNALDOMAIN']
if ($identityEnvironment['ZITADEL_EXTERNALPORT'] -ne '443') {
    $identityHost += ':' + $identityEnvironment['ZITADEL_EXTERNALPORT']
}
$identityProtocol = 'http'
if ($identityEnvironment['ZITADEL_EXTERNALSECURE'] -eq 'true') {
    $identityProtocol = 'https'
}
$outputDirectory = Join-Path $infrastructureRoot 'zitadel/.output'
$projectPat = (Get-Content -LiteralPath (Join-Path $outputDirectory 'musify/zitadel.pat') -Raw).Trim()
$headers = @{
    Host = $identityHost
    Authorization = "Bearer $projectPat"
    'X-Forwarded-Proto' = $identityProtocol
}
$managementUrl = 'http://127.0.0.1:8080/management/v1'
$projects = Invoke-RestMethod -Uri "$managementUrl/projects/_search" -Method Post -Headers $headers -ContentType 'application/json' -Body '{"queries":[{"nameQuery":{"name":"Musify","method":"TEXT_QUERY_METHOD_EQUALS"}}]}'
$project = $projects.result | Where-Object name -EQ 'Musify' | Select-Object -First 1
if (!$project) {
    throw 'The existing Musify project was not found. No project will be created.'
}
$applications = Invoke-RestMethod -Uri "$managementUrl/projects/$($project.id)/apps/_search" -Method Post -Headers $headers -ContentType 'application/json' -Body '{}'
$webApplication = $applications.result | Where-Object name -EQ 'Musify Web' | Select-Object -First 1
if (!$webApplication -or $webApplication.oidcConfig.clientId -ne $environment['WEB_CLIENT_ID']) {
    throw 'The existing Musify Web client does not match the configured client ID.'
}

$oidcBody = @{}
foreach ($field in @('responseTypes', 'grantTypes', 'appType', 'authMethodType', 'version', 'devMode', 'accessTokenType', 'accessTokenRoleAssertion', 'idTokenRoleAssertion', 'idTokenUserinfoAssertion', 'clockSkew', 'additionalOrigins', 'skipNativeAppSuccessPage', 'backChannelLogoutUri', 'loginVersion')) {
    if ($webApplication.oidcConfig.PSObject.Properties[$field]) {
        $oidcBody[$field] = $webApplication.oidcConfig.$field
    }
}
# Remove only our previous ephemeral callback when a tunnel hostname rotates.
# Retain the registered local callbacks and other client configuration.
$oidcBody['redirectUris'] = @(@($webApplication.oidcConfig.redirectUris) | Where-Object { !$previousOrigin -or $_ -ne "$previousOrigin/auth/callback" }) + @("$publicOrigin/auth/callback")
$oidcBody['postLogoutRedirectUris'] = @(@($webApplication.oidcConfig.postLogoutRedirectUris) | Where-Object { !$previousOrigin -or $_ -ne "$previousOrigin/" }) + @("$publicOrigin/")
$oidcBody['redirectUris'] = @($oidcBody['redirectUris'] | Select-Object -Unique)
$oidcBody['postLogoutRedirectUris'] = @($oidcBody['postLogoutRedirectUris'] | Select-Object -Unique)
Update-ZitadelConfiguration -Uri "$managementUrl/projects/$($project.id)/apps/$($webApplication.id)/oidc_config" -Headers $headers -Body $oidcBody

$rootPat = (Get-Content -LiteralPath (Join-Path $outputDirectory 'admin-sa.pat') -Raw).Trim()
$rootHeaders = @{
    Host = $identityHost
    Authorization = "Bearer $rootPat"
    'X-Forwarded-Proto' = $identityProtocol
}
Update-ZitadelConfiguration -Uri 'http://127.0.0.1:8080/v2/features/instance' -Headers $rootHeaders -Body @{ loginV2 = @{ required = $true; baseUri = "$publicOrigin/ui/v2/login/" } }

$publicUpdates = @{
    PUBLIC_WEB_URL = $publicOrigin
    PUBLIC_AUTH_URL = $publicOrigin
    PUBLIC_STREAM_URL = $publicOrigin
    S3_PUBLIC_URL = $publicOrigin
    S3_USE_HTTP = 'false'
    AUTH_REQUIRE_HTTPS = 'true'
    AUTH_ALLOW_INSECURE_HTTP = 'false'
}
$updatedLines = foreach ($line in Get-Content -LiteralPath $environmentPath) {
    if ($line -match '^([A-Z0-9_]+)=' -and $publicUpdates.ContainsKey($matches[1])) {
        $key = $matches[1]
        '{0}={1}' -f $key, $publicUpdates[$key]
    } else {
        $line
    }
}
Set-Content -LiteralPath $environmentPath -Value $updatedLines
Set-Content -LiteralPath $remoteStatePath -Value @("PUBLIC_REMOTE_URL=$publicOrigin", "PUBLIC_REMOTE_HOST=$publicHost")

Push-Location $projectRoot
try {
    Invoke-Docker -DockerArguments @('compose', '--project-name', 'infra-dev', '--env-file', (Join-Path $infrastructureRoot '.env'), '--env-file', $remoteStatePath, '-f', (Join-Path $infrastructureRoot 'compose.yml'), '-f', (Join-Path $infrastructureRoot 'compose.dev.yml'), '-f', (Join-Path $overlayRoot 'remote-identity.yml'), 'up', '-d', '--no-deps', 'zitadel', 'zitadel-login')
    Invoke-Docker -DockerArguments @('exec', 'musify-development-edge', 'nginx', '-s', 'reload')

    $discovery = Invoke-RestMethod -Uri "$publicOrigin/.well-known/openid-configuration" -TimeoutSec 20
    if ($discovery.issuer -ne $publicOrigin) {
        throw 'Public discovery does not match the configured HTTPS issuer.'
    }

    Invoke-Docker -DockerArguments @('compose', '--env-file', $environmentPath, '-f', (Join-Path $projectRoot 'compose.yml'), '-f', (Join-Path $overlayRoot 'connected-development.yml'), '-f', (Join-Path $overlayRoot 'web-app.yml'), '--profile', 'apps', 'up', '-d', '--no-deps', '--build', 'musify-api', 'worker', 'musify-gateway', 'musify-web-player')
    Invoke-Docker -DockerArguments @('exec', 'musify-development-edge', 'nginx', '-s', 'reload')
} finally {
    Pop-Location
}

Write-Output "Remote origin synchronized: $publicOrigin"
