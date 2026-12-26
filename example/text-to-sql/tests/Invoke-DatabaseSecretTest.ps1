<#PSScriptInfo
.VERSION 2026.12.26
.GUID 42a7af8e-a2dc-48dd-8ac0-3c92a1d7e80a
.AUTHOR Alisson Sol et al.
.COPYRIGHT (c) 2019-2026 by Alisson Sol et al.
.TAGS
.LICENSEURI https://yuruna.link/license
.PROJECTURI https://yuruna.com
.ICONURI
.EXTERNALMODULEDEPENDENCIES
.REQUIREDSCRIPTS
.EXTERNALSCRIPTDEPENDENCIES
.RELEASENOTES
.PRIVATEDATA
#>

#requires -version 7

# The test uses a substitute for kubectl to record arguments and the Secret from standard input.
# It also examines how the workload configuration and chart give the pod access to the Secret.
# The test runs without a cluster, registry, or PostgreSQL.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'

$example = Split-Path -Parent $PSScriptRoot
$creator = Join-Path $example 'components/frontend/text-to-sql-ui/Set-DatabaseSecret.ps1'
$setup_step = 'ubuntu.server.24.workload.k8s.text-to-sql.db.sh'
$checks = 0
# --- REGION: Assert-SecretContract
function Assert-SecretContract {
    param([bool]$condition, [string]$message)
    $script:checks++
    if (-not $condition) { throw $message }
}

