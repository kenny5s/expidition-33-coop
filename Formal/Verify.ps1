[CmdletBinding()]
param(
    [switch] $NoRestore,
    [switch] $ProofsOnly,
    [string] $LeanBin,
    [string] $DotNetRoot
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$oldPath = $env:PATH
$oldDotNet = $env:DOTNET_ROOT
$oldHome = $env:DOTNET_CLI_HOME
$oldPackages = $env:NUGET_PACKAGES
$oldCert = $env:DOTNET_GENERATE_ASPNET_CERTIFICATE
$separator = [IO.Path]::PathSeparator
Push-Location -LiteralPath $PSScriptRoot
try {
    $pin = (Get-Content -Raw -LiteralPath 'lean-toolchain').Trim().Split(':')[-1].TrimStart('v')
    if (!$LeanBin) {
        $portable = Join-Path $root ".local/lean-toolchain/lean-$pin-windows/bin"
        if (Test-Path -LiteralPath "$portable/lake.exe") { $LeanBin = $portable }
    }
    if ($LeanBin) { $env:PATH = "$LeanBin$separator$env:PATH" }
    $version = & lean --version
    if ($LASTEXITCODE -ne 0 -or $version -notmatch ("version " + [regex]::Escape($pin) + "[, ]")) {
        throw "Expected Lean $pin from lean-toolchain. Supply -LeanBin or install elan."
    }
    Write-Output $version
    & lake build
    if ($LASTEXITCODE -ne 0) { throw 'Lean verification failed.' }
    & lake env lean -DwarningAsError=true Audit.lean
    if ($LASTEXITCODE -ne 0) { throw 'Axiom audit failed.' }
    if ($ProofsOnly) { return }

    $vectors = Join-Path $PSScriptRoot '.lake/decisions.txt'
    & lake env lean -DwarningAsError=true --run Oracle.lean $vectors
    if ($LASTEXITCODE -ne 0) { throw 'Decision generation failed.' }
    if ($DotNetRoot) {
        $env:DOTNET_ROOT = $DotNetRoot
        $env:PATH = "$DotNetRoot$separator$env:PATH"
        $env:DOTNET_CLI_HOME = Join-Path $root '.local/home'
        $env:NUGET_PACKAGES = Join-Path $root '.local/packages'
        $env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
    }
    $tests = Join-Path $root 'NativeCoop.Tests'
    $options = @('build', $tests, '-c', 'Release', '-p:UseSharedCompilation=false')
    if ($NoRestore) { $options += '--no-restore' }
    & dotnet @options
    if ($LASTEXITCODE -ne 0) { throw 'Test project build failed.' }
    $dll = Join-Path $tests 'bin/Release/net10.0/NativeCoop.Tests.dll'
    & dotnet $dll --lean-decisions $vectors
    if ($LASTEXITCODE -ne 0) { throw 'Implementation disagrees with the model.' }
    & dotnet $dll
    if ($LASTEXITCODE -ne 0) { throw 'Companion regression tests failed.' }
} finally {
    $env:PATH = $oldPath
    $env:DOTNET_ROOT = $oldDotNet
    $env:DOTNET_CLI_HOME = $oldHome
    $env:NUGET_PACKAGES = $oldPackages
    $env:DOTNET_GENERATE_ASPNET_CERTIFICATE = $oldCert
    Pop-Location
}
