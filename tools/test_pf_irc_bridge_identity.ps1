$ErrorActionPreference = "Stop"

$project = Join-Path $PSScriptRoot "pf_irc_bridge\pf_irc_bridge.csproj"
$configuration = "Release"

dotnet build $project --configuration $configuration --nologo
if ($LASTEXITCODE -ne 0) {
    throw "pf_irc_bridge build failed with exit code $LASTEXITCODE."
}

$assemblyPath = Join-Path $PSScriptRoot "pf_irc_bridge\bin\$configuration\net6.0-windows\pf_irc_bridge.dll"
$assembly = [Reflection.Assembly]::LoadFrom($assemblyPath)
$staticFlags = [Reflection.BindingFlags] "Static,NonPublic,Public"
$instanceFlags = [Reflection.BindingFlags] "Instance,NonPublic,Public"
$identityType = $assembly.GetType("PfIrcBridge.DeviceIdentity", $true)
$deriveMethod = $identityType.GetMethod("Derive", $staticFlags)
$syncMethod = $identityType.GetMethod(
    "SynchronizeForTest",
    $staticFlags,
    $null,
    [Type[]] @([string], [string], [DateTime]),
    $null
)

$machineGuid = "{A8BC21D5-31D7-4F53-924C-6CA997873F42}"
$sameMachineGuid = "a8bc21d5-31d7-4f53-924c-6ca997873f42"
$otherMachineGuid = "d68ad050-cd12-4720-b66f-f1ec7781af22"
$expected = [Guid] $deriveMethod.Invoke($null, [object[]] @($machineGuid))
$same = [Guid] $deriveMethod.Invoke($null, [object[]] @($sameMachineGuid))
$different = [Guid] $deriveMethod.Invoke($null, [object[]] @($otherMachineGuid))

if ($expected -ne $same) {
    throw "MachineGuid normalization is not deterministic."
}
if ($expected -eq $different) {
    throw "Different MachineGuid values produced the same device identity."
}
if ($expected.ToString("D") -notmatch "^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$") {
    throw "Derived identity is not a valid version-4-shaped UUID: $expected"
}

$temporaryRoot = Join-Path ([IO.Path]::GetTempPath()) ("pf-irc-identity-test-" + [Guid]::NewGuid().ToString("N"))
$identityPath = Join-Path $temporaryRoot "identity.ltx"
New-Item -ItemType Directory -Path $temporaryRoot | Out-Null

function Invoke-IdentitySync {
    param(
        [Parameter(Mandatory = $true)][string] $Path,
        [Parameter(Mandatory = $true)][string] $MachineGuid,
        [Parameter(Mandatory = $true)][DateTime] $Timestamp
    )

    $arguments = [object[]]::new(3)
    $arguments[0] = [string] $Path
    $arguments[1] = [string] $MachineGuid
    $arguments[2] = [DateTime] $Timestamp
    return [bool] $syncMethod.Invoke($null, $arguments)
}

try {
    $testTime = [DateTime]::SpecifyKind([DateTime]::Parse("2026-09-22T00:00:00"), [DateTimeKind]::Utc)
    $rewritten = Invoke-IdentitySync -Path $identityPath -MachineGuid $machineGuid -Timestamp $testTime
    if (-not $rewritten) {
        throw "Missing identity file was not created."
    }
    $content = Get-Content -LiteralPath $identityPath -Raw
    if ($content -notmatch [Regex]::Escape("install_id = $($expected.ToString('D'))")) {
        throw "Created identity file contains an unexpected ID."
    }

    Set-Content -LiteralPath $identityPath -Encoding utf8 -Value @"
[identity]
install_id = 11111111-1111-4111-8111-111111111111
created_at_utc = 2026-09-01T12:34:56Z
"@
    $rewritten = Invoke-IdentitySync -Path $identityPath -MachineGuid $machineGuid -Timestamp $testTime
    $content = Get-Content -LiteralPath $identityPath -Raw
    if (-not $rewritten -or $content -notmatch [Regex]::Escape("install_id = $($expected.ToString('D'))")) {
        throw "Tampered identity file was not repaired."
    }
    if ($content -notmatch "created_at_utc = 2026-09-01T12:34:56Z") {
        throw "Repair unexpectedly discarded the original creation time."
    }

    $rewritten = Invoke-IdentitySync -Path $identityPath -MachineGuid $machineGuid -Timestamp $testTime
    if ($rewritten) {
        throw "An already-correct identity file was rewritten."
    }

    Remove-Item -LiteralPath $identityPath
    $rewritten = Invoke-IdentitySync -Path $identityPath -MachineGuid $machineGuid -Timestamp $testTime
    $content = Get-Content -LiteralPath $identityPath -Raw
    if (-not $rewritten -or $content -notmatch [Regex]::Escape("install_id = $($expected.ToString('D'))")) {
        throw "Deleted identity file was not recreated with the same ID."
    }

    $participantType = $assembly.GetType("PfIrcBridge.Participant", $true)
    $participant = [Activator]::CreateInstance($participantType, $true)
    $participantType.GetProperty("Nick", $instanceFlags).SetValue($participant, "Tester")
    $participantType.GetProperty("UserHost", $instanceFlags).SetValue($participant, "user@example.test")
    $participantType.GetProperty("Account", $instanceFlags).SetValue($participant, "registered-account")
    $nullableGuid = [Nullable[Guid]] $expected
    $participantType.GetProperty("InstallId", $instanceFlags).SetValue($participant, $nullableGuid)
    $muteIdentity = [string] $participantType.GetMethod("Identity", $instanceFlags).Invoke(
        $participant,
        [object[]] @("irc.example.test")
    )
    if ($muteIdentity -ne "install:$($expected.ToString('D'))") {
        throw "Mute identity did not prefer the stable device ID: $muteIdentity"
    }
}
finally {
    if (Test-Path -LiteralPath $temporaryRoot) {
        $resolvedTemporaryRoot = [IO.Path]::GetFullPath($temporaryRoot)
        $resolvedSystemTemp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
        if (-not $resolvedTemporaryRoot.StartsWith($resolvedSystemTemp, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to remove a test directory outside the system temporary directory."
        }
        Remove-Item -LiteralPath $resolvedTemporaryRoot -Recurse -Force
    }
}

Write-Host "PASS: deterministic device ID, file repair, deletion recovery, and mute-key priority."
