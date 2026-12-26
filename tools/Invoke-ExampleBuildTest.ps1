<#PSScriptInfo
.VERSION 2026.12.26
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
& (Join-Path $PSScriptRoot 'Sync-ExampleBuildModule.ps1') -check
$module = Import-Module (Join-Path $PSScriptRoot 'Example.Build.psm1') -Force -PassThru
$root = Split-Path -Parent $PSScriptRoot

# --- REGION: Verify the Docker command timeout
& $module {
    $parameters = (Get-Command Invoke-BoundedDocker).Parameters
    if (-not $parameters.ContainsKey('docker_command_timeout_seconds') -or
        $parameters.ContainsKey('timeout_seconds') -or
        $parameters['docker_command_timeout_seconds'].Aliases -contains 'StallSeconds') {
        throw 'The execution and capture budget requires one Docker command timeout in seconds.'
    }
}

# --- REGION: Verify the script options
# A script without [CmdletBinding()] puts an unknown option in $args and continues.
foreach ($example_script in Get-ChildItem -LiteralPath (Join-Path $root 'example') -Recurse -File -Filter '*.ps1') {
    $block = [Management.Automation.Language.Parser]::ParseFile($example_script.FullName, [ref]$null, [ref]$null).ParamBlock
    # The parameter block without the operation. The call uses the PowerShell binder.
    $command = [scriptblock]::Create((@($block.Attributes) + $block | ForEach-Object { $_.Extent.Text }) -join "`n")
    $refused = $false
    try { & $command -NoSuchOption } catch [Management.Automation.ParameterBindingException] { $refused = $true }
    if (-not $refused) { throw "$([IO.Path]::GetRelativePath($root, $example_script.FullName)) ignores an unknown option" }
}

# --- REGION: Verify chart metadata
# Helm requires a three-component SemVer core even when the application uses a
# four-component same-day CalVer patch. This check must run when helm is absent.
$release_version = [IO.File]::ReadAllText((Join-Path $root 'VERSION')).Trim()
if ($release_version -cnotmatch '^(\d{4}\.\d{2}\.\d{2})(?:\.(\d+))?$') {
    throw "VERSION '$release_version' is not bare Yuruna CalVer"
}
$expected_chart_version = $(if ($Matches[2]) { "$($Matches[1])+$($Matches[2])" } else { $Matches[1] })
foreach ($chart_file in @(
        'example/website/workloads/frontend/website/Chart.yaml',
        'example/text-to-sql/workloads/frontend/text-to-sql-ui/Chart.yaml'
    )) {
    $chart_metadata = [IO.File]::ReadAllText((Join-Path $root $chart_file))
    $chart_version_match = [regex]::Match($chart_metadata, '(?m)^version:\s*(\S+)\s*$')
    $app_version_match = [regex]::Match($chart_metadata, '(?m)^appVersion:\s*"([^"]+)"\s*$')
    $semantic_version = $null
    if (-not $chart_version_match.Success -or
        -not [Management.Automation.SemanticVersion]::TryParse($chart_version_match.Groups[1].Value, [ref]$semantic_version)) {
        throw "$chart_file must carry a valid Helm SemVer version"
    }
    if ($chart_version_match.Groups[1].Value -cne $expected_chart_version) {
        throw "$chart_file version '$($chart_version_match.Groups[1].Value)' does not represent release '$release_version'"
    }
    if (-not $app_version_match.Success -or $app_version_match.Groups[1].Value -cne $release_version) {
        throw "$chart_file appVersion must quote the exact release '$release_version'"
    }
}

# --- REGION: Verify cache discovery
& $module {
    $ambient_proxy = [Environment]::GetEnvironmentVariable('http_proxy')
    $fixture = Join-Path ([IO.Path]::GetTempPath()) ('yuruna-cache-discovery-' + [guid]::NewGuid().ToString('N'))
    $script:cache_probe_count = 0
    $script:cache_probe_available = $false
    # --- REGION: Invoke-WebRequest
    function Invoke-WebRequest {
        param([string]$uri, [string]$method, [Alias('TimeoutSec')][int]$timeout_seconds)
        $script:cache_probe_count++
        if ($uri -cne 'http://yuruna-caching-proxy-service:5000/v2/' -or $method -cne 'Get' -or $timeout_seconds -ne 10) {
            throw 'Cache discovery must probe the conventional registry with a ten-second bound'
        }
        if (-not $script:cache_probe_available) { throw 'fixture cache unavailable' }
    }
    try {
        $null = [IO.Directory]::CreateDirectory($fixture)
        $host_environment = Join-Path $fixture 'host.env'
        foreach ($case in @(
            @{ name = 'proxy before host file'; proxy = 'http://proxy.test:3128'; host = 'YURUNA_CACHING_PROXY_SERVICE_IP=file.test'; probe = $true; expected = 'proxy.test'; calls = 0 },
            @{ name = 'HTTPS proxy'; proxy = 'https://secure.test:8443'; host = ''; probe = $false; expected = 'secure.test'; calls = 0 },
            @{ name = 'case-insensitive URI scheme'; proxy = 'HTTPS://secure.test:8443'; host = ''; probe = $false; expected = 'secure.test'; calls = 0 },
            @{ name = 'first host assignment'; proxy = ''; host = "YURUNA_CACHING_PROXY_SERVICE_IP=first.test`nYURUNA_CACHING_PROXY_SERVICE_IP=second.test"; probe = $true; expected = 'first.test'; calls = 0 },
            @{ name = 'first nonempty host assignment'; proxy = ''; host = "YURUNA_CACHING_PROXY_SERVICE_IP=`nYURUNA_CACHING_PROXY_SERVICE_IP=file.test"; probe = $false; expected = 'file.test'; calls = 0 },
            @{ name = 'host assignment with comment'; proxy = ''; host = 'YURUNA_CACHING_PROXY_SERVICE_IP=file.test # cache'; probe = $false; expected = 'file.test'; calls = 0 },
            @{ name = 'invalid proxy falls back'; proxy = 'direct'; host = 'YURUNA_CACHING_PROXY_SERVICE_IP=file.test'; probe = $false; expected = 'file.test'; calls = 0 },
            @{ name = 'empty proxy host falls back'; proxy = 'http://:3128'; host = 'YURUNA_CACHING_PROXY_SERVICE_IP=file.test'; probe = $false; expected = 'file.test'; calls = 0 },
            @{ name = 'empty assignment probes'; proxy = ''; host = 'YURUNA_CACHING_PROXY_SERVICE_IP='; probe = $true; expected = 'yuruna-caching-proxy-service'; calls = 1 },
            @{ name = 'unrelated assignment probes'; proxy = ''; host = 'OTHER_CACHE=file.test'; probe = $true; expected = 'yuruna-caching-proxy-service'; calls = 1 },
            @{ name = 'absent file probes'; proxy = ''; host = $null; probe = $true; expected = 'yuruna-caching-proxy-service'; calls = 1 },
            @{ name = 'direct lab has no cache'; proxy = ''; host = $null; probe = $false; expected = ''; calls = 1 }
        )) {
            [Environment]::SetEnvironmentVariable('http_proxy', $case.proxy)
            if ($null -eq $case.host) { [IO.File]::Delete($host_environment) }
            else { [IO.File]::WriteAllText($host_environment, $case.host, [Text.UTF8Encoding]::new($false)) }
            $script:cache_probe_available = $case.probe
            $script:cache_probe_count = 0
            $found = Get-ExampleCachingProxyHost -host_environment_path $host_environment
            if ($found -cne $case.expected -or $script:cache_probe_count -ne $case.calls) {
                throw "Cache discovery failed '$($case.name)': host=$found probes=$script:cache_probe_count"
            }
        }
    } finally {
        [Environment]::SetEnvironmentVariable('http_proxy', $(if ($null -eq $ambient_proxy) { [NullString]::Value } else { $ambient_proxy }))
        if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
    }
}

