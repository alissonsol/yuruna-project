<#PSScriptInfo
.VERSION 2026.12.18
.GUID 4225b001-c90f-4210-ba9a-b5d1da7ee415
.AUTHOR Alisson Sol et al.
.COPYRIGHT (c) 2019-2026 by Alisson Sol et al.
.LICENSEURI https://yuruna.link/license
.PROJECTURI https://yuruna.com
#>
#requires -version 7
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '',
    Justification = 'The isolated module-scope HTTP stub prevents these helper tests from touching a real registry.')]
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'Sync-ExampleBuildModule.ps1') -Check
$module = Import-Module (Join-Path $PSScriptRoot 'Example.Build.psm1') -Force -PassThru
$root = Split-Path -Parent $PSScriptRoot

# --- REGION: Verify the Docker command timeout
& $module {
    $parameters = (Get-Command Invoke-BoundedDocker).Parameters
    if (-not $parameters.ContainsKey('DockerCommandTimeoutSeconds') -or
        $parameters.ContainsKey('TimeoutSeconds') -or
        $parameters['DockerCommandTimeoutSeconds'].Aliases -contains 'StallSeconds') {
        throw 'The execution and capture budget requires one Docker command timeout in seconds.'
    }
}

# --- REGION: Verify chart metadata
# Helm requires a three-component SemVer core even when the application uses a
# four-component same-day CalVer patch. This check must run when helm is absent.
$releaseVersion = [IO.File]::ReadAllText((Join-Path $root 'VERSION')).Trim()
if ($releaseVersion -cnotmatch '^(\d{4}\.\d{2}\.\d{2})(?:\.(\d+))?$') {
    throw "VERSION '$releaseVersion' is not bare Yuruna CalVer"
}
$expectedChartVersion = $(if ($Matches[2]) { "$($Matches[1])+$($Matches[2])" } else { $Matches[1] })
foreach ($chartFile in @(
        'example/website/workloads/frontend/website/Chart.yaml',
        'example/text-to-sql/workloads/frontend/text-to-sql-ui/Chart.yaml'
    )) {
    $chartMetadata = [IO.File]::ReadAllText((Join-Path $root $chartFile))
    $chartVersionMatch = [regex]::Match($chartMetadata, '(?m)^version:\s*(\S+)\s*$')
    $appVersionMatch = [regex]::Match($chartMetadata, '(?m)^appVersion:\s*"([^"]+)"\s*$')
    $semanticVersion = $null
    if (-not $chartVersionMatch.Success -or
        -not [Management.Automation.SemanticVersion]::TryParse($chartVersionMatch.Groups[1].Value, [ref]$semanticVersion)) {
        throw "$chartFile must carry a valid Helm SemVer version"
    }
    if ($chartVersionMatch.Groups[1].Value -cne $expectedChartVersion) {
        throw "$chartFile version '$($chartVersionMatch.Groups[1].Value)' does not represent release '$releaseVersion'"
    }
    if (-not $appVersionMatch.Success -or $appVersionMatch.Groups[1].Value -cne $releaseVersion) {
        throw "$chartFile appVersion must quote the exact release '$releaseVersion'"
    }
}

# --- REGION: Verify cache discovery
& $module {
    $ambientProxy = [Environment]::GetEnvironmentVariable('http_proxy')
    $fixture = Join-Path ([IO.Path]::GetTempPath()) ('yuruna-cache-discovery-' + [guid]::NewGuid().ToString('N'))
    $script:CacheProbeCount = 0
    $script:CacheProbeAvailable = $false
    # --- REGION: Invoke-WebRequest
    function Invoke-WebRequest {
        param([string]$Uri, [string]$Method, [int]$TimeoutSeconds)
        $script:CacheProbeCount++
        if ($Uri -cne 'http://yuruna-caching-proxy-service:5000/v2/' -or $Method -cne 'Get' -or $TimeoutSeconds -ne 10) {
            throw 'Cache discovery must probe the conventional registry with a ten-second bound'
        }
        if (-not $script:CacheProbeAvailable) { throw 'fixture cache unavailable' }
    }
    try {
        $null = [IO.Directory]::CreateDirectory($fixture)
        $hostEnvironment = Join-Path $fixture 'host.env'
        foreach ($case in @(
            @{ Name = 'proxy before host file'; Proxy = 'http://proxy.test:3128'; Host = 'YURUNA_CACHING_PROXY_SERVICE_IP=file.test'; Probe = $true; Expected = 'proxy.test'; Calls = 0 },
            @{ Name = 'HTTPS proxy'; Proxy = 'https://secure.test:8443'; Host = ''; Probe = $false; Expected = 'secure.test'; Calls = 0 },
            @{ Name = 'case-insensitive URI scheme'; Proxy = 'HTTPS://secure.test:8443'; Host = ''; Probe = $false; Expected = 'secure.test'; Calls = 0 },
            @{ Name = 'first host assignment'; Proxy = ''; Host = "YURUNA_CACHING_PROXY_SERVICE_IP=first.test`nYURUNA_CACHING_PROXY_SERVICE_IP=second.test"; Probe = $true; Expected = 'first.test'; Calls = 0 },
            @{ Name = 'first nonempty host assignment'; Proxy = ''; Host = "YURUNA_CACHING_PROXY_SERVICE_IP=`nYURUNA_CACHING_PROXY_SERVICE_IP=file.test"; Probe = $false; Expected = 'file.test'; Calls = 0 },
            @{ Name = 'host assignment with comment'; Proxy = ''; Host = 'YURUNA_CACHING_PROXY_SERVICE_IP=file.test # cache'; Probe = $false; Expected = 'file.test'; Calls = 0 },
            @{ Name = 'invalid proxy falls back'; Proxy = 'direct'; Host = 'YURUNA_CACHING_PROXY_SERVICE_IP=file.test'; Probe = $false; Expected = 'file.test'; Calls = 0 },
            @{ Name = 'empty proxy host falls back'; Proxy = 'http://:3128'; Host = 'YURUNA_CACHING_PROXY_SERVICE_IP=file.test'; Probe = $false; Expected = 'file.test'; Calls = 0 },
            @{ Name = 'empty assignment probes'; Proxy = ''; Host = 'YURUNA_CACHING_PROXY_SERVICE_IP='; Probe = $true; Expected = 'yuruna-caching-proxy-service'; Calls = 1 },
            @{ Name = 'unrelated assignment probes'; Proxy = ''; Host = 'OTHER_CACHE=file.test'; Probe = $true; Expected = 'yuruna-caching-proxy-service'; Calls = 1 },
            @{ Name = 'absent file probes'; Proxy = ''; Host = $null; Probe = $true; Expected = 'yuruna-caching-proxy-service'; Calls = 1 },
            @{ Name = 'direct lab has no cache'; Proxy = ''; Host = $null; Probe = $false; Expected = ''; Calls = 1 }
        )) {
            [Environment]::SetEnvironmentVariable('http_proxy', $case.Proxy)
            if ($null -eq $case.Host) { [IO.File]::Delete($hostEnvironment) }
            else { [IO.File]::WriteAllText($hostEnvironment, $case.Host, [Text.UTF8Encoding]::new($false)) }
            $script:CacheProbeAvailable = $case.Probe
            $script:CacheProbeCount = 0
            $found = Get-ExampleCachingProxyHost -HostEnvironmentPath $hostEnvironment
            if ($found -cne $case.Expected -or $script:CacheProbeCount -ne $case.Calls) {
                throw "Cache discovery failed '$($case.Name)': host=$found probes=$script:CacheProbeCount"
            }
        }
    } finally {
        [Environment]::SetEnvironmentVariable('http_proxy', $(if ($null -eq $ambientProxy) { [NullString]::Value } else { $ambientProxy }))
        if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
    }
}

