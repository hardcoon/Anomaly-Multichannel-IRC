$ErrorActionPreference = "Stop"

$project = Join-Path $PSScriptRoot "pf_irc_bridge\pf_irc_bridge.csproj"
$configuration = "Release"

dotnet build $project --configuration $configuration --nologo
if ($LASTEXITCODE -ne 0) {
    throw "pf_irc_bridge build failed with exit code $LASTEXITCODE."
}

$assemblyPath = Join-Path $PSScriptRoot "pf_irc_bridge\bin\$configuration\net6.0-windows\pf_irc_bridge.dll"
$assembly = [Reflection.Assembly]::LoadFrom($assemblyPath)
$instanceFlags = [Reflection.BindingFlags] "Instance,NonPublic,Public"
$emitterType = $assembly.GetType("PfIrcBridge.Program+IpcEmitter", $true)
$bufferedEventType = $emitterType.GetNestedType("BufferedEvent", [Reflection.BindingFlags] "NonPublic")
$emitMethod = $emitterType.GetMethod("EmitAsync", $instanceFlags)
$attachMethod = $emitterType.GetMethod("AttachAsync", $instanceFlags)
$flushMethod = $emitterType.GetMethod("FlushBufferedAsync", $instanceFlags)

function Wait-BridgeTask([object] $task) {
    [void] $task.GetAwaiter().GetResult()
}

function New-Emitter {
    return [Activator]::CreateInstance($emitterType, $true)
}

function Send-Event([object] $emitter, [string[]] $fields) {
    Wait-BridgeTask ($emitMethod.Invoke($emitter, [object[]] @(, $fields)))
}

function Attach-Capture([object] $emitter, [long] $clientId, [IO.StreamWriter] $writer) {
    Wait-BridgeTask ($attachMethod.Invoke(
        $emitter,
        [object[]] @($clientId, $writer, $null, [Threading.CancellationToken]::None)
    ))
}

function Flush-Capture([object] $emitter, [long] $clientId) {
    Wait-BridgeTask ($flushMethod.Invoke(
        $emitter,
        [object[]] @($clientId, [Threading.CancellationToken]::None)
    ))
}

function New-Capture {
    $stream = [IO.MemoryStream]::new()
    $writer = [IO.StreamWriter]::new($stream, [Text.UTF8Encoding]::new($false), 4096, $true)
    $writer.NewLine = "`n"
    $writer.AutoFlush = $true
    return [pscustomobject] @{ Stream = $stream; Writer = $writer }
}

function Read-Capture([object] $capture) {
    $capture.Writer.Flush()
    $capture.Stream.Position = 0
    $reader = [IO.StreamReader]::new(
        $capture.Stream,
        [Text.UTF8Encoding]::new($false),
        $false,
        4096,
        $true
    )
    $text = $reader.ReadToEnd()
    $reader.Dispose()
    return @($text -split "`n" | ForEach-Object { $_.TrimEnd("`r") } | Where-Object { $_ })
}

# The oldest five of 105 queued messages must be discarded.
$emitter = New-Emitter
0..104 | ForEach-Object {
    Send-Event $emitter ([string[]] @("MESSAGE", "#test", "nick", "m$_"))
}
$capture = New-Capture
Attach-Capture $emitter 1 $capture.Writer
Flush-Capture $emitter 1
$lines = @(Read-Capture $capture)
if ($lines.Count -ne 100 -or $lines[0] -notmatch "m5$" -or $lines[-1] -notmatch "m104$") {
    throw "Queue limit/FIFO test failed."
}

# Inject a six-minute-old entry so the five-minute expiration can be tested instantly.
$emitter = New-Emitter
$queue = $emitterType.GetField("bufferedEvents", $instanceFlags).GetValue($emitter)
$expired = [Activator]::CreateInstance(
    $bufferedEventType,
    [object[]] @(
        [DateTime]::UtcNow.AddMinutes(-6),
        [string[]] @("MESSAGE", "#test", "nick", "expired")
    )
)
[void] $queue.GetType().GetMethod("Enqueue").Invoke($queue, [object[]] @($expired))
Send-Event $emitter ([string[]] @("MESSAGE", "#test", "nick", "fresh"))
$capture = New-Capture
Attach-Capture $emitter 2 $capture.Writer
Flush-Capture $emitter 2
$lines = @(Read-Capture $capture)
if ($lines.Count -ne 1 -or $lines[0] -notmatch "fresh$") {
    throw "Queue expiration test failed."
}

# A message received while the resume snapshot is being sent must stay behind the backlog.
$emitter = New-Emitter
Send-Event $emitter ([string[]] @("MESSAGE", "#test", "nick", "before_attach"))
$capture = New-Capture
Attach-Capture $emitter 3 $capture.Writer
Send-Event $emitter ([string[]] @("HELLO", "5", "123", "456"))
Send-Event $emitter ([string[]] @("MESSAGE", "#test", "nick", "during_snapshot"))
Flush-Capture $emitter 3
$lines = @(Read-Capture $capture)
if (
    $lines.Count -ne 3 -or
    $lines[0] -notmatch "^HELLO" -or
    $lines[1] -notmatch "before_attach$" -or
    $lines[2] -notmatch "during_snapshot$"
) {
    throw "Queue replay-order test failed."
}

Write-Host "PASS: limit=100, ttl=5m, FIFO replay order preserved."
