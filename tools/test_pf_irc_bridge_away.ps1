$ErrorActionPreference = 'Stop'
$project = Join-Path $PSScriptRoot 'pf_irc_bridge\pf_irc_bridge.csproj'
dotnet build $project --configuration Release --nologo
if ($LASTEXITCODE -ne 0) { throw 'Bridge build failed.' }
$assemblyPath = Join-Path $PSScriptRoot 'pf_irc_bridge\bin\Release\net6.0-windows\pf_irc_bridge.dll'
$assembly = [Reflection.Assembly]::LoadFrom($assemblyPath)
$staticFlags = [Reflection.BindingFlags] 'Static,Public,NonPublic'
$instanceFlags = [Reflection.BindingFlags] 'Instance,Public,NonPublic'
$settingsType = $assembly.GetType('PfIrcBridge.BridgeSettings', $true)
$load = $settingsType.GetMethod('Load', $staticFlags)
$reason = $settingsType.GetProperty('AwayMessage', $instanceFlags)
$defaults = $settingsType.GetProperty('Defaults', $staticFlags).GetValue($null)
if ($reason.GetValue($defaults) -ne 'Playing Anomaly') { throw 'Wrong default Away text.' }
$temporaryRoot = Join-Path ([IO.Path]::GetTempPath()) ('pf-amc-away-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temporaryRoot | Out-Null
$utf8 = [Text.UTF8Encoding]::new($false)
$emoji = [char]::ConvertFromUtf32(128512)
$cyrillic = [char]::ConvertFromUtf32(1071)
$cases = @(
    @{ Value=$null; Expected='Playing Anomaly' },
    @{ Value=''; Expected='Playing Anomaly' },
    @{ Value='   '; Expected='Playing Anomaly' },
    @{ Value='Playing Example Pack'; Expected='Playing Example Pack' },
    @{ Value=('Test % ' + $emoji); Expected=('Test % ' + $emoji) },
    @{ Value=('x' * 300); Expected=('x' * 300) },
    @{ Value=('x' * 301); Expected='Playing Anomaly' },
    @{ Value=($cyrillic * 150); Expected=($cyrillic * 150) },
    @{ Value=($cyrillic * 151); Expected='Playing Anomaly' },
    @{ Value=($emoji * 75); Expected=($emoji * 75) },
    @{ Value=($emoji * 76); Expected='Playing Anomaly' },
    @{ Value="Playing`tBad"; Expected='Playing Anomaly' },
    @{ Value=('Playing' + [char]0 + 'Bad'); Expected='Playing Anomaly' }
)
$index = 0
foreach ($case in $cases) {
    $index++
    $path = Join-Path $temporaryRoot ($index.ToString() + '.ltx')
    $config = "[bridge]`n"
    if ($null -ne $case.Value) { $config += 'away_message = ' + $case.Value + "`n" }
    [IO.File]::WriteAllText($path, $config, $utf8)
    $loadArguments = [object[]]::new(1)
    $loadArguments[0] = [string] $path
    $settings = $load.Invoke($null, $loadArguments)
    if ($reason.GetValue($settings) -ne $case.Expected) { throw ('Away config case failed: ' + $index) }
}

# Exercise the actual command writer, including repeat suppression and Online.
$profileType = $assembly.GetType('PfIrcBridge.ConnectionProfile', $true)
$arguments = [object[]] @([string[]] @('CONNECT','127.0.0.1','6667','false','utf-8','Tester',
    '11111111-1111-4111-8111-111111111111','1','#test','','false',''), $null, $null)
if (-not $profileType.GetMethod('TryParse', $staticFlags).Invoke($null, $arguments)) { throw 'Invalid test profile.' }
$casePath = Join-Path $temporaryRoot 'custom.ltx'
[IO.File]::WriteAllText($casePath, "[bridge]`naway_message = Playing Example Pack`n", $utf8)
$loadArguments = [object[]]::new(1)
$loadArguments[0] = [string] $casePath
$settings = $load.Invoke($null, $loadArguments)
$copy = $settingsType.GetConstructor($instanceFlags, $null, [Type[]] @($settingsType), $null).Invoke([object[]] @($settings))
if ($reason.GetValue($copy) -ne 'Playing Example Pack') { throw 'Settings copy lost Away text.' }
$sessionType = $assembly.GetType('PfIrcBridge.IrcSession', $true)
$emitter = [Func[string[],Threading.Tasks.Task]] { param($fields) [Threading.Tasks.Task]::CompletedTask }
$session = [Activator]::CreateInstance($sessionType, $instanceFlags, $null,
    [object[]] @($arguments[1], $copy, $emitter), $null)
$stream = [IO.MemoryStream]::new()
$writer = [IO.StreamWriter]::new($stream, $utf8, 4096, $true)
$writer.NewLine = "`r`n"
$writer.AutoFlush = $true
try {
    $sessionType.GetField('writer', $instanceFlags).SetValue($session, $writer)
    $sessionType.GetField('registered', $instanceFlags).SetValue($session, $true)
    $apply = $sessionType.GetMethod('ApplyPresenceAsync', $instanceFlags)
    foreach ($away in @($true, $true, $false)) {
        $task = $apply.Invoke($session, [object[]] @($away, [Threading.CancellationToken]::None))
        [void] $task.GetAwaiter().GetResult()
    }
    if ($utf8.GetString($stream.ToArray()) -ne "AWAY :Playing Example Pack`r`nAWAY`r`n") {
        throw 'Unexpected outgoing Away/Online commands.'
    }
} finally { $writer.Dispose(); $stream.Dispose() }
Write-Host 'PASS: 13 Away config cases, UTF-8 byte limits, safe fallback, settings copy, exact Away/Online output and repeat suppression.'
