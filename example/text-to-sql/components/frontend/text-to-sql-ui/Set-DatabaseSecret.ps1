<#PSScriptInfo
.VERSION 2026.12.26
.GUID 428a1651-f4d0-45c5-9d0a-9adbc129e83c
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

# See https://yuruna.link/42010605-00a2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[a-z0-9]([-a-z0-9]*[a-z0-9])?$')][string]$namespace,
    [Parameter(Mandatory)][ValidatePattern('^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$')][string]$secret_name,
    [string]$sidecar_file = (Join-Path $HOME '.text-to-sql/agent_ro.password')
)

$setup_step = 'ubuntu.server.24.workload.k8s.text-to-sql.db.sh'

# --- REGION: Hide-Secret
function Hide-Secret {
    <# .SYNOPSIS
        Redact the password and its encoded form from kubectl error output.
    #>
    param([string]$text, [string[]]$secret)
    foreach ($value in $secret) {
        if ($value) { $text = $text.Replace($value, '<redacted>') }
    }
    return $text
}

# --- REGION: Create database Secret
$hidden = @()
try {
    if (-not (Test-Path -LiteralPath $sidecar_file -PathType Leaf)) {
        throw "the database password file '$sidecar_file' does not exist. The database setup step ($setup_step) writes it before this workload step runs: run that step first, or write the read-only role's password on one line in that file."
    }
    $lines = @([IO.File]::ReadAllLines($sidecar_file) | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    if ($lines.Count -eq 0) {
        throw "the database password file '$sidecar_file' is empty. The database setup step ($setup_step) writes the read-only role's password there: run it again before this workload step."
    }
    if ($lines.Count -gt 1) {
        throw "the database password file '$sidecar_file' must hold the password on exactly one line, but it holds $($lines.Count) lines. Run the database setup step ($setup_step) again to rewrite it."
    }
    $password = $lines[0]
    # The pod uses the password in a PostgreSQL connection string.
    # Special characters or spaces in the password can add or change connection keywords.
    if ($password -notmatch '^[A-Za-z0-9._~+/-]+$') {
        throw "the password in '$sidecar_file' contains characters that cannot be placed in a PostgreSQL connection string. Use only letters, digits and . _ ~ + / - (the database setup step ($setup_step) writes hexadecimal digits)."
    }
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($password))
    $hidden = @($password, $encoded)
    $manifest = [ordered]@{
        apiVersion = 'v1'
        kind       = 'Secret'
        metadata   = [ordered]@{ name = $secret_name; namespace = $namespace }
        type       = 'Opaque'
        data       = [ordered]@{ password = $encoded }
    } | ConvertTo-Json -Depth 4 -Compress

    # The delete operation removes the previous Secret. The create operation keeps the data
    # out of the last-applied-configuration annotation.
    $deleted = & kubectl delete secret $secret_name --namespace $namespace --ignore-not-found=true 2>&1
    if ($LASTEXITCODE -ne 0) { throw "kubectl could not delete the previous Secret: $($deleted -join ' ')" }
    $created = $manifest | & kubectl create --namespace $namespace -f - 2>&1
    if ($LASTEXITCODE -ne 0) { throw "kubectl could not create the Secret: $($created -join ' ')" }
    Write-Information "Secret '$secret_name' created in namespace '$namespace' from $sidecar_file."
} catch {
    # Failures go to the error stream, which the deployment engine records at every log
    # level, and are reported by the exit code.
    Write-Error -ErrorAction Continue (Hide-Secret -Text "Cannot create Secret '$secret_name' in namespace '$namespace': $($_.Exception.Message)" -Secret $hidden)
    exit 1
}
# An explicit status: after an in-process call the caller would otherwise read whatever
# kubectl left in $LASTEXITCODE.
exit 0
