param([string]$PythonPath='python',[string]$OutputRoot='')
$ErrorActionPreference='Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'tools\irc_diagnostics\game_chat_diagnostics.ps1') -LibraryOnly -Language ru
Initialize-NetworkProbe
if (-not $OutputRoot) { $OutputRoot=Join-Path ([IO.Path]::GetTempPath()) ('chat-safety-tests-'+[Guid]::NewGuid().ToString('N')) }
[void][IO.Directory]::CreateDirectory($OutputRoot)
$script:Checks=0
function Assert([bool]$Condition,[string]$Message) { if (-not $Condition) { throw $Message }; $script:Checks++ }
$script:FakeProbeNow=[DateTime]::UtcNow
$script:Delays=[Collections.Generic.List[int]]::new()
function Get-ProbeUtcNow { return $script:FakeProbeNow }
function Wait-ProbeDelay([int]$Milliseconds) { $script:Delays.Add($Milliseconds); $script:FakeProbeNow=$script:FakeProbeNow.AddMilliseconds($Milliseconds) }
function New-TestRun([string]$Group) {
    $script:ProbeStateDirectory=Join-Path $OutputRoot $Group
    return [pscustomobject]@{Safety=$null}
}
$fixture=Join-Path $OutputRoot ('loopback-'+[Guid]::NewGuid().ToString('N'))
$start=[Diagnostics.ProcessStartInfo]::new(); $start.FileName=$PythonPath
$start.Arguments=(@('-u',(Join-Path $PSScriptRoot 'chat_diagnostics_fixture.py'),'--root',$fixture) | ForEach-Object { Quote-NativeArgument $_ }) -join ' '
$start.UseShellExecute=$false; $start.CreateNoWindow=$true; $start.WindowStyle=[Diagnostics.ProcessWindowStyle]::Hidden
$process=[Diagnostics.Process]::Start($start)
try {
    $watch=[Diagnostics.Stopwatch]::StartNew(); $ready=Join-Path $fixture 'ports.json'
    while (-not [IO.File]::Exists($ready)) { if ($process.HasExited -or $watch.Elapsed.TotalSeconds -gt 10) { throw 'Fixture did not start' }; Start-Sleep -Milliseconds 50 }
    $ports=Get-Content -LiteralPath $ready -Raw | ConvertFrom-Json
    foreach ($mode in @('ws_success','ws_text','ws_fragment','ws_legacy','ws_bad_accept','ws_bad_protocol','ws_oversize','ws_ban','ws_rate_limit')) {
        $r=[AnomalyIrcDiagnostics.NetworkProbe]::ConnectTransport('localhost','127.0.0.1',$ports.$mode,$false,$true,3000,'ws','/irc?diagnostic=1')
        if ($mode -in @('ws_success','ws_text','ws_fragment','ws_legacy')) {
            Assert ($r.Code -eq 'IRC_OK' -and $r.Wss -eq 'ok' -and $r.PongSent -and $r.QuitSent) ('WebSocket guest/ping/quit failed: '+$mode+' '+$r.Code)
        } elseif ($mode -in @('ws_bad_accept','ws_bad_protocol')) {
            Assert ($r.Code -eq 'WSS_UPGRADE_FAILED' -and $r.Irc -eq 'skip' -and -not $r.QuitSent) 'IRC sent after invalid WebSocket upgrade'
        } elseif ($mode -eq 'ws_rate_limit') {
            Assert ($r.Code -eq 'WSS_UPGRADE_FAILED' -and $r.IrcReason -eq 'CONNECTION_LIMIT' -and -not $r.QuitSent) 'HTTP rate limit did not stop before IRC commands'
        } elseif ($mode -eq 'ws_oversize') {
            Assert ($r.Code -eq 'IRC_IO_ERROR') 'Oversized WebSocket was not bounded'
        } else {
            Assert ($r.IrcReason -eq 'ACCESS_DENIED') 'WebSocket ban notice ignored'
        }
    }
    $r=[AnomalyIrcDiagnostics.NetworkProbe]::ConnectTransport('localhost','127.0.0.1',$ports.tls_untrusted,$true,$true,4000,'wss','/')
    Assert ($r.Code -eq 'TLS_CERTIFICATE' -and $r.Wss -eq 'skip' -and $r.Irc -eq 'skip' -and -not $r.QuitSent) 'WSS certificate validation bypassed'
    $r=[AnomalyIrcDiagnostics.NetworkProbe]::ConnectTransport('example.test','192.0.2.1',80,$false,$true,1000,'ws','/')
    Assert ($r.Code -eq 'CONFIG_INVALID_TRANSPORT' -and $r.Tcp -eq 'skip') 'Plain WS allowed outside loopback fixtures'
    $context=Get-DiagnosticContext -NetworkOnly
    Assert (($context.Profiles.Name -join ',') -eq 'main-1,main-2,main-3-wss') 'Fallback profiles do not match the addon'
    Assert ($context.Profiles[2].Transport -eq 'wss' -and $context.Profiles[2].Port -eq 7002 -and $context.Profiles[2].WebSocketPath -eq '/') 'Fallback WSS incorrect'
    foreach ($entry in @(
        @{transport='wss';tls='true';websocket_path='/irc?test=1';valid=$true},
        @{transport='wss';tls='false';websocket_path='/';valid=$false},
        @{transport='wss';tls='true';websocket_path="/`r`nINJECT";valid=$false},
        @{transport='wss';tls='true';websocket_path='//evil.test/';valid=$false},
        @{transport='ws';tls='false';websocket_path='/';valid=$false},
        @{tls='true';valid=$true}
    )) {
        $values=@{address='localhost';port='7002';tls=$entry.tls;transport=$entry.transport;websocket_path=$entry.websocket_path}
        $parsed=Convert-ProfileSections @{general_default=@{active_profile='test'};profile_test_default=$values} $false
        Assert (($parsed.Profiles.Count -eq 1) -eq $entry.valid) 'WSS/legacy configuration validation failed'
    }
    $run=New-TestRun 'policy'
    Assert (Start-ProbeSession $run) 'Could not start isolated guard'
    try {
        $locked=[pscustomobject]@{Safety=$null}
        Assert (-not (Start-ProbeSession $locked) -and $locked.Safety.StopReason -eq 'PROBE_STATE_UNAVAILABLE') 'Concurrent process was not blocked'
        Stop-ProbeSession $locked
        Assert (Wait-ProbeSlot $run 'one') 'First slot missing'
        $first=$run.Safety.LastAttemptUtc
        Assert (Wait-ProbeSlot $run 'two') 'Second slot missing'
        Assert (((Convert-ProbeUtc $run.Safety.LastAttemptUtc)-(Convert-ProbeUtc $first)).TotalSeconds -ge 5) 'Global delay shorter than 5 seconds'
        $run.Safety.Failures=1; $before=$script:FakeProbeNow
        Assert (Wait-ProbeSlot $run 'three') 'Failure slot missing'
        Assert (($script:FakeProbeNow-$before).TotalSeconds -ge 10) 'First failure backoff missing'
        $run.Safety.Failures=2; $before=$script:FakeProbeNow
        Assert (Wait-ProbeSlot $run 'four') 'Second failure slot missing'
        Assert (($script:FakeProbeNow-$before).TotalSeconds -ge 20) 'Repeated failure backoff missing'
        Assert (-not (Wait-ProbeSlot $run 'four') -and $run.Safety.ConnectionCount -eq 4) 'Duplicate endpoint opened twice'
        foreach ($number in 5..12) { Assert (Wait-ProbeSlot $run ('slot'+$number)) 'Slot unexpectedly denied' }
        Assert (-not (Wait-ProbeSlot $run 'thirteen') -and $run.Safety.StopReason -eq 'PROBE_ATTEMPT_LIMIT') 'Attempt cap bypassed'
    } finally { Stop-ProbeSession $run }
    $script:FakeProbeNow=$script:FakeProbeNow.AddSeconds(65)
    $restart=[pscustomobject]@{Safety=$null}
    Assert (-not (Start-ProbeSession $restart) -and $restart.Safety.StopReason -eq 'PROBE_ATTEMPT_LIMIT') 'Restart bypassed rolling attempt cap'
    Stop-ProbeSession $restart
    $run=New-TestRun 'ban'
    Assert (Start-ProbeSession $run) 'Ban guard session failed'
    try {
        $profile=[pscustomobject]@{Name='test';Host='localhost';Port=$ports.ban_notice;Tls=$false}
        $r=Invoke-SafeProbe $run $profile '127.0.0.1'
        Assert ($r.IrcReason -eq 'ACCESS_DENIED' -and $run.Safety.StopReason -eq 'PROBE_SERVER_COOLDOWN') 'Ban notice did not stop the run'
        $until=$run.Safety.BanUntilUtc
        Assert (((Convert-ProbeUtc $until)-$script:FakeProbeNow).TotalSeconds -eq 600) 'Ban cooldown differs from 10 minutes'
        $profile.Port=$ports.success
        $r=Invoke-SafeProbe $run $profile '127.0.0.1'
        Assert ($r.Tcp -eq 'skip' -and $run.Safety.ConnectionCount -eq 1) 'Another socket opened after a ban'
    } finally { Stop-ProbeSession $run }
    $script:FakeProbeNow=$script:FakeProbeNow.AddSeconds(100)
    $restart=[pscustomobject]@{Safety=$null}
    Assert (-not (Start-ProbeSession $restart) -and $restart.Safety.BanUntilUtc -eq $until -and $restart.Safety.ConnectionCount -eq 0) 'Restart bypasses or extends ban timer'
    Stop-ProbeSession $restart
    $script:FakeProbeNow=(Convert-ProbeUtc $until).AddSeconds(1)
    $restart=[pscustomobject]@{Safety=$null}
    Assert (Start-ProbeSession $restart) 'Expired ban did not permit a new run'
    Stop-ProbeSession $restart
    $restart=[pscustomobject]@{Safety=$null}
    Assert (-not (Start-ProbeSession $restart) -and $restart.Safety.StopReason -eq 'PROBE_REPEAT_COOLDOWN') 'Immediate rerun allowed'
    Stop-ProbeSession $restart
    $run=New-TestRun 'corrupt'
    [void][IO.Directory]::CreateDirectory($script:ProbeStateDirectory)
    [IO.File]::WriteAllText((Join-Path $script:ProbeStateDirectory 'probe-state.json'),'invalid JSON')
    Assert (-not (Start-ProbeSession $run) -and $run.Safety.StopReason -eq 'PROBE_STATE_UNAVAILABLE') 'Unreadable state silently disables protection'
    Stop-ProbeSession $run
    # Exercise the complete runner; no DNS or sockets leave loopback.
    function Get-ProbeProfiles { param($Context); return $script:FixtureProfiles }
    function Start-LocalWorker { param($Context,$Profiles,$RemoteAddresses,$ReportRoot); return $null }
    function Get-WebTarget { param($Context); return '' }
    $script:ProbeStateDirectory=Join-Path $OutputRoot 'runner'
    $script:FixtureProfiles=@(
        [pscustomobject]@{Name='first';Host='127.0.0.1';Port=$ports.reject;Tls=$false;Active=$true},
        [pscustomobject]@{Name='second';Host='127.0.0.1';Port=$ports.success;Tls=$false;Active=$false}
    )
    $run=Invoke-DiagnosticRun $context $OutputRoot
    Assert ($run.Safety.ConnectionCount -eq 1 -and $run.Safety.StopReason -eq 'PROBE_SERVER_COOLDOWN' -and $run.PortScan.Count -eq 0) 'Runner retries after rate limit or sweeps ports'
    Assert ((Get-ReportText $run).Contains('minimum_delay=5s')) 'Report lacks guard details'
    $before=$run.Safety.BanUntilUtc
    $again=Invoke-DiagnosticRun $context $OutputRoot
    Assert ($again.Safety.ConnectionCount -eq 0 -and $again.Tests.Count -eq 0 -and $again.Safety.BanUntilUtc -eq $before) 'Blocked runner still performs network checks'
    $wss=[pscustomobject]@{Name='main-3-wss';Host='irc.hybridirc.com';Port=7002;Tls=$true;Transport='wss';WebSocketPath='/';Active=$false;Success=$true;Suggested=$null}
    $run.Safety.StopReason=''; $run.Profiles=@($run.Profiles[0],$wss)
    $advice=@(Get-Recommendations $run) -join ' '
    Assert ($advice -match 'main-3-wss.*WSS.*7002.*TLS.*путь WSS /') 'WSS recommendation does not describe game settings'
    $script:UiLanguage='en'
    Assert ((@(Get-Recommendations $run) -join ' ') -match 'main-3-wss.*WSS.*7002.*TLS.*WSS path /') 'English WSS settings advice missing'
    Start-Sleep -Milliseconds 150
    $connections=@(Get-Content -LiteralPath (Join-Path $fixture 'connections.jsonl') | ForEach-Object { $_ | ConvertFrom-Json })
    foreach ($connection in $connections) {
        Assert (-not @($connection.commands | Where-Object { $_ -in @('JOIN','PRIVMSG','PASS','AUTHENTICATE','WRONG_WS_PATH','EMBEDDED_WS_CRLF','UNMASKED_CLIENT_FRAME','DATA_AFTER_BAD_UPGRADE') }).Count) 'Protocol/credential safety violation'
    }
    Assert (@($connections | Where-Object { $_.mode -eq 'ws_fragment' -and 'WS_PONG' -in $_.commands }).Count -eq 1) 'WebSocket control ping not answered between fragments'
    # Exercise the real production clock and sleep once, in addition to the fake-clock policy tests.
    function Get-ProbeUtcNow { return [DateTime]::UtcNow }
    function Wait-ProbeDelay([int]$Milliseconds) { Start-Sleep -Milliseconds $Milliseconds }
    $realClock=New-TestRun 'real-clock'
    Assert (Start-ProbeSession $realClock) 'Real clock guard failed to start'
    try {
        Assert (Wait-ProbeSlot $realClock 'first') 'Real clock first slot missing'
        $elapsed=[Diagnostics.Stopwatch]::StartNew()
        Assert (Wait-ProbeSlot $realClock 'second') 'Real clock second slot missing'
        Assert ($elapsed.Elapsed.TotalSeconds -ge 4.8) 'Production delay was not actually applied'
    } finally { Stop-ProbeSession $realClock }
    [IO.File]::WriteAllText((Join-Path $OutputRoot 'results.json'),(@{passed=$true;checks=$script:Checks;network='loopback only';clock='fake for guard policy';powershell=$PSVersionTable.PSVersion.ToString()} | ConvertTo-Json))
    Write-Output ('PASS: '+$script:Checks+' safety/WSS checks; PowerShell '+$PSVersionTable.PSVersion)
} finally {
    if ($run -and $run.PSObject.Properties['Safety']) { Stop-ProbeSession $run }
    [IO.File]::WriteAllText((Join-Path $fixture 'stop'),'stop')
    if (-not $process.HasExited -and -not $process.WaitForExit(2000)) { $process.Kill() }
    $process.Dispose()
}
