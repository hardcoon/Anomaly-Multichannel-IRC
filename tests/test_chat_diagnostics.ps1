param([string]$PythonPath='python',[string]$OutputRoot='')
$ErrorActionPreference='Stop'
$repository=Split-Path -Parent $PSScriptRoot
$utility=Join-Path $repository 'tools\irc_diagnostics\game_chat_diagnostics.ps1'
. $utility -LibraryOnly -Language ru
Initialize-NetworkProbe
if (-not $OutputRoot) { $OutputRoot=Join-Path ([IO.Path]::GetTempPath()) ('chat-diagnostics-tests-'+[Guid]::NewGuid().ToString('N')) }
[void][IO.Directory]::CreateDirectory($OutputRoot)
$script:Checks=0
function Assert([bool]$Condition,[string]$Message) { if (-not $Condition) { throw $Message }; $script:Checks++ }
function Write-Config([string]$Path,[string]$Text) { [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path)); [IO.File]::WriteAllText($Path,$Text,[Text.UTF8Encoding]::new($true)) }

$fixture=Join-Path $OutputRoot ('loopback-'+[Guid]::NewGuid().ToString('N'))
$arguments=@('-u',(Join-Path $PSScriptRoot 'chat_diagnostics_fixture.py'),'--root',$fixture)
$start=[Diagnostics.ProcessStartInfo]::new(); $start.FileName=$PythonPath
$start.Arguments=($arguments | ForEach-Object { Quote-NativeArgument $_ }) -join ' '
$start.UseShellExecute=$false; $start.CreateNoWindow=$true; $start.WindowStyle=[Diagnostics.ProcessWindowStyle]::Hidden
$process=[Diagnostics.Process]::Start($start)
try {
    $ready=Join-Path $fixture 'ports.json'; $watch=[Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $ready)) { if ($process.HasExited -or $watch.Elapsed.TotalSeconds -gt 10) { throw 'Loopback fixtures did not start.' }; Start-Sleep -Milliseconds 50 }
    $ports=Get-Content -LiteralPath $ready -Raw | ConvertFrom-Json
    $r=[AnomalyIrcDiagnostics.NetworkProbe]::Resolve('localhost',1000)
    Assert ($r.Code -eq 'DNS_OK' -and $r.Addresses.Count -gt 0) 'DNS literal/local lookup failed.'
    $r=[AnomalyIrcDiagnostics.NetworkProbe]::Resolve('127.0.0.1',1000)
    Assert ($r.Addresses[0] -eq '127.0.0.1') 'IPv4 literal handling failed.'
    $r=[AnomalyIrcDiagnostics.NetworkProbe]::Resolve('::1',1000)
    Assert ($r.Addresses[0] -eq '::1') 'IPv6 literal handling failed.'
    foreach ($mode in @('success','nick_retry','reject','silent','oversize')) {
        $timeout=if ($mode -eq 'silent') {300} else {3000}
        $r=[AnomalyIrcDiagnostics.NetworkProbe]::Connect('localhost','127.0.0.1',[int]$ports.$mode,$false,$true,$timeout)
        switch ($mode) {
            'success' { Assert ($r.Code -eq 'IRC_OK') 'Welcome was not accepted.'; Assert $r.PongSent 'PING was not answered.'; Assert $r.QuitSent 'QUIT was not sent.' }
            'nick_retry' { Assert ($r.Code -eq 'IRC_OK' -and $r.NickRetried) '433 nickname retry failed.' }
            'reject' { Assert ($r.Code -eq 'IRC_REJECTED' -and $r.IrcReason -eq 'CONNECTION_LIMIT') 'Server refusal classification failed.' }
            'silent' { Assert ($r.Code -eq 'IRC_TIMEOUT') 'Silent IRC peer did not time out.' }
            'oversize' { Assert ($r.Code -eq 'IRC_REPLY_LIMIT') 'Oversize reply was not bounded.' }
        }
    }
    $r=[AnomalyIrcDiagnostics.NetworkProbe]::Connect('localhost','127.0.0.1',[int]$ports.tls_untrusted,$true,$true,4000)
    Assert ($r.Code -eq 'TLS_CERTIFICATE') 'Untrusted certificate was not rejected.'
    Assert ($r.CertificateErrors -ne 'None' -and $r.Irc -eq 'skip') 'Account data sent before certificate validation.'
    $r=[AnomalyIrcDiagnostics.NetworkProbe]::CheckWeb(('http://127.0.0.1:'+$ports.web_503+'/'),1000)
    Assert ($r -eq 'HTTP_503') 'HTTP failure was mistaken for a connection failure.'
    $unused=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0); $unused.Start(); $closed=$unused.LocalEndpoint.Port; $unused.Stop()
    $r=[AnomalyIrcDiagnostics.NetworkProbe]::Connect('localhost','127.0.0.1',$closed,$false,$true,4000)
    Assert ($r.Code -eq 'TCP_REFUSED') 'Refused TCP connection classification failed.'
    $scanWatch=[Diagnostics.Stopwatch]::StartNew()
    $scan=[AnomalyIrcDiagnostics.NetworkProbe]::ScanPorts([string[]]@('127.0.0.1','127.0.0.1','127.0.0.1'),[int[]]@([int]$ports.success,$closed,[int]$ports.reject),1000,5000)
    Assert ($scan.Count -eq 3 -and $scan[0].Code -eq 'TCP_OK' -and $scan[1].Tcp -eq 'error' -and $scan[1].Code -in @('TCP_REFUSED','TCP_TIMEOUT') -and $scan[2].Code -eq 'TCP_OK') ('Port survey lost endpoint order or confused TCP and IRC refusal: '+($scan | ConvertTo-Json -Compress))
    Assert ($scanWatch.ElapsedMilliseconds -ge 900) 'Port survey flooded one address instead of pacing attempts.'
    $scan=[AnomalyIrcDiagnostics.NetworkProbe]::ScanPorts([string[]]@('127.0.0.1'),[int[]]@([int]$ports.success),1000,0)
    Assert ($scan[0].Code -eq 'TIME_BUDGET' -and $scan[0].Tcp -eq 'skip') 'Skipped port survey was presented as a network failure.'
    $plainPorts=@(Get-HybridPlainPorts)
    Assert ($plainPorts.Count -eq 11 -and (@($plainPorts | Sort-Object) -join ',') -eq (@(@(6660..6669)+7000 | Sort-Object) -join ',')) 'Official plaintext port list is incomplete or contains duplicates.'
    Assert (6697 -notin $plainPorts) 'TLS listener was included in the plaintext port list.'
    Assert ((@(Select-ProbeAddresses 'ipv4.hybridirc.com' @('192.0.2.1','::1')) -join ',') -eq '192.0.2.1') 'IPv4-only target used IPv6.'
    Assert ((@(Select-ProbeAddresses 'ipv6.hybridirc.com' @('192.0.2.1','::1')) -join ',') -eq '::1') 'IPv6-only target silently fell back to IPv4.'
    Assert (@(Select-ProbeAddresses 'ipv6.hybridirc.com' @('192.0.2.1')).Count -eq 0) 'Missing AAAA address was presented as a valid IPv6 target.'
    $myProfile=[pscustomobject]@{Name='myprofile';Host='nexus.hybridirc.com';Port=6697;Tls=$true;Active=$true;Valid=$true;Success=$false;Suggested=$null}
    $profileContext=[pscustomobject]@{Profiles=@($myProfile)}
    $probeProfiles=@(Get-ProbeProfiles $profileContext)
    Assert ($probeProfiles.Count -eq 4 -and $profileContext.Profiles.Count -eq 1) 'Diagnostic alternatives overwrote actual configured profiles.'
    foreach ($domain in @('sirius.hybridirc.com','ipv4.hybridirc.com','ipv6.hybridirc.com')) {
        $candidate=@($probeProfiles | Where-Object { $_.Host -eq $domain })
        Assert ($candidate.Count -eq 1 -and $candidate[0].Port -eq 6697 -and $candidate[0].Tls -and -not $candidate[0].Active) 'Additional domain missing or configured with an invalid transport.'
        Assert ((Get-AdviceProfileName $candidate[0]) -eq 'myprofile') 'Additional address instructions point to a nonexistent profile.'
    }
    $alreadyPresent=[pscustomobject]@{Profiles=@($myProfile,[pscustomobject]@{Name='own';Host='sirius.hybridirc.com';Port=6697;Tls=$true;Active=$false})}
    Assert (@(Get-ProbeProfiles $alreadyPresent | Where-Object { $_.Host -eq 'sirius.hybridirc.com' }).Count -eq 1) 'An already configured domain was added twice.'
    $unrelated=[pscustomobject]@{Profiles=@([pscustomobject]@{Name='other';Host='other.example.test';Port=6697;Tls=$true;Active=$true})}
    Assert (@(Get-ProbeProfiles $unrelated).Count -eq 1) 'Unrelated IRC installation unexpectedly scanned HybridIRC.'
    $surveyProfile=[pscustomobject]@{Name='survey';Host='nexus.hybridirc.com';Port=[int]$ports.success;Tls=$true;Active=$true;Addresses=@('127.0.0.1');Success=$false;Suggested=$null;GuestAlternative=$null}
    $surveyRun=[pscustomobject]@{Profiles=@($surveyProfile);Tests=[Collections.Generic.List[object]]::new();PortScan=@()}
    Invoke-PortSurvey $surveyRun @([int]$ports.success,$closed)
    Assert ($surveyRun.PortScan.Count -eq 2 -and $surveyRun.Tests.Count -eq 2) 'Port survey duplicated or dropped a configured endpoint.'
    Assert ((Find-PortSurveyResult $surveyRun $surveyProfile '127.0.0.1' $closed).Tcp -eq 'error') 'Survey lookup returned the wrong endpoint.'
    $beforeTests=$surveyRun.Tests.Count
    Test-PlainAlternatives $surveyRun $surveyProfile '127.0.0.1' @($closed)
    Assert ($surveyRun.Tests.Count -eq $beforeTests -and $null -eq $surveyProfile.GuestAlternative) 'A closed surveyed port was retried as a guest alternative.'
    Assert (Test-PortFilter @('Any') @(6697)) 'Any port filter failed.'
    Assert (Test-PortFilter @('6660-6699') @(6697)) 'Port range filter failed.'
    Assert (-not (Test-PortFilter @('6667') @(6697))) 'Unrelated port filter matched.'
    Assert ((Test-AddressScope @('10.0.0.0/8') @('10.2.1.4')) -eq 'yes') 'IPv4 CIDR match failed.'
    Assert ((Test-AddressScope @('10.0.0.0/8') @('192.0.2.1')) -eq 'no') 'Unrelated IPv4 address matched.'
    Assert ((Test-AddressScope @('2001:db8::/32') @('2001:db8::1')) -eq 'yes') 'IPv6 CIDR match failed.'
    Assert ((Test-AddressScope @('Internet') @('192.0.2.1')) -eq 'unknown') 'Unknown firewall scope was treated as confirmed.'
    Assert ((Quote-NativeArgument 'C:\Path With Space\file.ps1') -eq '"C:\Path With Space\file.ps1"') 'Native path quoting failed.'
    Assert ((Quote-NativeArgument '') -eq '""') 'Empty argument quoting failed.'

    $originalEntry=$script:EntryPath; $originalGame=$GameRoot; $originalAddon=$AddonRoot; $originalOutput=$OutputDirectory
    function Start-Process {
        param($FilePath,$Verb,$ArgumentList,$WindowStyle,$ErrorAction)
        $script:CapturedElevation=@{FilePath=$FilePath;Verb=$Verb;ArgumentList=$ArgumentList;WindowStyle=$WindowStyle}
    }
    try {
        $script:EntryPath='C:\Проверка чата & путь\game_chat_diagnostics.ps1'
        $GameRoot='C:\Игра с пробелами'; $AddonRoot='C:\Моды & тест'; $OutputDirectory='C:\Отчёты'
        Assert (Start-ElevatedDiagnostics) 'Administrator relaunch did not complete its mocked request.'
        Assert ($script:CapturedElevation.Verb -eq 'RunAs' -and $script:CapturedElevation.WindowStyle -eq 'Normal') 'UAC/visible console launch flags missing.'
        Assert ($script:CapturedElevation.ArgumentList -match '-STA.*-File "C:\\Проверка чата & путь\\game_chat_diagnostics.ps1"') 'Unicode/spaces administrator script path was not quoted.'
        Assert ($script:CapturedElevation.ArgumentList -match '-GameRoot "C:\\Игра с пробелами" -AddonRoot "C:\\Моды & тест"') 'Selected folders lost during administrator relaunch.'
    } finally {
        Remove-Item Function:\Start-Process
        $script:EntryPath=$originalEntry; $GameRoot=$originalGame; $AddonRoot=$originalAddon; $OutputDirectory=$originalOutput
    }

    $install=Join-Path $OutputRoot ('Игра с пробелами [тест] & path-'+[Guid]::NewGuid().ToString('N').Substring(0,8))
    $profilePath=Join-Path $install 'gamedata\configs\pf_irc_chat_profiles.ltx'
    $config="[general_default]`r`nactive_profile = backup`r`nui_language = ru`r`n[profile_primary_default]`r`naddress = localhost`r`nport = $($ports.success)`r`ntls = false`r`nnick = PrivateNickname`r`n[channels_primary_default]`r`nkey_1 = SECRET_CHANNEL_CANARY`r`n[profile_backup_default]`r`naddress = 127.0.0.1`r`nport = $($ports.success)`r`ntls = false`r`n"
    Write-Config $profilePath $config
    Write-Config (Join-Path $install 'fsgame.ltx') '$app_data_root$ = true | false | $fs_root$ | appdata\'
    $context=Get-DiagnosticContext $install $install
    Assert ($context.Source -eq 'bundled' -and $context.Profiles.Count -eq 2) 'Addon configuration discovery failed.'
    Assert ($context.Profiles[0].Name -eq 'backup' -and $context.Profiles[0].Active) 'Active profile order failed.'
    Assert (-not (($context | ConvertTo-Json -Depth 8) -match 'SECRET_CHANNEL_CANARY|PrivateNickname')) 'Unneeded credentials/nickname collected.'
    Assert ($context.DataRoot.TrimEnd('\') -eq (Join-Path $install 'appdata').TrimEnd('\')) 'fsgame appdata alias failed.'
    $savedPath=Join-Path $install 'appdata\pf_irc_chat_multichannel\profiles.ltx'
    Write-Config $savedPath "[general]`nactive_profile = custom`n[profile_custom]`naddress = localhost`nport = $($ports.success)`ntls = false`n"
    $contextSaved=Get-DiagnosticContext $install $install
    Assert ($contextSaved.Source -eq 'saved' -and $contextSaved.Profiles[0].Name -eq 'custom') 'Saved player profile selection failed.'
    Assert ([IO.File]::ReadAllText($savedPath).Contains('active_profile = custom')) 'Saved settings modified.'
    Write-Config $profilePath ($config.Replace('port = '+$ports.success,'port = invalid'))
    $parsed=Convert-ProfileSections (Read-ProfileFile $profilePath) $false
    Assert ($parsed.Issues.Count -eq 2 -and $parsed.Profiles.Count -eq 0) 'Invalid ports silently defaulted.'
    Write-Config $profilePath $config
    $duplicate=Join-Path $OutputRoot 'duplicate.ltx'; Write-Config $duplicate "[general_default]`n[general_default]"
    $failed=$false; try { Read-ProfileFile $duplicate | Out-Null } catch { $failed=$true }
    Assert $failed 'Duplicate sections were accepted.'

    $log=Join-Path $OutputRoot 'bridge.log'
    $private='email@example.test SECRET_CHANNEL_CANARY PASSWORD_CANARY 12345678-1234-1234-1234-123456789abc'
    Write-Config $log ("2026-10-30T07:00:00.000Z pid=123 event=identity_sync source=PRIVATE_SOURCE "+$private+"`n2026-10-30T07:00:01.000Z pid=123 event=irc_rx PRIVMSG "+$private+"`n2026-10-30T07:00:02.000Z pid=123 event=connection_blocked code=sasl_failed detail="+$private)
    $safe=@(Read-SafeLogSummary $log)
    Assert ($safe.Count -eq 1 -and $safe[0].Code -eq 'sasl_failed') 'Safe log event selection failed.'
    Assert (-not (($safe | ConvertTo-Json) -match 'CANARY|example.test|PRIVATE_SOURCE|12345678')) 'Private log content escaped.'
    $masked=Protect-Text 'C:\Users\OtherPerson\x mail@example.test password=PASSWORD_CANARY key_1=SECRET_CHANNEL_CANARY id_12345678-1234-1234-1234-123456789abc'
    Assert (-not ($masked -match 'OtherPerson|mail@|PASSWORD_CANARY|SECRET_CHANNEL_CANARY|12345678')) 'Text redaction failed.'

    $healthy=[pscustomobject]@{Name='primary';Host='example.test';Port=6697;Tls=$true;Active=$true;Success=$true;Suggested=$null}
    $backup=[pscustomobject]@{Name='backup';Host='backup.example.test';Port=6697;Tls=$true;Active=$false;Success=$true;Suggested=$null}
    $fakeLocal=[pscustomobject]@{Programs=@();Services=@();Drivers=@();Adapters=@();FirewallRules=@([pscustomobject]@{Name='Possible rule'});FirewallProfiles=@();Status='ok';FirewallComplete=$true;Os='Test';Notes=@();Antivirus=@();Proxy=$false}
    $run=[pscustomobject]@{Version='test';Time='2026-10-30T07:00:00Z';Admin=$false;Context=$context;Profiles=@($healthy,$backup);Tests=@();Logs=@();Local=$fakeLocal;Elapsed=0;Comparison=@();ReportPath=''}
    $advice=@(Get-Recommendations $run)
    Assert (-not (($advice -join ' ') -match 'wf.msc|Создать правило')) 'Firewall changes suggested for successful connection.'
    $healthy.Success=$false
    $advice=@(Get-Recommendations $run)
    Assert (($advice -join ' ') -match 'Вкладка с игровым чатом.*backup') 'Tested backup profile instruction missing.'
    Assert (($advice -join ' ') -match 'wf.msc') 'Matching firewall guidance missing after failure.'
    $healthy.Suggested=[pscustomobject]@{Name='primary';Host='example.test';Port=6697;Tls=$true;Success=$true}
    $advice=@(Get-Recommendations $run)
    Assert (($advice -join ' ') -match 'выберите «primary».*6697.*включён') 'Tested port/TLS correction instruction missing.'
    $run.Logs=@([pscustomobject]@{Code='sasl_unavailable';Event='connection_blocked';Time='';Stage='irc_registration'})
    $advice=@(Get-Recommendations $run)
    Assert (($advice -join ' ') -notmatch 'проверьте логин и пароль') 'SASL unavailable mistaken for an invalid password.'
    Assert (($advice -join ' ') -match 'не поддержал его') 'SASL service instruction missing.'
    $run.Logs=$safe
    $script:UiLanguage='ru'; $ru=Get-ReportText $run
    Assert ($ru -match 'Вкладка с игровым чатом' -and $ru -notmatch 'КПК → IRC') 'Russian game-tab name incorrect.'
    $script:UiLanguage='en'; $en=Get-ReportText $run
    Assert ($en -match 'Game chat tab' -and $en -notmatch 'PDA → IRC') 'English game-tab name incorrect.'
    Assert (-not (($ru+$en) -match 'CANARY|PrivateNickname|email@example.test|12345678')) 'Private input in generated report.'
    $script:UiLanguage='ru'

    $oldContext=$run.Context; $oldPaths=$context.BridgePaths
    $context.BridgePaths=@('C:\Test\bin\pf_irc_bridge.exe')
    $healthy.Success=$true; $run.Logs=@()
    $verdict=Get-RunVerdict $run
    Assert ($verdict.Status -eq 'ok' -and $verdict.Title -eq 'Чат работает исправно') 'Healthy addon verdict is unclear.'
    Assert ($verdict.Reasons.Count -eq 0) 'Possible firewall rule was treated as a confirmed failure.'
    $healthy.Success=$false
    Assert ((Get-RunVerdict $run).Status -eq 'error') 'Working backup concealed the failed active profile.'
    $healthy.Success=$true; $run.Logs=$safe
    Assert ((Get-RunVerdict $run).Status -eq 'error') 'Account refusal concealed by a successful guest probe.'
    $run.Logs=@($safe)+@([pscustomobject]@{Event='account_authenticated';Code='';Time='';Stage=''})
    Assert ((Get-RunVerdict $run).Status -eq 'ok') 'Successful account sign-in did not clear the old account refusal.'
    Assert (-not ((Get-Recommendations $run) -join ' ' -match 'проверьте логин и пароль')) 'Stale password failure remains in recommendations.'
    $run.Logs=@($safe)+@([pscustomobject]@{Event='session_ready';Code='';Time='';Stage=''})
    Assert ((Get-RunVerdict $run).Status -eq 'ok') 'Ready session did not supersede an old failure.'
    $run.Logs=@([pscustomobject]@{Event='registration_result';Code='';Time='';Stage=''})
    Assert ((Get-RunVerdict $run).Status -eq 'ok') 'Successful registration result mistaken for a failure.'
    $context.BridgePaths=@()
    Assert ((Get-RunVerdict $run).Status -eq 'error') 'Missing bridge reported as a healthy addon.'
    $context.BridgePaths=@('C:\Test\bin\pf_irc_bridge.exe')
    $networkContext=Get-DiagnosticContext $install $install -NetworkOnly
    Assert ($networkContext.GameRoot -eq '' -and $networkContext.AddonRoot -eq '' -and $networkContext.LogPath -eq '' -and $networkContext.BridgePaths.Count -eq 0) 'Network-only mode collected addon or player files.'
    Assert ($networkContext.Profiles.Count -eq 2 -and $networkContext.SourcePath -eq '') 'Network-only mode read the selected addon configuration.'
    $run.Context=$networkContext; $run.Logs=$safe
    $verdict=Get-RunVerdict $run
    Assert ($verdict.Status -eq 'ok' -and $verdict.NetworkOnly -and $verdict.Title -eq 'Соединение с серверами работает') 'Network-only success incorrectly claims the addon is working.'
    Assert (-not ((Get-Recommendations $run) -join ' ' -match 'проверьте логин и пароль|распакуйте полный аддон')) 'Addon repair advice shown in network-only mode.'

    $script:CapturedUi=[Collections.Generic.List[string]]::new()
    function Write-Host { param($Object,$ForegroundColor,$BackgroundColor,[switch]$NoNewline); $script:CapturedUi.Add([string]$Object) }
    function Read-MenuDigit { $value=$script:TestMenu[0]; $script:TestMenu=@($script:TestMenu | Select-Object -Skip 1); return $value }
    function Select-InstallationFolder { return $script:TestFolder }
    try {
        $script:UseTerminalColors=$true
        Write-Ui 'READABLE' -ForegroundColor Green
        Assert (($script:CapturedUi[0]).Contains('[0;48;2;22;22;22;38;2;118;201;143mREADABLE')) 'Explicit dark background and readable green accent are missing.'
        $script:UseTerminalColors=$false; $script:CapturedUi.Clear()
        $script:TestMenu=@('2'); $setup=Request-DiagnosticSetup
        Assert ($setup.NetworkOnly -and -not $setup.Exit) 'Startup cannot choose diagnostics without the addon.'
        $script:TestFolder=$install; $script:TestMenu=@('1'); $setup=Request-DiagnosticSetup
        Assert (-not $setup.NetworkOnly -and $setup.GameRoot -eq $install -and $setup.AddonRoot -eq $install) 'Startup folder selection not passed to diagnostics.'
        $script:TestMenu=@('0'); Assert ((Request-DiagnosticSetup).Exit) 'Startup exit did not stop before running probes.'
        $run.Context=$oldContext; $run.Logs=@(); $script:CapturedUi.Clear()
        Show-RunSummary $run
        $screen=$script:CapturedUi -join "`n"
        Assert ($screen.Contains('[Чат работает исправно]') -and $screen.Contains('Что делать')) 'Summary lacks a clear verdict and visible recommendations.'
        Assert (-not $screen.Contains('Possible rule')) 'Technical firewall candidates clutter the primary result screen.'
        $script:UiLanguage='en'; $script:CapturedUi.Clear(); Show-RunSummary $run
        Assert (($script:CapturedUi -join "`n").Contains('[Chat is working correctly]')) 'English summary was not localized.'

        $script:UiLanguage='ru'
        $failedTls=[pscustomobject]@{Name='primary';Host='localhost';Port=[int]$ports.success;Tls=$true;Active=$true;Success=$false;Suggested=$null;GuestAlternative=$null}
        $fallbackLocal=[pscustomobject]@{Programs=@();Services=@();Drivers=@();Adapters=@();FirewallRules=@();FirewallProfiles=@();Status='ok';FirewallComplete=$true;Os='Test';Notes=@();Antivirus=@();Proxy=$false}
        $fallbackRun=[pscustomobject]@{Version='test';Time='2026-10-30T07:00:00Z';Admin=$false;Context=$networkContext;Profiles=@($failedTls);Tests=[Collections.Generic.List[object]]::new();Logs=@();Local=$fallbackLocal;Elapsed=0;Comparison=@();ReportPath=''}
        Add-TestRecord $fallbackRun 'tcp' 'primary' 'localhost' $failedTls.Port 'IPv4' '127.0.0.1' 'ok' 'TCP_OK'
        Add-TestRecord $fallbackRun 'tls' 'primary' 'localhost' $failedTls.Port 'IPv4' '127.0.0.1' 'error' 'TLS_FAILED'
        Test-PlainAlternatives $fallbackRun $failedTls '127.0.0.1' @([int]$ports.reject)
        Assert ($null -eq $failedTls.GuestAlternative) 'An open port with IRC refusal became a suggested connection.'
        Assert (@($fallbackRun.Tests | Where-Object { $_.Kind -eq 'alternate' -and $_.Status -eq 'ok' }).Count -eq 1) 'Plain TCP result disappeared when the guest was refused.'
        Assert (@($fallbackRun.Tests | Where-Object { $_.Kind -eq 'alternate_irc' -and $_.Code -eq 'IRC_REJECTED' }).Count -eq 1) 'Plain guest refusal was not recorded separately.'
        Assert (-not ((Get-Recommendations $fallbackRun) -join ' ' -match 'отключите TLS')) 'TLS-off instructions were issued for TCP-only success.'
        Test-PlainAlternatives $fallbackRun $failedTls '127.0.0.1' @([int]$ports.success)
        Assert ($null -ne $failedTls.GuestAlternative -and $failedTls.GuestAlternative.Success -and -not $failedTls.GuestAlternative.Tls) 'A real alternate guest sign-in was not accepted.'
        Assert ($failedTls.GuestAlternative.Port -eq $failedTls.Port) 'Wrong TLS on an otherwise correct port was not retested without TLS.'
        $fallbackAdvice=@(Get-Recommendations $fallbackRun)
        Assert ($fallbackAdvice[0] -match 'Вкладка с игровым чатом.*primary.*отключите TLS.*очистите поле пароля') 'Verified guest fallback lacks exact in-game profile/port/TLS/password steps.'
        Assert ($fallbackAdvice[0].Contains([string]$ports.success)) 'Instructions point to an untested port.'
        Assert ($fallbackAdvice[1] -match 'SASL.*регистрация.*недоступны') 'Guest fallback conceals the password/registration restriction.'
        Assert (-not ($fallbackAdvice -contains (T 'netAdvice'))) 'A confirmed alternate sign-in is described as total connection failure.'
        $plainReport=Get-ReportText $fallbackRun
        Assert ($plainReport.Contains((T 'netOk')) -and -not $plainReport.Contains((T 'netFail'))) 'Report ignores a verified alternate guest sign-in.'
        Assert ($plainReport.Contains('Гостевой вход без TLS') -and $plainReport.Contains('QUIT=True')) 'Report omits alternate sign-in/cleanup evidence.'
        $script:CapturedUi.Clear(); Show-RunSummary $fallbackRun
        $plainScreen=$script:CapturedUi -join "`n"
        Assert ($plainScreen.Contains('Порт доступен; ошибка TLS') -and $plainScreen.Contains('Подтверждён гостевой вход')) 'Summary does not distinguish open TCP, failed TLS and working guest fallback.'
        Assert ($plainScreen.Contains('отключите TLS') -and $plainScreen.Contains('SASL')) 'Primary screen hides the fallback action or password restriction.'
        $script:UiLanguage='en'; $englishFallback=@(Get-Recommendations $fallbackRun)
        Assert ($englishFallback[0] -match 'Game chat tab.*primary.*turn TLS off.*clear the password') 'English fallback instructions are incomplete.'
        Assert ($englishFallback[1] -match 'SASL.*registration.*unavailable') 'English guest restriction is missing.'
        $script:UiLanguage='ru'
        $secureBackup=[pscustomobject]@{Name='backup';Host='secure.example.test';Port=6697;Tls=$true;Active=$false;Success=$true;Suggested=$null}
        $fallbackRun.Profiles=@($failedTls,$secureBackup)
        $preferred=@(Get-Recommendations $fallbackRun)
        Assert ($preferred[0] -match 'backup.*6697.*включён' -and -not ($preferred -join ' ' -match 'отключите TLS')) 'Plain fallback was preferred over a verified TLS profile.'
        $secureBackup.Success=$false
        $secureBackup.Suggested=[pscustomobject]@{Name='backup';Host='secure.example.test';Port=6697;Tls=$true;Success=$true}
        Assert ((Get-TestedAlternative $fallbackRun).Tls) 'A corrected TLS candidate on another profile was ignored.'
        $beforeGuest=@($fallbackRun.Tests | Where-Object { $_.Kind -eq 'alternate_irc' }).Count
        Test-PlainAlternatives $fallbackRun $secureBackup '127.0.0.1' @([int]$ports.success)
        Assert (@($fallbackRun.Tests | Where-Object { $_.Kind -eq 'alternate_irc' }).Count -eq $beforeGuest) 'Unneeded guest sign-in was sent while a TLS candidate already worked.'
        $deadlineProfile=[pscustomobject]@{Name='limited';Host='localhost';Port=6697;Tls=$true;Active=$false;Success=$false;Suggested=$null;GuestAlternative=$null}
        try {
            $script:Deadline=[DateTime]::UtcNow.AddSeconds(-1)
            Test-PlainAlternatives $fallbackRun $deadlineProfile '127.0.0.1' @([int]$ports.success)
            Assert ($null -eq $deadlineProfile.GuestAlternative) 'Unperformed guest sign-in was treated as verified after time budget expiry.'
            Assert (@($fallbackRun.Tests | Where-Object { $_.Profile -eq 'limited' -and $_.Code -eq 'TIME_BUDGET' }).Count -eq 1) 'Alternative probe bypassed the overall deadline.'
        } finally { $script:Deadline=$null }
        $extraTls=[pscustomobject]@{Name='candidate_sirius';Host='sirius.hybridirc.com';Port=6697;Tls=$true;Active=$false;Success=$true;Suggested=$null;ProbeOnly=$true;EditProfileName='myprofile'}
        $extraRun=[pscustomobject]@{Context=$networkContext;Profiles=@($myProfile,$extraTls);Tests=@();Logs=@();Local=$null}
        $extraAdvice=@(Get-Recommendations $extraRun)
        Assert ($extraAdvice[0] -match 'выберите «myprofile».*sirius.hybridirc.com.*6697') 'Working additional domain is not mapped to an actual editable game profile.'
        Assert (-not $extraAdvice[0].Contains('candidate_sirius')) 'Internal scan label leaked into the profile instructions.'
        $myProfile.Success=$true; $extraTls.Success=$false
        $extraRun.Tests=@([pscustomobject]@{Kind='tls';Profile='candidate_sirius';Status='error'})
        Assert (-not (@(Get-Recommendations $extraRun) -contains (T 'tlsAdvice'))) 'Failure of an optional domain suggests repairing a working active connection.'
        $savedProbes=(Get-Item Function:\Get-ProbeProfiles).ScriptBlock
        $savedWorker=(Get-Item Function:\Start-LocalWorker).ScriptBlock
        $savedWeb=(Get-Item Function:\Get-WebTarget).ScriptBlock
        $script:FixtureProfiles=@(1..5 | ForEach-Object {
            [pscustomobject]@{Name=('fixture'+$_);Host='localhost';Port=[int]$ports.success;Tls=$false;Active=($_ -eq 1);ProbeOnly=($_ -gt 2);EditProfileName='fixture1'}
        })
        try {
            function Get-ProbeProfiles { param($Context); return $script:FixtureProfiles }
            function Start-LocalWorker { param($Context,$Profiles,$RemoteAddresses,$ReportRoot); return $null }
            function Get-WebTarget { param($Context); return '' }
            $orchestrated=Invoke-DiagnosticRun $networkContext $OutputRoot
            Assert ($orchestrated.Profiles.Count -eq 5 -and @($orchestrated.Profiles | Where-Object { $_.Success }).Count -eq 5) 'Five-target DNS/port/guest workflow did not complete against real loopback servers.'
            Assert ($orchestrated.PortScan.Count -ge 5 -and @($orchestrated.Tests | Where-Object { $_.Kind -eq 'port' -and $_.Status -eq 'ok' }).Count -eq 5) 'Full runner skipped the initial port survey.'
            Assert ($orchestrated.Context.Profiles.Count -eq 2 -and $orchestrated.Profiles[4].EditProfileName -eq 'fixture1') 'Full runner changed saved profiles or lost the additional-address target mapping.'
        } finally {
            Set-Item Function:\Get-ProbeProfiles $savedProbes
            Set-Item Function:\Start-LocalWorker $savedWorker
            Set-Item Function:\Get-WebTarget $savedWeb
        }
    } finally {
        Remove-Item Function:\Write-Host; Remove-Item Function:\Read-MenuDigit; Remove-Item Function:\Select-InstallationFolder
        $script:UseTerminalColors=$false; $script:UiLanguage='ru'; $context.BridgePaths=$oldPaths; $run.Context=$oldContext
    }
    $previous=[pscustomobject]@{Tests=@([pscustomobject]@{Key='key';Status='error';Code='TCP_TIMEOUT';Address='192.0.2.1'})}
    $current=[pscustomobject]@{Tests=@([pscustomobject]@{Key='key';Status='ok';Code='TCP_OK';Address='192.0.2.2';Kind='tcp';Profile='primary';Server='example.test';Port=6697})}
    $comparison=@(Compare-DiagnosticRuns $previous $current)
    Assert ($comparison.Count -eq 2 -and ($comparison -join ' ') -match 'DNS') 'Changed DNS address not disclosed in comparison.'
    $script:UiLanguage='en'; $same=@(Compare-DiagnosticRuns $current $current)
    Assert ($same[0] -eq 'Network check statuses did not change.') 'Repeated check comparison did not switch to English.'
    $script:UiLanguage='ru'
    Start-Sleep -Milliseconds 150
    $connections=@(Get-Content -LiteralPath (Join-Path $fixture 'connections.jsonl') | ForEach-Object { $_ | ConvertFrom-Json })
    foreach ($entry in $connections) {
        Assert (-not @($entry.commands | Where-Object { $_ -in @('JOIN','PRIVMSG','AUTHENTICATE','PASS','OPER') }).Count) 'Diagnostic sent account/channel commands.'
        Assert ([bool]$entry.nick_valid) 'Guest nickname format was not random ASCII.'
    }
    $normal=@($connections | Where-Object { $_.mode -eq 'success' })
    Assert ($normal.Count -gt 0 -and 'QUIT' -in $normal[0].commands -and 'PONG' -in $normal[0].commands) 'Protocol fixture did not observe QUIT/PONG.'
    $result=@{passed=$true;checks=$script:Checks;network='loopback only';powershell=$PSVersionTable.PSVersion.ToString();created_utc=[DateTime]::UtcNow.ToString('o')}
    [IO.File]::WriteAllText((Join-Path $OutputRoot 'results.json'),($result | ConvertTo-Json),[Text.UTF8Encoding]::new($false))
    Write-Output ('PASS: '+$script:Checks+' diagnostic checks; PowerShell '+$PSVersionTable.PSVersion)
} finally {
    if (Test-Path -LiteralPath $fixture -PathType Container) { [IO.File]::WriteAllText((Join-Path $fixture 'stop'),'stop') }
    if (-not $process.HasExited -and -not $process.WaitForExit(2000)) { $process.Kill() }
    $process.Dispose()
}