# --- REGION: Verify base image seeding
& $module {
    # The Dockerfile is the only source of the base-image identity.
    $dockerfiles = Join-Path ([IO.Path]::GetTempPath()) ('yuruna-dockerfile-base-' + [guid]::NewGuid().ToString('N'))
    $null = [IO.Directory]::CreateDirectory($dockerfiles)
    $script:SdkDockerfile = Join-Path $dockerfiles 'sdk.Dockerfile'
    $script:BothDockerfile = Join-Path $dockerfiles 'both.Dockerfile'
    [IO.File]::WriteAllText($script:SdkDockerfile, "ARG REGISTRY=mcr.microsoft.com/`nFROM `${REGISTRY}dotnet/sdk:10.0 AS build`n", [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText($script:BothDockerfile, "ARG REGISTRY=mcr.microsoft.com/`nfrom `${REGISTRY}dotnet/aspnet:10.0 AS base`nFROM --platform=linux/amd64 `${REGISTRY}dotnet/sdk:10.0 AS build`nFROM build AS publish`nFROM `${REGISTRY}dotnet/sdk:10.0 AS again`nFROM base AS final`n", [Text.UTF8Encoding]::new($false))
    $parsed = Get-ExampleDockerfileBaseImage -DockerfilePath $script:BothDockerfile
    if ($parsed.Upstream -cne 'mcr.microsoft.com/' -or ($parsed.Image -join '|') -cne 'dotnet/aspnet:10.0|dotnet/sdk:10.0') {
        throw "The Dockerfile's REGISTRY-prefixed FROM lines must name each base image once, with the REGISTRY default as upstream: $($parsed.Image -join '|') from $($parsed.Upstream)"
    }
    $noSlash = Join-Path $dockerfiles 'noslash.Dockerfile'
    [IO.File]::WriteAllText($noSlash, "ARG REGISTRY=registry.test`nFROM `${REGISTRY}base:1`n", [Text.UTF8Encoding]::new($false))
    if ((Get-ExampleDockerfileBaseImage -DockerfilePath $noSlash).Upstream -cne 'registry.test/') {
        throw 'The upstream must end in the separator the image reference follows'
    }
    $noDefault = Join-Path $dockerfiles 'nodefault.Dockerfile'
    [IO.File]::WriteAllText($noDefault, "ARG REGISTRY`nFROM `${REGISTRY}dotnet/sdk:10.0`n", [Text.UTF8Encoding]::new($false))
    $refused = $false
    try { $null = Get-ExampleDockerfileBaseImage -DockerfilePath $noDefault } catch { $refused = $_.Exception.Message -like '*gives REGISTRY no default upstream*' }
    if (-not $refused) { throw 'A Dockerfile that names base images through REGISTRY without a default upstream must be refused' }
    foreach ($example in @('example/website/components/frontend/website', 'example/text-to-sql/components/frontend/text-to-sql-ui')) {
        $declared = Get-ExampleDockerfileBaseImage -DockerfilePath (Join-Path $root "$example/Dockerfile")
        if ($declared.Image.Count -lt 1 -or $declared.Upstream -cne 'mcr.microsoft.com/') {
            throw "$example/Dockerfile must name its base images through REGISTRY with the MCR default"
        }
    }
    $script:Calls = [Collections.Generic.List[string]]::new()
    $script:AlreadyServed = $false
    $script:LocalImage = 'mcr.microsoft.com/dotnet/sdk:10.0'
    $script:PushExit = 0
    $script:LASTEXITCODE = 0
    $script:CacheHost = ''
    $script:CacheDiscoveryCount = 0
    $script:PullExit = 0
    $script:RegistryAnswers = $false
    # --- REGION: Get-ExampleCachingProxyHost
    function Get-ExampleCachingProxyHost { $script:CacheDiscoveryCount++; return $script:CacheHost }
    # --- REGION: Invoke-WebRequest
    function Invoke-WebRequest {
        $uri = [string]$args[[Array]::IndexOf($args, '-Uri') + 1]
        if ($uri -like '*/v2/') {
            if (-not $script:RegistryAnswers) { throw 'fixture registry down' }
            return
        }
        if (-not $script:AlreadyServed) { throw 'fixture cache miss' }
    }
    # --- REGION: docker
    function docker {
        $script:Calls.Add(($args -join ' '))
        $script:LASTEXITCODE = 0
        if ($args[0] -eq 'image') { $script:LocalImage }
    }
    # --- REGION: Invoke-BoundedDocker
    function Invoke-BoundedDocker {
        param([int]$DockerCommandTimeoutSeconds, [string[]]$DockerArgs)
        if ($DockerCommandTimeoutSeconds -ne 300) { throw 'Seed command lost its deadline' }
        $script:Calls.Add(($DockerArgs -join ' '))
        if ($DockerArgs[0] -eq 'push') { return $script:PushExit }
        if ($DockerArgs[0] -eq 'pull' -and $DockerArgs[1] -like 'cache.test:5000/*') { return $script:PullExit }
        return 0
    }
    $script:AlreadyServed = $true
    if ((Publish-ExampleBaseImage -DockerfilePath $script:SdkDockerfile) -ne 0 -or $script:Calls.Count -ne 0 -or $script:CacheDiscoveryCount -ne 0) {
        throw 'A served manifest must skip Docker work'
    }
    $script:AlreadyServed = $false
    if ((Publish-ExampleBaseImage -DockerfilePath $script:SdkDockerfile) -ne 0 -or
        $script:CacheDiscoveryCount -ne 0 -or
        -not ($script:Calls | Where-Object { $_ -like 'tag mcr.microsoft.com/dotnet/sdk:10.0 *' }) -or
        -not ($script:Calls | Where-Object { $_ -like 'push */dotnet/sdk:10.0' })) {
        throw 'A local base image must be tagged and pushed'
    }
    $script:PushExit = 17
    $script:RegistryAnswers = $false
    $seedWarnings = @()
    if ((Publish-ExampleBaseImage -DockerfilePath $script:SdkDockerfile -WarningAction SilentlyContinue -WarningVariable seedWarnings) -ne 1 -or
        "$seedWarnings" -notlike '*is the registry container up*') {
        throw 'Push failure with a silent registry must fail the seed step and ask about the registry container'
    }
    # A registry that answers while the push fails is a daemon refusal, the
    # shape Docker Engine 29.10 gives a loopback registry it no longer trusts.
    $script:RegistryAnswers = $true
    $seedWarnings = @()
    if ((Publish-ExampleBaseImage -DockerfilePath $script:SdkDockerfile -WarningAction SilentlyContinue -WarningVariable seedWarnings) -ne 1 -or
        "$seedWarnings" -notlike '*insecure-registries*' -or "$seedWarnings" -like '*is the registry container up*') {
        throw 'A push refused while the registry answers must name insecure-registries, not ask about the container'
    }
    $script:PushExit = 0
    # --- REGION: Verify local image selection
    # A tag that differs only in case may identify a different build.
    $caseDockerfile = Join-Path $dockerfiles 'case.Dockerfile'
    [IO.File]::WriteAllText($caseDockerfile, "ARG REGISTRY=registry.test/`nFROM `${REGISTRY}base:RC`n")
    foreach ($local in 'base:rc', 'cache.test/base:rc') {
        $script:LocalImage = $local
        $script:Calls.Clear()
        if ((Publish-ExampleBaseImage -DockerfilePath $caseDockerfile) -ne 0 -or
            $script:Calls -cnotcontains 'pull registry.test/base:RC') {
            throw "Seeding base:RC with $local on disk must pull the exact tag. Calls: $($script:Calls -join ', ')"
        }
    }
    # --- REGION: Verify base image pulls
    $script:LocalImage = ''
    $script:Calls.Clear()
    if ((Publish-ExampleBaseImage -DockerfilePath $script:SdkDockerfile) -ne 0 -or
        -not ($script:Calls | Where-Object { $_ -like 'pull */dotnet/sdk:10.0' })) {
        throw 'A missing local image must be pulled before being pushed'
    }
    $script:CacheHost = 'cache.test'
    $script:Calls.Clear()
    if ((Publish-ExampleBaseImage -DockerfilePath $script:SdkDockerfile) -ne 0 -or
        ($script:Calls | Where-Object { $_ -like 'pull *' }) -cne 'pull cache.test:5000/dotnet/sdk:10.0') {
        throw 'An assigned cache must be the first source and a successful cached pull must skip upstream'
    }
    $script:PullExit = 17
    $script:Calls.Clear()
    if ((Publish-ExampleBaseImage -DockerfilePath $script:SdkDockerfile) -ne 0 -or
        (($script:Calls | Where-Object { $_ -like 'pull *' }) -join '|') -cne 'pull cache.test:5000/dotnet/sdk:10.0|pull mcr.microsoft.com/dotnet/sdk:10.0') {
        throw 'A failed cache pull must preserve the existing bounded upstream fallback'
    }
    $script:PullExit = 0
    foreach ($cache in 'cache.test', '') {
        $script:CacheHost = $cache
        $script:CacheDiscoveryCount = 0
        if ((Publish-ExampleBaseImage -DockerfilePath $script:BothDockerfile) -ne 0 -or $script:CacheDiscoveryCount -ne 1) {
            throw 'A seed run must discover the cache only once for all missing base images, including when no cache exists'
        }
    }
    Remove-Item -LiteralPath $dockerfiles -Recurse -Force
}

# --- REGION: Preserve environment
$ambient = @{}
foreach ($name in 'ASPNETCORE_Kestrel__Certificates__Default__Password', 'YURUNA_EXAMPLE_SELF_SIGNED_CERT', 'PATH', 'USERPROFILE', 'HOME',
    'KUBECTL_LOG', 'KUBECTL_STDIN', 'KUBECTL_EXIT', 'DOCKER_ENV_LOG', 'DOCKER_CALL_LOG', 'YURUNA_TEST_PFX_PASSWORD') {
    $ambient[$name] = [Environment]::GetEnvironmentVariable($name)
}
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('yuruna-example-build-' + [guid]::NewGuid().ToString('N'))
try {
    $null = [IO.Directory]::CreateDirectory($fixture)
    [Environment]::SetEnvironmentVariable('ASPNETCORE_Kestrel__Certificates__Default__Password', $null)
    [Environment]::SetEnvironmentVariable('YURUNA_EXAMPLE_SELF_SIGNED_CERT', $null)

    # --- REGION: Verify certificate Secret helper
    & $module {
        param($fixture)
        # The fixtures set a variable in the module that hides the automatic exit code.
        # The function for the Secret must read the automatic code.
        Remove-Variable -Name LASTEXITCODE -Scope Script -ErrorAction SilentlyContinue
        $script:Calls = [Collections.Generic.List[string]]::new()
        $script:Stdin = $null
        $script:KubectlExit = 0
        $script:KubectlFailOn = ''
        $variable = 'ASPNETCORE_Kestrel__Certificates__Default__Password'
        $loader = 'System.Security.Cryptography.X509Certificates.X509CertificateLoader' -as [type]
        # --- REGION: kubectl
        function kubectl {
            $script:Calls.Add(($args -join ' '))
            $captured = @($input)
            if ($captured.Count -gt 0) { $script:Stdin = ($captured -join "`n") }
            $global:LASTEXITCODE = if (-not $script:KubectlFailOn -or $script:KubectlFailOn -eq $args[0]) { $script:KubectlExit } else { 0 }
            if ($global:LASTEXITCODE -eq 0) { 'fixture ok' } else { "Error from server (Forbidden): fixture denial $($script:Stdin)" }
        }
        # --- REGION: Open-Pfx
        function Open-Pfx {
            param([byte[]]$Bytes, [string]$Unlock)
            $flags = [Security.Cryptography.X509Certificates.X509KeyStorageFlags]::Exportable
            if ($loader) { return $loader::LoadPkcs12($Bytes, $Unlock, $flags) }
            return [Security.Cryptography.X509Certificates.X509Certificate2]::new($Bytes, $Unlock, $flags)
        }
        # --- REGION: Invoke-Scenario
        function Invoke-Scenario {
            <# .SYNOPSIS
                Run the Secret helper and collect its exit code, output, kubectl calls, and submitted Secret.
            #>
            param([hashtable]$Arguments)
            $script:Calls.Clear()
            $script:Stdin = $null
            $all = @(Set-ExampleTlsSecret @Arguments *>&1)
            $exitCodes = @($all | Where-Object { $_ -is [int] })
            $text = ($all | Where-Object { $_ -isnot [int] } | ForEach-Object { "$_" }) -join "`n"
            $secret = if ($script:Stdin) { $script:Stdin | ConvertFrom-Json } else { $null }
            return [pscustomobject]@{ Exit = $exitCodes[-1]; Text = $text; Secret = $secret; Calls = ($script:Calls -join "`n") }
        }
        # --- REGION: Get-SecretPassword
        function Get-SecretPassword {
            param($Secret)
            return [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Secret.data.password))
        }
        # --- REGION: Assert-SecretRedacted
        function Assert-SecretRedacted {
            param($Result, [string[]]$Forbidden, [string]$Scenario)
            foreach ($value in $Forbidden) {
                if ($Result.Text.Contains($value) -or $Result.Calls.Contains($value)) {
                    throw "$Scenario leaked a password into output or a kubectl argument"
                }
            }
        }

        $preview = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; SelfSigned = $true; WhatIf = $true }
        if ($preview.Exit -ne 0 -or $preview.Calls -or $preview.Secret) { throw 'A preview must leave the cluster Secret untouched' }

        # A throwaway certificate: the Secret holds a usable key under a generated password nothing else shows.
        $run = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; SelfSigned = $true }
        if ($run.Exit -ne 0) { throw "Self-signed Secret failed: $($run.Text)" }
        if ($run.Calls -ne "delete secret fixture-pod-cert --namespace fixture-ns --ignore-not-found=true`ncreate --namespace fixture-ns -f -") {
            throw "Unexpected kubectl calls: $($run.Calls)"
        }
        $secret = $run.Secret
        if ($secret.apiVersion -ne 'v1' -or $secret.kind -ne 'Secret' -or $secret.type -ne 'Opaque' -or $secret.metadata.name -ne 'fixture-pod-cert' -or $secret.metadata.namespace -ne 'fixture-ns') {
            throw 'The Secret lost its identity'
        }
        if (((@($secret.data.PSObject.Properties.Name) | Sort-Object) -join ',') -ne 'aspnetapp.pfx,password') {
            throw 'The Secret must hold exactly aspnetapp.pfx and password'
        }
        $generated = Get-SecretPassword -Secret $secret
        if ($generated -notmatch '^[0-9a-f]{64}$') { throw 'The generated password is not 32 random bytes in hex' }
        $pfx = [Convert]::FromBase64String($secret.data.'aspnetapp.pfx')
        $opened = Open-Pfx -Bytes $pfx -Unlock $generated
        if (-not $opened.HasPrivateKey -or $opened.Subject -ne 'CN=localhost') { throw 'The Secret certificate has no usable key' }
        if ($opened.Extensions['2.5.29.17'].Format($false) -notlike '*localhost*') { throw 'The throwaway certificate lost its localhost name' }
        $opened.Dispose()
        $rejected = $false
        try { Open-Pfx -Bytes $pfx -Unlock 'password' | Out-Null } catch { $rejected = $true }
        if (-not $rejected) { throw 'The Secret PFX must not open with the legacy literal password' }
        Assert-SecretRedacted -Result $run -Forbidden @($generated, $secret.data.password, $secret.data.'aspnetapp.pfx') -Scenario 'Self-signed Secret'

        # Each deployment gets its own password.
        $again = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; SelfSigned = $true }
        if ((Get-SecretPassword -Secret $again.Secret) -eq $generated) { throw 'Passwords must differ between deployments' }

        # The developer's certificate: the same certificate, re-protected under a new password.
        $sourcePassword = New-ExamplePassword
        $source = New-ExampleSelfSignedCertificate
        $sourcePath = Join-Path $fixture 'developer certificate.pfx'
        [IO.File]::WriteAllBytes($sourcePath, $source.Export([Security.Cryptography.X509Certificates.X509ContentType]::Pfx, $sourcePassword))
        [Environment]::SetEnvironmentVariable($variable, $sourcePassword)
        $run = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; CertificatePath = $sourcePath }
        if ($run.Exit -ne 0) { throw "Developer certificate Secret failed: $($run.Text)" }
        $reprotected = Get-SecretPassword -Secret $run.Secret
        if ($reprotected -eq $sourcePassword) { throw 'The cluster Secret must not reuse the developer password' }
        $opened = Open-Pfx -Bytes ([Convert]::FromBase64String($run.Secret.data.'aspnetapp.pfx')) -Unlock $reprotected
        if ($opened.Thumbprint -ne $source.Thumbprint -or -not $opened.HasPrivateKey) { throw 'The developer certificate was not carried into the Secret' }
        $opened.Dispose()
        $rejected = $false
        try { Open-Pfx -Bytes ([Convert]::FromBase64String($run.Secret.data.'aspnetapp.pfx')) -Unlock $sourcePassword | Out-Null } catch { $rejected = $true }
        if (-not $rejected) { throw 'The Secret PFX must not open with the developer password' }
        Assert-SecretRedacted -Result $run -Forbidden @($sourcePassword, $reprotected, $run.Secret.data.password, $run.Secret.data.'aspnetapp.pfx') -Scenario 'Developer certificate Secret'

        # A file exported without a password needs no variable.
        $plainPath = Join-Path $fixture 'passwordless.pfx'
        [IO.File]::WriteAllBytes($plainPath, $source.Export([Security.Cryptography.X509Certificates.X509ContentType]::Pfx))
        [Environment]::SetEnvironmentVariable($variable, $null)
        $run = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; CertificatePath = $plainPath }
        if ($run.Exit -ne 0) { throw "A passwordless certificate must work: $($run.Text)" }

        # A protected file whose password is not supplied stops before anything reaches the cluster.
        $run = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; CertificatePath = $sourcePath }
        if ($run.Exit -ne 1 -or $run.Text -notlike "*$variable*" -or $run.Calls) { throw "A missing password must stop the deployment: $($run.Text)" }
        Assert-SecretRedacted -Result $run -Forbidden @($sourcePassword) -Scenario 'Missing password'
        [Environment]::SetEnvironmentVariable($variable, 'not-the-password')
        $run = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; CertificatePath = $sourcePath }
        if ($run.Exit -ne 1 -or $run.Calls) { throw 'A wrong password must stop the deployment' }
        Assert-SecretRedacted -Result $run -Forbidden @($sourcePassword, 'not-the-password') -Scenario 'Wrong password'
        [Environment]::SetEnvironmentVariable($variable, $null)

        # The password file beside the PFX ('<pfx>.password') supplies the password when the variable is
        # unset, the way the guest provisioning scripts leave it. The variable wins whenever it is set, and
        # a file that is empty after its trailing line breaks are removed counts as absent.
        # --- REGION: Find-Openssl
        function Find-Openssl {
            $found = Get-Command openssl -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found) { return $found.Source }
            $candidates = @('C:\Program Files\Git\usr\bin\openssl.exe', '/usr/local/bin/openssl', '/opt/homebrew/bin/openssl', '/usr/bin/openssl')
            $git = Get-Command git -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($git) { $candidates = @([IO.Path]::GetFullPath((Join-Path (Split-Path -Parent (Split-Path -Parent $git.Source)) 'usr/bin/openssl.exe'))) + $candidates }
            return ($candidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1)
        }
        # --- REGION: Export-GuestStylePfx
        function Export-GuestStylePfx {
            <# .SYNOPSIS
                Reproduce the Ubuntu guest certificate export with the password in the OpenSSL environment.
            #>
            param([string]$Openssl, [string]$Directory, [string]$Unlock)
            $key = Join-Path $Directory 'aspnetapp.key'
            $crt = Join-Path $Directory 'aspnetapp.crt'
            $pfx = Join-Path $Directory 'aspnetapp.pfx'
            & $Openssl req -x509 -newkey rsa:2048 -keyout $key -out $crt -days 2 -nodes -subj '/CN=localhost' 2>$null
            if ($LASTEXITCODE -ne 0) { throw 'openssl could not create the guest-style certificate' }
            [Environment]::SetEnvironmentVariable('YURUNA_TEST_PFX_PASSWORD', $Unlock)
            try { & $Openssl pkcs12 -export -out $pfx -inkey $key -in $crt -passout env:YURUNA_TEST_PFX_PASSWORD }
            finally { [Environment]::SetEnvironmentVariable('YURUNA_TEST_PFX_PASSWORD', [NullString]::Value) }
            if ($LASTEXITCODE -ne 0) { throw 'openssl could not export the guest-style PFX' }
            Remove-Item -LiteralPath $key, $crt -Force
            return $pfx
        }
        # --- REGION: Assert-PasswordAccepted
        function Assert-PasswordAccepted {
            <# .SYNOPSIS
                Verify that both deployment phases open the certificate and the Secret retains it.
            #>
            param([string]$Path, [string]$Thumbprint, [string[]]$Forbidden, [string]$Scenario)
            Assert-ExampleDevelopmentCertificate -CertificatePath $Path
            $run = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; CertificatePath = $Path }
            if ($run.Exit -ne 0) { throw "$Scenario must open the certificate: $($run.Text)" }
            $generated = Get-SecretPassword -Secret $run.Secret
            $opened = Open-Pfx -Bytes ([Convert]::FromBase64String($run.Secret.data.'aspnetapp.pfx')) -Unlock $generated
            if ($opened.Thumbprint -ne $Thumbprint -or -not $opened.HasPrivateKey) { throw "$Scenario did not carry the certificate into the Secret" }
            $opened.Dispose()
            Assert-SecretRedacted -Result $run -Forbidden (@($generated) + $Forbidden) -Scenario $Scenario
        }
        # --- REGION: Assert-PasswordRefused
        function Assert-PasswordRefused {
            <# .SYNOPSIS
                Verify that both phases reject the password before calling kubectl and identify its source.
            #>
            param([string]$Path, [string[]]$Forbidden, [string]$Scenario, [string]$Source)
            $sidecar = "$Path.password"
            $failure = ''
            try { Assert-ExampleDevelopmentCertificate -CertificatePath $Path } catch { $failure = $_.Exception.Message }
            if (-not $failure.Contains($variable) -or -not $failure.Contains($sidecar) -or -not $failure.Contains($Source)) { throw "$Scenario must stop the component phase, name both password sources, and report '$Source': $failure" }
            $run = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; CertificatePath = $Path }
            if ($run.Exit -ne 1 -or $run.Calls -or -not $run.Text.Contains($variable) -or -not $run.Text.Contains($sidecar) -or -not $run.Text.Contains($Source)) {
                throw "$Scenario must stop before kubectl, name both password sources, and report '$Source': $($run.Text)"
            }
            Assert-SecretRedacted -Result $run -Forbidden $Forbidden -Scenario $Scenario
            foreach ($value in $Forbidden) { if ($failure.Contains($value)) { throw "$Scenario leaked a password into the failure message" } }
        }
        $guestDirectory = Join-Path $fixture 'guest style'
        $null = [IO.Directory]::CreateDirectory($guestDirectory)
        $guestPfx = Join-Path $guestDirectory 'aspnetapp.pfx'
        $guestSidecar = "$guestPfx.password"
        $guestPassword = New-ExamplePassword
        $wrongPassword = New-ExamplePassword
        $bothPasswords = @($guestPassword, $wrongPassword)
        $pfxContent = [Security.Cryptography.X509Certificates.X509ContentType]::Pfx
        # [NullString]::Value removes the variable. With $null, the variable stays empty.
        $unset = [NullString]::Value
        $noPassword = 'No password was supplied'
        [IO.File]::WriteAllBytes($guestPfx, $source.Export($pfxContent, $guestPassword))

        [IO.File]::WriteAllText($guestSidecar, "$wrongPassword`n")
        [Environment]::SetEnvironmentVariable($variable, $guestPassword)
        Assert-PasswordAccepted -Path $guestPfx -Thumbprint $source.Thumbprint -Forbidden $bothPasswords -Scenario 'The variable beside a wrong password file'
        [IO.File]::WriteAllText($guestSidecar, "$guestPassword`n")
        [Environment]::SetEnvironmentVariable($variable, $wrongPassword)
        Assert-PasswordRefused -Path $guestPfx -Forbidden $bothPasswords -Scenario 'A wrong variable beside a right password file' -Source "The password came from $variable."
        [Environment]::SetEnvironmentVariable($variable, $unset)

        foreach ($ending in @("`n", "`r`n", '', "`r`n`r`n")) {
            [IO.File]::WriteAllText($guestSidecar, "$guestPassword$ending")
            $label = $ending.Replace("`r", '\r').Replace("`n", '\n')
            Assert-PasswordAccepted -Path $guestPfx -Thumbprint $source.Thumbprint -Forbidden $bothPasswords -Scenario "A password file followed by '$label'"
        }
        [IO.File]::WriteAllText($guestSidecar, "$guestPassword`n")
        [Environment]::SetEnvironmentVariable($variable, '')
        Assert-PasswordAccepted -Path $guestPfx -Thumbprint $source.Thumbprint -Forbidden $bothPasswords -Scenario 'An empty variable beside a password file'
        [Environment]::SetEnvironmentVariable($variable, $unset)
        # Only trailing line breaks are removed: spaces belong to the password.
        $spacedPassword = "  $(New-ExamplePassword)  "
        $spacedPfx = Join-Path $guestDirectory 'spaced.pfx'
        [IO.File]::WriteAllBytes($spacedPfx, $source.Export($pfxContent, $spacedPassword))
        [IO.File]::WriteAllText("$spacedPfx.password", "$spacedPassword`r`n")
        Assert-PasswordAccepted -Path $spacedPfx -Thumbprint $source.Thumbprint -Forbidden @($spacedPassword) -Scenario 'A password with surrounding spaces'

        foreach ($content in @('', "`r`n")) {
            [IO.File]::WriteAllText($guestSidecar, $content)
            Assert-PasswordRefused -Path $guestPfx -Forbidden $bothPasswords -Scenario 'A protected PFX beside an empty password file' -Source $noPassword
        }
        $plainGuestPfx = Join-Path $guestDirectory 'plain.pfx'
        [IO.File]::WriteAllBytes($plainGuestPfx, $source.Export($pfxContent))
        [IO.File]::WriteAllText("$plainGuestPfx.password", "`n")
        Assert-PasswordAccepted -Path $plainGuestPfx -Thumbprint $source.Thumbprint -Forbidden $bothPasswords -Scenario 'A passwordless PFX beside an empty password file'

        Remove-Item -LiteralPath $guestSidecar -Force
        Assert-PasswordRefused -Path $guestPfx -Forbidden $bothPasswords -Scenario 'A protected PFX with neither the variable nor a password file' -Source $noPassword
        $fixedPfx = Join-Path $guestDirectory 'fixed.pfx'
        [IO.File]::WriteAllBytes($fixedPfx, $source.Export($pfxContent, 'password'))
        Assert-PasswordRefused -Path $fixedPfx -Forbidden $bothPasswords -Scenario 'A PFX exported under a fixed password, with no password file' -Source $noPassword

        # A PFX made the way the Ubuntu guest makes it: openssl, a random password, and the password file.
        $openssl = Find-Openssl
        $opensslDirectory = Join-Path $fixture 'openssl guest'
        $null = [IO.Directory]::CreateDirectory($opensslDirectory)
        $opensslPassword = New-ExamplePassword
        if ($openssl) {
            $opensslPfx = Export-GuestStylePfx -Openssl $openssl -Directory $opensslDirectory -Unlock $opensslPassword
        } else {
            Write-Warning 'openssl is not installed; the guest-style PFX was created with .NET instead.'
            $opensslPfx = Join-Path $opensslDirectory 'aspnetapp.pfx'
            [IO.File]::WriteAllBytes($opensslPfx, $source.Export($pfxContent, $opensslPassword))
        }
        [IO.File]::WriteAllText("$opensslPfx.password", "$opensslPassword`n")
        $opensslCertificate = Open-Pfx -Bytes ([IO.File]::ReadAllBytes($opensslPfx)) -Unlock $opensslPassword
        $opensslThumbprint = $opensslCertificate.Thumbprint
        $opensslCertificate.Dispose()
        Assert-PasswordAccepted -Path $opensslPfx -Thumbprint $opensslThumbprint -Forbidden @($opensslPassword) -Scenario 'A guest-style PFX with its password file'
        $rejected = $false
        try { Open-Pfx -Bytes ([IO.File]::ReadAllBytes($opensslPfx)) -Unlock 'password' | Out-Null } catch { $rejected = $true }
        if (-not $rejected) { throw 'A guest-style PFX must not open with a fixed password' }
        Remove-Item -LiteralPath "$opensslPfx.password" -Force
        Assert-PasswordRefused -Path $opensslPfx -Forbidden @($opensslPassword) -Scenario 'A guest-style PFX without its password file' -Source $noPassword

        # A certificate without its private key cannot serve HTTPS: dotnet dev-certs writes exactly that
        # (a bare public certificate, not even a PFX) unless a password is given.
        $publicCertificate = if ($loader) { $loader::LoadCertificate($source.RawData) } else { [Security.Cryptography.X509Certificates.X509Certificate2]::new($source.RawData) }
        $publicOnlyPath = Join-Path $fixture 'public only.pfx'
        [IO.File]::WriteAllBytes($publicOnlyPath, $publicCertificate.Export([Security.Cryptography.X509Certificates.X509ContentType]::Pfx, $sourcePassword))
        $barePath = Join-Path $fixture 'bare public certificate.pfx'
        [IO.File]::WriteAllBytes($barePath, $source.RawData)
        [Environment]::SetEnvironmentVariable($variable, $sourcePassword)
        $run = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; CertificatePath = $publicOnlyPath }
        if ($run.Exit -ne 1 -or $run.Text -notlike '*no private key*' -or $run.Calls) { throw "A PFX without a private key must stop the deployment: $($run.Text)" }
        $run = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; CertificatePath = $barePath }
        if ($run.Exit -ne 1 -or $run.Text -notlike '*dev-certs https exports it only with -p*' -or $run.Calls) { throw "A bare public certificate must stop with guidance: $($run.Text)" }
        $publicCertificate.Dispose()
        [Environment]::SetEnvironmentVariable($variable, $null)

        # A missing file names the command that creates it.
        $run = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; CertificatePath = (Join-Path $fixture 'missing.pfx') }
        if ($run.Exit -ne 1 -or $run.Text -notlike '*dotnet dev-certs https*' -or $run.Calls) { throw "A missing certificate must stop with guidance: $($run.Text)" }

        # Automation without a developer certificate opts into the throwaway one by environment.
        [Environment]::SetEnvironmentVariable('YURUNA_EXAMPLE_SELF_SIGNED_CERT', '1')
        $run = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; CertificatePath = (Join-Path $fixture 'missing.pfx') }
        if ($run.Exit -ne 0 -or $run.Text -notlike '*self-signed*') { throw "YURUNA_EXAMPLE_SELF_SIGNED_CERT=1 must issue a throwaway certificate: $($run.Text)" }
        Assert-ExampleDevelopmentCertificate -CertificatePath (Join-Path $fixture 'missing.pfx')
        [Environment]::SetEnvironmentVariable('YURUNA_EXAMPLE_SELF_SIGNED_CERT', $null)

        # The early check fails loudly, and passes for a usable file.
        $failed = $false
        try { Assert-ExampleDevelopmentCertificate -CertificatePath (Join-Path $fixture 'missing.pfx') }
        catch { $failed = $_.Exception.Message -like '*Development certificate not found*' }
        if (-not $failed) { throw 'A missing certificate must stop the component phase' }
        $failed = $false
        try { Assert-ExampleDevelopmentCertificate -CertificatePath $sourcePath }
        catch { $failed = $_.Exception.Message -like "*$variable*" }
        if (-not $failed) { throw 'A protected certificate without its password must stop the component phase' }
        [Environment]::SetEnvironmentVariable($variable, $sourcePassword)
        Assert-ExampleDevelopmentCertificate -CertificatePath $sourcePath
        [Environment]::SetEnvironmentVariable($variable, $null)

        # A cluster refusal is reported through the exit code, without echoing anything secret.
        $script:KubectlExit = 1
        $run = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; SelfSigned = $true }
        if ($run.Exit -ne 1 -or $run.Text -notlike '*fixture denial*') { throw "A kubectl failure must fail the step: $($run.Text)" }
        $script:KubectlFailOn = 'create'
        $run = Invoke-Scenario @{ Namespace = 'fixture-ns'; SecretName = 'fixture-pod-cert'; SelfSigned = $true }
        if ($run.Exit -ne 1 -or $run.Text -notlike '*fixture denial*' -or $run.Text -notlike '*<redacted>*') { throw 'A create refusal must retain its cause while redacting the submitted Secret' }
        Assert-SecretRedacted -Result $run -Forbidden @((Get-SecretPassword -Secret $run.Secret), $run.Secret.data.password, $run.Secret.data.'aspnetapp.pfx') -Scenario 'A create refusal echoing the Secret'
        $script:KubectlExit = 0
        $script:KubectlFailOn = ''

        # Names are checked before they reach kubectl.
        $rejected = $false
        try { Set-ExampleTlsSecret -Namespace 'Bad_Namespace' -SecretName 'fixture-pod-cert' -SelfSigned | Out-Null } catch { $rejected = $true }
        if (-not $rejected) { throw 'An invalid namespace must be rejected' }
        $source.Dispose()
    } $fixture

    # --- REGION: Prepare kubectl stand-in
    $stubDirectory = Join-Path $fixture 'stub'
    $null = [IO.Directory]::CreateDirectory($stubDirectory)
    $stubLog = Join-Path $fixture 'kubectl.log'
    $stubStdin = Join-Path $fixture 'kubectl.stdin'
    if ($IsWindows) {
        [IO.File]::WriteAllText((Join-Path $stubDirectory 'kubectl.cmd'),
            "@echo off`r`necho %*>>`"%KUBECTL_LOG%`"`r`nif `"%1`"==`"create`" more > `"%KUBECTL_STDIN%`"`r`nexit /b %KUBECTL_EXIT%`r`n")
    } else {
        $stub = Join-Path $stubDirectory 'kubectl'
        [IO.File]::WriteAllText($stub, "#!/bin/sh`necho `"`$*`" >> `"`$KUBECTL_LOG`"`n[ `"`$1`" = create ] && cat > `"`$KUBECTL_STDIN`"`nexit `"`${KUBECTL_EXIT:-0}`"`n")
        & chmod +x $stub
    }
    [Environment]::SetEnvironmentVariable('PATH', $stubDirectory + [IO.Path]::PathSeparator + $ambient['PATH'])
    [Environment]::SetEnvironmentVariable('KUBECTL_LOG', $stubLog)
    [Environment]::SetEnvironmentVariable('KUBECTL_STDIN', $stubStdin)
    [Environment]::SetEnvironmentVariable('YURUNA_EXAMPLE_SELF_SIGNED_CERT', '1')
    # --- REGION: Verify certificate Secret script
    $wrapperText = foreach ($component in 'example/website/components/frontend/website', 'example/text-to-sql/components/frontend/text-to-sql-ui') {
        [IO.File]::ReadAllText((Join-Path $root "$component/Set-TlsCertificateSecret.ps1")) -replace '(?m)^\.GUID .*$', '.GUID ID'
    }
    if ($wrapperText[0] -cne $wrapperText[1]) { throw 'The certificate Secret wrappers must stay identical across the examples' }
    foreach ($component in 'example/website/components/frontend/website', 'example/text-to-sql/components/frontend/text-to-sql-ui') {
        $wrapper = Join-Path $root "$component/Set-TlsCertificateSecret.ps1"
        [Environment]::SetEnvironmentVariable('KUBECTL_EXIT', '0')
        & pwsh -NoProfile -File $wrapper -Namespace fixture-ns -SecretName fixture-pod-cert 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "$component wrapper failed with a working kubectl" }
        $bytes = [IO.File]::ReadAllBytes($stubStdin)
        if ($bytes[0] -ne [byte][char]'{') { throw "$component wrapper sent a byte-order mark or text before the Secret" }
        $sent = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
        $sentPassword = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($sent.data.password))
        if ($sent.kind -ne 'Secret' -or $sentPassword -notmatch '^[0-9a-f]{64}$') { throw "$component wrapper sent an unexpected Secret" }
        if ((Get-Content -LiteralPath $stubLog -Raw).Contains($sentPassword)) { throw "$component wrapper put the password on a command line" }
        [IO.File]::Delete($stubLog)
        [Environment]::SetEnvironmentVariable('KUBECTL_EXIT', '1')
        & pwsh -NoProfile -File $wrapper -Namespace fixture-ns -SecretName fixture-pod-cert 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) { throw "$component wrapper must report a kubectl failure as a non-zero exit code" }
        [IO.File]::Delete($stubLog)
    }
    [Environment]::SetEnvironmentVariable('PATH', $ambient['PATH'])
    [Environment]::SetEnvironmentVariable('YURUNA_EXAMPLE_SELF_SIGNED_CERT', $null)

    # --- REGION: Verify development launchers
    # See https://yuruna.link/42e220c4-0010
    $passwordName = 'ASPNETCORE_Kestrel__Certificates__Default__Password'
    $devHome = Join-Path $fixture 'developer profile'
    $devHttps = Join-Path $devHome '.aspnet/https'
    $null = [IO.Directory]::CreateDirectory($devHttps)
    $devStub = Join-Path $fixture 'docker stub'
    $null = [IO.Directory]::CreateDirectory($devStub)
    $devEnvLog = Join-Path $fixture 'docker.env'
    $devCallLog = Join-Path $fixture 'docker.calls'
    if ($IsWindows) {
        [IO.File]::WriteAllText((Join-Path $devStub 'docker.cmd'),
            "@echo off`r`necho %1>>`"%DOCKER_CALL_LOG%`"`r`nset $passwordName>`"%DOCKER_ENV_LOG%`" 2>nul`r`nexit /b 0`r`n")
    } else {
        $dockerStub = Join-Path $devStub 'docker'
        $dockerText = @'
#!/bin/sh
echo "$1" >> "$DOCKER_CALL_LOG"
: > "$DOCKER_ENV_LOG"
if [ -n "${__NAME__+x}" ]; then printf '__NAME__=%s\n' "$__NAME__" > "$DOCKER_ENV_LOG"; fi
exit 0
'@
        [IO.File]::WriteAllText($dockerStub, $dockerText.Replace("`r`n", "`n").Replace('__NAME__', $passwordName))
        & chmod +x $dockerStub
    }
    # --- REGION: Invoke-DeveloperScript
    function Invoke-DeveloperScript {
        param([string]$Path, $VariableValue)
        foreach ($log in $devEnvLog, $devCallLog) { if (Test-Path -LiteralPath $log) { Remove-Item -LiteralPath $log -Force } }
        # [NullString]::Value removes the variable. With $null, the variable stays empty.
        $applied = if ($null -eq $VariableValue) { [NullString]::Value } else { [string]$VariableValue }
        [Environment]::SetEnvironmentVariable($passwordName, $applied)
        if ($Path.EndsWith('.cmd')) {
            $output = & cmd.exe /c $Path 2>&1 | Out-String
        } else {
            $output = & pwsh -NoProfile -Command "& '$Path'; 'variable-after-run: ' + (`$null -eq [Environment]::GetEnvironmentVariable('$passwordName'))" 2>&1 | Out-String
        }
        $exit = $LASTEXITCODE
        [Environment]::SetEnvironmentVariable($passwordName, [NullString]::Value)
        $calls = if (Test-Path -LiteralPath $devCallLog) { @(Get-Content -LiteralPath $devCallLog) } else { @() }
        $logged = if (Test-Path -LiteralPath $devEnvLog) { [IO.File]::ReadAllText($devEnvLog) -replace '[\r\n]+\z', '' } else { '' }
        $value = if ($logged.StartsWith("$passwordName=")) { $logged.Substring($passwordName.Length + 1) } else { $null }
        return [pscustomobject]@{ Exit = $exit; Output = $output; Calls = ($calls -join ','); Value = $value }
    }
    $devCertificate = & $module { New-ExampleSelfSignedCertificate }
    $devPassword = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
    $otherPassword = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
    $devPfx = Join-Path $devHttps 'aspnetapp.pfx'
    $devSidecar = "$devPfx.password"
    $devPfxType = [Security.Cryptography.X509Certificates.X509ContentType]::Pfx
    $homeName = if ($IsWindows) { 'USERPROFILE' } else { 'HOME' }
    $websiteComponent = Join-Path $root 'example/website/components/frontend/website'
    $devPs1 = Join-Path $websiteComponent 'Start-WebsiteFrontendContainer.ps1'
    $devCmd = Join-Path $websiteComponent 'docker-run-dev.cmd'
    [Environment]::SetEnvironmentVariable($homeName, $devHome)
    [Environment]::SetEnvironmentVariable('PATH', $devStub + [IO.Path]::PathSeparator + $ambient['PATH'])
    [Environment]::SetEnvironmentVariable('DOCKER_ENV_LOG', $devEnvLog)
    [Environment]::SetEnvironmentVariable('DOCKER_CALL_LOG', $devCallLog)
    try {
        [IO.File]::WriteAllBytes($devPfx, $devCertificate.Export($devPfxType, $devPassword))
        [IO.File]::WriteAllText($devSidecar, "$devPassword`n")
        $run = Invoke-DeveloperScript -Path $devPs1 -VariableValue $null
        if ($run.Exit -ne 0 -or $run.Calls -ne 'build,run' -or $run.Value -cne $devPassword) { throw "Start-WebsiteFrontendContainer.ps1 must pass the password file's value to Docker by name (exit $($run.Exit), calls '$($run.Calls)'): $($run.Output)" }
        if ($run.Output.Contains($devPassword)) { throw 'Start-WebsiteFrontendContainer.ps1 echoed the password' }
        if ($run.Output -notmatch 'variable-after-run: True') { throw 'Start-WebsiteFrontendContainer.ps1 left the password in the environment of the shell that ran it' }
        $run = Invoke-DeveloperScript -Path $devPs1 -VariableValue ''
        if ($run.Exit -ne 0 -or $run.Value -cne $devPassword) { throw "Start-WebsiteFrontendContainer.ps1 must treat an empty variable as unset (exit $($run.Exit), calls '$($run.Calls)'): $($run.Output)" }

        [IO.File]::WriteAllText($devSidecar, "$otherPassword`n")
        $run = Invoke-DeveloperScript -Path $devPs1 -VariableValue $devPassword
        if ($run.Exit -ne 0 -or $run.Value -cne $devPassword) { throw "Start-WebsiteFrontendContainer.ps1 must prefer the variable to the password file (exit $($run.Exit), calls '$($run.Calls)'): $($run.Output)" }

        foreach ($content in @($null, '', "`r`n")) {
            if ($null -eq $content) { Remove-Item -LiteralPath $devSidecar -Force -ErrorAction SilentlyContinue } else { [IO.File]::WriteAllText($devSidecar, $content) }
            $run = Invoke-DeveloperScript -Path $devPs1 -VariableValue $null
            if ($run.Exit -eq 0 -or $run.Calls -or $run.Output -notlike "*$passwordName*") { throw "Start-WebsiteFrontendContainer.ps1 must stop before building when no password opens the PFX (exit $($run.Exit), calls '$($run.Calls)'): $($run.Output)" }
        }

        [IO.File]::WriteAllBytes($devPfx, $devCertificate.Export($devPfxType))
        $run = Invoke-DeveloperScript -Path $devPs1 -VariableValue $null
        if ($run.Exit -ne 0 -or $run.Calls -ne 'build,run' -or $null -ne $run.Value) { throw "Start-WebsiteFrontendContainer.ps1 must not invent a password for a passwordless PFX (exit $($run.Exit), calls '$($run.Calls)'): $($run.Output)" }

        if ($IsWindows) {
            foreach ($case in @(
                @{ File = "$devPassword`n"; Variable = $null; Expect = $devPassword },
                @{ File = "$devPassword`r`n"; Variable = $null; Expect = $devPassword },
                @{ File = "$otherPassword`n"; Variable = $devPassword; Expect = $devPassword },
                @{ File = $null; Variable = $null; Expect = $null },
                @{ File = "`r`n"; Variable = $null; Expect = $null }
            )) {
                if ($null -eq $case.File) { Remove-Item -LiteralPath $devSidecar -Force -ErrorAction SilentlyContinue } else { [IO.File]::WriteAllText($devSidecar, $case.File) }
                $run = Invoke-DeveloperScript -Path $devCmd -VariableValue $case.Variable
                if ($run.Exit -ne 0 -or $run.Calls -ne 'build,run' -or $run.Value -cne $case.Expect) { throw "docker-run-dev.cmd passed the wrong password to Docker (exit $($run.Exit), calls '$($run.Calls)'): $($run.Output)" }
                foreach ($secret in @($devPassword, $otherPassword)) { if ($run.Output.Contains($secret)) { throw 'docker-run-dev.cmd echoed a password' } }
            }
        } else {
            Write-Warning 'docker-run-dev.cmd is a Windows batch file; its password-file handling was not run on this platform.'
        }
    } finally {
        $devCertificate.Dispose()
        [Environment]::SetEnvironmentVariable($homeName, $(if ($null -eq $ambient[$homeName]) { [NullString]::Value } else { $ambient[$homeName] }))
        [Environment]::SetEnvironmentVariable('PATH', $ambient['PATH'])
        [Environment]::SetEnvironmentVariable($passwordName, [NullString]::Value)
    }

    # --- REGION: Verify standalone build context
    $context = Join-Path $fixture 'exported context'
    $null = [IO.Directory]::CreateDirectory($context)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Example.Build.psm1') -Destination $context
    $exported = Import-Module (Join-Path $context 'Example.Build.psm1') -Force -PassThru
    $exportedFunctions = ($exported.ExportedFunctions.Keys | Sort-Object) -join ','
    if ($exportedFunctions -ne 'Assert-ExampleDevelopmentCertificate,Publish-ExampleBaseImage,Set-ExampleTlsSecret') {
        throw "The bundled module exports $exportedFunctions"
    }
    $failed = $false
    try { Assert-ExampleDevelopmentCertificate -CertificatePath (Join-Path $fixture 'missing.pfx') }
    catch { $failed = $_.Exception.Message -like '*Development certificate not found*' }
    if (-not $failed) { throw 'A copied context must still stop on a missing certificate' }
    Remove-Module $exported

    # --- REGION: Verify build context excludes secrets
    # This script spells out the patterns it looks for, so it is the one file left out of the scan.
    $ignoredFolder = '[\\/](bin|obj|node_modules|\.yuruna|\.git)[\\/]'
    $scanned = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force |
        Where-Object { $_.FullName -notmatch $ignoredFolder -and $_.Name -ne 'Invoke-ExampleBuildTest.ps1' } |
        Where-Object { $_.Extension -in '.yml', '.yaml', '.cmd', '.ps1', '.psm1', '.md', '.sh', '.json', '.cs' -or $_.Name -in 'Dockerfile', '.dockerignore' })
    if ($scanned.Count -lt 50) { throw "The scan found only $($scanned.Count) files; the repository layout changed" }
    $literalAssignment = '(?i)Certificates__Default__Password["'']?\s*=\s*["''][^"''$%(\r\n{<]+["'']'
    $literalYaml = '(?is)name:\s*["'']?ASPNETCORE_Kestrel__Certificates__Default__Password["'']?\s*\r?\n\s*value:'
    foreach ($file in $scanned) {
        $text = [IO.File]::ReadAllText($file.FullName)
        $relative = [IO.Path]::GetRelativePath($root, $file.FullName)
        if ($text -match $literalAssignment -or $text -match $literalYaml) { throw "$relative carries a literal certificate password" }
        if ($file.Name -eq 'Dockerfile' -and $text -match '(?im)^\s*(COPY|ADD)\b[^\r\n]*\.(pfx|p12|pem|key)\b') { throw "$relative copies key material into an image" }
        if ($file.Name -eq 'Dockerfile' -and $text -match '(?im)^\s*(ENV|ARG)\b[^\r\n]*(password|pfx)') { throw "$relative bakes a password into an image" }
    }
    foreach ($dockerfile in @($scanned | Where-Object Name -EQ 'Dockerfile')) {
        $ignore = Join-Path $dockerfile.DirectoryName '.dockerignore'
        if (-not (Test-Path -LiteralPath $ignore) -or [IO.File]::ReadAllText($ignore) -notmatch '(?m)^\*\*/\*\.pfx\s*$') {
            throw "$([IO.Path]::GetRelativePath($root, $dockerfile.DirectoryName)) must exclude *.pfx from its build context"
        }
    }
    if (Get-Command git -ErrorAction SilentlyContinue) {
        $tracked = @(& git -C $root ls-files -- '*.pfx' '*.p12' '*.pem' '*.key')
        if ($tracked.Count -gt 0) { throw "Tracked key material: $($tracked -join ', ')" }
    }

    # --- REGION: Verify workload declarations
    $deployments = @(
        @{ Config = 'example/website/config/localhost/workloads.yml'; Chart = 'frontend/website'; Variable = 'websitePodCertSecret'; Component = 'website' },
        @{ Config = 'example/website/config/azure/workloads.yml'; Chart = 'frontend/website'; Variable = 'websitePodCertSecret'; Component = 'website' },
        @{ Config = 'example/website/config/aws/workloads.yml'; Chart = 'frontend/website'; Variable = 'websitePodCertSecret'; Component = 'website' },
        @{ Config = 'example/text-to-sql/config/localhost/workloads.yml'; Chart = 'frontend/text-to-sql-ui'; Variable = 'appPodCertSecret'; Component = 'text-to-sql-ui' }
    )
    $yaml = Get-Module -ListAvailable powershell-yaml | Select-Object -First 1
    if ($yaml) {
        Import-Module powershell-yaml
        foreach ($deployment in $deployments) {
            $example = ($deployment.Config -split '/')[1]
            $workloads = ConvertFrom-Yaml (Get-Content -LiteralPath (Join-Path $root $deployment.Config) -Raw)
            if (-not $workloads.globalVariables.Contains($deployment.Variable)) { throw "$($deployment.Config) does not name the pod certificate Secret in $($deployment.Variable)" }
            $steps = @($workloads.workloads[0].deployments)
            $chartIndex = [array]::FindIndex($steps, [Predicate[object]] { param($step) $step.chart -eq $deployment.Chart })
            $secretIndex = [array]::FindIndex($steps, [Predicate[object]] { param($step) $step.shell -like '*Set-TlsCertificateSecret.ps1*' })
            $namespaceIndex = [array]::FindIndex($steps, [Predicate[object]] { param($step) $step.kubectl -like 'create namespace*' })
            if ($chartIndex -lt 0) { throw "$($deployment.Config) no longer installs $($deployment.Chart)" }
            if ($namespaceIndex -lt 0 -or $secretIndex -le $namespaceIndex -or $secretIndex -ge $chartIndex) {
                throw "$($deployment.Config) must create the certificate Secret after the namespace and before installing the chart"
            }
            if ($steps[$secretIndex].shell -notlike "*components/frontend/$($deployment.Component)/Set-TlsCertificateSecret.ps1*" -or
                $steps[$secretIndex].shell -notlike "*-SecretName `${env:$($deployment.Variable)}*" -or
                $steps[$secretIndex].shell -notlike '*-Namespace ${env:namespace}*') {
                throw "$($deployment.Config) runs the certificate Secret step with unexpected arguments"
            }
            if (-not (Test-Path -LiteralPath (Join-Path $root "example/$example/components/frontend/$($deployment.Component)/Set-TlsCertificateSecret.ps1"))) {
                throw "$($deployment.Config) names a certificate Secret script that does not exist"
            }
        }
    } else {
        Write-Warning 'powershell-yaml is not installed; the workloads.yml ordering check was skipped.'
    }

    # --- REGION: Verify rendered charts
    if ($yaml -and (Get-Command helm -ErrorAction SilentlyContinue)) {
        $charts = @(
            @{ Path = 'example/website/workloads/frontend/website'; Name = 'website'; Variable = 'websitePodCertSecret'; Secret = 'website-pod-cert'
               Values = "namespace: fixture-ns`nregistryName: componentsRegistry`ncomponentsRegistry.registryLocation: localhost:5000`ncontainerPrefix: website`ningressClass: nginx`nwebsiteHost: localhost`nwebsiteTlsSecret: website-tls-secret`n" },
            @{ Path = 'example/text-to-sql/workloads/frontend/text-to-sql-ui'; Name = 'text-to-sql-ui'; Variable = 'appPodCertSecret'; Secret = 'text-to-sql-ui-pod-cert'
               Values = "namespace: fixture-ns`nregistryName: componentsRegistry`ncomponentsRegistry.registryLocation: localhost:5000`ncontainerPrefix: text-to-sql`ningressClass: nginx`nappHost: localhost`nappTlsSecret: text-to-sql-ui-tls-secret`napplicationDatabaseSecret: text-to-sql-db`n" }
        )
        foreach ($chart in $charts) {
            $chartPath = Join-Path $root $chart.Path
            $valuesFile = Join-Path $fixture "$($chart.Name).values.yaml"
            [IO.File]::WriteAllText($valuesFile, "$($chart.Values)$($chart.Variable): $($chart.Secret)`n")
            $rendered = (& helm template fixture-release $chartPath --values $valuesFile 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0) { throw "helm template failed for $($chart.Name): $rendered" }
            if ($rendered -match 'value:\s*"password"') { throw "$($chart.Name) renders a literal password" }
            if ($rendered -notmatch 'defaultMode:\s*0440') { throw "$($chart.Name) must keep the private key readable by its owner and group only" }
            $documents = @(ConvertFrom-Yaml -Yaml $rendered -AllDocuments)
            $pod = ($documents | Where-Object { $_.kind -eq 'Deployment' }).spec.template.spec
            if ($pod.securityContext.fsGroup -ne 1654) { throw "$($chart.Name) must give the .NET image's non-root group access to the key" }
            $container = $pod.containers[0]
            $passwordVariable = $container.env | Where-Object name -EQ 'ASPNETCORE_Kestrel__Certificates__Default__Password'
            if ($passwordVariable.valueFrom.secretKeyRef.name -ne $chart.Secret -or $passwordVariable.valueFrom.secretKeyRef.key -ne 'password' -or
                $passwordVariable.Keys -contains 'value') {
                throw "$($chart.Name) must read the certificate password through secretKeyRef"
            }
            $pathVariable = $container.env | Where-Object name -EQ 'ASPNETCORE_Kestrel__Certificates__Default__Path'
            $mount = $container.volumeMounts | Where-Object mountPath -EQ '/https'
            $volume = $pod.volumes | Where-Object { $_.name -eq $mount.name }
            if ($pathVariable.value -ne '/https/aspnetapp.pfx' -or -not $mount.readOnly -or $volume.secret.secretName -ne $chart.Secret -or
                @($volume.secret.items).Count -ne 1 -or $volume.secret.items[0].key -ne 'aspnetapp.pfx' -or $volume.secret.items[0].path -ne 'aspnetapp.pfx') {
                throw "$($chart.Name) must mount only the certificate from the Secret at /https"
            }
            # The template refuses to render without the Secret name, so a missing value cannot deploy a pod that never starts.
            [IO.File]::WriteAllText($valuesFile, $chart.Values)
            $refused = (& helm template fixture-release $chartPath --values $valuesFile 2>&1) -join "`n"
            if ($LASTEXITCODE -eq 0 -or $refused -notlike "*$($chart.Variable)*") { throw "$($chart.Name) must require $($chart.Variable)" }
            & helm lint $chartPath --values $valuesFile --set "$($chart.Variable)=$($chart.Secret)" 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "helm lint failed for $($chart.Name)" }
        }
    } else {
        Write-Warning 'helm or powershell-yaml is not installed; the rendered-chart checks were skipped.'
    }
} finally {
    # --- REGION: Restore environment
    # [NullString]::Value removes the variable. With $null, the variable stays empty.
    foreach ($name in $ambient.Keys) { [Environment]::SetEnvironmentVariable($name, $(if ($null -eq $ambient[$name]) { [NullString]::Value } else { $ambient[$name] })) }
    Remove-Module $module -ErrorAction SilentlyContinue
    $resolved = [IO.Path]::GetFullPath($fixture)
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    if ($resolved.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase) -and
        [IO.Path]::GetFileName($resolved) -like 'yuruna-example-build-*' -and (Test-Path -LiteralPath $resolved)) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
foreach ($name in $ambient.Keys) {
    if ([Environment]::GetEnvironmentVariable($name) -cne $ambient[$name]) { throw "The test did not restore the original environment value of $name" }
}
Write-Output 'Example build module: chart metadata, cache discovery, seed, certificate Secret, pod certificate wiring, and independent-context checks passed.'
