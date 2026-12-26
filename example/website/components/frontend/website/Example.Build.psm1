<#PSScriptInfo
.VERSION 2026.12.26
.GUID 42aa6d6d-83ef-4b17-b241-3a1d6bc163d8
.AUTHOR Alisson Sol et al.
.COPYRIGHT (c) 2019-2026 by Alisson Sol et al.
.LICENSEURI https://yuruna.link/license
.PROJECTURI https://yuruna.com
#>
#requires -version 7

# Each example includes this module in the same directory as its Dockerfile.
# A copy of the build context can prepare the same base images and certificate Secret.

# --- REGION: Invoke-BoundedDocker
function Invoke-BoundedDocker {
    <# .SYNOPSIS
        Run Docker with literal arguments, concurrent output capture, and a process-tree deadline.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][ValidateRange(1, [int]::MaxValue)][int]$docker_command_timeout_seconds,
        [Parameter(Mandatory)][AllowEmptyString()][string[]]$docker_args
    )
    # A child process can increase the time for the scan of the process tree and the release of pipes.
    # The caller must stop at the time limit. A child can keep a handle open.
    if (-not ('Yuruna.ExampleDockerCleanup' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
namespace Yuruna {
    public static class ExampleDockerCleanup {
        public static Task Kill(Process process) {
            return Task.Run(() => { try { process.Kill(true); } catch { } });
        }
        public static Task Dispose(Process process, CancellationTokenSource cancellation, Task kill) {
            return Task.Run(async () => {
                try { cancellation.Cancel(); } catch { }
                if (kill != null) { try { await kill.ConfigureAwait(false); } catch { } }
                try { process.Dispose(); } catch { }
                try { cancellation.Dispose(); } catch { }
            });
        }
    }
}
'@
    }
    $command = Get-Command -Name docker -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $command) { Write-Warning 'docker CLI not found.'; return 1 }
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $command.Source
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    foreach ($argument in $docker_args) { $start.ArgumentList.Add($argument) }
    $process = $null
    try {
        $process = [Diagnostics.Process]::Start($start)
        $process.StandardInput.Close()
    } catch {
        if ($process) { $process.Dispose() }
        Write-Warning "Cannot start docker: $($_.Exception.Message)"
        return 1
    }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $cap_ms = [long]$docker_command_timeout_seconds * 1000
    $reserve_ms = [Math]::Min(1000L, [Math]::Max(500L, [long][Math]::Floor($cap_ms / 10)))
    $execution_ms = $cap_ms - $reserve_ms
    $cancellation = [Threading.CancellationTokenSource]::new()
    $buffers = @([char[]]::new(8192), [char[]]::new(8192))
    $streams = @($process.StandardOutput, $process.StandardError)
    $captured = @([Text.StringBuilder]::new(), [Text.StringBuilder]::new())
    $pending = @($streams[0].ReadAsync([Memory[char]]::new($buffers[0]), $cancellation.Token).AsTask(),
        $streams[1].ReadAsync([Memory[char]]::new($buffers[1]), $cancellation.Token).AsTask())
    $eof = @($false, $false)
    $exited = $false
    $kill = $null
    $read_failed = $false
    $exit_code = 124
    $drain_limit_ms = $cap_ms
    try {
        while (-not ($exited -and $eof[0] -and $eof[1])) {
            if (-not $exited -and $process.HasExited) {
                $exited = $true
                $exit_code = $process.ExitCode
                $drain_limit_ms = [Math]::Min($cap_ms, $clock.ElapsedMilliseconds + 2000)
            }
            if ($exited -and $eof[0] -and $eof[1]) { break }
            if (-not $exited -and -not $kill -and $clock.ElapsedMilliseconds -ge $execution_ms) {
                $kill = [Yuruna.ExampleDockerCleanup]::Kill($process)
            }
            $remaining = [Math]::Min($cap_ms, $drain_limit_ms) - $clock.ElapsedMilliseconds
            if ($remaining -le 0) { break }
            $tasks = [Collections.Generic.List[Threading.Tasks.Task]]::new()
            foreach ($index in 0, 1) { if (-not $eof[$index]) { $tasks.Add($pending[$index]) } }
            if ($tasks.Count -gt 0) {
                $null = [Threading.Tasks.Task]::WaitAny($tasks.ToArray(), [int][Math]::Min(100L, $remaining))
            } else {
                Start-Sleep -Milliseconds ([int][Math]::Min(100L, $remaining))
            }
            foreach ($index in 0, 1) {
                if ($eof[$index] -or -not $pending[$index].IsCompleted) { continue }
                try { $count = $pending[$index].GetAwaiter().GetResult() }
                catch { $read_failed = $true; $eof[$index] = $true; continue }
                if ($count -eq 0) { $eof[$index] = $true; continue }
                $null = $captured[$index].Append($buffers[$index], 0, $count)
                $pending[$index] = $streams[$index].ReadAsync([Memory[char]]::new($buffers[$index]), $cancellation.Token).AsTask()
            }
        }
    } finally {
        $cleanup = [Yuruna.ExampleDockerCleanup]::Dispose($process, $cancellation, $kill)
        $remaining = [Math]::Max(0L, $cap_ms - $clock.ElapsedMilliseconds)
        if ($remaining -gt 0) { $null = $cleanup.Wait([int][Math]::Min(1000L, $remaining)) }
    }
    # Callers compare one code. The success stream must contain only this code.
    foreach ($text in $captured) {
        $reader = [IO.StringReader]::new($text.ToString())
        while ($null -ne ($line = $reader.ReadLine())) { Write-Information $line -InformationAction Continue }
        $reader.Dispose()
    }
    if ($kill -or -not $exited -or -not $eof[0] -or -not $eof[1] -or $read_failed) {
        Write-Warning "docker exceeded its ${docker_command_timeout_seconds}s execution/output deadline; treated as failed."
        return 124
    }
    return $exit_code
}