# --- REGION: Verify base image seeding
& $module {
    # The Dockerfile is the only source of the base-image identity.
    $dockerfiles = Join-Path ([IO.Path]::GetTempPath()) ('yuruna-dockerfile-base-' + [guid]::NewGuid().ToString('N'))
    $null = [IO.Directory]::CreateDirectory($dockerfiles)
    $script:sdk_dockerfile = Join-Path $dockerfiles 'sdk.Dockerfile'
    $script:both_dockerfile = Join-Path $dockerfiles 'both.Dockerfile'
    [IO.File]::WriteAllText($script:sdk_dockerfile, "ARG REGISTRY=mcr.microsoft.com/`nFROM `${REGISTRY}dotnet/sdk:10.0 AS build`n", [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText($script:both_dockerfile, "ARG REGISTRY=mcr.microsoft.com/`nfrom `${REGISTRY}dotnet/aspnet:10.0 AS base`nFROM --platform=linux/amd64 `${REGISTRY}dotnet/sdk:10.0 AS build`nFROM build AS publish`nFROM `${REGISTRY}dotnet/sdk:10.0 AS again`nFROM base AS final`n", [Text.UTF8Encoding]::new($false))
    $parsed = Get-ExampleDockerfileBaseImage -dockerfile_path $script:both_dockerfile
    if ($parsed.upstream -cne 'mcr.microsoft.com/' -or ($parsed.image -join '|') -cne 'dotnet/aspnet:10.0|dotnet/sdk:10.0') {
        throw "The Dockerfile's REGISTRY-prefixed FROM lines must name each base image once, with the REGISTRY default as upstream: $($parsed.image -join '|') from $($parsed.upstream)"
    }
    $no_slash = Join-Path $dockerfiles 'noslash.Dockerfile'
    [IO.File]::WriteAllText($no_slash, "ARG REGISTRY=registry.test`nFROM `${REGISTRY}base:1`n", [Text.UTF8Encoding]::new($false))
    if ((Get-ExampleDockerfileBaseImage -dockerfile_path $no_slash).upstream -cne 'registry.test/') {
        throw 'The upstream must end in the separator the image reference follows'
    }
    $no_default = Join-Path $dockerfiles 'nodefault.Dockerfile'
    [IO.File]::WriteAllText($no_default, "ARG REGISTRY`nFROM `${REGISTRY}dotnet/sdk:10.0`n", [Text.UTF8Encoding]::new($false))
    $refused = $false
    try { $null = Get-ExampleDockerfileBaseImage -dockerfile_path $no_default } catch { $refused = $_.Exception.Message -like '*gives REGISTRY no default upstream*' }
    if (-not $refused) { throw 'A Dockerfile that names base images through REGISTRY without a default upstream must be refused' }
    foreach ($example in @('example/website/components/frontend/website', 'example/text-to-sql/components/frontend/text-to-sql-ui')) {
        $declared = Get-ExampleDockerfileBaseImage -dockerfile_path (Join-Path $root "$example/Dockerfile")
        if ($declared.image.Count -lt 1 -or $declared.upstream -cne 'mcr.microsoft.com/') {
            throw "$example/Dockerfile must name its base images through REGISTRY with the MCR default"
        }
    }
    $script:calls = [Collections.Generic.List[string]]::new()
    $script:already_served = $false
    $script:local_image = 'mcr.microsoft.com/dotnet/sdk:10.0'
    $script:push_exit = 0
    $script:LASTEXITCODE = 0
    $script:cache_host = ''
    $script:cache_discovery_count = 0
    $script:pull_exit = 0
    $script:registry_answers = $false
    # --- REGION: Get-ExampleCachingProxyHost
    function Get-ExampleCachingProxyHost { $script:cache_discovery_count++; return $script:cache_host }
    # --- REGION: Invoke-WebRequest
    function Invoke-WebRequest {
        $uri = [string]$args[[Array]::IndexOf($args, '-Uri') + 1]
        if ($uri -like '*/v2/') {
            if (-not $script:registry_answers) { throw 'fixture registry down' }
            return
        }
        if (-not $script:already_served) { throw 'fixture cache miss' }
    }
    # --- REGION: docker
    function docker {
        $script:calls.Add(($args -join ' '))
        $script:LASTEXITCODE = 0
        if ($args[0] -eq 'image') { $script:local_image }
    }
    # --- REGION: Invoke-BoundedDocker
    function Invoke-BoundedDocker {
        param([int]$docker_command_timeout_seconds, [string[]]$docker_args)
        if ($docker_command_timeout_seconds -ne 300) { throw 'Seed command lost its deadline' }
        $script:calls.Add(($docker_args -join ' '))
        if ($docker_args[0] -eq 'push') { return $script:push_exit }
        if ($docker_args[0] -eq 'pull' -and $docker_args[1] -like 'cache.test:5000/*') { return $script:pull_exit }
        return 0
    }
    $script:already_served = $true
    if ((Publish-ExampleBaseImage -dockerfile_path $script:sdk_dockerfile) -ne 0 -or $script:calls.Count -ne 0 -or $script:cache_discovery_count -ne 0) {
        throw 'A served manifest must skip Docker work'
    }
    $script:already_served = $false
    if ((Publish-ExampleBaseImage -dockerfile_path $script:sdk_dockerfile) -ne 0 -or
        $script:cache_discovery_count -ne 0 -or
        -not ($script:calls | Where-Object { $_ -like 'tag mcr.microsoft.com/dotnet/sdk:10.0 *' }) -or
        -not ($script:calls | Where-Object { $_ -like 'push */dotnet/sdk:10.0' })) {
        throw 'A local base image must be tagged and pushed'
    }
    $script:push_exit = 17
    $script:registry_answers = $false
    $seed_warnings = @()
    if ((Publish-ExampleBaseImage -dockerfile_path $script:sdk_dockerfile -WarningAction SilentlyContinue -WarningVariable seed_warnings) -ne 1 -or
        "$seed_warnings" -notlike '*is the registry container up*') {
        throw 'Push failure with a silent registry must fail the seed step and ask about the registry container'
    }
    # A registry that answers while the push fails is a daemon refusal, the
    # shape Docker Engine 29.10 gives a loopback registry it no longer trusts.
    $script:registry_answers = $true
    $seed_warnings = @()
    if ((Publish-ExampleBaseImage -dockerfile_path $script:sdk_dockerfile -WarningAction SilentlyContinue -WarningVariable seed_warnings) -ne 1 -or
        "$seed_warnings" -notlike '*insecure-registries*' -or "$seed_warnings" -like '*is the registry container up*') {
        throw 'A push refused while the registry answers must name insecure-registries, not ask about the container'
    }
    $script:push_exit = 0
    # --- REGION: Verify local image selection
    # A tag that differs only in case may identify a different build.
    $case_dockerfile = Join-Path $dockerfiles 'case.Dockerfile'
    [IO.File]::WriteAllText($case_dockerfile, "ARG REGISTRY=registry.test/`nFROM `${REGISTRY}base:RC`n")
    foreach ($local in 'base:rc', 'cache.test/base:rc') {
        $script:local_image = $local
        $script:calls.Clear()
        if ((Publish-ExampleBaseImage -dockerfile_path $case_dockerfile) -ne 0 -or
            $script:calls -cnotcontains 'pull registry.test/base:RC') {
            throw "Seeding base:RC with $local on disk must pull the exact tag. Calls: $($script:calls -join ', ')"
        }
    }
    # --- REGION: Verify base image pulls
    $script:local_image = ''
    $script:calls.Clear()
    if ((Publish-ExampleBaseImage -dockerfile_path $script:sdk_dockerfile) -ne 0 -or
        -not ($script:calls | Where-Object { $_ -like 'pull */dotnet/sdk:10.0' })) {
        throw 'A missing local image must be pulled before being pushed'
    }
    $script:cache_host = 'cache.test'
    $script:calls.Clear()
    if ((Publish-ExampleBaseImage -dockerfile_path $script:sdk_dockerfile) -ne 0 -or
        ($script:calls | Where-Object { $_ -like 'pull *' }) -cne 'pull cache.test:5000/dotnet/sdk:10.0') {
        throw 'An assigned cache must be the first source and a successful cached pull must skip upstream'
    }
    $script:pull_exit = 17
    $script:calls.Clear()
    if ((Publish-ExampleBaseImage -dockerfile_path $script:sdk_dockerfile) -ne 0 -or
        (($script:calls | Where-Object { $_ -like 'pull *' }) -join '|') -cne 'pull cache.test:5000/dotnet/sdk:10.0|pull mcr.microsoft.com/dotnet/sdk:10.0') {
        throw 'A failed cache pull must preserve the existing bounded upstream fallback'
    }
    $script:pull_exit = 0
    foreach ($cache in 'cache.test', '') {
        $script:cache_host = $cache
        $script:cache_discovery_count = 0
        if ((Publish-ExampleBaseImage -dockerfile_path $script:both_dockerfile) -ne 0 -or $script:cache_discovery_count -ne 1) {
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
    [Environment]::SetEnvironmentVariable('ASPNETCORE_Kestrel__Certificates__Default__Password', [NullString]::Value)
    [Environment]::SetEnvironmentVariable('YURUNA_EXAMPLE_SELF_SIGNED_CERT', [NullString]::Value)

    # --- REGION: Verify certificate Secret helper
    & $module {
        param($fixture)
        # The fixtures set a variable in the module that hides the automatic exit code.
        # The function for the Secret must read the automatic code.
        Remove-Variable -Name LASTEXITCODE -Scope Script -ErrorAction SilentlyContinue
        $script:calls = [Collections.Generic.List[string]]::new()
        $script:stdin = $null
        $script:kubectl_exit = 0
        $script:kubectl_fail_on = ''
        $variable = 'ASPNETCORE_Kestrel__Certificates__Default__Password'
        $loader = 'System.Security.Cryptography.X509Certificates.X509CertificateLoader' -as [type]
        # --- REGION: kubectl
        function kubectl {
            $script:calls.Add(($args -join ' '))
            $captured = @($input)
            if ($captured.Count -gt 0) { $script:stdin = ($captured -join "`n") }
            $global:LASTEXITCODE = if (-not $script:kubectl_fail_on -or $script:kubectl_fail_on -eq $args[0]) { $script:kubectl_exit } else { 0 }
            if ($global:LASTEXITCODE -eq 0) { 'fixture ok' } else { "Error from server (Forbidden): fixture denial $($script:stdin)" }
        }
        # --- REGION: Open-Pfx
        function Open-Pfx {
            param([byte[]]$bytes, [string]$unlock)
            $flags = [Security.Cryptography.X509Certificates.X509KeyStorageFlags]::Exportable
            if ($loader) { return $loader::LoadPkcs12($bytes, $unlock, $flags) }
            return [Security.Cryptography.X509Certificates.X509Certificate2]::new($bytes, $unlock, $flags)
        }
        # --- REGION: Invoke-Scenario
        function Invoke-Scenario {
            <# .SYNOPSIS
                Run the Secret helper and collect its exit code, output, kubectl calls, and submitted Secret.
            #>
            param([hashtable]$arguments)
            $script:calls.Clear()
            $script:stdin = $null
            $all = @(Set-ExampleTlsSecret @arguments *>&1)
            $exit_codes = @($all | Where-Object { $_ -is [int] })
            $text = ($all | Where-Object { $_ -isnot [int] } | ForEach-Object { "$_" }) -join "`n"
            $secret = if ($script:stdin) { $script:stdin | ConvertFrom-Json } else { $null }
            return [pscustomobject]@{ exit = $exit_codes[-1]; text = $text; secret = $secret; calls = ($script:calls -join "`n") }
        }
        # --- REGION: Get-SecretPassword
        function Get-SecretPassword {
            param($secret)
            return [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($secret.data.password))
        }
        # --- REGION: Assert-SecretRedacted
        function Assert-SecretRedacted {
            param($result, [string[]]$forbidden, [string]$scenario)
            foreach ($value in $forbidden) {
                if ($result.text.Contains($value) -or $result.calls.Contains($value)) {
                    throw "$scenario leaked a password into output or a kubectl argument"
                }
            }
        }

        $preview = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; self_signed = $true; WhatIf = $true }
        if ($preview.exit -ne 0 -or $preview.calls -or $preview.secret) { throw 'A preview must leave the cluster Secret untouched' }

        # A throwaway certificate: the Secret holds a usable key under a generated password nothing else shows.
        $run = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; self_signed = $true }
        if ($run.exit -ne 0) { throw "Self-signed Secret failed: $($run.text)" }
        if ($run.calls -ne "delete secret fixture-pod-cert --namespace fixture-ns --ignore-not-found=true`ncreate --namespace fixture-ns -f -") {
            throw "Unexpected kubectl calls: $($run.calls)"
        }
        $secret = $run.secret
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
        $again = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; self_signed = $true }
        if ((Get-SecretPassword -Secret $again.secret) -eq $generated) { throw 'Passwords must differ between deployments' }

        # The developer's certificate: the same certificate, re-protected under a new password.
        $source_password = New-ExamplePassword
        $source = New-ExampleSelfSignedCertificate
        $source_path = Join-Path $fixture 'developer certificate.pfx'
        [IO.File]::WriteAllBytes($source_path, $source.Export([Security.Cryptography.X509Certificates.X509ContentType]::Pfx, $source_password))
        [Environment]::SetEnvironmentVariable($variable, $source_password)
        $run = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; certificate_path = $source_path }
        if ($run.exit -ne 0) { throw "Developer certificate Secret failed: $($run.text)" }
        $reprotected = Get-SecretPassword -Secret $run.secret
        if ($reprotected -eq $source_password) { throw 'The cluster Secret must not reuse the developer password' }
        $opened = Open-Pfx -Bytes ([Convert]::FromBase64String($run.secret.data.'aspnetapp.pfx')) -Unlock $reprotected
        if ($opened.Thumbprint -ne $source.Thumbprint -or -not $opened.HasPrivateKey) { throw 'The developer certificate was not carried into the Secret' }
        $opened.Dispose()
        $rejected = $false
        try { Open-Pfx -Bytes ([Convert]::FromBase64String($run.secret.data.'aspnetapp.pfx')) -Unlock $source_password | Out-Null } catch { $rejected = $true }
        if (-not $rejected) { throw 'The Secret PFX must not open with the developer password' }
        Assert-SecretRedacted -Result $run -Forbidden @($source_password, $reprotected, $run.secret.data.password, $run.secret.data.'aspnetapp.pfx') -Scenario 'Developer certificate Secret'

        # A file exported without a password needs no variable.
        $plain_path = Join-Path $fixture 'passwordless.pfx'
        [IO.File]::WriteAllBytes($plain_path, $source.Export([Security.Cryptography.X509Certificates.X509ContentType]::Pfx))
        [Environment]::SetEnvironmentVariable($variable, [NullString]::Value)
        $run = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; certificate_path = $plain_path }
        if ($run.exit -ne 0) { throw "A passwordless certificate must work: $($run.text)" }

        # A protected file whose password is not supplied stops before anything reaches the cluster.
        $run = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; certificate_path = $source_path }
        if ($run.exit -ne 1 -or $run.text -notlike "*$variable*" -or $run.calls) { throw "A missing password must stop the deployment: $($run.text)" }
        Assert-SecretRedacted -Result $run -Forbidden @($source_password) -Scenario 'Missing password'
        [Environment]::SetEnvironmentVariable($variable, 'not-the-password')
        $run = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; certificate_path = $source_path }
        if ($run.exit -ne 1 -or $run.calls) { throw 'A wrong password must stop the deployment' }
        Assert-SecretRedacted -Result $run -Forbidden @($source_password, 'not-the-password') -Scenario 'Wrong password'
        [Environment]::SetEnvironmentVariable($variable, [NullString]::Value)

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
            param([string]$openssl, [string]$directory, [string]$unlock)
            $key = Join-Path $directory 'aspnetapp.key'
            $crt = Join-Path $directory 'aspnetapp.crt'
            $pfx = Join-Path $directory 'aspnetapp.pfx'
            & $openssl req -x509 -newkey rsa:2048 -keyout $key -out $crt -days 2 -nodes -subj '/CN=localhost' 2>$null
            if ($LASTEXITCODE -ne 0) { throw 'openssl could not create the guest-style certificate' }
            [Environment]::SetEnvironmentVariable('YURUNA_TEST_PFX_PASSWORD', $unlock)
            try { & $openssl pkcs12 -export -out $pfx -inkey $key -in $crt -passout env:YURUNA_TEST_PFX_PASSWORD }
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
            param([string]$path, [string]$thumbprint, [string[]]$forbidden, [string]$scenario)
            Assert-ExampleDevelopmentCertificate -certificate_path $path
            $run = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; certificate_path = $path }
            if ($run.exit -ne 0) { throw "$scenario must open the certificate: $($run.text)" }
            $generated = Get-SecretPassword -Secret $run.secret
            $opened = Open-Pfx -Bytes ([Convert]::FromBase64String($run.secret.data.'aspnetapp.pfx')) -Unlock $generated
            if ($opened.Thumbprint -ne $thumbprint -or -not $opened.HasPrivateKey) { throw "$scenario did not carry the certificate into the Secret" }
            $opened.Dispose()
            Assert-SecretRedacted -Result $run -Forbidden (@($generated) + $forbidden) -Scenario $scenario
        }
        # --- REGION: Assert-PasswordRefused
        function Assert-PasswordRefused {
            <# .SYNOPSIS
                Verify that both phases reject the password before calling kubectl and identify its source.
            #>
            param([string]$path, [string[]]$forbidden, [string]$scenario, [string]$source)
            $sidecar = "$path.password"
            $failure = ''
            try { Assert-ExampleDevelopmentCertificate -certificate_path $path } catch { $failure = $_.Exception.Message }
            if (-not $failure.Contains($variable) -or -not $failure.Contains($sidecar) -or -not $failure.Contains($source)) { throw "$scenario must stop the component phase, name both password sources, and report '$source': $failure" }
            $run = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; certificate_path = $path }
            if ($run.exit -ne 1 -or $run.calls -or -not $run.text.Contains($variable) -or -not $run.text.Contains($sidecar) -or -not $run.text.Contains($source)) {
                throw "$scenario must stop before kubectl, name both password sources, and report '$source': $($run.text)"
            }
            Assert-SecretRedacted -Result $run -Forbidden $forbidden -Scenario $scenario
            foreach ($value in $forbidden) { if ($failure.Contains($value)) { throw "$scenario leaked a password into the failure message" } }
        }
        $guest_directory = Join-Path $fixture 'guest style'
        $null = [IO.Directory]::CreateDirectory($guest_directory)
        $guest_pfx = Join-Path $guest_directory 'aspnetapp.pfx'
        $guest_sidecar = "$guest_pfx.password"
        $guest_password = New-ExamplePassword
        $wrong_password = New-ExamplePassword
        $both_passwords = @($guest_password, $wrong_password)
        $pfx_content = [Security.Cryptography.X509Certificates.X509ContentType]::Pfx
        # [NullString]::Value removes the variable. With $null, the variable stays empty.
        $unset = [NullString]::Value
        $no_password = 'No password was supplied'
        [IO.File]::WriteAllBytes($guest_pfx, $source.Export($pfx_content, $guest_password))

        [IO.File]::WriteAllText($guest_sidecar, "$wrong_password`n")
        [Environment]::SetEnvironmentVariable($variable, $guest_password)
        Assert-PasswordAccepted -Path $guest_pfx -Thumbprint $source.Thumbprint -Forbidden $both_passwords -Scenario 'The variable beside a wrong password file'
        [IO.File]::WriteAllText($guest_sidecar, "$guest_password`n")
        [Environment]::SetEnvironmentVariable($variable, $wrong_password)
        Assert-PasswordRefused -Path $guest_pfx -Forbidden $both_passwords -Scenario 'A wrong variable beside a right password file' -Source "The password came from $variable."
        [Environment]::SetEnvironmentVariable($variable, $unset)

        foreach ($ending in @("`n", "`r`n", '', "`r`n`r`n")) {
            [IO.File]::WriteAllText($guest_sidecar, "$guest_password$ending")
            $label = $ending.Replace("`r", '\r').Replace("`n", '\n')
            Assert-PasswordAccepted -Path $guest_pfx -Thumbprint $source.Thumbprint -Forbidden $both_passwords -Scenario "A password file followed by '$label'"
        }
        [IO.File]::WriteAllText($guest_sidecar, "$guest_password`n")
        [Environment]::SetEnvironmentVariable($variable, '')
        Assert-PasswordAccepted -Path $guest_pfx -Thumbprint $source.Thumbprint -Forbidden $both_passwords -Scenario 'An empty variable beside a password file'
        [Environment]::SetEnvironmentVariable($variable, $unset)
        # Only trailing line breaks are removed: spaces belong to the password.
        $spaced_password = "  $(New-ExamplePassword)  "
        $spaced_pfx = Join-Path $guest_directory 'spaced.pfx'
        [IO.File]::WriteAllBytes($spaced_pfx, $source.Export($pfx_content, $spaced_password))
        [IO.File]::WriteAllText("$spaced_pfx.password", "$spaced_password`r`n")
        Assert-PasswordAccepted -Path $spaced_pfx -Thumbprint $source.Thumbprint -Forbidden @($spaced_password) -Scenario 'A password with surrounding spaces'

        foreach ($content in @('', "`r`n")) {
            [IO.File]::WriteAllText($guest_sidecar, $content)
            Assert-PasswordRefused -Path $guest_pfx -Forbidden $both_passwords -Scenario 'A protected PFX beside an empty password file' -Source $no_password
        }
        $plain_guest_pfx = Join-Path $guest_directory 'plain.pfx'
        [IO.File]::WriteAllBytes($plain_guest_pfx, $source.Export($pfx_content))
        [IO.File]::WriteAllText("$plain_guest_pfx.password", "`n")
        Assert-PasswordAccepted -Path $plain_guest_pfx -Thumbprint $source.Thumbprint -Forbidden $both_passwords -Scenario 'A passwordless PFX beside an empty password file'

        Remove-Item -LiteralPath $guest_sidecar -Force
        Assert-PasswordRefused -Path $guest_pfx -Forbidden $both_passwords -Scenario 'A protected PFX with neither the variable nor a password file' -Source $no_password
        $fixed_pfx = Join-Path $guest_directory 'fixed.pfx'
        [IO.File]::WriteAllBytes($fixed_pfx, $source.Export($pfx_content, 'password'))
        Assert-PasswordRefused -Path $fixed_pfx -Forbidden $both_passwords -Scenario 'A PFX exported under a fixed password, with no password file' -Source $no_password

        # A PFX made the way the Ubuntu guest makes it: openssl, a random password, and the password file.
        $openssl = Find-Openssl
        $openssl_directory = Join-Path $fixture 'openssl guest'
        $null = [IO.Directory]::CreateDirectory($openssl_directory)
        $openssl_password = New-ExamplePassword
        if ($openssl) {
            $openssl_pfx = Export-GuestStylePfx -Openssl $openssl -Directory $openssl_directory -Unlock $openssl_password
        } else {
            Write-Warning 'openssl is not installed; the guest-style PFX was created with .NET instead.'
            $openssl_pfx = Join-Path $openssl_directory 'aspnetapp.pfx'
            [IO.File]::WriteAllBytes($openssl_pfx, $source.Export($pfx_content, $openssl_password))
        }
        [IO.File]::WriteAllText("$openssl_pfx.password", "$openssl_password`n")
        $openssl_certificate = Open-Pfx -Bytes ([IO.File]::ReadAllBytes($openssl_pfx)) -Unlock $openssl_password
        $openssl_thumbprint = $openssl_certificate.Thumbprint
        $openssl_certificate.Dispose()
        Assert-PasswordAccepted -Path $openssl_pfx -Thumbprint $openssl_thumbprint -Forbidden @($openssl_password) -Scenario 'A guest-style PFX with its password file'
        $rejected = $false
        try { Open-Pfx -Bytes ([IO.File]::ReadAllBytes($openssl_pfx)) -Unlock 'password' | Out-Null } catch { $rejected = $true }
        if (-not $rejected) { throw 'A guest-style PFX must not open with a fixed password' }
        Remove-Item -LiteralPath "$openssl_pfx.password" -Force
        Assert-PasswordRefused -Path $openssl_pfx -Forbidden @($openssl_password) -Scenario 'A guest-style PFX without its password file' -Source $no_password

        # A certificate without its private key cannot serve HTTPS: dotnet dev-certs writes exactly that
        # (a bare public certificate, not even a PFX) unless a password is given.
        $public_certificate = if ($loader) { $loader::LoadCertificate($source.RawData) } else { [Security.Cryptography.X509Certificates.X509Certificate2]::new($source.RawData) }
        $public_only_path = Join-Path $fixture 'public only.pfx'
        [IO.File]::WriteAllBytes($public_only_path, $public_certificate.Export([Security.Cryptography.X509Certificates.X509ContentType]::Pfx, $source_password))
        $bare_path = Join-Path $fixture 'bare public certificate.pfx'
        [IO.File]::WriteAllBytes($bare_path, $source.RawData)
        [Environment]::SetEnvironmentVariable($variable, $source_password)
        $run = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; certificate_path = $public_only_path }
        if ($run.exit -ne 1 -or $run.text -notlike '*no private key*' -or $run.calls) { throw "A PFX without a private key must stop the deployment: $($run.text)" }
        $run = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; certificate_path = $bare_path }
        if ($run.exit -ne 1 -or $run.text -notlike '*dev-certs https exports it only with -p*' -or $run.calls) { throw "A bare public certificate must stop with guidance: $($run.text)" }
        $public_certificate.Dispose()
        [Environment]::SetEnvironmentVariable($variable, [NullString]::Value)

        # A missing file names the command that creates it.
        $run = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; certificate_path = (Join-Path $fixture 'missing.pfx') }
        if ($run.exit -ne 1 -or $run.text -notlike '*dotnet dev-certs https*' -or $run.calls) { throw "A missing certificate must stop with guidance: $($run.text)" }

        # Automation without a developer certificate opts into the throwaway one by environment.
        [Environment]::SetEnvironmentVariable('YURUNA_EXAMPLE_SELF_SIGNED_CERT', '1')
        $run = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; certificate_path = (Join-Path $fixture 'missing.pfx') }
        if ($run.exit -ne 0 -or $run.text -notlike '*self-signed*') { throw "YURUNA_EXAMPLE_SELF_SIGNED_CERT=1 must issue a throwaway certificate: $($run.text)" }
        Assert-ExampleDevelopmentCertificate -certificate_path (Join-Path $fixture 'missing.pfx')
        [Environment]::SetEnvironmentVariable('YURUNA_EXAMPLE_SELF_SIGNED_CERT', [NullString]::Value)

        # The early check fails loudly, and passes for a usable file.
        $failed = $false
        try { Assert-ExampleDevelopmentCertificate -certificate_path (Join-Path $fixture 'missing.pfx') }
        catch { $failed = $_.Exception.Message -like '*Development certificate not found*' }
        if (-not $failed) { throw 'A missing certificate must stop the component phase' }
        $failed = $false
        try { Assert-ExampleDevelopmentCertificate -certificate_path $source_path }
        catch { $failed = $_.Exception.Message -like "*$variable*" }
        if (-not $failed) { throw 'A protected certificate without its password must stop the component phase' }
        [Environment]::SetEnvironmentVariable($variable, $source_password)
        Assert-ExampleDevelopmentCertificate -certificate_path $source_path
        [Environment]::SetEnvironmentVariable($variable, [NullString]::Value)

        # A cluster refusal is reported through the exit code, without echoing anything secret.
        $script:kubectl_exit = 1
        $run = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; self_signed = $true }
        if ($run.exit -ne 1 -or $run.text -notlike '*fixture denial*') { throw "A kubectl failure must fail the step: $($run.text)" }
        $script:kubectl_fail_on = 'create'
        $run = Invoke-Scenario @{ namespace = 'fixture-ns'; secret_name = 'fixture-pod-cert'; self_signed = $true }
        if ($run.exit -ne 1 -or $run.text -notlike '*fixture denial*' -or $run.text -notlike '*<redacted>*') { throw 'A create refusal must retain its cause while redacting the submitted Secret' }
        Assert-SecretRedacted -Result $run -Forbidden @((Get-SecretPassword -Secret $run.secret), $run.secret.data.password, $run.secret.data.'aspnetapp.pfx') -Scenario 'A create refusal echoing the Secret'
        $script:kubectl_exit = 0
        $script:kubectl_fail_on = ''

        # Names are checked before they reach kubectl.
        $rejected = $false
        try { Set-ExampleTlsSecret -Namespace 'Bad_Namespace' -secret_name 'fixture-pod-cert' -self_signed | Out-Null } catch { $rejected = $true }
        if (-not $rejected) { throw 'An invalid namespace must be rejected' }
        $source.Dispose()
    } $fixture

    # --- REGION: Prepare kubectl stand-in
    $stub_directory = Join-Path $fixture 'stub'
    $null = [IO.Directory]::CreateDirectory($stub_directory)
    $stub_log = Join-Path $fixture 'kubectl.log'
    $stub_stdin = Join-Path $fixture 'kubectl.stdin'
    if ($IsWindows) {
        [IO.File]::WriteAllText((Join-Path $stub_directory 'kubectl.cmd'),
            "@echo off`r`necho %*>>`"%KUBECTL_LOG%`"`r`nif `"%1`"==`"create`" more > `"%KUBECTL_STDIN%`"`r`nexit /b %KUBECTL_EXIT%`r`n")
    } else {
        $stub = Join-Path $stub_directory 'kubectl'
        [IO.File]::WriteAllText($stub, "#!/bin/sh`necho `"`$*`" >> `"`$KUBECTL_LOG`"`n[ `"`$1`" = create ] && cat > `"`$KUBECTL_STDIN`"`nexit `"`${KUBECTL_EXIT:-0}`"`n")
        & chmod +x $stub
    }
    [Environment]::SetEnvironmentVariable('PATH', $stub_directory + [IO.Path]::PathSeparator + $ambient['PATH'])
    [Environment]::SetEnvironmentVariable('KUBECTL_LOG', $stub_log)
    [Environment]::SetEnvironmentVariable('KUBECTL_STDIN', $stub_stdin)
    [Environment]::SetEnvironmentVariable('YURUNA_EXAMPLE_SELF_SIGNED_CERT', '1')
    # --- REGION: Verify certificate Secret script
    $wrapper_text = foreach ($component in 'example/website/components/frontend/website', 'example/text-to-sql/components/frontend/text-to-sql-ui') {
        [IO.File]::ReadAllText((Join-Path $root "$component/Set-TlsCertificateSecret.ps1")) -replace '(?m)^\.GUID .*$', '.GUID ID'
    }
    if ($wrapper_text[0] -cne $wrapper_text[1]) { throw 'The certificate Secret wrappers must stay identical across the examples' }
    foreach ($component in 'example/website/components/frontend/website', 'example/text-to-sql/components/frontend/text-to-sql-ui') {
        $wrapper = Join-Path $root "$component/Set-TlsCertificateSecret.ps1"
        [Environment]::SetEnvironmentVariable('KUBECTL_EXIT', '0')
        & pwsh -NoProfile -File $wrapper -Namespace fixture-ns -secret_name fixture-pod-cert 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "$component wrapper failed with a working kubectl" }
        $bytes = [IO.File]::ReadAllBytes($stub_stdin)
        if ($bytes[0] -ne [byte][char]'{') { throw "$component wrapper sent a byte-order mark or text before the Secret" }
        $sent = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
        $sent_password = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($sent.data.password))
        if ($sent.kind -ne 'Secret' -or $sent_password -notmatch '^[0-9a-f]{64}$') { throw "$component wrapper sent an unexpected Secret" }
        if ((Get-Content -LiteralPath $stub_log -Raw).Contains($sent_password)) { throw "$component wrapper put the password on a command line" }
        [IO.File]::Delete($stub_log)
        [Environment]::SetEnvironmentVariable('KUBECTL_EXIT', '1')
        & pwsh -NoProfile -File $wrapper -Namespace fixture-ns -secret_name fixture-pod-cert 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) { throw "$component wrapper must report a kubectl failure as a non-zero exit code" }
        [IO.File]::Delete($stub_log)
    }
    [Environment]::SetEnvironmentVariable('PATH', $ambient['PATH'])
    [Environment]::SetEnvironmentVariable('YURUNA_EXAMPLE_SELF_SIGNED_CERT', [NullString]::Value)

    # --- REGION: Verify development launchers
    # See https://yuruna.link/42e220c4-0010
    $password_name = 'ASPNETCORE_Kestrel__Certificates__Default__Password'
    $dev_home = Join-Path $fixture 'developer profile'
    $dev_https = Join-Path $dev_home '.aspnet/https'
    $null = [IO.Directory]::CreateDirectory($dev_https)
    $dev_stub = Join-Path $fixture 'docker stub'
    $null = [IO.Directory]::CreateDirectory($dev_stub)
    $dev_env_log = Join-Path $fixture 'docker.env'
    $dev_call_log = Join-Path $fixture 'docker.calls'
    if ($IsWindows) {
        [IO.File]::WriteAllText((Join-Path $dev_stub 'docker.cmd'),
            "@echo off`r`necho %1>>`"%DOCKER_CALL_LOG%`"`r`nset $password_name>`"%DOCKER_ENV_LOG%`" 2>nul`r`nexit /b 0`r`n")
    } else {
        $docker_stub = Join-Path $dev_stub 'docker'
        $docker_text = @'
#!/bin/sh
echo "$1" >> "$DOCKER_CALL_LOG"
: > "$DOCKER_ENV_LOG"
if [ -n "${__NAME__+x}" ]; then printf '__NAME__=%s\n' "$__NAME__" > "$DOCKER_ENV_LOG"; fi
exit 0
'@
        [IO.File]::WriteAllText($docker_stub, $docker_text.Replace("`r`n", "`n").Replace('__NAME__', $password_name))
        & chmod +x $docker_stub
    }
    # --- REGION: Invoke-DeveloperScript
    function Invoke-DeveloperScript {
        param([string]$path, $variable_value)
        foreach ($log in $dev_env_log, $dev_call_log) { if (Test-Path -LiteralPath $log) { Remove-Item -LiteralPath $log -Force } }
        # [NullString]::Value removes the variable. With $null, the variable stays empty.
        $applied = if ($null -eq $variable_value) { [NullString]::Value } else { [string]$variable_value }
        [Environment]::SetEnvironmentVariable($password_name, $applied)
        if ($path.EndsWith('.cmd')) {
            $output = & cmd.exe /c $path 2>&1 | Out-String
        } else {
            $output = & ([Environment]::ProcessPath) -NoProfile -Command "& '$path'; 'variable-after-run: ' + (`$null -eq [Environment]::GetEnvironmentVariable('$password_name'))" 2>&1 | Out-String
        }
        $exit = $LASTEXITCODE
        [Environment]::SetEnvironmentVariable($password_name, [NullString]::Value)
        $calls = if (Test-Path -LiteralPath $dev_call_log) { @(Get-Content -LiteralPath $dev_call_log) } else { @() }
        $logged = if (Test-Path -LiteralPath $dev_env_log) { [IO.File]::ReadAllText($dev_env_log) -replace '[\r\n]+\z', '' } else { '' }
        $value = if ($logged.StartsWith("$password_name=")) { $logged.Substring($password_name.Length + 1) } else { $null }
        return [pscustomobject]@{ exit = $exit; output = $output; calls = ($calls -join ','); value = $value }
    }
    $dev_certificate = & $module { New-ExampleSelfSignedCertificate }
    $dev_password = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
    $other_password = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
    $dev_pfx = Join-Path $dev_https 'aspnetapp.pfx'
    $dev_sidecar = "$dev_pfx.password"
    $dev_pfx_type = [Security.Cryptography.X509Certificates.X509ContentType]::Pfx
    $home_name = if ($IsWindows) { 'USERPROFILE' } else { 'HOME' }
    $website_component = Join-Path $root 'example/website/components/frontend/website'
    $dev_ps1 = Join-Path $website_component 'Start-WebsiteFrontendContainer.ps1'
    $dev_cmd = Join-Path $website_component 'docker-run-dev.cmd'
    [Environment]::SetEnvironmentVariable($home_name, $dev_home)
    [Environment]::SetEnvironmentVariable('PATH', $dev_stub + [IO.Path]::PathSeparator + $ambient['PATH'])
    [Environment]::SetEnvironmentVariable('DOCKER_ENV_LOG', $dev_env_log)
    [Environment]::SetEnvironmentVariable('DOCKER_CALL_LOG', $dev_call_log)
    try {
        [IO.File]::WriteAllBytes($dev_pfx, $dev_certificate.Export($dev_pfx_type, $dev_password))
        [IO.File]::WriteAllText($dev_sidecar, "$dev_password`n")
        $run = Invoke-DeveloperScript -Path $dev_ps1 -variable_value $null
        if ($run.exit -ne 0 -or $run.calls -ne 'build,run' -or $run.value -cne $dev_password) { throw "Start-WebsiteFrontendContainer.ps1 must pass the password file's value to Docker by name (exit $($run.exit), calls '$($run.calls)'): $($run.output)" }
        if ($run.output.Contains($dev_password)) { throw 'Start-WebsiteFrontendContainer.ps1 echoed the password' }
        if ($run.output -notmatch 'variable-after-run: True') { throw 'Start-WebsiteFrontendContainer.ps1 left the password in the environment of the shell that ran it' }
        $run = Invoke-DeveloperScript -Path $dev_ps1 -variable_value ''
        if ($run.exit -ne 0 -or $run.value -cne $dev_password) { throw "Start-WebsiteFrontendContainer.ps1 must treat an empty variable as unset (exit $($run.exit), calls '$($run.calls)'): $($run.output)" }

        [IO.File]::WriteAllText($dev_sidecar, "$other_password`n")
        $run = Invoke-DeveloperScript -Path $dev_ps1 -variable_value $dev_password
        if ($run.exit -ne 0 -or $run.value -cne $dev_password) { throw "Start-WebsiteFrontendContainer.ps1 must prefer the variable to the password file (exit $($run.exit), calls '$($run.calls)'): $($run.output)" }

        foreach ($content in @($null, '', "`r`n")) {
            if ($null -eq $content) { Remove-Item -LiteralPath $dev_sidecar -Force -ErrorAction SilentlyContinue } else { [IO.File]::WriteAllText($dev_sidecar, $content) }
            $run = Invoke-DeveloperScript -Path $dev_ps1 -variable_value $null
            if ($run.exit -eq 0 -or $run.calls -or $run.output -notlike "*$password_name*") { throw "Start-WebsiteFrontendContainer.ps1 must stop before building when no password opens the PFX (exit $($run.exit), calls '$($run.calls)'): $($run.output)" }
        }

        [IO.File]::WriteAllBytes($dev_pfx, $dev_certificate.Export($dev_pfx_type))
        $run = Invoke-DeveloperScript -Path $dev_ps1 -variable_value $null
        if ($run.exit -ne 0 -or $run.calls -ne 'build,run' -or $null -ne $run.value) { throw "Start-WebsiteFrontendContainer.ps1 must not invent a password for a passwordless PFX (exit $($run.exit), calls '$($run.calls)'): $($run.output)" }

        # This PATH contains no Docker command.
        [Environment]::SetEnvironmentVariable('PATH', $dev_home)
        $run = Invoke-DeveloperScript -Path $dev_ps1 -variable_value $null
        [Environment]::SetEnvironmentVariable('PATH', $dev_stub + [IO.Path]::PathSeparator + $ambient['PATH'])
        if ($run.exit -eq 0 -or $run.calls) { throw "Start-WebsiteFrontendContainer.ps1 must report a failure code without Docker (exit $($run.exit), calls '$($run.calls)'): $($run.output)" }

        if ($IsWindows) {
            foreach ($case in @(
                @{ file = "$dev_password`n"; variable = $null; expect = $dev_password },
                @{ file = "$dev_password`r`n"; variable = $null; expect = $dev_password },
                @{ file = "$other_password`n"; variable = $dev_password; expect = $dev_password },
                @{ file = $null; variable = $null; expect = $null },
                @{ file = "`r`n"; variable = $null; expect = $null }
            )) {
                if ($null -eq $case.file) { Remove-Item -LiteralPath $dev_sidecar -Force -ErrorAction SilentlyContinue } else { [IO.File]::WriteAllText($dev_sidecar, $case.file) }
                $run = Invoke-DeveloperScript -Path $dev_cmd -variable_value $case.variable
                if ($run.exit -ne 0 -or $run.calls -ne 'build,run' -or $run.value -cne $case.expect) { throw "docker-run-dev.cmd passed the wrong password to Docker (exit $($run.exit), calls '$($run.calls)'): $($run.output)" }
                foreach ($secret in @($dev_password, $other_password)) { if ($run.output.Contains($secret)) { throw 'docker-run-dev.cmd echoed a password' } }
            }
        } else {
            Write-Warning 'docker-run-dev.cmd is a Windows batch file; its password-file handling was not run on this platform.'
        }
    } finally {
        $dev_certificate.Dispose()
        [Environment]::SetEnvironmentVariable($home_name, $(if ($null -eq $ambient[$home_name]) { [NullString]::Value } else { $ambient[$home_name] }))
        [Environment]::SetEnvironmentVariable('PATH', $ambient['PATH'])
        [Environment]::SetEnvironmentVariable($password_name, [NullString]::Value)
    }

    # --- REGION: Verify standalone build context
    $context = Join-Path $fixture 'exported context'
    $null = [IO.Directory]::CreateDirectory($context)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Example.Build.psm1') -Destination $context
    $exported = Import-Module (Join-Path $context 'Example.Build.psm1') -Force -PassThru
    $exported_functions = ($exported.ExportedFunctions.Keys | Sort-Object) -join ','
    if ($exported_functions -ne 'Assert-ExampleDevelopmentCertificate,Publish-ExampleBaseImage,Set-ExampleTlsSecret') {
        throw "The bundled module exports $exported_functions"
    }
    $failed = $false
    try { Assert-ExampleDevelopmentCertificate -certificate_path (Join-Path $fixture 'missing.pfx') }
    catch { $failed = $_.Exception.Message -like '*Development certificate not found*' }
    if (-not $failed) { throw 'A copied context must still stop on a missing certificate' }
    Remove-Module $exported

    # --- REGION: Verify build context excludes secrets
    # This script spells out the patterns it looks for, so it is the one file left out of the scan.
    $ignored_folder = '[\\/](bin|obj|node_modules|\.yuruna|\.git)[\\/]'
    $scanned = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force |
        Where-Object { $_.FullName -notmatch $ignored_folder -and $_.Name -ne 'Invoke-ExampleBuildTest.ps1' } |
        Where-Object { $_.Extension -in '.yml', '.yaml', '.cmd', '.ps1', '.psm1', '.md', '.sh', '.json', '.cs' -or $_.Name -in 'Dockerfile', '.dockerignore' })
    if ($scanned.Count -lt 50) { throw "The scan found only $($scanned.Count) files; the repository layout changed" }
    $literal_assignment = '(?i)Certificates__Default__Password["'']?\s*=\s*["''][^"''$%(\r\n{<]+["'']'
    $literal_yaml = '(?is)name:\s*["'']?ASPNETCORE_Kestrel__Certificates__Default__Password["'']?\s*\r?\n\s*value:'
    foreach ($file in $scanned) {
        $text = [IO.File]::ReadAllText($file.FullName)
        $relative = [IO.Path]::GetRelativePath($root, $file.FullName)
        if ($text -match $literal_assignment -or $text -match $literal_yaml) { throw "$relative carries a literal certificate password" }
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
        @{ config = 'example/website/config/localhost/workloads.yml'; chart = 'frontend/website'; variable = 'website_pod_cert_secret'; component = 'website' },
        @{ config = 'example/website/config/azure/workloads.yml'; chart = 'frontend/website'; variable = 'website_pod_cert_secret'; component = 'website' },
        @{ config = 'example/website/config/aws/workloads.yml'; chart = 'frontend/website'; variable = 'website_pod_cert_secret'; component = 'website' },
        @{ config = 'example/text-to-sql/config/localhost/workloads.yml'; chart = 'frontend/text-to-sql-ui'; variable = 'app_pod_cert_secret'; component = 'text-to-sql-ui' }
    )
    $yaml = Get-Module -ListAvailable powershell-yaml | Select-Object -First 1
    if ($yaml) {
        Import-Module powershell-yaml
        foreach ($deployment in $deployments) {
            $example = ($deployment.config -split '/')[1]
            $workloads = ConvertFrom-Yaml (Get-Content -LiteralPath (Join-Path $root $deployment.config) -Raw)
            if (-not $workloads.global_variables.Contains($deployment.variable)) { throw "$($deployment.config) does not name the pod certificate Secret in $($deployment.variable)" }
            $steps = @($workloads.workloads[0].deployments)
            $chart_index = [array]::FindIndex($steps, [Predicate[object]] { param($step) $step.chart -eq $deployment.chart })
            $secret_index = [array]::FindIndex($steps, [Predicate[object]] { param($step) $step.shell -like '*Set-TlsCertificateSecret.ps1*' })
            $namespace_index = [array]::FindIndex($steps, [Predicate[object]] { param($step) $step.kubectl -like 'create namespace*' })
            if ($chart_index -lt 0) { throw "$($deployment.config) no longer installs $($deployment.chart)" }
            if ($namespace_index -lt 0 -or $secret_index -le $namespace_index -or $secret_index -ge $chart_index) {
                throw "$($deployment.config) must create the certificate Secret after the namespace and before installing the chart"
            }
            if ($steps[$secret_index].shell -notlike "*components/frontend/$($deployment.component)/Set-TlsCertificateSecret.ps1*" -or
                $steps[$secret_index].shell -notlike "*-secret_name `${env:$($deployment.variable)}*" -or
                $steps[$secret_index].shell -notlike '*-Namespace ${env:namespace}*') {
                throw "$($deployment.config) runs the certificate Secret step with unexpected arguments"
            }
            if (-not (Test-Path -LiteralPath (Join-Path $root "example/$example/components/frontend/$($deployment.component)/Set-TlsCertificateSecret.ps1"))) {
                throw "$($deployment.config) names a certificate Secret script that does not exist"
            }
        }
    } else {
        Write-Warning 'powershell-yaml is not installed; the workloads.yml ordering check was skipped.'
    }

    # --- REGION: Verify rendered charts
    if ($yaml -and (Get-Command helm -ErrorAction SilentlyContinue)) {
        $charts = @(
            @{ path = 'example/website/workloads/frontend/website'; name = 'website'; variable = 'website_pod_cert_secret'; secret = 'website-pod-cert'
               values = "namespace: fixture-ns`nregistry_name: components_registry`ncomponents_registry.registry_location: localhost:5000`ncontainer_prefix: website`ningress_class: nginx`nwebsite_host: localhost`nwebsite_tls_secret: website-tls-secret`n" },
            @{ path = 'example/text-to-sql/workloads/frontend/text-to-sql-ui'; name = 'text-to-sql-ui'; variable = 'app_pod_cert_secret'; secret = 'text-to-sql-ui-pod-cert'
               values = "namespace: fixture-ns`nregistry_name: components_registry`ncomponents_registry.registry_location: localhost:5000`ncontainer_prefix: text-to-sql`ningress_class: nginx`napp_host: localhost`napp_tls_secret: text-to-sql-ui-tls-secret`napplication_database_secret: text-to-sql-db`n" }
        )
        foreach ($chart in $charts) {
            $chart_path = Join-Path $root $chart.path
            $values_file = Join-Path $fixture "$($chart.name).values.yaml"
            [IO.File]::WriteAllText($values_file, "$($chart.values)$($chart.variable): $($chart.secret)`n")
            $rendered = (& helm template fixture-release $chart_path --values $values_file 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0) { throw "helm template failed for $($chart.name): $rendered" }
            if ($rendered -match 'value:\s*"password"') { throw "$($chart.name) renders a literal password" }
            if ($rendered -notmatch 'defaultMode:\s*0440') { throw "$($chart.name) must keep the private key readable by its owner and group only" }
            $documents = @(ConvertFrom-Yaml -Yaml $rendered -AllDocuments)
            $pod = ($documents | Where-Object { $_.kind -eq 'Deployment' }).spec.template.spec
            if ($pod.securityContext.fsGroup -ne 1654) { throw "$($chart.name) must give the .NET image's non-root group access to the key" }
            $container = $pod.containers[0]
            $password_variable = $container.env | Where-Object name -EQ 'ASPNETCORE_Kestrel__Certificates__Default__Password'
            if ($password_variable.valueFrom.secretKeyRef.name -ne $chart.secret -or $password_variable.valueFrom.secretKeyRef.key -ne 'password' -or
                $password_variable.Keys -contains 'value') {
                throw "$($chart.name) must read the certificate password through secretKeyRef"
            }
            $path_variable = $container.env | Where-Object name -EQ 'ASPNETCORE_Kestrel__Certificates__Default__Path'
            $mount = $container.volumeMounts | Where-Object mountPath -EQ '/https'
            $volume = $pod.volumes | Where-Object { $_.name -eq $mount.name }
            if ($path_variable.value -ne '/https/aspnetapp.pfx' -or -not $mount.readOnly -or $volume.secret.secretName -ne $chart.secret -or
                @($volume.secret.items).Count -ne 1 -or $volume.secret.items[0].key -ne 'aspnetapp.pfx' -or $volume.secret.items[0].path -ne 'aspnetapp.pfx') {
                throw "$($chart.name) must mount only the certificate from the Secret at /https"
            }
            # The template refuses to render without the Secret name, so a missing value cannot deploy a pod that never starts.
            [IO.File]::WriteAllText($values_file, $chart.values)
            $refused = (& helm template fixture-release $chart_path --values $values_file 2>&1) -join "`n"
            if ($LASTEXITCODE -eq 0 -or $refused -notlike "*$($chart.variable)*") { throw "$($chart.name) must require $($chart.variable)" }
            & helm lint $chart_path --values $values_file --set "$($chart.variable)=$($chart.secret)" 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "helm lint failed for $($chart.name)" }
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
    $temp_root = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    if ($resolved.StartsWith($temp_root, [StringComparison]::OrdinalIgnoreCase) -and
        [IO.Path]::GetFileName($resolved) -like 'yuruna-example-build-*' -and (Test-Path -LiteralPath $resolved)) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
foreach ($name in $ambient.Keys) {
    if ([Environment]::GetEnvironmentVariable($name) -cne $ambient[$name]) { throw "The test did not restore the original environment value of $name" }
}
Write-Output 'Example build module: chart metadata, cache discovery, seed, certificate Secret, pod certificate wiring, and independent-context checks passed.'
