$ErrorActionPreference = "Stop"

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$project = Join-Path $PSScriptRoot "pf_irc_bridge\pf_irc_bridge.csproj"
$buildRoot = Join-Path $PSScriptRoot ".build\pf_irc_bridge"
$publishRoot = Join-Path $buildRoot "publish"
$target = Join-Path $repositoryRoot "bin\pf_irc_bridge.exe"

New-Item -ItemType Directory -Path $publishRoot -Force | Out-Null

dotnet publish $project `
    --configuration Release `
    --runtime win-x64 `
    --self-contained true `
    --output $publishRoot `
    --nologo `
    -p:PublishSingleFile=true `
    -p:IncludeNativeLibrariesForSelfExtract=true `
    -p:EnableCompressionInSingleFile=true `
    -p:DebugType=None `
    -p:DebugSymbols=false

if ($LASTEXITCODE -ne 0) {
    throw "pf_irc_bridge publish failed with exit code $LASTEXITCODE."
}

$published = Join-Path $publishRoot "pf_irc_bridge.exe"
if (-not (Test-Path -LiteralPath $published)) {
    throw "Published bridge executable was not found: $published"
}

$replacedRunningImage = $false
try {
    Copy-Item -LiteralPath $published -Destination $target -Force
}
catch [IO.IOException] {
    # Windows can keep the running image open for writes while still allowing a rename.
    # Preserve that mapped image and put the new executable at the normal add-on path.
    $backup = "$target.bak"
    if (Test-Path -LiteralPath $backup) {
        throw "The bridge is running and the fallback path already exists: $backup. Close the game and run the build again."
    }
    Move-Item -LiteralPath $target -Destination $backup
    try {
        Copy-Item -LiteralPath $published -Destination $target
        $replacedRunningImage = $true
    }
    catch {
        if (-not (Test-Path -LiteralPath $target) -and (Test-Path -LiteralPath $backup)) {
            Move-Item -LiteralPath $backup -Destination $target
        }
        throw
    }
}

$result = Get-Item -LiteralPath $target
Write-Host ("Updated {0} ({1} bytes, version {2})." -f $result.FullName, $result.Length, $result.VersionInfo.FileVersion)
if ($replacedRunningImage) {
    Write-Warning "The running process still uses the previous image. Restart the game to activate the new bridge; the preserved .bak file can then be removed."
}