# --- REGION: Get-ExampleCachingProxyHost
function Get-ExampleCachingProxyHost {
    <# .SYNOPSIS
        Resolve the caching proxy with the same precedence as the guest registry helper.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([string]$host_environment_path = '/etc/yuruna/host.env')

    if ($env:http_proxy -match '^https?://([^:/]+)') { return $Matches[1] }
    # The guest can retain its cache assignment after the proxy environment is cleared.
    try {
        if (Test-Path -LiteralPath $host_environment_path -PathType Leaf) {
            foreach ($line in [IO.File]::ReadAllLines($host_environment_path)) {
                if ($line -match '^YURUNA_CACHING_PROXY_SERVICE_IP=([^\s]+)') { return $Matches[1] }
            }
        }
    } catch {
        Write-Debug "caching proxy environment: $($_.Exception.Message)"
    }
    try {
        Invoke-WebRequest -Uri 'http://yuruna-caching-proxy-service:5000/v2/' -Method Get -TimeoutSec 10 -ErrorAction Stop | Out-Null
        return 'yuruna-caching-proxy-service'
    } catch {
        Write-Debug "caching proxy discovery: $($_.Exception.Message)"
    }
    return ''
}

# --- REGION: Get-ExampleDockerfileBaseImage
function Get-ExampleDockerfileBaseImage {
    <# .SYNOPSIS
        Read the base images and the default registry from the Dockerfile.
    .DESCRIPTION
        Only the Dockerfile identifies the base images.
        Each FROM ${REGISTRY}<image> line gives an image name.
        The ARG REGISTRY=<upstream>/ line gives the default source for a build.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][string]$dockerfile_path)
    $upstream = ''
    $images = [Collections.Generic.List[string]]::new()
    foreach ($line in [IO.File]::ReadAllLines($dockerfile_path)) {
        if ($line -match '^\s*ARG\s+REGISTRY=(\S+)\s*$') {
            $upstream = $Matches[1]
        } elseif ($line -match '^\s*FROM\s+(?:--\S+\s+)*\$\{REGISTRY\}(\S+)' -and -not $images.Contains($Matches[1])) {
            $images.Add($Matches[1])
        }
    }
    if ($images.Count -gt 0 -and [string]::IsNullOrWhiteSpace($upstream)) {
        throw "${dockerfile_path} names base images through `${REGISTRY} but gives REGISTRY no default upstream."
    }
    if ($upstream -and -not $upstream.EndsWith('/')) { $upstream += '/' }
    return [pscustomobject]@{ upstream = $upstream; image = [string[]]$images.ToArray() }
}

