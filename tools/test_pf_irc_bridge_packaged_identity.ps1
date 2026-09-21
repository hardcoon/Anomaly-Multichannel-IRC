$ErrorActionPreference = "Stop"

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$executable = Join-Path $repositoryRoot "bin\pf_irc_bridge.exe"
if (-not (Test-Path -LiteralPath $executable)) {
    throw "Packaged bridge executable was not found: $executable"
}

$temporaryRoot = Join-Path ([IO.Path]::GetTempPath()) ("pf-irc-live-test-" + [Guid]::NewGuid().ToString("N"))
$identityPath = Join-Path $temporaryRoot "identity.ltx"
$logPath = Join-Path $temporaryRoot "bridge.log"
New-Item -ItemType Directory -Path $temporaryRoot | Out-Null

function Invoke-BridgeIdentityRun {
    param([switch] $SendTamperedConnect)

    $pipeName = "pf_irc_chat_" + [Guid]::NewGuid().ToString("N")
    $process = Start-Process -FilePath $executable -ArgumentList @(
        "--pipe", $pipeName,
        "--identity", $identityPath,
        "--log", $logPath
    ) -WindowStyle Hidden -PassThru
    try {
        $pipe = [IO.Pipes.NamedPipeClientStream]::new(
            ".", $pipeName, [IO.Pipes.PipeDirection]::InOut, [IO.Pipes.PipeOptions]::None)
        try {
            $pipe.Connect(8000)
            $reader = [IO.StreamReader]::new($pipe, [Text.UTF8Encoding]::new($false), $false, 1024, $true)
            $writer = [IO.StreamWriter]::new($pipe, [Text.UTF8Encoding]::new($false), 1024, $true)
            $writer.NewLine = "`n"
            $writer.AutoFlush = $true
            $hello = $reader.ReadLine()
            if (-not $hello.StartsWith("HELLO`t5`t")) {
                throw "Unexpected bridge greeting: $hello"
            }
            if ($SendTamperedConnect) {
                $connect = @(
                    "CONNECT", "127.0.0.1", "1", "false", "utf-8", "Tester",
                    "11111111-1111-4111-8111-111111111111", "1",
                    "#identity-test", "", "false", ""
                ) -join "`t"
                $writer.WriteLine($connect)
            }
            $writer.WriteLine("QUIT")
        }
        finally {
            $pipe.Dispose()
        }
        if (-not $process.WaitForExit(8000)) {
            $process.Kill($true)
            throw "Bridge did not exit after QUIT."
        }
        if ($process.ExitCode -ne 0) {
            throw "Bridge exited with code $($process.ExitCode)."
        }
    }
    finally {
        $process.Dispose()
    }
}

try {
    Invoke-BridgeIdentityRun -SendTamperedConnect
    $first = (Select-String -LiteralPath $identityPath -Pattern "^install_id\s*=\s*(.+)$").Matches[0].Groups[1].Value.Trim()
    [void] [Guid]::Parse($first)

    Set-Content -LiteralPath $identityPath -Encoding utf8 -Value @"
[identity]
install_id = 11111111-1111-4111-8111-111111111111
created_at_utc = 2026-09-01T00:00:00Z
"@
    Invoke-BridgeIdentityRun
    $second = (Select-String -LiteralPath $identityPath -Pattern "^install_id\s*=\s*(.+)$").Matches[0].Groups[1].Value.Trim()
    if ($second -ne $first) {
        throw "Bridge failed to restore the same ID: $first -> $second"
    }

    $syncEvents = (Get-Content -LiteralPath $logPath | Select-String -Pattern "identity_sync").Count
    if ($syncEvents -lt 2) {
        throw "Identity synchronization was not logged for both starts."
    }
    $overrides = (Get-Content -LiteralPath $logPath | Select-String -Pattern "identity_input_overridden").Count
    if ($overrides -lt 1) {
        throw "The packaged bridge did not override the tampered CONNECT identity."
    }
    $version = (Get-Item -LiteralPath $executable).VersionInfo.FileVersion
    Write-Host "PASS: packaged bridge created, repaired, and enforced the same device ID; pipe handshake succeeded; version $version."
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
