<#PSScriptInfo
.VERSION 2026.12.26
.GUID 420cfa6c-c9a1-4a18-bf13-87d3c8b7bd4a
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

[CmdletBinding()]
param()

# --- REGION: Prepare build
$password_variable = 'ASPNETCORE_Kestrel__Certificates__Default__Password'
$password_from_file = $false
Push-Location -LiteralPath $PSScriptRoot -ErrorAction Stop
try {
    .\Assert-DevelopmentTlsCertificate.ps1

    # --- REGION: Build application
    docker build --rm -f Dockerfile -t yrn42website-prefix/website:latest .
    if ($LASTEXITCODE -ne 0) { throw "Docker build failed (exit code $LASTEXITCODE)." }

    # --- REGION: Run application
    # Mount the certificate read-only and pass its password by variable name.
    # See https://yuruna.link/42f64340-0004
    $certificate_folder = [IO.Path]::GetFullPath((Join-Path $HOME '.aspnet/https'))
    $password_file = Join-Path $certificate_folder 'aspnetapp.pfx.password'
    if ([string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable($password_variable)) -and (Test-Path -LiteralPath $password_file -PathType Leaf)) {
        $file_password = [IO.File]::ReadAllText($password_file) -replace '[\r\n]+\z', ''
        if ($file_password.Length -gt 0) {
            [Environment]::SetEnvironmentVariable($password_variable, $file_password)
            $password_from_file = $true
        }
    }
    docker run --rm -it -p 8000:80 -p 8001:443 --name "yrn42website-prefix-example-website" -e ASPNETCORE_URLS="https://+;http://+" -e ASPNETCORE_HTTPS_PORT=8001 -e ASPNETCORE_Kestrel__Certificates__Default__Password -e ASPNETCORE_Kestrel__Certificates__Default__Path=/https/aspnetapp.pfx -v "${certificate_folder}:/https:ro" yrn42website-prefix/website:latest
    if ($LASTEXITCODE -ne 0) { throw "Docker run failed (exit code $LASTEXITCODE)." }
} catch {
    # Without this throw, an unhandled error gives the caller the exit code 0.
    throw
} finally {
    # An interactive shell keeps the environment after the script stops.
    # The password must not stay in the shell. [NullString]::Value removes the variable. With $null, the variable stays empty.
    if ($password_from_file) { [Environment]::SetEnvironmentVariable($password_variable, [NullString]::Value) }
    Pop-Location
}