# --- REGION: Publish-ExampleBaseImage
function Publish-ExampleBaseImage {
    <# .SYNOPSIS
        Populate the configured local registry with the base images the Dockerfile names.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param([Parameter(Mandatory)][string]$dockerfile_path)
    # --- REGION: Read Dockerfile base images
    # See https://yuruna.link/42e220c4-0010
    $base = Get-ExampleDockerfileBaseImage -dockerfile_path $dockerfile_path
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        Write-Warning 'docker CLI not found; cannot seed base images.'
        return 1
    }
    # --- REGION: Resolve registry
    $registry = [Environment]::GetEnvironmentVariable("$($env:registry_name).registry_location")
    if ([string]::IsNullOrWhiteSpace($registry)) { $registry = 'localhost:5000' }
    Write-Information "Publish-BaseContainerImage registry: ${registry}"

    $accept_header = 'application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json'

    # Served manifests and local images need no cache discovery or network probe.
    $cache_host = $null

    # --- REGION: Seed base images
    # See https://yuruna.link/42f6b05f-001a
    foreach ($ref in $base.image) {
        $repo, $tag = $ref -split ':', 2

        $served = $false
        try {
            Invoke-WebRequest -Uri "http://${registry}/v2/${repo}/manifests/${tag}" -Method Head -Headers @{ Accept = $accept_header } -TimeoutSec 10 -ErrorAction Stop | Out-Null
            $served = $true
        } catch {
            Write-Debug "manifest probe for ${ref}: $($_.Exception.Message)"
        }
        if ($served) {
            Write-Information "Base image ${ref} already served by ${registry}"
            continue
        }

        # Match the exact tag under any registry prefix, as in find_local_image.
        $local_ref = docker image ls --format '{{.Repository}}:{{.Tag}}' 2>$null |
            Where-Object { ($_ -ceq $ref) -or ($_ -clike "*/$ref") } |
            Select-Object -First 1

        if (-not $local_ref) {
            # --- REGION: Locate caching proxy
            # See https://yuruna.link/42e220c4-0010
            if ($null -eq $cache_host) { $cache_host = Get-ExampleCachingProxyHost }
            $sources = @()
            if (-not [string]::IsNullOrWhiteSpace($cache_host)) { $sources += "${cache_host}:5000/" }
            $sources += $base.upstream
            foreach ($source in $sources) {
                Write-Information "Pulling ${source}${ref}"
                if ((Invoke-BoundedDocker -docker_command_timeout_seconds 300 -docker_args @('pull', "${source}${ref}")) -eq 0) {
                    $local_ref = "${source}${ref}"
                    break
                }
            }
        }

        if (-not $local_ref) {
            Write-Warning "Base image ${ref} is neither in the local docker store nor pullable; the build cannot resolve it locally."
            return 1
        }

        docker tag $local_ref "${registry}/${ref}"
        if ($LASTEXITCODE -ne 0) { return 1 }
        if ((Invoke-BoundedDocker -docker_command_timeout_seconds 300 -docker_args @('push', "${registry}/${ref}")) -ne 0) {
            # See https://yuruna.link/42d69dfa-0042
            # The registry can answer plain HTTP even when Docker requires HTTPS for a push.
            $answers = $false
            try {
                Invoke-WebRequest -Uri "http://${registry}/v2/" -Method Head -TimeoutSec 10 -ErrorAction Stop | Out-Null
                $answers = $true
            } catch {
                Write-Debug "registry probe for ${registry}: $($_.Exception.Message)"
            }
            if ($answers) {
                Write-Warning "Pushing ${ref} into ${registry} failed although the registry answers over HTTP, so the Docker daemon refused it. If docker reported 'server gave HTTP response to HTTPS client', add ${registry} to insecure-registries in /etc/docker/daemon.json and restart docker."
            } else {
                Write-Warning "Pushing ${ref} into ${registry} failed and http://${registry}/v2/ does not answer -- is the registry container up?"
            }
            return 1
        }
    }
    return 0
}