# --- REGION: Preserve environment
$variables = 'PATH', 'HOME', 'USERPROFILE', 'KUBECTL_LOG', 'KUBECTL_STDIN', 'KUBECTL_FAIL_ON'
$ambient = @{}
foreach ($name in $variables) { $ambient[$name] = [Environment]::GetEnvironmentVariable($name) }
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('yuruna-db-secret-' + [guid]::NewGuid().ToString('N'))
try {
    $null = [IO.Directory]::CreateDirectory($fixture)
    # --- REGION: Prepare kubectl stand-in
    $stub_directory = Join-Path $fixture 'stub'
    $null = [IO.Directory]::CreateDirectory($stub_directory)
    $stub_log = Join-Path $fixture 'kubectl.log'
    $stub_stdin = Join-Path $fixture 'kubectl.stdin'
    # The stand-in logs its arguments, keeps what it is sent on standard input, and fails the verb named in
    # KUBECTL_FAIL_ON. A failing create also prints the Secret, as a kubectl that echoes its input would.
    if ($IsWindows) {
        $lines = @(
            '@echo off',
            'echo %*>>"%KUBECTL_LOG%"',
            'if "%1"=="create" more > "%KUBECTL_STDIN%"',
            'if "%1"=="%KUBECTL_FAIL_ON%" (',
            '  echo Error from server ^(Forbidden^): fixture denial 1>&2',
            '  if "%1"=="create" type "%KUBECTL_STDIN%" 1>&2',
            '  exit /b 1',
            ')',
            'exit /b 0')
        [IO.File]::WriteAllText((Join-Path $stub_directory 'kubectl.cmd'), (($lines -join "`r`n") + "`r`n"))
    } else {
        $stub = Join-Path $stub_directory 'kubectl'
        $lines = @(
            '#!/bin/sh',
            'echo "$*" >> "$KUBECTL_LOG"',
            '[ "$1" = create ] && cat > "$KUBECTL_STDIN"',
            'if [ "$1" = "${KUBECTL_FAIL_ON:-none}" ]; then',
            '  echo "Error from server (Forbidden): fixture denial" >&2',
            '  [ "$1" = create ] && cat "$KUBECTL_STDIN" >&2',
            '  exit 1',
            'fi',
            'exit 0')
        [IO.File]::WriteAllText($stub, (($lines -join "`n") + "`n"))
        & chmod +x $stub
    }
    [Environment]::SetEnvironmentVariable('PATH', $stub_directory + [IO.Path]::PathSeparator + $ambient['PATH'])
    [Environment]::SetEnvironmentVariable('KUBECTL_LOG', $stub_log)
    [Environment]::SetEnvironmentVariable('KUBECTL_STDIN', $stub_stdin)

    # --- REGION: New-RandomHex
    function New-RandomHex {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'The fixture only returns a random string.')]
        param()
        return [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(24)).ToLowerInvariant()
    }
    # --- REGION: Invoke-SecretCreator
    function Invoke-SecretCreator {
        <# .SYNOPSIS
            Run the Secret script in a child process and collect its exit code, output, kubectl calls, and submitted Secret.
        #>
        param([string[]]$arguments, [string]$fail_on = '')
        foreach ($file in $stub_log, $stub_stdin) { if (Test-Path -LiteralPath $file) { [IO.File]::Delete($file) } }
        [Environment]::SetEnvironmentVariable('KUBECTL_FAIL_ON', $fail_on)
        $output = & pwsh -NoProfile -File $creator @arguments -InformationAction Continue 2>&1
        $exit = $LASTEXITCODE
        $calls = if (Test-Path -LiteralPath $stub_log) { (Get-Content -LiteralPath $stub_log) -join "`n" } else { '' }
        $bytes = if (Test-Path -LiteralPath $stub_stdin) { [IO.File]::ReadAllBytes($stub_stdin) } else { [byte[]]@() }
        $secret = if ($bytes.Count -gt 0) { [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json } else { $null }
        return [pscustomobject]@{ exit = $exit; text = (($output | ForEach-Object { "$_" }) -join "`n"); calls = $calls; secret = $secret; first_byte = if ($bytes.Count) { $bytes[0] } else { 0 } }
    }
    # --- REGION: Get-SecretPassword
    function Get-SecretPassword {
        param($secret)
        return [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($secret.data.password))
    }
    # --- REGION: Write-Sidecar
    function Write-Sidecar {
        param([string]$path, [string]$content)
        $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $path))
        [IO.File]::WriteAllBytes($path, [Text.UTF8Encoding]::new($false).GetBytes($content))
    }
    # --- REGION: Assert-SecretRedacted
    function Assert-SecretRedacted {
        param($run, [string[]]$forbidden, [string]$scenario)
        foreach ($value in $forbidden) {
            Assert-SecretContract (-not ($run.text.Contains($value) -or $run.calls.Contains($value))) "$scenario leaked the password or its encoding into output or a kubectl argument"
        }
    }

    # --- REGION: Verify database Secret script
    $sidecar = Join-Path $fixture 'home/.text-to-sql/agent_ro.password'
    $common = @('-Namespace', 'fixture-ns', '-secret_name', 'fixture-db', '-sidecar_file', $sidecar)

    # The sidecar the database setup step writes: one line with a trailing newline.
    $password = New-RandomHex
    Write-Sidecar -Path $sidecar -Content "$password`n"
    $run = Invoke-SecretCreator -Arguments $common
    Assert-SecretContract ($run.exit -eq 0) "The Secret step failed with a working kubectl: $($run.text)"
    Assert-SecretContract ($run.calls -ceq "delete secret fixture-db --namespace fixture-ns --ignore-not-found=true`ncreate --namespace fixture-ns -f -") "Unexpected kubectl calls: $($run.calls)"
    Assert-SecretContract ($run.first_byte -eq [byte][char]'{') 'The Secret must reach kubectl as bare JSON, with no byte-order mark or text before it'
    $secret = $run.secret
    Assert-SecretContract ($secret.apiVersion -eq 'v1' -and $secret.kind -eq 'Secret' -and $secret.type -eq 'Opaque' -and $secret.metadata.name -eq 'fixture-db' -and $secret.metadata.namespace -eq 'fixture-ns') 'The Secret lost its identity'
    Assert-SecretContract ((@($secret.data.PSObject.Properties.Name) -join ',') -eq 'password') 'The Secret must hold exactly the key password'
    Assert-SecretContract ((Get-SecretPassword -Secret $secret) -ceq $password) 'The Secret must carry the sidecar password unchanged'
    Assert-SecretContract ($run.text -like "*Secret 'fixture-db' created in namespace 'fixture-ns'*") "The step must say what it created: $($run.text)"
    Assert-SecretRedacted -Run $run -Forbidden @($password, $secret.data.password) -Scenario 'The Secret step'

    # Whatever surrounds the single line does not become part of the password.
    foreach ($shape in @(
            @{ name = 'CRLF line ending'; content = "$password`r`n" },
            @{ name = 'no trailing newline'; content = $password },
            @{ name = 'surrounding blanks'; content = "`n  $password  `n`n" },
            @{ name = 'byte-order mark'; content = [string][char]0xFEFF + "$password`n" })) {
        Write-Sidecar -Path $sidecar -Content $shape.content
        $run = Invoke-SecretCreator -Arguments $common
        Assert-SecretContract ($run.exit -eq 0 -and (Get-SecretPassword -Secret $run.secret) -ceq $password) "A sidecar with $($shape.name) must give the same Secret: $($run.text)"
    }

    # Each deployment replaces the previous Secret with the password from the database step.
    $replacement = New-RandomHex
    Write-Sidecar -Path $sidecar -Content "$replacement`n"
    $run = Invoke-SecretCreator -Arguments $common
    Assert-SecretContract ($run.exit -eq 0 -and (Get-SecretPassword -Secret $run.secret) -ceq $replacement -and $run.calls.StartsWith('delete secret')) 'A rerun must delete and recreate the Secret with the new password'

    # The default location is the owner's ~/.text-to-sql/agent_ro.password. Windows derives $HOME from USERPROFILE.
    $sandbox_home = Join-Path $fixture 'home'
    [Environment]::SetEnvironmentVariable('HOME', $sandbox_home)
    [Environment]::SetEnvironmentVariable('USERPROFILE', $sandbox_home)
    $run = Invoke-SecretCreator -Arguments @('-Namespace', 'fixture-ns', '-secret_name', 'fixture-db')
    Assert-SecretContract ($run.exit -eq 0 -and (Get-SecretPassword -Secret $run.secret) -ceq $replacement) "The default sidecar location is not ~/.text-to-sql/agent_ro.password: $($run.text)"
    foreach ($name in 'HOME', 'USERPROFILE') {
        [Environment]::SetEnvironmentVariable($name, $(if ($null -eq $ambient[$name]) { [NullString]::Value } else { $ambient[$name] }))
    }

    # The deployment engine runs the script in-process (& script), where the step's status is $LASTEXITCODE.
    # It must be 0 only when the Secret exists, whatever an earlier native command left behind.
    Write-Sidecar -Path $sidecar -Content "$password`n"
    $in_process = "`$global:LASTEXITCODE = 7; & '$creator' -Namespace fixture-ns -secret_name fixture-db -sidecar_file '$sidecar' *> `$null; exit `$LASTEXITCODE"
    & pwsh -NoProfile -Command $in_process
    Assert-SecretContract ($LASTEXITCODE -eq 0) 'An in-process run that created the Secret must leave $LASTEXITCODE at 0'
    $in_process = $in_process.Replace($sidecar, (Join-Path $fixture 'absent/agent_ro.password'))
    & pwsh -NoProfile -Command $in_process
    Assert-SecretContract ($LASTEXITCODE -eq 1) 'An in-process run that could not read the sidecar must leave $LASTEXITCODE at 1'
    Assert-SecretContract ([IO.File]::ReadAllText($creator) -match '(?m)^exit 0\s*$') 'The success path must end with an explicit exit 0'

    # A sidecar that is missing, empty, or unusable stops the step before anything reaches the cluster, naming the file and the step.
    $missing = Join-Path $fixture 'absent/agent_ro.password'
    $run = Invoke-SecretCreator -Arguments @('-Namespace', 'fixture-ns', '-secret_name', 'fixture-db', '-sidecar_file', $missing)
    Assert-SecretContract ($run.exit -eq 1 -and -not $run.calls) "A missing sidecar must fail without calling kubectl: $($run.text)"
    Assert-SecretContract ($run.text.Contains($missing) -and $run.text.Contains($setup_step) -and $run.text -like '*does not exist*') "The missing-sidecar message must name the file and the database step: $($run.text)"
    foreach ($case in @(
            @{ name = 'empty'; content = ''; expect = '*is empty*' },
            @{ name = 'blank'; content = "  `r`n`n"; expect = '*is empty*' },
            @{ name = 'two-line'; content = "$password`nsecond`n"; expect = '*exactly one line*' },
            @{ name = 'semicolon'; content = "abc;Host=elsewhere`n"; expect = '*cannot be placed in a PostgreSQL connection string*' },
            @{ name = 'equals'; content = "abc=def`n"; expect = '*cannot be placed in a PostgreSQL connection string*' },
            @{ name = 'quote'; content = "abc'def`n"; expect = '*cannot be placed in a PostgreSQL connection string*' },
            @{ name = 'space'; content = "abc def`n"; expect = '*cannot be placed in a PostgreSQL connection string*' })) {
        Write-Sidecar -Path $sidecar -Content $case.content
        $run = Invoke-SecretCreator -Arguments $common
        Assert-SecretContract ($run.exit -eq 1 -and -not $run.calls -and $run.text -like $case.expect -and $run.text.Contains($sidecar) -and $run.text.Contains($setup_step)) "A $($case.name) sidecar must fail before kubectl, naming the file and the step: $($run.text)"
        $secret_text = $case.content.Trim()
        Assert-SecretContract ($secret_text -eq '' -or -not $run.text.Contains($secret_text.Split("`n")[0].Trim())) "A $($case.name) sidecar was echoed in the failure"
    }
    $folder = Join-Path $fixture 'a-folder'
    $null = [IO.Directory]::CreateDirectory($folder)
    $run = Invoke-SecretCreator -Arguments @('-Namespace', 'fixture-ns', '-secret_name', 'fixture-db', '-sidecar_file', $folder)
    Assert-SecretContract ($run.exit -eq 1 -and -not $run.calls) 'A folder in place of the sidecar must fail without calling kubectl'

    # A refusal from the cluster is reported through the exit code, and kubectl's own text never carries the password back out.
    Write-Sidecar -Path $sidecar -Content "$password`n"
    $run = Invoke-SecretCreator -Arguments $common -fail_on 'delete'
    Assert-SecretContract ($run.exit -eq 1 -and $run.text -like '*could not delete*' -and $run.text -like '*fixture denial*' -and $run.calls -notlike '*create*') "A failed delete must fail the step before create: $($run.text)"
    $run = Invoke-SecretCreator -Arguments $common -fail_on 'create'
    Assert-SecretContract ($run.exit -eq 1 -and $run.text -like '*could not create*' -and $run.text -like '*fixture denial*') "A failed create must fail the step: $($run.text)"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($password))
    Assert-SecretContract ($run.text -like '*<redacted>*') 'kubectl output that echoes the Secret must be redacted'
    Assert-SecretRedacted -Run $run -Forbidden @($password, $encoded) -Scenario 'A failed create'

    # Names are checked before they reach kubectl.
    foreach ($bad in @(@('-Namespace', 'Bad_Namespace', '-secret_name', 'fixture-db'), @('-Namespace', 'fixture-ns', '-secret_name', 'Bad Secret'))) {
        $run = Invoke-SecretCreator -Arguments ($bad + @('-sidecar_file', $sidecar))
        Assert-SecretContract ($run.exit -ne 0 -and -not $run.calls) "An invalid name must be rejected before kubectl: $($bad -join ' ')"
    }

    # The script is plain ASCII with no byte-order mark, as every PowerShell source here must be.
    $bytes = [IO.File]::ReadAllBytes($creator)
    Assert-SecretContract (-not ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB) -and -not @($bytes | Where-Object { $_ -gt 127 }).Count) 'Set-DatabaseSecret.ps1 must be ASCII without a byte-order mark'
    [Environment]::SetEnvironmentVariable('PATH', $ambient['PATH'])

    # --- REGION: Verify workload declarations
    $yaml = Get-Module -ListAvailable powershell-yaml | Select-Object -First 1
    $template = [IO.File]::ReadAllText((Join-Path $example 'workloads/frontend/text-to-sql-ui/templates/01-text-to-sql-ui.yml'))
    $order = [regex]::Matches($template, '(?m)^\s+- name: (HOST_IP|TEXT2SQL_PG_PASSWORD|TEXT2SQL_PG_CONN)\s*$') | ForEach-Object { $_.Groups[1].Value }
    Assert-SecretContract (($order -join ',') -eq 'HOST_IP,TEXT2SQL_PG_PASSWORD,TEXT2SQL_PG_CONN') "Kubernetes expands `$(NAME) only from earlier variables, so the order must be HOST_IP, TEXT2SQL_PG_PASSWORD, TEXT2SQL_PG_CONN; found $($order -join ',')"
    Assert-SecretContract ($template -match 'Password=\$\(TEXT2SQL_PG_PASSWORD\);Database=yuruna_demo') 'The connection string must take the password from TEXT2SQL_PG_PASSWORD'
    Assert-SecretContract ($template -notmatch '(?i)Password=[A-Za-z0-9_.~+/-]') 'The chart must not hold a literal database password'
    if ($yaml) {
        Import-Module powershell-yaml
        $workloads = ConvertFrom-Yaml ([IO.File]::ReadAllText((Join-Path $example 'config/localhost/workloads.yml')))
        Assert-SecretContract ($workloads.global_variables.application_database_secret -eq 'text-to-sql-db') 'workloads.yml must name the database Secret text-to-sql-db in application_database_secret'
        $steps = @($workloads.workloads[0].deployments)
        $chart_index = [array]::FindIndex($steps, [Predicate[object]] { param($step) $step.chart -eq 'frontend/text-to-sql-ui' })
        $db_index = [array]::FindIndex($steps, [Predicate[object]] { param($step) $step.shell -like '*Set-DatabaseSecret.ps1*' })
        $namespace_index = [array]::FindIndex($steps, [Predicate[object]] { param($step) $step.kubectl -like 'create namespace*' })
        Assert-SecretContract ($chart_index -ge 0 -and $db_index -gt $namespace_index -and $namespace_index -ge 0 -and $db_index -lt $chart_index) 'The database Secret must be created after the namespace and before the chart is installed'
        Assert-SecretContract ($steps[$db_index].shell -like '*components/frontend/text-to-sql-ui/Set-DatabaseSecret.ps1*' -and
            $steps[$db_index].shell -like '*-secret_name ${env:application_database_secret}*' -and $steps[$db_index].shell -like '*-Namespace ${env:namespace}*') 'The database Secret step runs with unexpected arguments'
    } else {
        Write-Warning 'powershell-yaml is not installed; the workloads.yml ordering check was skipped.'
    }

    # --- REGION: Verify rendered charts
    if ($yaml -and (Get-Command helm -ErrorAction SilentlyContinue)) {
        $chart_path = Join-Path $example 'workloads/frontend/text-to-sql-ui'
        $values = "namespace: fixture-ns`nregistry_name: components_registry`ncomponents_registry.registry_location: localhost:5000`ncontainer_prefix: text-to-sql`ningress_class: nginx`napp_host: localhost`napp_tls_secret: text-to-sql-ui-tls-secret`napp_pod_cert_secret: text-to-sql-ui-pod-cert`n"
        $values_file = Join-Path $fixture 'values.yaml'
        [IO.File]::WriteAllText($values_file, "${values}application_database_secret: fixture-db-secret`n")
        $rendered = (& helm template fixture-release $chart_path --values $values_file 2>&1) -join "`n"
        Assert-SecretContract ($LASTEXITCODE -eq 0) "helm template failed: $rendered"
        $pod = (@(ConvertFrom-Yaml -Yaml $rendered -AllDocuments) | Where-Object { $_.kind -eq 'Deployment' }).spec.template.spec
        $container_env = @($pod.containers[0].env)
        Assert-SecretContract ((($container_env | ForEach-Object { $_.name }) -join ',') -like 'HOST_IP,TEXT2SQL_PG_PASSWORD,TEXT2SQL_PG_CONN,*') 'The rendered environment must list HOST_IP, TEXT2SQL_PG_PASSWORD, then TEXT2SQL_PG_CONN'
        $password_variable = $container_env | Where-Object { $_.name -eq 'TEXT2SQL_PG_PASSWORD' }
        Assert-SecretContract ($password_variable.valueFrom.secretKeyRef.name -eq 'fixture-db-secret' -and $password_variable.valueFrom.secretKeyRef.key -eq 'password' -and $password_variable.Keys -notcontains 'value') 'TEXT2SQL_PG_PASSWORD must come from the database Secret through secretKeyRef'
        $connection = ($container_env | Where-Object { $_.name -eq 'TEXT2SQL_PG_CONN' }).value
        Assert-SecretContract ($connection -ceq 'Host=$(HOST_IP);Port=5432;Username=yuruna_agent_ro;Password=$(TEXT2SQL_PG_PASSWORD);Database=yuruna_demo') "Unexpected connection string: $connection"
        [IO.File]::WriteAllText($values_file, $values)
        $refused = (& helm template fixture-release $chart_path --values $values_file 2>&1) -join "`n"
        Assert-SecretContract ($LASTEXITCODE -ne 0 -and $refused -like '*application_database_secret*') "The chart must refuse to render without application_database_secret: $refused"
        [IO.File]::WriteAllText($values_file, "${values}application_database_secret: fixture-db-secret`n")
        & helm lint $chart_path --values $values_file 2>&1 | Out-Null
        Assert-SecretContract ($LASTEXITCODE -eq 0) 'helm lint failed'
    } else {
        Write-Warning 'helm or powershell-yaml is not installed; the rendered-chart checks were skipped.'
    }
} finally {
    # --- REGION: Restore environment
    # [NullString]::Value removes the variable. With $null, the variable stays empty.
    foreach ($name in $variables) {
        [Environment]::SetEnvironmentVariable($name, $(if ($null -eq $ambient[$name]) { [NullString]::Value } else { $ambient[$name] }))
    }
    $resolved = [IO.Path]::GetFullPath($fixture)
    $temp_root = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    if ($resolved.StartsWith($temp_root, [StringComparison]::OrdinalIgnoreCase) -and
        [IO.Path]::GetFileName($resolved) -like 'yuruna-db-secret-*' -and (Test-Path -LiteralPath $resolved)) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
foreach ($name in $variables) {
    Assert-SecretContract ([Environment]::GetEnvironmentVariable($name) -ceq $ambient[$name]) "The test must restore the original environment value of $name"
}
Write-Output "Database secret: $checks checks passed (sidecar reading, Secret contents, failure messages, secrecy, wiring)."
