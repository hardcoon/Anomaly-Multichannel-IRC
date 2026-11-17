$ErrorActionPreference = 'Stop'
$project = Join-Path $PSScriptRoot 'pf_irc_bridge\pf_irc_bridge.csproj'
dotnet build $project --configuration Release --nologo
if ($LASTEXITCODE -ne 0) { throw 'Bridge build failed.' }
$assembly = [Reflection.Assembly]::LoadFrom((Join-Path $PSScriptRoot 'pf_irc_bridge\bin\Release\net6.0-windows\pf_irc_bridge.dll'))
$flags = [Reflection.BindingFlags] 'Instance,NonPublic,Public'
$type = $assembly.GetType('PfIrcBridge.IpcEmitter', $true)

function Emit([object] $emitter, [string[]] $fields) {
    [void] $type.GetMethod('EmitAsync', $flags).Invoke($emitter, [object[]] @(, $fields)).GetAwaiter().GetResult()
}

function Read-Replay([object] $emitter, [int] $count) {
    $name = 'pf_irc_test_queue_' + [Guid]::NewGuid().ToString('N')
    $server = [IO.Pipes.NamedPipeServerStream]::new($name, 'Out', 1, 'Byte', 'Asynchronous')
    $client = [IO.Pipes.NamedPipeClientStream]::new('.', $name, 'In', 'Asynchronous')
    $reader = $null
    $worker = $null
    try {
        $waiting = $server.WaitForConnectionAsync()
        $client.Connect(3000)
        [void] $waiting.GetAwaiter().GetResult()
        $worker = $type.GetMethod('Attach', $flags).Invoke($emitter,
            [object[]] @([long]1, $server, [string[]] @('HELLO','5'), [Threading.CancellationToken]::None))
        Emit $emitter @('MESSAGE','#test','nick','during-snapshot')
        Emit $emitter @('SESSION','active')
        [void] $type.GetMethod('CompleteSnapshot', $flags).Invoke($emitter, [object[]] @([long]1))
        Emit $emitter @('STATE','end')
        $reader = [IO.StreamReader]::new($client)
        for ($i = 0; $i -lt $count; $i++) {
            $line = $reader.ReadLineAsync().WaitAsync([TimeSpan]::FromSeconds(3)).GetAwaiter().GetResult()
            if ($null -eq $line) { throw 'Replay ended prematurely.' }
            $line
        }
    } finally {
        $emitter.Dispose()
        if ($worker) { [void] $worker.WaitAsync([TimeSpan]::FromSeconds(3)).GetAwaiter().GetResult() }
        if ($reader) { $reader.Dispose() }
        $client.Dispose()
        $server.Dispose()
    }
}

$emitter = [Activator]::CreateInstance($type, $true)
0..104 | ForEach-Object { Emit $emitter @('MESSAGE','#test','nick',"m$_") }
$lines = @(Read-Replay $emitter 103)
if ($lines[0] -notmatch '^HELLO\t5$' -or $lines[1] -notmatch '^SESSION\tactive$' -or
    $lines[2] -notmatch '\tm6$' -or $lines[100] -notmatch '\tm104$' -or
    $lines[101] -notmatch '\tduring-snapshot$' -or $lines[102] -notmatch '^STATE\tend$') {
    throw 'Replay limit, FIFO or snapshot ordering changed.'
}

$emitter = [Activator]::CreateInstance($type, $true)
$delivery = $type.GetNestedType('Delivery', [Reflection.BindingFlags] 'NonPublic')
$queue = $type.GetField('messages', $flags).GetValue($emitter)
$expired = [Activator]::CreateInstance($delivery, [object[]] @([long]0, [DateTime]::UtcNow.AddMinutes(-6),
    [string[]] @('MESSAGE','#test','nick','expired'), $true))
[void] $queue.GetType().GetMethod('Enqueue').Invoke($queue, [object[]] @($expired))
Emit $emitter @('NOTICE','#test','nick','fresh')
$lines = @(Read-Replay $emitter 5)
if ($lines[2] -notmatch '\tfresh$' -or $lines[3] -notmatch '\tduring-snapshot$' -or $lines[4] -notmatch '^STATE\tend$') {
    throw 'The five-minute message expiration or ordering changed.'
}

$session = $assembly.GetType('PfIrcBridge.IrcSession', $true)
$timeout = [Activator]::CreateInstance($assembly.GetType('PfIrcBridge.SaslTimeoutException', $true), $true)
$classification = $session.GetMethod('ClassifyConnectionFailure', [Reflection.BindingFlags] 'Static,NonPublic').Invoke(
    $null, [object[]] @($timeout, 'irc_registration'))
if ($classification.Item1 -ne 'sasl_timeout' -or -not $classification.Item2) {
    throw 'SASL timeout must be transient.'
}
Write-Host 'PASS: IPC queue releases the snapshot first, keeps 100 messages for 5 minutes, and treats a SASL timeout as retryable.'