# See https://yuruna.link/42010605-00a0
$script:source_password_variable = 'ASPNETCORE_Kestrel__Certificates__Default__Password'

# --- REGION: Test-ExampleSelfSignedRequested
function Test-ExampleSelfSignedRequested {
    <# .SYNOPSIS
        True when automation asked for a throwaway certificate instead of the developer's.
    #>
    [OutputType([bool])]
    param()
    return ([Environment]::GetEnvironmentVariable('YURUNA_EXAMPLE_SELF_SIGNED_CERT') -eq '1')
}

# --- REGION: New-ExamplePassword
function New-ExamplePassword {
    <# .SYNOPSIS
        Return a new random password: 32 bytes from the operating-system generator as 64 hex characters.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Random bytes are returned in memory only.')]
    [OutputType([string])]
    param()
    $bytes = [byte[]]::new(32)
    [Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
    return (-join ($bytes | ForEach-Object { $_.ToString('x2', [Globalization.CultureInfo]::InvariantCulture) }))
}

# --- REGION: New-ExampleSelfSignedCertificate
function New-ExampleSelfSignedCertificate {
    <# .SYNOPSIS
        Create a throwaway self-signed server certificate for localhost, valid for 30 days.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'The certificate is created in memory without changing a certificate store.')]
    [OutputType([Security.Cryptography.X509Certificates.X509Certificate2])]
    param()
    $rsa = [Security.Cryptography.RSA]::Create(2048)
    try {
        $request = [Security.Cryptography.X509Certificates.CertificateRequest]::new(
            'CN=localhost', $rsa, [Security.Cryptography.HashAlgorithmName]::SHA256,
            [Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $names = [Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
        $names.AddDnsName('localhost')
        $names.AddIpAddress([Net.IPAddress]::Loopback)
        $names.AddIpAddress([Net.IPAddress]::IPv6Loopback)
        $request.CertificateExtensions.Add($names.Build())
        $request.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($false, $false, 0, $true))
        $request.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509KeyUsageExtension]::new(
            [Security.Cryptography.X509Certificates.X509KeyUsageFlags]'DigitalSignature, KeyEncipherment', $true))
        # Kestrel refuses a certificate whose extended key usage omits server authentication.
        $usage = [Security.Cryptography.OidCollection]::new()
        $null = $usage.Add([Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.1'))
        $request.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($usage, $true))
        $now = [DateTimeOffset]::UtcNow
        return $request.CreateSelfSigned($now.AddMinutes(-5), $now.AddDays(30))
    } finally {
        $rsa.Dispose()
    }
}

