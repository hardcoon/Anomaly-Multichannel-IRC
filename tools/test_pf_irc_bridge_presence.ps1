param(
    [string] $Executable,
    [switch] $Baseline
)

$ErrorActionPreference = "Stop"
if ([string]::IsNullOrWhiteSpace($Executable)) {
    $Executable = Join-Path (Split-Path -Parent $PSScriptRoot) "bin\pf_irc_bridge.exe"
}
$Executable = (Resolve-Path -LiteralPath $Executable).Path
$project = Join-Path $PSScriptRoot "pf_irc_bridge_presence_tests\PresenceRegression.csproj"
$arguments = @("run", "--project", $project, "--configuration", "Release", "--", $Executable)
if ($Baseline) { $arguments += "--baseline" }
& dotnet @arguments
if ($LASTEXITCODE -ne 0) {
    throw "Packaged bridge presence tests failed with exit code $LASTEXITCODE."
}
