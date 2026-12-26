<#PSScriptInfo
.VERSION 2026.12.26
.GUID 42813fa1-cf84-4809-b9f3-c711fb218e2c
.AUTHOR Alisson Sol et al.
.COPYRIGHT (c) 2019-2026 by Alisson Sol et al.
.TAGS yuruna pssa-settings
.LICENSEURI https://yuruna.link/license
.PROJECTURI https://yuruna.com
.ICONURI
.EXTERNALMODULEDEPENDENCIES
.REQUIREDSCRIPTS
.EXTERNALSCRIPTDEPENDENCIES
.RELEASENOTES
.PRIVATEDATA
#>

@{
    # Use the framework rules for the analyzer. Keep the metadata for this repository.
    # See https://yuruna.link/4255e584-0003
    # tools/Analyzer.SilentCatch.psm1 is a copy of the framework rule for catch
    # blocks that discard the error. The analyzer uses the current directory to
    # resolve CustomRulePath. Run the analyzer from the repository root.

    IncludeDefaultRules = $true
    CustomRulePath = @('tools/Analyzer.SilentCatch.psm1')

    Rules = @{
        PSUseBOMForUnicodeEncodedFile = @{ Enable = $true }
    }
}