# --- REGION: Resolve-ExamplePfxPassword
function Resolve-ExamplePfxPassword {
    <# .SYNOPSIS
        Resolve the password of the developer's PFX: the environment variable when it is not empty,
        else the sidecar file beside the PFX, else none.
    .DESCRIPTION
        The password file is '<certificate_path>.password'. The function removes only CR and LF characters at the end of the file.
        If the file is then empty, the function ignores it.
        The value field contains the password or $null. The function writes no password to a stream.
        The description field identifies the source for error reports.
    #>
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][string]$certificate_path)
    $variable = $script:source_password_variable
    $sidecar = "$certificate_path.password"
    $from_environment = [Environment]::GetEnvironmentVariable($variable)
    if (-not [string]::IsNullOrEmpty($from_environment)) {
        return [pscustomobject]@{ value = $from_environment; description = "The password came from $variable." }
    }
    if (Test-Path -LiteralPath $sidecar -PathType Leaf) {
        try { $from_file = [IO.File]::ReadAllText($sidecar) -replace '[\r\n]+\z', '' }
        catch { throw "Cannot read the password file '$sidecar': $($_.Exception.Message) Fix its permissions, or set $variable instead." }
        if ($from_file.Length -gt 0) {
            return [pscustomobject]@{ value = $from_file; description = "The password came from '$sidecar'." }
        }
    }
    return [pscustomobject]@{ value = $null; description = "No password was supplied: $variable is unset or empty and '$sidecar' is missing or empty." }
}

# --- REGION: Get-ExampleDevelopmentCertificate
function Get-ExampleDevelopmentCertificate {
    <# .SYNOPSIS
        Open the developer's PFX file with its password from the environment or from the sidecar file beside it.
    #>
    [OutputType([Security.Cryptography.X509Certificates.X509Certificate2])]
    param([Parameter(Mandatory)][string]$certificate_path)
    $variable = $script:source_password_variable
    $sidecar = "$certificate_path.password"
    if (-not (Test-Path -LiteralPath $certificate_path -PathType Leaf)) {
        throw "Development certificate not found at '$certificate_path'. Generate it once: dotnet dev-certs https -ep '$certificate_path' -p <password>, then set $variable to that password or write it to '$sidecar'. Automation that has no developer certificate sets YURUNA_EXAMPLE_SELF_SIGNED_CERT=1 for a throwaway one."
    }
    $resolved = Resolve-ExamplePfxPassword -certificate_path $certificate_path
    $password = $resolved.value
    $flags = [Security.Cryptography.X509Certificates.X509KeyStorageFlags]::Exportable
    $certificate = $null
    try {
        # X509CertificateLoader replaces the obsolete constructors on newer runtimes.
        $loader = 'System.Security.Cryptography.X509Certificates.X509CertificateLoader' -as [type]
        $certificate = if ($loader) { $loader::LoadPkcs12FromFile($certificate_path, $password, $flags) }
        else { [Security.Cryptography.X509Certificates.X509Certificate2]::new($certificate_path, $password, $flags) }
    } catch {
        $reason = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
        # dotnet dev-certs writes only the public certificate, which is not a PFX, unless -p is given.
        throw "Cannot open '$certificate_path': $reason The file must be a PFX that includes the private key (dotnet dev-certs https exports it only with -p), and the password it was exported with must be in $variable or, when that is unset, in '$sidecar'. $($resolved.description)"
    }
    if (-not $certificate.HasPrivateKey) {
        $certificate.Dispose()
        throw "'$certificate_path' holds no private key, so a pod could not serve HTTPS with it. Export it again with the private key: dotnet dev-certs https -ep '$certificate_path' -p <password>, and keep that password in $variable or in '$sidecar'."
    }
    return $certificate
}

# --- REGION: Assert-ExampleDevelopmentCertificate
function Assert-ExampleDevelopmentCertificate {
    <# .SYNOPSIS
        Fail early when the certificate the example needs at run time is missing or cannot be opened.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param([string]$certificate_path = (Join-Path $HOME '.aspnet/https/aspnetapp.pfx'))
    if (Test-ExampleSelfSignedRequested) {
        Write-Information 'YURUNA_EXAMPLE_SELF_SIGNED_CERT=1: a throwaway certificate is issued at deployment; the developer certificate is not read.'
        return
    }
    Write-Information "PFX file: $certificate_path"
    $certificate = Get-ExampleDevelopmentCertificate -certificate_path $certificate_path
    $certificate.Dispose()
}

# --- REGION: Protect-ExampleSecretText
function Protect-ExampleSecretText {
    <# .SYNOPSIS
        Keep Secret values out of errors returned by kubectl.
    #>
    [OutputType([string])]
    param([string]$text, [string[]]$sensitive)
    foreach ($value in $sensitive) {
        if (-not [string]::IsNullOrEmpty($value)) { $text = $text.Replace($value, '<redacted>') }
    }
    return $text
}

# --- REGION: Set-ExampleTlsSecret
function Set-ExampleTlsSecret {
    <# .SYNOPSIS
        Create the Kubernetes Secret that carries a pod's HTTPS certificate, protected by a new random password.
    .DESCRIPTION
        See https://yuruna.link/42010605-00a1.
    .OUTPUTS
        0 when the Secret was created, 1 otherwise.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][ValidatePattern('^[a-z0-9]([-a-z0-9]*[a-z0-9])?$')][string]$namespace,
        [Parameter(Mandatory)][ValidatePattern('^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$')][string]$secret_name,
        [string]$certificate_path = (Join-Path $HOME '.aspnet/https/aspnetapp.pfx'),
        [switch]$self_signed
    )
    if (-not $PSCmdlet.ShouldProcess("$namespace/$secret_name", 'Replace Kubernetes certificate Secret')) { return 0 }
    $certificate = $null
    $sensitive = @()
    try {
        if ($self_signed -or (Test-ExampleSelfSignedRequested)) {
            $certificate = New-ExampleSelfSignedCertificate
            $origin = 'a throwaway self-signed certificate'
        } else {
            $certificate = Get-ExampleDevelopmentCertificate -certificate_path $certificate_path
            $origin = "the development certificate $($certificate.Thumbprint)"
        }
        $password = New-ExamplePassword
        $pfx = $certificate.Export([Security.Cryptography.X509Certificates.X509ContentType]::Pfx, $password)
        $encoded_pfx = [Convert]::ToBase64String($pfx)
        $encoded_password = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($password))
        $sensitive = @($password, $encoded_password, $encoded_pfx)
        $manifest = [ordered]@{
            apiVersion = 'v1'
            kind       = 'Secret'
            metadata   = [ordered]@{ name = $secret_name; namespace = $namespace }
            type       = 'Opaque'
            data       = [ordered]@{
                'aspnetapp.pfx' = $encoded_pfx
                'password'      = $encoded_password
            }
        } | ConvertTo-Json -Depth 4 -Compress

        # The delete operation removes the previous Secret. The create operation keeps the data
        # out of the last-applied-configuration annotation.
        $deleted = & kubectl delete secret $secret_name --namespace $namespace --ignore-not-found=true 2>&1
        if ($LASTEXITCODE -ne 0) {
            $detail = Protect-ExampleSecretText -Text ($deleted -join ' ') -Sensitive $sensitive
            Write-Error -ErrorAction Continue "Cannot replace Secret '$secret_name' in namespace '$namespace': $detail"
            return 1
        }
        $created = $manifest | & kubectl create --namespace $namespace -f - 2>&1
        if ($LASTEXITCODE -ne 0) {
            $detail = Protect-ExampleSecretText -Text ($created -join ' ') -Sensitive $sensitive
            Write-Error -ErrorAction Continue "Cannot create Secret '$secret_name' in namespace '$namespace': $detail"
            return 1
        }
        Write-Information "Secret '$secret_name' created in namespace '$namespace' from $origin."
        return 0
    } catch {
        $detail = Protect-ExampleSecretText -Text $_.Exception.Message -Sensitive $sensitive
        Write-Error -ErrorAction Continue "Cannot create Secret '$secret_name' in namespace '$namespace': $detail"
        return 1
    } finally {
        if ($certificate) { $certificate.Dispose() }
    }
}

Export-ModuleMember -Function Publish-ExampleBaseImage, Assert-ExampleDevelopmentCertificate, Set-ExampleTlsSecret
