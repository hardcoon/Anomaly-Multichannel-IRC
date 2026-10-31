[CmdletBinding()]
param(
    [ValidateSet('auto','ru','en')][string]$Language = 'auto',
    [string]$GameRoot = '',
    [string]$AddonRoot = '',
    [string]$OutputDirectory = '',
    [switch]$NonInteractive,
    [switch]$NoElevation,
    [switch]$NetworkOnly,
    [switch]$LibraryOnly,
    [switch]$CollectLocal,
    [string]$WorkerInput = '',
    [string]$WorkerOutput = ''
)

$ErrorActionPreference = 'Stop'
$script:Version = '1.0.4'
$script:EntryPath = $PSCommandPath
$script:EntryRoot = $PSScriptRoot
$script:UiLanguage = if ($Language -in @('ru','en')) { $Language } elseif ((Get-UICulture).TwoLetterISOLanguageName -eq 'ru') { 'ru' } else { 'en' }
$script:ExplicitLanguage = $Language -ne 'auto'
$script:Deadline = $null
$script:UseTerminalColors = $false
$script:DetailedOutput = $false
$script:ConsoleColors = @{Gray='200;200;200';DarkGray='145;145;145';Green='118;201;143';Red='237;133;133';Yellow='225;193;115';Cyan='139;188;210'}
$script:Ui = @{
    ru = @{
        waitingProbe='Пауза перед следующей попыткой: {0} сек.'; wss='WebSocket'; wssProfileAdvice='В игре: КПК → Вкладка с игровым чатом → шестерёнка → Профиль → Профили → выберите «{0}». Адрес {1}, транспорт WSS, порт {2}, TLS включён, путь WSS {3}. Нажмите «Сохранить» и подключитесь.'
        safetyBan='Сервер сообщил об ограничении. Проверки остановлены на 10 минут. Закройте другие программы с автоподключением. Не повторяйте попытки до {0}. Если отказ сохраняется после паузы, отправьте отчёт в support@hybridirc.com.'
        safetyWait='Проверки приостановлены: {1}. Новая попытка возможна после {0}. Повторный запуск не снимает паузу.'
        safetyState='Нельзя безопасно начать проверку: другая копия утилиты уже работает или файл ограничений недоступен. Закройте другую копию и проверьте права на папку отчётов в LocalAppData.'
        reasonRepeat='пауза между запусками'; reasonLimit='достигнут предел попыток за 10 минут'; reasonBudget='достигнут лимит времени проверки'
        title='Диагностика игрового чата'; starting='Проверка начинается. Последовательно, с паузами от 5 секунд. Лимит: 4 минуты.'
        portSurvey='Проверяю поддерживаемые порты всех адресов…'
        additional='дополнительный адрес'; familyUnavailable='Нет адреса нужной версии IP'
        elevate='Запуск от администратора. Подтвердите запрос Windows.'; cancelled='Запуск от администратора отменён.'
        fatal='Проверка не завершена'; report='Отчёт'; noReport='Отчёт пока не создан.'
        menu='1 — Повторить   2 — Подробности   3 — Папка отчёта;5 — Папка / режим проверки   9 — RU / EN   0 — Выход'
        setupTitle='Что проверить?'; setupMenu='1 — Указать папку игры или аддона;2 — Проверить только соединение, без аддона;9 — RU / EN;0 — Выход'
        setupHint='Выберите игру с fsgame.ltx или папку установленного аддона. Для MO2 можно сразу выбрать папку мода.'
        networkMode='Только соединение'; addonMode='Соединение и аддон'; scope='Режим'
        checking='Проверяю серверы и локальные настройки…'; checkingProfile='Сервер {0}/{1}: {2}'
        verdictOk='Чат работает исправно'; verdictNetworkOk='Соединение с серверами работает'; verdictProblems='Проблемы'
        verifiedAddon='Сервер принял тестовый вход. Файл сетевого моста найден.'
        verifiedNetwork='Тестовый вход выполнен. Файлы и настройки аддона в этом режиме не проверяются.'
        accountScope='Проверяется гостевой вход; пароль аккаунта и доступ к каналам не проверяются.'
        activeFailed='Не выполнен тестовый вход в активном профиле «{0}».'
        bridgeLogError='В последнем журнале моста есть ошибка подключения.'; authLogError='В последнем журнале моста есть ошибка входа в аккаунт.'
        channelLogError='В последнем журнале моста есть ошибка доступа к каналу.'; registrationLogError='В последнем журнале есть ошибка регистрации.'
        configMissing='В выбранной папке не найден конфиг аддона.'; configAdvice='Выберите папку с gamedata/configs/pf_irc_chat_profiles.ltx клавишей 5. Для MO2 укажите папку установленного мода.'
        checkIncomplete='Проверка завершена не полностью. Подробности сохранены в отчёте.'
        profileReady='Доступен'; profileFailed='Нет подключения'; profileUnverified='Не проверено'
        tcpReadyTlsFailed='Порт доступен; ошибка TLS'
        guestReady='Подтверждён гостевой вход: {0}:{1}, TLS выключен.'
        guestProfileAdvice='В игре: КПК → Вкладка с игровым чатом → шестерёнка → Профиль → Профили → выберите «{0}». Укажите адрес {1}, порт {2}, отключите TLS и нажмите «Сохранить». На странице входа очистите поле пароля и подключитесь без пароля.'
        guestOnlyAdvice='Это гостевой вариант без шифрования. Вход по паролю SASL и регистрация в аддоне недоступны; каналы с обязательной авторизацией могут не пустить.'
        filesReady='Файл моста найден'; filesUnknown='Файлы аддона не проверялись'; details='Подробные результаты'
        actions='Что делать'; noFixes='Исправлений не требуется.'; networkNext='Чтобы проверить аддон, нажмите 5 и укажите его папку.'
        reportSaved='TXT-отчёт сохранён. Клавиша 3 — открыть его папку.'
        moreActions='Ещё рекомендаций: {0}. Клавиша 2 — подробности.'
        netQuick='Если используете VPN/zapret/AdGuard, приостановите их и повторите проверку (1). Затем сравните через мобильный интернет.'
        firewallQuick='Найдены возможные запреты брандмауэра. Нажмите 2: там имена правил и инструкция для wf.msc.'
        tlsQuick='Проверьте дату и время Windows, обновления сертификатов и фильтрацию TLS в сетевой защите.'
        ircQuick='Сервер не подтвердил гостевой вход. Точный результат и тип отказа — в подробностях (2).'
        back='0 — Вернуться в меню'; pick='Выберите папку игры (с fsgame.ltx) или папку аддона (с gamedata).'
        folderBad='В этой папке не найдены игра или конфиги чата.'; folderError='Не удалось открыть окно выбора папки.'
        ok='OK'; warn='ВНИМАНИЕ'; error='ПРОБЛЕМА'; info='ИНФО'; skip='ПРОПУЩЕНО'
        defaults='Использованы стандартные серверы HybridIRC: конфиги аддона не найдены.'
        context='Источник настроек'; bundled='Конфиг аддона'; saved='Сохранённые профили игрока'; fallback='Стандартные настройки'
        badConfig='Обнаружены некорректные параметры профиля. Они не заменяются рабочими настройками молча.'
        profile='Профиль'; active='активный'; source='Настройки'; endpoint='Адрес'
        dns='DNS'; ping='Ping'; tcp='TCP'; port='TCP-порт'; tls='TLS'; irc='Тестовый вход'; alternate='Сравнение без TLS'; alternate_irc='Гостевой вход без TLS'; web='Доступность веб-клиента'
        noIpv6='У этого имени нет IPv6-адреса. Это не ошибка.'; dnsOk='Адрес найден'; dnsFail='Не удалось получить адрес сервера'
        pingOk='Есть ответ'; pingFail='Нет ответа ICMP; TCP проверяется независимо'
        tcpOk='Соединение установлено'; tcpFail='Соединение не установлено'; tlsOk='Сертификат проверен'; tlsFail='Защищённое соединение не установлено'
        ircOk='Сервер принял временный гостевой вход; отправлен QUIT'; ircFail='Гостевой вход не подтверждён'
        skipped='Не проверено'; budget='Общий лимит времени исчерпан'; local='Локальная проверка'
        localTimeout='Локальная проверка завершена частично по тайм-ауту'; unavailable='Недоступно для проверки'
        blockers='Найдены сетевые программы / фильтры'; noBlockers='Из известных программе сетевых фильтров работающих не обнаружено. Это не исключает другие фильтры.'
        blockerHint='Обнаружение программы не доказывает блокировку. Приостановите её штатным способом и выберите 1, чтобы сравнить результаты.'
        proxy='В настройках Windows указан прокси/PAC. Прямые TCP-тесты, как и мост, не используют HTTP-прокси.'
        firewall='Возможные запрещающие правила для моста / проверяемого порта'; firewallUnknown='Правила брандмауэра проверены не полностью.'
        defaultBlock='Для одного из профилей Windows действует запрет исходящих подключений по умолчанию. Нужны подходящие разрешающие правила.'
        bridge='Сетевой мост'; bridgeFound='Найден'; bridgeMissing='В выбранной установке не найден pf_irc_bridge.exe'
        installUnknown='Папка игры или аддона не определена. Для проверки файлов и журнала выберите её клавишей 5; сетевые тесты доступны отдельно.'
        logs='Сводка последнего журнала моста (не результат текущего сетевого теста)'; noLogs='Журнал моста не найден или не содержит поддерживаемых событий.'
        netOk='Хотя бы один сервер принял тестовый вход в чат.'; netFail='Полный тестовый вход в чат не выполнен ни для одного профиля.'
        separate='Это проверка сети из PowerShell. Доступ самого pf_irc_bridge.exe оценивается отдельно по файлам, правилам и журналу.'
        recommendations='Рекомендации по результатам проверки'; noActions='Сетевая ошибка не воспроизвелась. Если в КПК всё ещё нет подключения, приложите этот отчёт и укажите время попытки входа.'
        dnsAdvice='Не разрешается адрес сервера. Проверьте подключение к сети и настройки DNS; повторите проверку через другое подключение.'
        netAdvice='Не удалось подключиться к серверу. Сравните тест без найденного VPN/фильтра, затем через мобильный интернет. Один тайм-аут не определяет, где именно блокируется трафик.'
        tlsAdvice='TCP доступен, но TLS не прошёл. Проверьте дату/время Windows, обновления корневых сертификатов и фильтрацию защищённого трафика в сетевой защите.'
        ircAdvice='Сеть/TLS доступны, но сервер чата не подтвердил гостевой вход. В отчёте указан тип отказа: лимит соединений, запрет доступа, необходимость авторизации или тайм-аут.'
        firewallAdvice='Win+R → wf.msc → Правила для исходящего подключения. Найдите указанное правило и проверьте его действие, приложение, удалённый порт и профиль сети. Явный запрет имеет приоритет над разрешением.'
        portAdvice='При подтверждённом локальном ограничении разрешите исходящий TCP для найденного pf_irc_bridge.exe к удалённому порту {0}. Для создания исключения: wf.msc → Правила для исходящего подключения → Создать правило → Настраиваемое → путь к мосту → TCP → удалённый порт → Разрешить. Учтите существующие запреты.'
        routerAdvice='Входящий порт 6697 и проброс NAT на роутере для этого клиента не нужны. Если тест проходит только через другую сеть, проверьте исходящую фильтрацию роутера или обратитесь к провайдеру.'
        plainAdvice='Доступны порты без TLS, а защищённый вход не прошёл. Это сравнительный результат. На 6667/7000 TLS выключен; вход с паролем SASL в нашем аддоне требует TLS. Безопасная замена — другой проверенный TLS-профиль.'
        profileAdvice='В игре: КПК → Вкладка с игровым чатом → шестерёнка → Профиль → Профили → выберите «{0}». Адрес: {1}; порт: {2}; TLS: {3}. Нажмите «Сохранить», затем повторите подключение.'
        tlsOn='включён'; tlsOff='выключен'; bridgeAdvice='Повторно распакуйте полный аддон, включая bin/pf_irc_bridge.exe. Для MO2 выберите папку установленного мода, чтобы диагностика проверяла его реальные файлы.'
        authAdvice='По журналу сервер отказал в SASL-входе. В КПК → Вкладка с игровым чатом проверьте логин и пароль; при необходимости введите пароль заново. Сетевые настройки не исправляют неверные учётные данные.'
        authTlsAdvice='По журналу вход с паролем запрошен без TLS. Для HybridIRC нужен порт 6697 и включённый TLS. Используйте указанную ниже настройку профиля только если её тестовый вход прошёл.'
        authServiceAdvice='По журналу сервер не завершил SASL-вход или не поддержал его. Проверьте другой TLS-профиль и повторите вход. Это не подтверждение неверного пароля.'
        authNickAdvice='По журналу выбранный ник уже занят другим подключением. Проверьте другие запущенные клиенты и повторите вход; смена порта не освобождает ник.'
        channelAdvice='По журналу ошибка относится к входу в канал или его режимам. В КПК → Вкладка с игровым чатом → шестерёнка → Каналы проверьте адрес канала, ключ и обязательные режимы; доступ/режимы канала проверяет его администратор.'
        registrationAdvice='По журналу ошибка относится к регистрации аккаунта. Проверьте текст отказа сервиса, почту, время ожидания и команду подтверждения. Успешный гостевой вход не проверяет пароль или регистрацию аккаунта.'
        duplicateAdvice='По журналу уже работал другой экземпляр моста. Полностью закройте игру и запустите её заново; проверьте, что не запущены две копии игры с одним профилем.'
        comparison='Сравнение с предыдущей проверкой'; unchanged='Статусы сетевых проверок не изменились.'
        changed='Изменение'; routeChanged='Адрес сервера из DNS изменился: сравнение не подтверждает причину само по себе.'
        localNotes='Замечания локальной проверки'; privacy='Отчёт не содержит паролей, ключей каналов, почты, UUID или переписки. Он сохраняется только на этом компьютере.'
        admin='Права администратора'; yes='да'; no='нет'; elapsed='Время проверки, секунд'; os='Windows'; openFailed='Не удалось открыть папку. Её путь указан рядом с отчётом.'
        reason='Код результата'; date='Время'; stages='Подробные результаты'; programs='Сетевые программы'; rules='Правила'; recent='Последние события'; noConnect='Проверка не запускалась'
    }
    en = @{
        waitingProbe='Waiting {0} seconds before the next attempt.'; wss='WebSocket'; wssProfileAdvice='In game: PDA → Game chat tab → gear → Profile → Profiles → select "{0}". Set address {1}, transport WSS, port {2}, TLS on, WSS path {3}. Save and reconnect.'
        safetyBan='The server reported a restriction. Checks stopped for 10 minutes. Close other auto-reconnecting clients. Do not retry before {0}. If the refusal persists after the pause, send the report to support@hybridirc.com.'
        safetyWait='Checks paused: {1}. Next attempt after {0}. Restarting does not clear the pause.'
        safetyState='Cannot safely start: another copy is running or the guard state is inaccessible. Close the other copy and check access to the diagnostics folder in LocalAppData.'
        reasonRepeat='pause between runs'; reasonLimit='10-minute attempt limit reached'; reasonBudget='check time limit reached'
        title='Game chat diagnostics'; starting='Starting checks. Sequential checks, at least 5 seconds apart. Limit: 4 minutes.'
        portSurvey='Checking supported ports across all addresses…'
        additional='additional address'; familyUnavailable='No address for the required IP version'
        elevate='Starting as administrator. Accept the Windows prompt.'; cancelled='Administrator launch was cancelled.'
        fatal='Checks did not finish'; report='Report'; noReport='No report has been created yet.'
        menu='1 — Repeat   2 — Details   3 — Report folder;5 — Folder / check mode   9 — RU / EN   0 — Exit'
        setupTitle='What would you like to check?'; setupMenu='1 — Select the game or addon folder;2 — Check connectivity only, without the addon;9 — RU / EN;0 — Exit'
        setupHint='Select the game containing fsgame.ltx or the installed addon folder. For MO2 you can select the mod folder directly.'
        networkMode='Connectivity only'; addonMode='Connectivity and addon'; scope='Mode'
        checking='Checking servers and local settings…'; checkingProfile='Server {0}/{1}: {2}'
        verdictOk='Chat is working correctly'; verdictNetworkOk='Server connectivity is working'; verdictProblems='Problems'
        verifiedAddon='The server accepted a guest sign-in. The network bridge file was found.'
        verifiedNetwork='Guest sign-in succeeded. Addon files and settings are not checked in this mode.'
        accountScope='The test uses a guest; account passwords and channel access are not checked.'
        activeFailed='Guest sign-in did not complete for active profile “{0}”.'
        bridgeLogError='The latest bridge log contains a connection error.'; authLogError='The latest bridge log contains an account sign-in error.'
        channelLogError='The latest bridge log contains a channel access error.'; registrationLogError='The latest log contains a registration error.'
        configMissing='The addon configuration was not found in the selected folder.'; configAdvice='Press 5 and select the folder containing gamedata/configs/pf_irc_chat_profiles.ltx. For MO2 select the installed mod folder.'
        checkIncomplete='The check did not finish completely. Details were saved in the report.'
        profileReady='Available'; profileFailed='Not connected'; profileUnverified='Not checked'
        tcpReadyTlsFailed='Port reachable; TLS failed'
        guestReady='Guest sign-in confirmed: {0}:{1}, TLS off.'
        guestProfileAdvice='In game: PDA → Game chat tab → gear → Profile → Profiles → select “{0}”. Set address {1}, port {2}, turn TLS off and press “Save”. On the sign-in page clear the password field and connect without a password.'
        guestOnlyAdvice='This is a guest connection without encryption. Password/SASL sign-in and registration in the addon are unavailable; channels requiring an authenticated account may refuse access.'
        filesReady='Bridge file found'; filesUnknown='Addon files were not checked'; details='Detailed results'
        actions='What to do'; noFixes='No changes required.'; networkNext='To check the addon, press 5 and select its folder.'
        reportSaved='TXT report saved. Press 3 to open its folder.'
        moreActions='{0} more recommendations. Press 2 for details.'
        netQuick='If you use a VPN/zapret/AdGuard, pause it and repeat with 1. Then compare using a mobile connection.'
        firewallQuick='Potential firewall blocks found. Press 2 for rule names and wf.msc instructions.'
        tlsQuick='Check Windows date/time, certificate updates and TLS filtering in your network protection.'
        ircQuick='The server did not confirm the guest sign-in. Press 2 for the result and refusal type.'
        back='0 — Return to menu'; pick='Select the game folder (fsgame.ltx) or addon folder (gamedata).'
        folderBad='No game or chat configuration found in this folder.'; folderError='Could not open the folder picker.'
        ok='OK'; warn='ATTENTION'; error='PROBLEM'; info='INFO'; skip='SKIPPED'
        defaults='Using the standard HybridIRC servers: addon configuration was not found.'
        context='Configuration source'; bundled='Addon configuration'; saved='Saved player profiles'; fallback='Standard defaults'
        badConfig='Invalid profile settings were found. They are not silently replaced with working defaults.'
        profile='Profile'; active='active'; source='Settings'; endpoint='Endpoint'
        dns='DNS'; ping='Ping'; tcp='TCP'; port='TCP port'; tls='TLS'; irc='Guest sign-in'; alternate='Plain TCP comparison'; alternate_irc='Guest sign-in without TLS'; web='Web client reachability'
        noIpv6='No IPv6 address for this hostname. This is not an error.'; dnsOk='Address resolved'; dnsFail='Could not resolve server address'
        pingOk='Reply received'; pingFail='No ICMP reply; TCP is tested independently'
        tcpOk='Connected'; tcpFail='Connection failed'; tlsOk='Certificate validated'; tlsFail='Secure connection failed'
        ircOk='Server accepted a temporary guest; QUIT sent'; ircFail='Guest sign-in was not confirmed'
        skipped='Not checked'; budget='Overall time budget exhausted'; local='Local checks'
        localTimeout='Local checks timed out; partial results available'; unavailable='Could not check'
        blockers='Network programs / filters found'; noBlockers='No running filters known to this utility were found. This does not exclude other filters.'
        blockerHint='Finding a program does not prove interference. Pause it using its own controls, then select 1 to compare the results.'
        proxy='Windows has a manual proxy/PAC configured. Direct TCP tests, like the bridge, do not use an HTTP proxy.'
        firewall='Potential block rules affecting the bridge / tested port'; firewallUnknown='Firewall rules were not fully checked.'
        defaultBlock='A Windows profile defaults to blocking outbound traffic. Matching allow rules are required.'
        bridge='Network bridge'; bridgeFound='Found'; bridgeMissing='pf_irc_bridge.exe was not found in the selected installation'
        installUnknown='Game or addon folder is unknown. Select it with 5 to check installed files and logs; network checks work separately.'
        logs='Latest bridge log summary (not the current network test)'; noLogs='Bridge log missing or no supported events found.'
        netOk='At least one server accepted the guest chat test.'; netFail='No profile completed the full guest chat test.'
        separate='These network probes run from PowerShell. pf_irc_bridge.exe access is assessed separately using its files, rules and log.'
        recommendations='Recommendations based on the checks'; noActions='The network error did not reproduce. If the PDA still fails, attach this report and state the time of your sign-in attempt.'
        dnsAdvice='Server name did not resolve. Check network connectivity and DNS settings; repeat using another network.'
        netAdvice='Could not connect to the server. Compare without a detected VPN/filter, then using a mobile connection. A timeout alone does not locate the block.'
        tlsAdvice='TCP worked but TLS failed. Check the Windows date/time, root certificate updates and encrypted-traffic filtering in your network security software.'
        ircAdvice='Network/TLS worked but the chat server did not accept the guest. The report distinguishes connection limits, access bans, authentication requirements and timeouts.'
        firewallAdvice='Win+R → wf.msc → Outbound Rules. Inspect the listed rule, its action, program, remote port and network profile. An explicit block takes precedence over an allow rule.'
        portAdvice='For a confirmed local restriction, allow outbound TCP for the detected pf_irc_bridge.exe to remote port {0}. To create an exception: wf.msc → Outbound Rules → New Rule → Custom → bridge path → TCP → remote port → Allow. Check existing block rules.'
        routerAdvice='This client needs no inbound port 6697 or router NAT forwarding. If only another network works, check outbound router filtering or contact your ISP.'
        plainAdvice='Plain ports are reachable but secure sign-in failed. This is a comparison result. Ports 6667/7000 use TLS off; password/SASL sign-in in our addon requires TLS. Prefer another tested TLS profile.'
        profileAdvice='In game: PDA → Game chat tab → gear → Profile → Profiles → select “{0}”. Address: {1}; port: {2}; TLS: {3}. Press “Save”, then reconnect.'
        tlsOn='on'; tlsOff='off'; bridgeAdvice='Extract the complete addon again, including bin/pf_irc_bridge.exe. For MO2 select the installed mod folder so diagnostics can inspect its real files.'
        authAdvice='The bridge log shows a SASL refusal. Check login/password in PDA → Game chat tab and re-enter the password if needed. Network settings cannot fix invalid credentials.'
        authTlsAdvice='The log shows a password sign-in requested without TLS. HybridIRC needs port 6697 with TLS on. Use the profile correction below only if its guest test succeeded.'
        authServiceAdvice='The log shows SASL unavailable or not completed. Try another TLS profile and sign in again. This does not establish an incorrect password.'
        authNickAdvice='The log shows the selected nickname in use by another connection. Check other running clients and retry; changing a port does not release the nickname.'
        channelAdvice='The log shows a channel join/mode error. In PDA → Game chat tab → gear → Channels, check channel name, key and required modes; its administrator should check access and server modes.'
        registrationAdvice='The log shows an account-registration problem. Check the service refusal, email, waiting period and confirmation command. Guest connectivity does not verify an account or password.'
        duplicateAdvice='The log shows another bridge instance already running. Fully close and restart the game; check for two game instances using the same profile.'
        comparison='Comparison with the previous run'; unchanged='Network check statuses did not change.'
        changed='Changed'; routeChanged='The resolved server address changed: comparison alone cannot prove the cause.'
        localNotes='Local check notes'; privacy='No passwords, channel keys, email addresses, UUIDs or chat text are included. The report is saved only on this computer.'
        admin='Administrator'; yes='yes'; no='no'; elapsed='Elapsed seconds'; os='Windows'; openFailed='Could not open the folder. Its path is shown with the report.'
        reason='Result code'; date='Time'; stages='Detailed results'; programs='Network programs'; rules='Rules'; recent='Recent events'; noConnect='Checks have not run'
    }
}

function T([string]$Key) { return $script:Ui[$script:UiLanguage][$Key] }
function Switch-UiLanguage {
    $script:UiLanguage=if ($script:UiLanguage -eq 'ru') {'en'} else {'ru'}
    $script:ExplicitLanguage=$true
    try { $Host.UI.RawUI.WindowTitle=(T 'title') } catch {}
}
function Initialize-ConsoleTheme {
    try { $Host.UI.RawUI.BackgroundColor='Black'; $Host.UI.RawUI.ForegroundColor='Gray'; $Host.UI.RawUI.WindowTitle=(T 'title') } catch {}
    try {
        if (-not ('AnomalyIrcDiagnostics.ConsoleTheme' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace AnomalyIrcDiagnostics {
 public static class ConsoleTheme {
  [DllImport("kernel32.dll",SetLastError=true)] static extern IntPtr GetStdHandle(int handle);
  [DllImport("kernel32.dll",SetLastError=true)] static extern bool GetConsoleMode(IntPtr handle,out uint mode);
  [DllImport("kernel32.dll",SetLastError=true)] static extern bool SetConsoleMode(IntPtr handle,uint mode);
  public static bool Enable() {
   uint mode; IntPtr output=GetStdHandle(-11);
   return GetConsoleMode(output,out mode) && SetConsoleMode(output,mode | 0x0001 | 0x0004);
  }
 }
}
'@
        }
        $script:UseTerminalColors=[AnomalyIrcDiagnostics.ConsoleTheme]::Enable()
    } catch { $script:UseTerminalColors=$false }
}
function Write-Ui([string]$Text='', [ConsoleColor]$ForegroundColor='Gray', [switch]$NoNewline) {
    if ($script:UseTerminalColors) {
        $rgb=$script:ConsoleColors[[string]$ForegroundColor]; if (-not $rgb) { $rgb=$script:ConsoleColors.Gray }
        $escape=[string][char]27
        $formatted=$escape+'[0;48;2;22;22;22;38;2;'+$rgb+'m'+$Text+$escape+'[0;48;2;22;22;22;38;2;200;200;200m'
        Write-Host $formatted -NoNewline:$NoNewline
    } else { Write-Host $Text -ForegroundColor $ForegroundColor -BackgroundColor Black -NoNewline:$NoNewline }
}
function Reset-ConsoleScreen {
    if ($NonInteractive -or [Console]::IsOutputRedirected) { return }
    if ($script:UseTerminalColors) { Write-Ui (([string][char]27)+'[2J'+([string][char]27)+'[H') -NoNewline }
    else { try { Clear-Host } catch {} }
}
function Protect-Text([object]$Value) {
    $text = [string]$Value
    $text = $text -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]', ' '
    foreach ($root in @($env:USERPROFILE,$env:LOCALAPPDATA,$env:APPDATA)) {
        if ($root) { $text = [regex]::Replace($text,[regex]::Escape($root),'<USER>',[Text.RegularExpressions.RegexOptions]::IgnoreCase) }
    }
    $text = $text -replace '(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b','<EMAIL>'
    $text = $text -replace '(?i)([a-z]:\\Users\\)[^\\\r\n]+','$1<USER>'
    $text = $text -replace '(?i)(?<![0-9a-f])[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}(?![0-9a-f])','<UUID>'
    $text = $text -replace '(?i)\b(password|passwd|secret|token|key_\d+|install_id|device_id)\s*[:=]\s*[^\s;]+','$1=<REDACTED>'
    return $text
}
function Quote-NativeArgument([string]$Value) {
    if ($Value -notmatch '[\s"]' -and $Value.Length) { return $Value }
    return '"' + ([regex]::Replace([regex]::Replace($Value,'(\\*)"','$1$1\"'),'(\\+)$','$1$1')) + '"'
}
function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    try { return ([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } finally { $identity.Dispose() }
}
function Get-PowerShellPath {
    $native = Join-Path $env:WINDIR 'Sysnative\WindowsPowerShell\v1.0\powershell.exe'
    if (Test-Path -LiteralPath $native) { return $native }
    return (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe')
}
function Write-Check([string]$Status,[string]$Label,[string]$Detail) {
    $color = switch ($Status) { 'ok' {'Green'} 'error' {'Red'} 'warn' {'Yellow'} default {'Gray'} }
    Write-Ui ('[{0}] {1}: {2}' -f (T $Status), (Protect-Text $Label), (Protect-Text $Detail)) -ForegroundColor $color
}
function Get-TimeBudget([int]$Maximum = 5000) {
    if ($null -eq $script:Deadline) { return $Maximum }
    $left = [int]($script:Deadline - [DateTime]::UtcNow).TotalMilliseconds
    return [math]::Max(0,[math]::Min($Maximum,$left))
}

function Initialize-NetworkProbe {
    if ('AnomalyIrcDiagnostics.NetworkProbe' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography.X509Certificates;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;

namespace AnomalyIrcDiagnostics {
 public class DnsResult { public string Code; public string[] Addresses = new string[0]; }
 public class ConnectionResult {
  public string Code = "NOT_CHECKED", Tcp = "skip", Tls = "skip", Wss = "skip", Irc = "skip";
  public string SocketError = "", CertificateErrors = "", ChainStatus = "", Protocol = "", IrcReason = "", Subprotocol = "", UpgradeStatus = "";
  public long TcpMs, TlsMs, IrcMs;
  public bool QuitSent, NickRetried, PongSent;
 }
 public static class NetworkProbe {
  static int Left(Stopwatch clock, int total, int stage) { return Math.Max(0, Math.Min(stage, total - (int)clock.ElapsedMilliseconds)); }
  static Exception Unwrap(Exception e) { while (e is AggregateException && e.InnerException != null) e = e.InnerException; return e; }
  static bool Wait(Task task, int ms) { return ms > 0 && task.Wait(ms); }
  public static DnsResult Resolve(string host, int ms) {
   DnsResult r = new DnsResult();
   try {
    IPAddress ip;
    if (IPAddress.TryParse(host, out ip)) { r.Addresses = new string[] { ip.ToString() }; r.Code = "DNS_OK"; return r; }
    Task<IPAddress[]> task = Dns.GetHostAddressesAsync(host);
    if (!Wait(task,ms)) { r.Code = "DNS_TIMEOUT"; return r; }
    List<string> addresses = new List<string>();
    foreach (IPAddress a in task.Result) if (!addresses.Contains(a.ToString())) addresses.Add(a.ToString());
    r.Addresses = addresses.ToArray(); r.Code = addresses.Count > 0 ? "DNS_OK" : "DNS_EMPTY";
   } catch (Exception) { r.Code = "DNS_FAILED"; }
   return r;
  }
  public static bool PingAddress(string address, int ms) {
   try { using (Ping ping = new Ping()) { Task<PingReply> task = ping.SendPingAsync(address,Math.Max(1,ms)); return Wait(task,ms+50) && task.Result.Status == IPStatus.Success; } } catch (Exception) { return false; }
  }
  public static string CheckWeb(string url, int ms) {
   HttpWebRequest request = null;
   try {
    Uri uri = new Uri(url);
    if (uri.Scheme != "https" && uri.Scheme != "http") return "WEB_INVALID";
    request = (HttpWebRequest)WebRequest.Create(uri.GetLeftPart(UriPartial.Authority) + "/");
    request.Method = "HEAD"; request.AllowAutoRedirect = false; request.UserAgent = "Anomaly-IRC-Diagnostics/1.0";
    request.Timeout = ms; request.ReadWriteTimeout = ms; request.UseDefaultCredentials = false;
    Task<WebResponse> task = request.GetResponseAsync();
    if (!Wait(task,ms)) return "WEB_TIMEOUT";
    using (HttpWebResponse response = (HttpWebResponse)task.Result) return "HTTP_" + (int)response.StatusCode;
   } catch (Exception e) {
    WebException web = Unwrap(e) as WebException;
    if (web != null && web.Response != null) using (HttpWebResponse response = (HttpWebResponse)web.Response) return "HTTP_" + (int)response.StatusCode;
    return "WEB_FAILED";
   } finally { if (request != null) request.Abort(); }
  }
  static void Send(Stream stream, string line) {
   byte[] bytes = Encoding.ASCII.GetBytes(line + "\r\n"); stream.WriteTimeout = 1500; stream.Write(bytes,0,bytes.Length);
  }

  static bool IsRestriction(string line) {
   string l=line.ToLowerInvariant();
   return l.Contains("temporarily banned") || l.Contains("banned from") || l.Contains("z-lined") || l.Contains("k-lined") || l.Contains("g-lined") || l.Contains("too many connections") || l.Contains("too many times") || l.Contains("too many connection attempts") || l.Contains("throttl") || l.Contains("excess flood");
  }
  static void ReadExact(Stream stream, byte[] bytes, int count, Stopwatch clock, int totalMs) {
   int offset=0;
   while (offset<count) {
    int left=Left(clock,totalMs,15000); if (left<=0) throw new IOException("Read timeout");
    Task<int> read=stream.ReadAsync(bytes,offset,count-offset);
    if (!Wait(read,left) || read.Result==0) throw new IOException("Incomplete frame");
    offset+=read.Result;
   }
  }
  static Stream UpgradeWebSocket(Stream stream,string host,int port,string path,Stopwatch clock,int totalMs,ConnectionResult result) {
   byte[] nonce=new byte[16]; using (RandomNumberGenerator rng=RandomNumberGenerator.Create()) rng.GetBytes(nonce);
   string key=Convert.ToBase64String(nonce);
   string authority=(host.Contains(":") ? "["+host+"]" : host)+":"+port;
   string request="GET "+path+" HTTP/1.1\r\nHost: "+authority+"\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: "+key+"\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Protocol: binary.ircv3.net, text.ircv3.net, binary\r\n\r\n";
   byte[] data=Encoding.ASCII.GetBytes(request); stream.WriteTimeout=1500; stream.Write(data,0,data.Length);
   MemoryStream header=new MemoryStream(); byte[] one=new byte[1];
   while (header.Length<8192) {
    ReadExact(stream,one,1,clock,totalMs); header.WriteByte(one[0]);
    byte[] raw=header.GetBuffer(); int n=(int)header.Length;
    if (n>=4 && raw[n-4]==13 && raw[n-3]==10 && raw[n-2]==13 && raw[n-1]==10) break;
   }
   string response=Encoding.ASCII.GetString(header.ToArray()); header.Dispose();
   if (!response.EndsWith("\r\n\r\n")) throw new IOException("Header limit");
   string[] lines=response.Split(new string[] {"\r\n"},StringSplitOptions.None);
   int httpStatus; if (lines[0].Length>=12 && Int32.TryParse(lines[0].Substring(9,3),out httpStatus)) result.UpgradeStatus=httpStatus.ToString();
   if (!lines[0].StartsWith("HTTP/1.1 101 ")) {
    if (lines[0].StartsWith("HTTP/1.1 429 ")) result.IrcReason="CONNECTION_LIMIT";
    if (lines[0].StartsWith("HTTP/1.1 403 ")) result.IrcReason="ACCESS_DENIED";
    throw new IOException("Upgrade refused");
   }
   Dictionary<string,string> fields=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
   for (int i=1;i<lines.Length;i++) {
    int colon=lines[i].IndexOf(':'); if (colon<=0) continue;
    string name=lines[i].Substring(0,colon).Trim(); if (fields.ContainsKey(name)) throw new IOException("Duplicate header");
    fields.Add(name,lines[i].Substring(colon+1).Trim());
   }
   string expected; using (SHA1 sha=SHA1.Create()) expected=Convert.ToBase64String(sha.ComputeHash(Encoding.ASCII.GetBytes(key+"258EAFA5-E914-47DA-95CA-C5AB0DC85B11")));
   if (!fields.ContainsKey("Sec-WebSocket-Accept") || fields["Sec-WebSocket-Accept"]!=expected || !fields.ContainsKey("Upgrade") || !fields["Upgrade"].Equals("websocket",StringComparison.OrdinalIgnoreCase) || !fields.ContainsKey("Connection") || Array.FindIndex(fields["Connection"].Split(','),x=>x.Trim().Equals("Upgrade",StringComparison.OrdinalIgnoreCase))<0) throw new IOException("Invalid upgrade");

   result.Subprotocol=fields.ContainsKey("Sec-WebSocket-Protocol") ? fields["Sec-WebSocket-Protocol"] : "";
   if (result.Subprotocol!="" && result.Subprotocol!="binary" && result.Subprotocol!="binary.ircv3.net" && result.Subprotocol!="text.ircv3.net") throw new IOException("Invalid IRC subprotocol");
   return new IrcWebSocketStream(stream,clock,totalMs,result.Subprotocol);
  }
  sealed class IrcWebSocketStream : Stream {
   readonly Stream inner; readonly Stopwatch clock; readonly int total; readonly byte messageType; readonly bool legacy;
   byte[] pending=new byte[0]; int offset; bool closed;
   readonly UTF8Encoding utf8=new UTF8Encoding(false,true);
   public IrcWebSocketStream(Stream inner,Stopwatch clock,int total,string protocol) { this.inner=inner; this.clock=clock; this.total=total; messageType=(byte)(protocol=="text.ircv3.net"?1:2); legacy=protocol=="" || protocol=="binary"; }
   public override bool CanRead { get { return true; } } public override bool CanWrite { get { return true; } } public override bool CanSeek { get { return false; } }
   public override long Length { get { throw new NotSupportedException(); } } public override long Position { get { throw new NotSupportedException(); } set { throw new NotSupportedException(); } }
   public override int WriteTimeout { get { return inner.WriteTimeout; } set { inner.WriteTimeout=value; } }
   public override void Flush() { inner.Flush(); }
   public override long Seek(long offset,SeekOrigin origin) { throw new NotSupportedException(); } public override void SetLength(long value) { throw new NotSupportedException(); }
   void Frame(byte opcode,byte[] data,int at,int count) {
    if (count>8192) throw new IOException("Frame limit");
    byte[] mask=new byte[4]; using (RandomNumberGenerator rng=RandomNumberGenerator.Create()) rng.GetBytes(mask);
    MemoryStream frame=new MemoryStream(); frame.WriteByte((byte)(128|opcode));
    if (count<126) frame.WriteByte((byte)(128|count));
    else { frame.WriteByte(254); frame.WriteByte((byte)(count>>8)); frame.WriteByte((byte)count); }
    frame.Write(mask,0,4); for(int i=0;i<count;i++) frame.WriteByte((byte)(data[at+i]^mask[i%4]));
    byte[] bytes=frame.ToArray(); frame.Dispose(); inner.Write(bytes,0,bytes.Length);
   }
   public override void Write(byte[] data,int at,int count) {
    if (closed) throw new IOException("WebSocket closed");
    if (count<2 || data[at+count-2]!=13 || data[at+count-1]!=10) throw new IOException("IRC line requires CRLF");
    for(int i=0;i<count-2;i++) if(data[at+i]==0 || data[at+i]==10 || data[at+i]==13) throw new IOException("Invalid IRC line");
    Frame(messageType,data,at,count-2);
   }
   public override int Read(byte[] data,int at,int count) {
    if (count==0) return 0;
    while (offset>=pending.Length) {
     if (closed) return 0;
     using (MemoryStream message=new MemoryStream()) {
      int messageOpcode=0;
      while (true) {
       byte[] header=new byte[2]; ReadExact(inner,header,2,clock,total);
       bool fin=(header[0]&128)!=0; int opcode=header[0]&15; int size=header[1]&127;
       if ((header[0]&112)!=0 || (header[1]&128)!=0 || size==127) throw new IOException("Invalid frame");
       if (size==126) { byte[] extra=new byte[2]; ReadExact(inner,extra,2,clock,total); size=(extra[0]<<8)|extra[1]; if(size<126) throw new IOException("Invalid length"); }
       if (opcode>=8 && (!fin || size>125)) throw new IOException("Invalid control frame");
       if(size>8192 || (opcode<8 && message.Length+size>8192)) throw new IOException("Message limit");
       byte[] payload=new byte[size]; ReadExact(inner,payload,size,clock,total);
       if (opcode==8) { closed=true; try { Frame(8,payload,0,size); } catch {} if(message.Length>0) throw new IOException("Incomplete message"); return 0; }
       if (opcode==9) { Frame(10,payload,0,size); continue; } if(opcode==10) continue;
       if (opcode==0) { if(messageOpcode==0) throw new IOException("Unexpected continuation"); }
       else if (opcode==1 || opcode==2) { if(messageOpcode!=0 || (!legacy && opcode!=messageType)) throw new IOException("Unexpected message type"); messageOpcode=opcode; }
       else throw new IOException("Invalid opcode");
       message.Write(payload,0,size);
       if(fin) break;
      }
      byte[] bytes=message.ToArray(); int length=bytes.Length;
      if(messageOpcode==1) utf8.GetCharCount(bytes,0,length);
      if(legacy) while(length>0 && (bytes[length-1]==13 || bytes[length-1]==10)) length--;
      for(int i=0;i<length;i++) if(bytes[i]==0 || bytes[i]==10 || bytes[i]==13) throw new IOException("Embedded line break");
      if(length==0) continue;
      pending=new byte[length+2]; Buffer.BlockCopy(bytes,0,pending,0,length); pending[length]=13; pending[length+1]=10; offset=0;
     }
    }
    int amount=Math.Min(count,pending.Length-offset); Buffer.BlockCopy(pending,offset,data,at,amount); offset+=amount; return amount;
   }
   protected override void Dispose(bool disposing) { if(disposing) { if(!closed) { try { Frame(8,new byte[0],0,0); } catch {} } closed=true; inner.Dispose(); } base.Dispose(disposing); }
  }
  static string Reason(string line) {
   string l = line.ToLowerInvariant();
   if (l.Contains("too many") || l.Contains("throttl") || l.Contains("flood")) return "CONNECTION_LIMIT";
   if (l.Contains("banned") || l.Contains("k-lined") || l.Contains("g-lined") || l.Contains("z-lined")) return "ACCESS_DENIED";
   if (l.Contains("password") || l.Contains("sasl") || l.Contains("authentication")) return "AUTH_REQUIRED";
   return "SERVER_REFUSED";
  }

  public static ConnectionResult Connect(string host, string address, int port, bool tls, bool irc, int totalMs) {
   return ConnectTransport(host,address,port,tls,irc,totalMs,"tcp","/");
  }
  public static ConnectionResult ConnectTransport(string host, string address, int port, bool tls, bool irc, int totalMs, string transport, string path) {
   ConnectionResult r = new ConnectionResult(); Stopwatch all = Stopwatch.StartNew(), stage = Stopwatch.StartNew();
   TcpClient tcp = null; Stream stream = null; bool ircStarted = false;
   bool websocket = transport == "wss" || transport == "ws";
   if (transport != "tcp" && !websocket || transport == "wss" && !tls || transport == "ws" && !IPAddress.IsLoopback(IPAddress.Parse(address))) { r.Code="CONFIG_INVALID_TRANSPORT"; return r; }
   if (websocket && (String.IsNullOrEmpty(path) || !path.StartsWith("/") || path.StartsWith("//") || path.Length > 2048 || path.IndexOfAny(new char[] {'\r','\n',' ','\t','#','\\'}) >= 0)) { r.Code="CONFIG_INVALID_WSS_PATH"; return r; }
   try {
    IPAddress ip = IPAddress.Parse(address); tcp = new TcpClient(ip.AddressFamily); tcp.NoDelay = true;
    if (!Wait(tcp.ConnectAsync(ip,port),Left(all,totalMs,5000))) { r.Tcp = "error"; r.Code = "TCP_TIMEOUT"; return r; }
    r.Tcp = "ok"; r.TcpMs = stage.ElapsedMilliseconds; stream = tcp.GetStream();
    if (tls) {
     stage.Restart();
     SslStream ssl = new SslStream(stream,false,delegate(object sender,X509Certificate certificate,X509Chain chain,SslPolicyErrors errors) {
      r.CertificateErrors = errors.ToString(); List<string> statuses = new List<string>();
      if (chain != null) foreach (X509ChainStatus status in chain.ChainStatus) if (!statuses.Contains(status.Status.ToString())) statuses.Add(status.Status.ToString());
      r.ChainStatus = String.Join(",",statuses.ToArray()); return errors == SslPolicyErrors.None;
     });
     stream = ssl; SslProtocols protocols = SslProtocols.Tls12;
     if (Enum.IsDefined(typeof(SslProtocols),"Tls13")) protocols |= (SslProtocols)Enum.Parse(typeof(SslProtocols),"Tls13");
     if (!Wait(ssl.AuthenticateAsClientAsync(host,null,protocols,true),Left(all,totalMs,8000))) { r.Tls = "error"; r.Code = "TLS_TIMEOUT"; return r; }
     if (!ssl.IsAuthenticated || !ssl.IsEncrypted) { r.Tls = "error"; r.Code = "TLS_FAILED"; return r; }
     r.Tls = "ok"; r.TlsMs = stage.ElapsedMilliseconds; r.Protocol = ssl.SslProtocol.ToString();
    }
    if (websocket) {
     r.Wss = "error";
     stream = UpgradeWebSocket(stream,host,port,path,all,totalMs,r);
     r.Wss = "ok";
    }
    r.Code = websocket ? "WSS_OK" : tls ? "TLS_OK" : "TCP_OK";
    if (!irc) return r;
    stage.Restart(); string nick = "Diag_" + Guid.NewGuid().ToString("N").Substring(0,8);
    ircStarted = true; Send(stream,"NICK " + nick); Send(stream,"USER ircdiag 0 * :IRC connectivity diagnostic");
    byte[] buffer = new byte[2048]; StringBuilder pending = new StringBuilder(); int readTotal = 0;
    while (Left(all,totalMs,15000) > 0 && stage.ElapsedMilliseconds < 15000) {
     int timeout = Math.Min(Left(all,totalMs,15000),15000-(int)stage.ElapsedMilliseconds);
     Task<int> read = stream.ReadAsync(buffer,0,buffer.Length);
     if (!Wait(read,timeout)) { r.Irc = "error"; r.Code = "IRC_TIMEOUT"; return r; }
     if (read.Result == 0) { r.Irc = "error"; r.Code = "IRC_CLOSED"; return r; }
     readTotal += read.Result;
     if (readTotal > 65536) { r.Irc = "error"; r.Code = "IRC_REPLY_LIMIT"; return r; }
     pending.Append(Encoding.UTF8.GetString(buffer,0,read.Result));
     string value = pending.ToString(); int end;
     while ((end = value.IndexOf('\n')) >= 0) {
      string line = value.Substring(0,end).TrimEnd('\r'); value = value.Substring(end+1);
      if (line.Length > 8192) { r.Irc = "error"; r.Code = "IRC_REPLY_LIMIT"; return r; }
      if (line.StartsWith("@")) { int space = line.IndexOf(' '); line = space < 0 ? "" : line.Substring(space+1); }
      if (line.StartsWith(":")) { int space = line.IndexOf(' '); line = space < 0 ? "" : line.Substring(space+1); }
      int split = line.IndexOf(' '); string command = split < 0 ? line : line.Substring(0,split);
      if ((command.Equals("NOTICE",StringComparison.OrdinalIgnoreCase) || command.Equals("ERROR",StringComparison.OrdinalIgnoreCase) || command == "465") && IsRestriction(line)) {
       r.Irc="error"; r.Code="IRC_REJECTED"; r.IrcReason=Reason(line); return r;
      }
      if (command.Equals("PING",StringComparison.OrdinalIgnoreCase)) { string payload = split < 0 ? ":diagnostic" : line.Substring(split+1); if (payload.Length <= 400) { Send(stream,"PONG " + payload); r.PongSent = true; } }
      else if (command == "433") { if (!r.NickRetried) { r.NickRetried = true; Send(stream,"NICK Diag_" + Guid.NewGuid().ToString("N").Substring(0,8)); } else { r.Irc = "error"; r.Code = "IRC_NICK_REJECTED"; return r; } }
      else if (command == "001") { r.Irc = "ok"; r.Code = "IRC_OK"; r.IrcMs = stage.ElapsedMilliseconds; return r; }
      else if (command.Equals("ERROR",StringComparison.OrdinalIgnoreCase) || command == "463" || command == "464" || command == "465") { r.Irc = "error"; r.Code = "IRC_REJECTED"; r.IrcReason = command == "465" ? "ACCESS_DENIED" : Reason(line); return r; }
     }
     if (value.Length > 8192) { r.Irc = "error"; r.Code = "IRC_REPLY_LIMIT"; return r; }
     pending.Clear(); pending.Append(value);
    }
    r.Irc = "error"; r.Code = "IRC_TIMEOUT";
   } catch (Exception error) {
    Exception e = Unwrap(error); SocketException socket = e as SocketException;
    if (socket != null) r.SocketError = socket.SocketErrorCode.ToString();
    if (r.Tcp != "ok") { r.Tcp = "error"; r.Code = socket != null && socket.SocketErrorCode == SocketError.ConnectionRefused ? "TCP_REFUSED" : "TCP_FAILED"; }
    else if (tls && r.Tls != "ok") { r.Tls = "error"; r.Code = r.CertificateErrors.Length > 0 && r.CertificateErrors != "None" ? "TLS_CERTIFICATE" : "TLS_FAILED"; }
    else if (websocket && r.Wss != "ok") { r.Wss="error"; r.Code="WSS_UPGRADE_FAILED"; }
    else { r.Irc = "error"; r.Code = "IRC_IO_ERROR"; }
   } finally {
    if (stream != null) { try { if (ircStarted) { Send(stream,"QUIT :Connectivity diagnostic completed"); r.QuitSent = true; } } catch (Exception) {} try { stream.Dispose(); } catch (Exception) {} }
    if (tcp != null) tcp.Close();
   }
   return r;
  }
 }
}
'@ -IgnoreWarnings -WarningAction SilentlyContinue -ErrorAction Stop
}

function Read-ProfileFile([string]$Path) {
    $sections = @{}; $current = ''
    $allowed = @('active_profile','ui_language','address','port','tls')
    if ((Get-Item -LiteralPath $Path).Length -gt 1048576) { throw 'CONFIG_TOO_LARGE' }
    $bytes=[IO.File]::ReadAllBytes($Path)
    try { $contents=([Text.UTF8Encoding]::new($false,$true)).GetString($bytes).TrimStart([char]0xFEFF) }
    catch { $contents=([Text.Encoding]::GetEncoding(1251)).GetString($bytes) }
    foreach ($line in $contents.Split([char]10)) {
        $text = $line.Trim()
        if ($text -match '^\[([a-zA-Z0-9_-]+)\]$') {
            $current = $matches[1].ToLowerInvariant()
            if ($sections.ContainsKey($current)) { throw 'CONFIG_DUPLICATE_SECTION' }
            $sections[$current] = @{}
        } elseif ($current -and $text -match '^([a-zA-Z0-9_]+)\s*=\s*(.*)$') {
            $key = $matches[1].ToLowerInvariant(); $value = $matches[2].Trim()
            if ($key -in $allowed) {
                if ($sections[$current].ContainsKey($key)) { throw 'CONFIG_DUPLICATE_KEY' }
                $sections[$current][$key] = $value
            }
        }
    }
    return $sections
}
function Convert-ServerName([string]$Value) {
    $hostName = $Value.Trim().Trim('[',']')
    if (-not $hostName -or $hostName.Length -gt 253 -or $hostName -match '[\s/\\@\x00-\x1F]') { throw 'CONFIG_INVALID_HOST' }
    $ip = $null
    if ([Net.IPAddress]::TryParse($hostName,[ref]$ip)) { return $ip.ToString() }
    $ascii = ([Globalization.IdnMapping]::new()).GetAscii($hostName)
    if ([Uri]::CheckHostName($ascii) -ne [UriHostNameType]::Dns) { throw 'CONFIG_INVALID_HOST' }
    return $ascii.ToLowerInvariant()
}
function Convert-ProfileSections([hashtable]$Sections,[bool]$Saved) {
    $generalName = if ($Saved) { 'general' } else { 'general_default' }
    $general = $Sections[$generalName]; if ($null -eq $general) { $general = @{} }
    $active = [string]$general['active_profile']; if (-not $active) { $active = 'main-1' }
    $profiles = @(); $issues = @()
    foreach ($name in @($Sections.Keys | Sort-Object)) {
        $pattern = if ($Saved) { '^profile_(.+)$' } else { '^profile_(.+)_default$' }
        if ($name -notmatch $pattern) { continue }
        $id = $matches[1]; $values = $Sections[$name]
        try {
            $server = Convert-ServerName ([string]$values['address'])
            $port = 0; if (-not [int]::TryParse([string]$values['port'],[ref]$port) -or $port -lt 1 -or $port -gt 65535) { throw 'CONFIG_INVALID_PORT' }
            $flag = ([string]$values['tls']).ToLowerInvariant()
            if ($flag -notin @('true','false','yes','no','1','0','on','off')) { throw 'CONFIG_INVALID_TLS' }

            $transport=([string]$values['transport']).Trim().ToLowerInvariant(); if (-not $transport) { $transport='tcp' }
            if ($transport -notin @('tcp','wss')) { throw 'CONFIG_INVALID_TRANSPORT' }
            $tls=($flag -in @('true','yes','1','on'))
            if ($transport -eq 'wss' -and -not $tls) { throw 'CONFIG_WSS_REQUIRES_TLS' }
            $path=([string]$values['websocket_path']).Trim(); if (-not $path) { $path='/' }
            if (-not $path.StartsWith('/') -or $path.StartsWith('//') -or $path.Length -gt 2048 -or $path -match '[\s\\#\x00-\x1F\x7F]' -or $path -match '%(0[0-9a-f]|1[0-9a-f]|7f)') { throw 'CONFIG_INVALID_WSS_PATH' }
            $profiles += [pscustomobject]@{Name=$id;Host=$server;Port=$port;Tls=$tls;Transport=$transport;WebSocketPath=$path;Active=($id -eq $active);Valid=$true}
        } catch { $issues += [pscustomobject]@{Profile=$id;Code=([string]$_.Exception.Message)} }
    }
    return [pscustomobject]@{Profiles=@($profiles | Sort-Object @{Expression={-not $_.Active}},Name);Issues=$issues;Language=[string]$general['ui_language'];Active=$active}
}
function Resolve-AppDataRoot([string]$Root) {
    if (-not $Root) { return '' }
    $fs = Join-Path $Root 'fsgame.ltx'
    if (Test-Path -LiteralPath $fs -PathType Leaf) {
        foreach ($line in [IO.File]::ReadAllLines($fs)) {
            if ($line -notmatch '^\s*\$app_data_root\$\s*=\s*(.*)$') { continue }
            $parts = $matches[1].Split('|') | ForEach-Object { $_.Trim() }
            if ($parts.Count -lt 3) { break }
            $base = $parts[2]; $tail = if ($parts.Count -gt 3) { $parts[3] } else { '' }
            if ($base -eq '$fs_root$') { $base = $Root }
            if ([IO.Path]::IsPathRooted($base)) { return [IO.Path]::GetFullPath((Join-Path $base $tail)) }
        }
    }
    return (Join-Path $Root 'appdata')
}
function Get-DiagnosticContext([string]$SelectedGame = '',[string]$SelectedAddon = '',[switch]$NetworkOnly) {
    if ($NetworkOnly) {
        return [pscustomobject]@{GameRoot='';AddonRoot='';DataRoot='';Source='fallback';SourcePath='';Profiles=@(
            [pscustomobject]@{Name='main-1';Host='nexus.hybridirc.com';Port=6697;Tls=$true;Transport='tcp';WebSocketPath='/';Active=$true;Valid=$true},
            [pscustomobject]@{Name='main-2';Host='irc.hybridirc.com';Port=6697;Tls=$true;Transport='tcp';WebSocketPath='/';Active=$false;Valid=$true},
            [pscustomobject]@{Name='main-3-wss';Host='irc.hybridirc.com';Port=7002;Tls=$true;Transport='wss';WebSocketPath='/';Active=$false;Valid=$true});Issues=@();BridgePaths=@();LogPath='';WebUrl='https://webchat.hybridirc.com/';UiLanguage='';KnownInstall=$false;NetworkOnly=$true}
    }
    $game = ''; $addon = ''; $candidates = [Collections.Generic.List[string]]::new()
    foreach ($root in @($SelectedAddon,$SelectedGame)) { if ($root -and (Test-Path -LiteralPath $root -PathType Container)) { $candidates.Add([IO.Path]::GetFullPath($root)) } }
    if (-not $SelectedAddon) {
        $bridges=@(Get-Process -Name 'pf_irc_bridge' -ErrorAction SilentlyContinue)
        if ($bridges.Count -eq 1) { try { $candidates.Add([IO.Path]::GetDirectoryName([IO.Path]::GetDirectoryName($bridges[0].MainModule.FileName))) } catch {} }
    }
    $parent = $script:EntryRoot
    for ($index=0; $index -lt 5 -and $parent; $index++) { $candidates.Add($parent); $parent = [IO.Path]::GetDirectoryName($parent) }
    if (-not $SelectedGame) {
        $running = @(Get-Process -Name 'AnomalyDX*' -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '^AnomalyDX(8|9|10|11)(AVX|[_-].*)?$' })
        if ($running.Count -eq 1) { try { $candidates.Add([IO.Path]::GetDirectoryName([IO.Path]::GetDirectoryName($running[0].MainModule.FileName))) } catch {} }
    }
    foreach ($root in $candidates) {
        if (-not $game -and (Test-Path -LiteralPath (Join-Path $root 'fsgame.ltx') -PathType Leaf)) { $game = $root }
        if (-not $addon -and (Test-Path -LiteralPath (Join-Path $root 'gamedata\configs\pf_irc_chat_profiles.ltx') -PathType Leaf)) { $addon = $root }
    }
    $context = [pscustomobject]@{GameRoot=$game;AddonRoot=$addon;DataRoot='';Source='fallback';SourcePath='';Profiles=@();Issues=@();BridgePaths=@();LogPath='';WebUrl='https://webchat.hybridirc.com/';UiLanguage='';KnownInstall=([bool]($game -or $addon));NetworkOnly=$false}
    if ($game) {
        $context.DataRoot = Resolve-AppDataRoot $game
        $context.LogPath = Join-Path $context.DataRoot 'logs\pf_irc_chat_multichannel_bridge.log'
    }
    if ($addon) {
        $context.SourcePath = Join-Path $addon 'gamedata\configs\pf_irc_chat_profiles.ltx'
        $context.Source = 'bundled'; $context.KnownInstall = $true
    }
    if ($context.DataRoot) {
        $saved = Join-Path $context.DataRoot 'pf_irc_chat_multichannel\profiles.ltx'
        if (Test-Path -LiteralPath $saved -PathType Leaf) { $context.SourcePath=$saved; $context.Source='saved' }
    }
    if ($context.SourcePath) {
        try {
            $parsed = Convert-ProfileSections (Read-ProfileFile $context.SourcePath) ($context.Source -eq 'saved')
            $context.Profiles = $parsed.Profiles; $context.Issues=$parsed.Issues; $context.UiLanguage=$parsed.Language
            if ($context.Profiles.Count -eq 0) { $context.Issues += [pscustomobject]@{Profile='';Code='CONFIG_NO_VALID_PROFILES'} }
        } catch { $context.Issues += [pscustomobject]@{Profile='';Code='CONFIG_READ_FAILED'} }
    } else {
        $context.Profiles=@(
            [pscustomobject]@{Name='main-1';Host='nexus.hybridirc.com';Port=6697;Tls=$true;Transport='tcp';WebSocketPath='/';Active=$true;Valid=$true},
            [pscustomobject]@{Name='main-2';Host='irc.hybridirc.com';Port=6697;Tls=$true;Transport='tcp';WebSocketPath='/';Active=$false;Valid=$true},
            [pscustomobject]@{Name='main-3-wss';Host='irc.hybridirc.com';Port=7002;Tls=$true;Transport='wss';WebSocketPath='/';Active=$false;Valid=$true})
    }
    foreach ($root in @($addon,$game)) {
        if ($root) { $path=Join-Path $root 'bin\pf_irc_bridge.exe'; if (Test-Path -LiteralPath $path -PathType Leaf) { $context.BridgePaths += [IO.Path]::GetFullPath($path) } }
    }
    $context.BridgePaths=@($context.BridgePaths | Select-Object -Unique)
    return $context
}

function Get-HybridPlainPorts {
    return @(@(6667,7000)+@(6660..6669) | Select-Object -Unique)
}
function Get-ProbeProfiles([object]$Context) {
    $profiles=@($Context.Profiles | Select-Object -First 8)
    $hybrid=@($profiles | Where-Object { $_.Host -match '(^|\.)hybridirc\.com$' })
    if (-not $hybrid.Count) { return $profiles }
    $active=@($profiles | Where-Object { $_.Active } | Select-Object -First 1)
    $edit=if ($active.Count) {$active[0].Name} else {$profiles[0].Name}
    foreach ($target in @(@{Name='sirius';Host='sirius.hybridirc.com'},@{Name='ipv4';Host='ipv4.hybridirc.com'},@{Name='ipv6';Host='ipv6.hybridirc.com'})) {
        if (@($profiles | Where-Object { $_.Host -eq $target.Host }).Count) { continue }
        $profiles+=@([pscustomobject]@{Name=('candidate_'+$target.Name);Host=$target.Host;Port=6697;Tls=$true;Active=$false;Valid=$true;ProbeOnly=$true;EditProfileName=$edit})
    }
    if (-not @($profiles | Where-Object { (Get-ProfileTransport $_) -eq 'wss' }).Count) {
        $profiles+=@([pscustomobject]@{Name='candidate_wss';Host='irc.hybridirc.com';Port=7002;Tls=$true;Transport='wss';WebSocketPath='/';Active=$false;Valid=$true;ProbeOnly=$true;EditProfileName=$edit})
    }
    return $profiles
}
function Select-ProbeAddresses([string]$HostName,[string[]]$Addresses) {
    if ($HostName -eq 'ipv4.hybridirc.com') { return @($Addresses | Where-Object { $_ -notmatch ':' }) }
    if ($HostName -eq 'ipv6.hybridirc.com') { return @($Addresses | Where-Object { $_ -match ':' }) }
    return @($Addresses)
}
function Get-AdviceProfileName([object]$Profile) {
    if ($Profile.PSObject.Properties['EditProfileName'] -and $Profile.EditProfileName) { return $Profile.EditProfileName }
    return $Profile.Name
}
function Test-PortFilter([object[]]$Values,[int[]]$Ports) {
    foreach ($item in $Values) {
        foreach ($part in ([string]$item).Split(',')) {
            $value=$part.Trim()
            if ($value -eq 'Any' -or $value -eq '*') { return $true }
            $number=0
            if ([int]::TryParse($value,[ref]$number) -and $number -in $Ports) { return $true }
            if ($value -match '^(\d+)-(\d+)$') { foreach ($port in $Ports) { if ($port -ge [int]$matches[1] -and $port -le [int]$matches[2]) { return $true } } }
        }
    }
    return $false
}
function Test-AddressScope([string[]]$Scopes,[string[]]$Addresses) {
    if (-not $Scopes -or -not $Addresses) { return 'unknown' }
    $unknown=$false
    foreach ($scope in $Scopes) {
        if ($scope -in @('Any','*','0.0.0.0/0','::/0')) { return 'yes' }
        $split=$scope.Split('/'); $network=$null
        if (-not [Net.IPAddress]::TryParse($split[0],[ref]$network)) { $unknown=$true; continue }
        $bytes=$network.GetAddressBytes(); $bits=$bytes.Length * 8
        if ($split.Count -gt 1) { $bits=0; if (-not [int]::TryParse($split[1],[ref]$bits) -or $bits -lt 0 -or $bits -gt $bytes.Length*8) { $unknown=$true; continue } }
        foreach ($address in $Addresses) {
            $ip=$null; if (-not [Net.IPAddress]::TryParse($address,[ref]$ip)) { continue }
            $other=$ip.GetAddressBytes(); if ($other.Length -ne $bytes.Length) { continue }
            $same=$true
            for ($i=0; $i -lt $bytes.Length; $i++) {
                $take=[math]::Min(8,[math]::Max(0,$bits-$i*8)); if ($take -eq 0) { break }
                $mask=256 - [math]::Pow(2,8-$take)
                if (($bytes[$i] -band [int]$mask) -ne ($other[$i] -band [int]$mask)) { $same=$false; break }
            }
            if ($same) { return 'yes' }
        }
    }
    if ($unknown) { return 'unknown' }
    return 'no'
}
function Write-WorkerSnapshot([object]$Data,[string]$Path) {
    $parent=[IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($Path))
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) { return }
    [IO.File]::WriteAllText($Path,($Data | ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
}
function Get-LocalSnapshot([object]$InputData,[string]$SnapshotPath = '') {
    $data=[pscustomobject]@{Status='partial';Programs=@();Services=@();Drivers=@();Adapters=@();Antivirus=@();Proxy=$false;FirewallRules=@();FirewallProfiles=@();FirewallComplete=$false;Os='';Notes=@()}
    $catalog=@(
        @{Pattern='^(winws2?|goodbyedpi|ciadpi|byedpi)$';Name='zapret / WinDivert / DPI tool';Hint='dpi'},
        @{Pattern='^adguard(svc)?$';Name='AdGuard';Hint='adguard'},
        @{Pattern='^(wireguard|openvpn|openvpn-gui|nordvpn|nordvpn-service|surfshark|protonvpn|protonvpnservice|mullvad-vpn|mullvad-daemon|expressvpn|windscribe|psiphon.*|amneziavpn.*|outline|warp-svc|cloudflare.?warp|tailscale.*)$';Name='VPN';Hint='vpn'},
        @{Pattern='^(sing-box|xray|v2ray|v2rayn|nekoray|nekobox|hiddify.*|clash.*|mihomo.*)$';Name='Proxy / tunnel';Hint='vpn'})
    try {
        foreach ($process in Get-Process -ErrorAction Stop) {
            foreach ($entry in $catalog) {
                if ($process.ProcessName -match $entry.Pattern) {
                    $data.Programs += [pscustomobject]@{Name=$process.ProcessName;Kind=$entry.Name;Hint=$entry.Hint;State='Running'}; break
                }
            }
        }
        $data.Programs=@($data.Programs | Sort-Object Name -Unique)
    } catch { $data.Notes += 'PROCESSES_UNAVAILABLE' }
    try {
        Add-Type -AssemblyName System.ServiceProcess -ErrorAction Stop
        foreach ($service in [ServiceProcess.ServiceController]::GetServices()) {
            try {
                if ($service.ServiceName -match '(?i)adguard|windivert|zapret|goodbyedpi|wireguard|openvpn|nordvpn|protonvpn|mullvad|surfshark|amnezia|warp|expressvpn|sing.?box|v2ray|clash|mihomo' -and $service.Status -eq [ServiceProcess.ServiceControllerStatus]::Running) {
                    $data.Services += [pscustomobject]@{Name=$service.ServiceName;State='Running'}
                }
            } catch { $data.Notes += 'SERVICE_STATUS_UNAVAILABLE' } finally { $service.Dispose() }
        }
    } catch { $data.Notes += 'SERVICES_UNAVAILABLE' }
    try {
        $drivers=@(Get-CimInstance -ClassName Win32_SystemDriver -Filter "Name LIKE '%divert%' OR Name LIKE '%zapret%'" -Property Name,State -OperationTimeoutSec 4 -ErrorAction Stop)
        $data.Drivers=@($drivers | Where-Object { $_.State -eq 'Running' } | ForEach-Object { [pscustomobject]@{Name=$_.Name;State='Running'} })
    } catch { $data.Notes += 'DRIVERS_UNAVAILABLE' }
    try {
        $adapters=@(Get-CimInstance -ClassName Win32_NetworkAdapter -Filter 'NetEnabled = True' -Property Description -OperationTimeoutSec 4 -ErrorAction Stop)
        $data.Adapters=@($adapters | Where-Object { $_.Description -match '(?i)vpn|wireguard|wintun|tap.windows|tun|tailscale|warp' } | ForEach-Object { [pscustomobject]@{Type=([string]$_.Description);State='Active'} })
    } catch { $data.Notes += 'ADAPTERS_UNAVAILABLE' }
    try {
        $av=@(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -Property displayName -OperationTimeoutSec 4 -ErrorAction Stop)
        $data.Antivirus=@($av | ForEach-Object { [string]$_.displayName } | Select-Object -Unique)
    } catch { $data.Notes += 'SECURITY_PRODUCTS_UNAVAILABLE' }
    try {
        $proxy=Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
        $data.Proxy=($proxy.ProxyEnable -eq 1 -or -not [string]::IsNullOrEmpty([string]$proxy.AutoConfigURL))
    } catch { $data.Notes += 'PROXY_UNAVAILABLE' }
    try {
        $os=Get-CimInstance -ClassName Win32_OperatingSystem -Property Caption,Version,BuildNumber -OperationTimeoutSec 4 -ErrorAction Stop
        $data.Os=([string]$os.Caption + ' ' + [string]$os.Version + ' (build ' + [string]$os.BuildNumber + ')')
    } catch { $data.Os=[Environment]::OSVersion.VersionString }
    if ($SnapshotPath) { Write-WorkerSnapshot $data $SnapshotPath }
    try {
        $profiles=@(Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction Stop)
        $data.FirewallProfiles=@($profiles | ForEach-Object { [pscustomobject]@{Name=([string]$_.Name);Enabled=([string]$_.Enabled);Outbound=([string]$_.DefaultOutboundAction)} })
        $active=@(Get-NetConnectionProfile -ErrorAction Stop | ForEach-Object { if ([string]$_.NetworkCategory -eq 'DomainAuthenticated') { 'Domain' } else { [string]$_.NetworkCategory } } | Select-Object -Unique)
        if ($SnapshotPath) { Write-WorkerSnapshot $data $SnapshotPath }
        $rules=@(Get-NetFirewallRule -PolicyStore ActiveStore -Enabled True -Direction Outbound -Action Block -ErrorAction Stop)
        $clock=[Diagnostics.Stopwatch]::StartNew(); $examined=0; $truncated=$false
        foreach ($rule in $rules) {
            if ($clock.Elapsed.TotalSeconds -gt 12 -or $examined -ge 100) { $truncated=$true; break }; $examined++
            $ruleProfiles=([string]$rule.Profile).Split(',') | ForEach-Object { $_.Trim() }
            if ($active.Count -gt 0 -and 'Any' -notin $ruleProfiles -and @($ruleProfiles | Where-Object { $_ -in $active }).Count -eq 0) { continue }
            $app=$rule | Get-NetFirewallApplicationFilter -ErrorAction Stop
            $program=[string]$app.Program
            if ($program -notin @('Any','*') -and $program -notin @($InputData.BridgePaths)) { continue }
            $port=$rule | Get-NetFirewallPortFilter -ErrorAction Stop
            if ([string]$port.Protocol -notin @('TCP','6','Any','256')) { continue }
            if (-not (Test-PortFilter @($port.RemotePort) @($InputData.Ports))) { continue }
            $address=$rule | Get-NetFirewallAddressFilter -ErrorAction Stop
            $scope=Test-AddressScope @($address.RemoteAddress) @($InputData.RemoteAddresses)
            if ($scope -eq 'no') { continue }
            $data.FirewallRules += [pscustomobject]@{Name=([string]$rule.DisplayName);Program=$program;RemotePort=([string]::Join(',',@($port.RemotePort)));Profile=([string]$rule.Profile);AddressMatch=$scope;Managed=([string]$rule.PolicyStoreSourceType -eq 'GroupPolicy');Certainty='candidate'}
            if ($data.FirewallRules.Count -ge 20) { $truncated=$true; break }
        }
        $data.FirewallComplete=-not $truncated
        if ($truncated) { $data.Notes += 'FIREWALL_TRUNCATED' }
    } catch { $data.Notes += 'FIREWALL_UNAVAILABLE' }
    $data.Status='ok'
    if ($SnapshotPath) { Write-WorkerSnapshot $data $SnapshotPath }
    return $data
}

function Start-LocalWorker([object]$Context,[object[]]$Profiles,[string[]]$RemoteAddresses,[string]$ReportRoot) {
    $workRoot=Join-Path $ReportRoot '.work'
    $folder=Join-Path $workRoot ([Guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($folder)
    $inputFile=Join-Path $folder 'input.json'; $outputFile=Join-Path $folder 'output.json'
    $checkedPorts=@($Profiles | ForEach-Object {
        $_.Port
        if ($_.Host -match '(^|\.)hybridirc\.com$') { 6697; Get-HybridPlainPorts }
    } | Select-Object -Unique)
    $inputData=@{BridgePaths=@($Context.BridgePaths);Ports=$checkedPorts;RemoteAddresses=$RemoteAddresses}
    [IO.File]::WriteAllText($inputFile,($inputData | ConvertTo-Json -Depth 6),[Text.UTF8Encoding]::new($false))
    $arguments=@('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-File',$script:EntryPath,'-CollectLocal','-WorkerInput',$inputFile,'-WorkerOutput',$outputFile)
    $start=[Diagnostics.ProcessStartInfo]::new()
    $start.FileName=Get-PowerShellPath; $start.Arguments=($arguments | ForEach-Object { Quote-NativeArgument $_ }) -join ' '
    $start.UseShellExecute=$false; $start.CreateNoWindow=$true; $start.WindowStyle=[Diagnostics.ProcessWindowStyle]::Hidden
    $process=[Diagnostics.Process]::Start($start)
    return [pscustomobject]@{Process=$process;Folder=$folder;WorkRoot=$workRoot;Output=$outputFile;Started=[DateTime]::UtcNow}
}
function Finish-LocalWorker([object]$Worker) {
    $data=$null
    try {
        $elapsed=([DateTime]::UtcNow-$Worker.Started).TotalMilliseconds
        $wait=[math]::Min((Get-TimeBudget 20000),[math]::Max(0,25000-$elapsed))
        if (-not $Worker.Process.HasExited -and $wait -gt 0) { [void]$Worker.Process.WaitForExit([int]$wait) }
        if (-not $Worker.Process.HasExited) { $Worker.Process.Kill(); [void]$Worker.Process.WaitForExit(2000) }
        if (Test-Path -LiteralPath $Worker.Output -PathType Leaf) {
            try { $data=[IO.File]::ReadAllText($Worker.Output,[Text.Encoding]::UTF8) | ConvertFrom-Json } catch {}
        }
        if ($null -eq $data) { $data=[pscustomobject]@{Status='partial';Programs=@();Services=@();Drivers=@();Adapters=@();Antivirus=@();Proxy=$false;FirewallRules=@();FirewallProfiles=@();FirewallComplete=$false;Os='';Notes=@('LOCAL_SCAN_TIMEOUT')} }
    } finally {
        try { if (-not $Worker.Process.HasExited) { $Worker.Process.Kill() } } catch {}
        $Worker.Process.Dispose()
        $absolute=[IO.Path]::GetFullPath($Worker.Folder)
        $prefix=[IO.Path]::GetFullPath($Worker.WorkRoot).TrimEnd('\') + '\'
        if ($absolute.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and [IO.Path]::GetFileName($absolute) -match '^[a-f0-9]{32}$' -and (Test-Path -LiteralPath $absolute)) {
            if (-not ((Get-Item -LiteralPath $absolute -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { Remove-Item -LiteralPath $absolute -Recurse -Force }
        }
    }
    return $data
}

function Read-SafeLogSummary([string]$Path) {
    $events=@()
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    $allowed=@('helper_start','helper_fatal','singleton_refused','connection_error','connection_blocked','tcp_connected','tls_ready','irc_registered','session_ready','channel_failed','registration_request_failed','registration_result','account_authenticated','credential_login','account_auth_selection')
    $codes=@('sasl_failed','sasl_tls_required','sasl_unavailable','sasl_timeout','sasl_nick_in_use','network_failed','connection_timeout','tls_failed','tls_interrupted','connection_interrupted','connection_failed','channel_modes_unverified','channel_modes_mismatch','channel_not_registered','channel_unregistered','channel_unverified','channel_join_failed','channel_key_required','channel_bad_key','channel_invite_only','channel_registered_only','channel_full','channel_banned','registration_denied','invalid_email','invalid_confirmation','reply_timeout')
    $file=$null; $reader=$null
    try {
        $file=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
        $start=[math]::Max(0,$file.Length-65536); [void]$file.Seek($start,[IO.SeekOrigin]::Begin)
        $reader=[IO.StreamReader]::new($file,[Text.Encoding]::UTF8)
        if ($start -gt 0) { [void]$reader.ReadLine() }
        $lines=$reader.ReadToEnd().Split([char]10)
        foreach ($line in @($lines | Select-Object -Last 300)) {
            if ($line -notmatch '\bevent=([a-z_]+)\b') { continue }; $event=$matches[1]
            if ($event -notin $allowed) { continue }
            $timestamp=''; if ($line -match '^(\d{4}-\d\d-\d\dT[0-9:.+Z-]+)\s') { $timestamp=$matches[1] }
            $code=''; if ($line -match '\bcode=([a-z_]+)\b' -and $matches[1] -in $codes) { $code=$matches[1] }
            $stage=''; if ($line -match '\bstage=(tcp_connect|tls_handshake|irc_registration|channel_join|ready)\b') { $stage=$matches[1] }
            $events += [pscustomobject]@{Time=$timestamp;Event=$event;Code=$code;Stage=$stage}
        }
    } catch {} finally { if ($null -ne $reader) { $reader.Dispose() } elseif ($null -ne $file) { $file.Dispose() } }
    return @($events | Select-Object -Last 12)
}

function Get-WebTarget([object]$Context) {
    $active=@($Context.Profiles | Where-Object { $_.Active } | Select-Object -First 1)
    if ($active.Count -eq 0) { $active=@($Context.Profiles | Select-Object -First 1) }
    $url=''
    if (@($Context.Profiles | Where-Object { $_.Host -match '(^|\.)hybridirc\.com$' }).Count) { $url='https://webchat.hybridirc.com/' }
    if ($Context.AddonRoot -and $active.Count) {
        $path=Join-Path $Context.AddonRoot 'gamedata\configs\pf_irc_chat_registration.ini'
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            $values=@{}; $section=''
            foreach ($line in [IO.File]::ReadAllLines($path,[Text.Encoding]::UTF8)) {
                if ($line.Trim() -match '^\[([a-zA-Z0-9_.-]+)\]$') { $section=$matches[1]; if (-not $values.ContainsKey($section)) { $values[$section]=@{} } }
                elseif ($line.Trim() -match '^([a-zA-Z0-9_-]+)\s*=\s*(.*)$' -and $section) {
                    $key=$matches[1]; $value=$matches[2]
                    if ($section -eq 'profiles' -or ($section.EndsWith('.web_fallback') -and $key -in @('enabled','url'))) { $values[$section][$key]=$value.Trim() }
                }
            }
            if ($values.ContainsKey('profiles')) {
                $rule=[string]$values['profiles'][$active[0].Name]; $fallbackSection=$rule+'.web_fallback'
                if ($rule -and $values.ContainsKey($fallbackSection)) {
                    if ($values[$fallbackSection]['enabled'] -in @('false','0','no','off')) { return '' }
                    $url=[string]$values[$fallbackSection]['url']
                }
            }
        }
    }
    $uri=$null
    if ($url -and [Uri]::TryCreate($url,[UriKind]::Absolute,[ref]$uri) -and $uri.Scheme -in @('http','https') -and -not $uri.UserInfo) { return ($uri.GetLeftPart([UriPartial]::Authority) + '/') }
    return ''
}
function Add-TestRecord([object]$Run,[string]$Kind,[string]$Profile,[string]$Server,[int]$Port,[string]$Family,[string]$Address,[string]$Status,[string]$Code,[object]$Details = $null) {
    $key=$Kind+'|'+$Profile+'|'+$Server+'|'+$Port+'|'+$Family
    $entry=[pscustomobject]@{Key=$key;Kind=$Kind;Profile=$Profile;Server=$Server;Port=$Port;Family=$Family;Address=$Address;Status=$Status;Code=$Code;Details=$Details}
    $Run.Tests.Add($entry)
    $label=(T $Kind)
    if (-not $label) { $label=$Kind }
    if ($Profile) { $label += ' ['+$Profile+']' }
    if ($Server) { $label += ' '+$Server; if ($Port -gt 0) { $label += ':'+$Port }; if ($Family) { $label += ' '+$Family } }
    $message=switch ($Kind) {
        'dns' { if ($Status -eq 'ok') { T 'dnsOk' } else { T 'dnsFail' } }
        'ping' { if ($Status -eq 'ok') { T 'pingOk' } else { T 'pingFail' } }
        'tcp' { if ($Status -eq 'ok') { T 'tcpOk' } elseif ($Status -eq 'skip') { T 'skipped' } else { T 'tcpFail' } }
        'tls' { if ($Status -eq 'ok') { T 'tlsOk' } elseif ($Status -eq 'skip') { T 'skipped' } else { T 'tlsFail' } }
        'irc' { if ($Status -eq 'ok') { T 'ircOk' } elseif ($Status -eq 'skip') { T 'skipped' } else { T 'ircFail' } }
        default { $Code }
    }
    if ($script:DetailedOutput) { Write-Check $Status $label ($message+' ['+$Code+']') }
}
function Add-TransportRecords([object]$Run,[object]$Profile,[string]$Address,[string]$Family,[object]$Probe,[string]$Prefix = '') {
    foreach ($kind in @('tcp','tls','wss','irc')) {
        if ($kind -eq 'wss' -and (Get-ProfileTransport $Profile) -ne 'wss') { continue }
        if ($kind -eq 'tls' -and -not $Profile.Tls) { continue }
        $status=[string]$Probe.($kind.Substring(0,1).ToUpperInvariant()+$kind.Substring(1))
        $code=[string]$Probe.Code
        if ($status -eq 'ok') { $code=$kind.ToUpperInvariant()+'_OK' }
        if ($status -eq 'skip' -and $Probe.Code -notmatch '^(PROBE_|DUPLICATE_|TIME_BUDGET)') { $code='NOT_CHECKED' }
        $details=[pscustomobject]@{Suggested=($Prefix -eq 'suggested');SocketError=$Probe.SocketError;CertificateErrors=$Probe.CertificateErrors;ChainStatus=$Probe.ChainStatus;Protocol=$Probe.Protocol;Subprotocol=$Probe.Subprotocol;UpgradeStatus=$Probe.UpgradeStatus;IrcReason=$Probe.IrcReason;QuitSent=$Probe.QuitSent;PongSent=$Probe.PongSent}
        Add-TestRecord $Run $kind $Profile.Name $Profile.Host $Profile.Port $Family $Address $status $code $details
    }
}
function Get-ReportDirectory([string]$Selected = '') {
    if ($Selected) { $path=[IO.Path]::GetFullPath($Selected) }
    else { $path=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'AnomalyMultichannelIRC\diagnostics' }
    [void][IO.Directory]::CreateDirectory($path)
    return $path
}
function Get-ProfileTransport([object]$Profile) {
    if ($Profile.PSObject.Properties['Transport'] -and $Profile.Transport) { return [string]$Profile.Transport }
    return 'tcp'
}
function Get-ProfileWsPath([object]$Profile) {
    if ($Profile.PSObject.Properties['WebSocketPath'] -and $Profile.WebSocketPath) { return [string]$Profile.WebSocketPath }
    return '/'
}
function Get-ProbeUtcNow { return [DateTime]::UtcNow }
function Convert-ProbeUtc([object]$Value) {
    if ($Value -is [DateTime]) { return $Value.ToUniversalTime() }
    return [DateTime]::Parse([string]$Value,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime()
}
function Wait-ProbeDelay([int]$Milliseconds) { Start-Sleep -Milliseconds $Milliseconds }
function Save-ProbeState([object]$Run) {
    $safety=$Run.Safety
    try {
        $state=@{Version=1;LastAttemptUtc=$safety.LastAttemptUtc;NextRunUtc=$safety.NextRunUtc;BanUntilUtc=$safety.BanUntilUtc;Attempts=@($safety.Attempts)}
        # The separate exclusive lock stays open throughout the run. Replace atomically.
        $temp=$safety.StatePath+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
        [IO.File]::WriteAllText($temp,($state | ConvertTo-Json -Depth 4),[Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($safety.StatePath)) { [IO.File]::Replace($temp,$safety.StatePath,[NullString]::Value) }
        else { [IO.File]::Move($temp,$safety.StatePath) }
        return $true
    } catch { $safety.StopReason='PROBE_STATE_UNAVAILABLE'; return $false }
}
function Start-ProbeSession([object]$Run) {
    $safety=[pscustomobject]@{ConnectionCount=0;StopReason='';BlockedUntil='';LastAttemptUtc='';NextRunUtc='';BanUntilUtc='';Attempts=@();Failures=0;Seen=@{};Lock=$null;StatePath=''}
    $Run.Safety=$safety
    try {
        $directory=if ($script:ProbeStateDirectory) { $script:ProbeStateDirectory } else { Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'AnomalyMultichannelIRC\diagnostics' }
        [void][IO.Directory]::CreateDirectory($directory)
        $safety.StatePath=Join-Path $directory 'probe-state.json'
        $safety.Lock=[IO.File]::Open((Join-Path $directory 'probe-session.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
        if ([IO.File]::Exists($safety.StatePath)) {
            $file=[IO.FileInfo]::new($safety.StatePath); if ($file.Length -gt 32768) { throw 'Invalid state size' }
            $state=[IO.File]::ReadAllText($safety.StatePath) | ConvertFrom-Json
            if ($state.Version -ne 1) { throw 'Invalid state version' }
            foreach ($field in @('LastAttemptUtc','NextRunUtc','BanUntilUtc')) {
                if ($state.$field) { $safety.$field=(Convert-ProbeUtc $state.$field).ToString('o') }
            }
            $safety.Attempts=@($state.Attempts | ForEach-Object { (Convert-ProbeUtc $_).ToString('o') })
        }
        $now=Get-ProbeUtcNow
        if ($safety.BanUntilUtc -and (Convert-ProbeUtc $safety.BanUntilUtc) -gt $now) { $safety.StopReason='PROBE_SERVER_COOLDOWN'; $safety.BlockedUntil=$safety.BanUntilUtc; return $false }
        if ($safety.NextRunUtc -and (Convert-ProbeUtc $safety.NextRunUtc) -gt $now) { $safety.StopReason='PROBE_REPEAT_COOLDOWN'; $safety.BlockedUntil=$safety.NextRunUtc; return $false }
        $safety.Attempts=@($safety.Attempts | Where-Object { (Convert-ProbeUtc $_) -gt $now.AddMinutes(-10) })
        if ($safety.Attempts.Count -ge 12) { $safety.StopReason='PROBE_ATTEMPT_LIMIT'; $safety.BlockedUntil=(Convert-ProbeUtc $safety.Attempts[0]).AddMinutes(10).ToString('o'); return $false }
        $safety.NextRunUtc=$now.AddSeconds(60).ToString('o')
        return (Save-ProbeState $Run)
    } catch { $safety.StopReason='PROBE_STATE_UNAVAILABLE'; return $false }
}
function Stop-ProbeSession([object]$Run) {
    if ($Run.Safety -and $Run.Safety.Lock) { $Run.Safety.Lock.Dispose(); $Run.Safety.Lock=$null }
}
function Wait-ProbeSlot([object]$Run,[string]$Key) {
    if (-not $Run.PSObject.Properties['Safety'] -or $null -eq $Run.Safety -or -not $Run.Safety.Lock) { return $false }
    $safety=$Run.Safety
    if ($safety.StopReason) { return $false }
    if ($safety.Seen.ContainsKey($Key)) { return $false }
    $now=Get-ProbeUtcNow
    $safety.Attempts=@($safety.Attempts | Where-Object { (Convert-ProbeUtc $_) -gt $now.AddMinutes(-10) })
    if ($safety.ConnectionCount -ge 12 -or $safety.Attempts.Count -ge 12) {
        $safety.StopReason='PROBE_ATTEMPT_LIMIT'; $safety.BlockedUntil=(Convert-ProbeUtc $safety.Attempts[0]).AddMinutes(10).ToString('o'); return $false
    }
    $seconds=if ($safety.Failures -ge 2) {20} elseif ($safety.Failures -eq 1) {10} else {5}
    $delay=0
    if ($safety.LastAttemptUtc) { $delay=[Math]::Max(0,(Convert-ProbeUtc $safety.LastAttemptUtc).AddSeconds($seconds).Subtract($now).TotalMilliseconds) }
    if ((Get-TimeBudget 23000) -le $delay) { $safety.StopReason='PROBE_TIME_BUDGET'; $safety.BlockedUntil=$safety.NextRunUtc; return $false }
    if ($delay -gt 0) { Write-Ui ((T 'waitingProbe') -f [Math]::Ceiling($delay/1000)) -ForegroundColor DarkGray; Wait-ProbeDelay ([int][Math]::Ceiling($delay)) }
    $now=Get-ProbeUtcNow
    $safety.LastAttemptUtc=$now.ToString('o'); $safety.NextRunUtc=$now.AddSeconds(60).ToString('o')
    $safety.Attempts+=@($now.ToString('o')); $safety.ConnectionCount++
    $safety.Seen[$Key]=$true
    return (Save-ProbeState $Run)
}
function Invoke-SafeProbe([object]$Run,[object]$Profile,[string]$Address) {
    $transport=Get-ProfileTransport $Profile; $path=Get-ProfileWsPath $Profile
    # One IP/port/transport attempt across aliases; never claim a skipped hostname was tested.
    $key=$Address+'|'+$Profile.Port+'|'+$transport+'|'+$Profile.Tls+'|'+$(if ($transport -eq 'wss') {$path} else {''})
    $skip=[AnomalyIrcDiagnostics.ConnectionResult]::new()
    if (-not (Wait-ProbeSlot $Run $key)) {
        $skip.Code=if ($Run.PSObject.Properties['Safety'] -and $Run.Safety.StopReason) {$Run.Safety.StopReason} else {'DUPLICATE_ENDPOINT'}
        return $skip
    }
    $probe=[AnomalyIrcDiagnostics.NetworkProbe]::ConnectTransport($Profile.Host,$Address,$Profile.Port,$Profile.Tls,$true,(Get-TimeBudget 23000),$transport,$path)
    $safety=$Run.Safety
    if ($probe.IrcReason -in @('CONNECTION_LIMIT','ACCESS_DENIED')) {
        $safety.BanUntilUtc=(Get-ProbeUtcNow).AddMinutes(10).ToString('o'); $safety.BlockedUntil=$safety.BanUntilUtc; $safety.StopReason='PROBE_SERVER_COOLDOWN'
        [void](Save-ProbeState $Run)
    } elseif ($probe.Irc -eq 'ok') { $safety.Failures=0 } else { $safety.Failures++ }
    return $probe
}
function Get-SafetyMessage([object]$Run) {
    $safety=$Run.Safety
    if ($safety.StopReason -eq 'PROBE_STATE_UNAVAILABLE') { return (T 'safetyState') }
    $until=if ($safety.BlockedUntil) { ([DateTime]$safety.BlockedUntil).ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz') } else {'—'}
    if ($safety.StopReason -eq 'PROBE_SERVER_COOLDOWN') { return ((T 'safetyBan') -f $until) }
    $reason=switch ($safety.StopReason) {
        'PROBE_REPEAT_COOLDOWN' {T 'reasonRepeat'}
        'PROBE_ATTEMPT_LIMIT' {T 'reasonLimit'}
        'PROBE_TIME_BUDGET' {T 'reasonBudget'}
        default {$safety.StopReason}
    }
    return ((T 'safetyWait') -f $until,$reason)
}

function Test-PlainAlternatives([object]$Run,[object]$Profile,[string]$Address,[int[]]$Ports = @(6667,7000)) {
    if ($null -ne (Get-TestedAlternative $Run)) { return }
    if (-not $Profile.PSObject.Properties['GuestAlternative']) { $Profile | Add-Member -NotePropertyName GuestAlternative -NotePropertyValue $null }
    foreach ($port in $Ports) {
        $plain=[pscustomobject]@{Name=$Profile.Name;Host=$Profile.Host;Port=$port;Tls=$false;Transport='tcp';WebSocketPath='/';Active=$Profile.Active;Success=$false;EditProfileName=(Get-AdviceProfileName $Profile)}
        $probe=Invoke-SafeProbe $Run $plain $Address
        Add-TestRecord $Run 'alternate' $Profile.Name $Profile.Host $port '' $Address $probe.Tcp $(if ($probe.Tcp -eq 'ok') {'TCP_OK'} else {$probe.Code})
        $details=[pscustomobject]@{IrcReason=$probe.IrcReason;QuitSent=$probe.QuitSent;PongSent=$probe.PongSent}
        Add-TestRecord $Run 'alternate_irc' $Profile.Name $Profile.Host $port '' $Address $probe.Irc $probe.Code $details
        if ($probe.Irc -eq 'ok') { $plain.Success=$true; $Profile.GuestAlternative=$plain; break }
        if ($Run.Safety.StopReason) { break }
    }
}

function Invoke-DiagnosticRun([object]$Context,[string]$ReportRoot) {
    Initialize-NetworkProbe
    $script:Deadline=[DateTime]::UtcNow.AddSeconds(240)
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $run=[pscustomobject]@{Version=$script:Version;Time=[DateTimeOffset]::Now.ToString('o');Admin=(Test-Administrator);Context=$Context;Tests=[Collections.Generic.List[object]]::new();Profiles=[Collections.Generic.List[object]]::new();PortScan=@();Local=$null;Logs=@(Read-SafeLogSummary $Context.LogPath);Elapsed=0;ReportPath='';Recommendations=@();Comparison=@();Failure='';Safety=$null}
    $script:PartialRun=$run; $worker=$null
    Reset-ConsoleScreen
    Write-Ui ((T 'title')+' '+$script:Version) -ForegroundColor Cyan
    Write-Ui (T 'checking'); Write-Ui (T 'starting') -ForegroundColor DarkGray
    $remoteAddresses=@()
    try {
        $allowed=Start-ProbeSession $run
        foreach ($profile in @(Get-ProbeProfiles $Context)) {
            $outcome=[pscustomobject]@{Name=$profile.Name;Host=$profile.Host;Port=$profile.Port;Tls=$profile.Tls;Transport=(Get-ProfileTransport $profile);WebSocketPath=(Get-ProfileWsPath $profile);Active=$profile.Active;Addresses=@();Success=$false;Suggested=$null;GuestAlternative=$null;ProbeOnly=([bool]$profile.ProbeOnly);EditProfileName=(Get-AdviceProfileName $profile);FamilyUnavailable=$false}
            $run.Profiles.Add($outcome)
            if (-not $allowed) { continue }
            $budget=Get-TimeBudget 4000
            if ($budget -le 0) { continue }
            $dns=[AnomalyIrcDiagnostics.NetworkProbe]::Resolve($profile.Host,$budget)
            $outcome.Addresses=@(Select-ProbeAddresses $profile.Host @($dns.Addresses)); $remoteAddresses+=@($outcome.Addresses)
            $code=$dns.Code; $status=if ($code -eq 'DNS_OK') {'ok'} else {'error'}
            if ($code -eq 'DNS_OK' -and -not $outcome.Addresses.Count) { $code='NO_MATCHING_IP_FAMILY'; $status='info'; $outcome.FamilyUnavailable=$true }
            Add-TestRecord $run 'dns' $profile.Name $profile.Host 0 '' '' $status $code
        }
        try { $worker=Start-LocalWorker $Context @($run.Profiles.ToArray()) @($remoteAddresses | Select-Object -Unique) $ReportRoot } catch {
            $run.Local=[pscustomobject]@{Status='partial';Programs=@();Services=@();Drivers=@();Adapters=@();Antivirus=@();Proxy=$false;FirewallRules=@();FirewallProfiles=@();FirewallComplete=$false;Os='';Notes=@('LOCAL_WORKER_START_FAILED')}
        }
        if ($allowed) {
            $profileNumber=0
            $ordered=@($run.Profiles | Where-Object { -not $_.ProbeOnly -or $_.Transport -eq 'wss' })
            $optional=@($run.Profiles | Where-Object { $_.ProbeOnly -and $_.Transport -ne 'wss' })
            foreach ($profile in $ordered) {
                $profileNumber++
                Write-Ui (((T 'checkingProfile') -f $profileNumber,$run.Profiles.Count,$profile.Host)) -ForegroundColor DarkGray
                if ($run.Safety.StopReason) { break }
                if ($profile.ProbeOnly -and $null -ne (Get-TestedAlternative $run)) {
                    Add-TestRecord $run 'tcp' $profile.Name $profile.Host $profile.Port '' '' 'skip' 'WORKING_ROUTE_FOUND'; continue
                }
                foreach ($family in @('IPv4','IPv6')) {
                    $addresses=@($profile.Addresses | Where-Object { ($_ -match ':') -eq ($family -eq 'IPv6') } | Select-Object -First 1)
                    if (-not $addresses.Count) { continue }
                    $probe=Invoke-SafeProbe $run $profile $addresses[0]
                    Add-TransportRecords $run $profile $addresses[0] $family $probe
                    if ($probe.Irc -eq 'ok') { $profile.Success=$true; break }
                    if ($probe.Code -eq 'DUPLICATE_ENDPOINT') { break }
                    if ($run.Safety.StopReason) { break }
                }
            }
            # Compare two documented plaintext ports only after all secure routes fail.
            if (-not $run.Safety.StopReason -and $null -eq (Get-TestedAlternative $run)) {
                foreach ($profile in $run.Profiles) {
                    if ($profile.Host -notmatch '(^|\.)hybridirc\.com$' -or -not $profile.Addresses.Count -or $profile.ProbeOnly) { continue }
                    Test-PlainAlternatives $run $profile $profile.Addresses[0]
                    if ($run.Safety.StopReason -or $null -ne (Get-TestedAlternative $run)) { break }
                }
            }
            foreach ($profile in $optional) {
                if ($run.Safety.StopReason) { break }
                if ($null -ne (Get-TestedAlternative $run)) {
                    Add-TestRecord $run 'tcp' $profile.Name $profile.Host $profile.Port '' '' 'skip' 'WORKING_ROUTE_FOUND'; continue
                }
                foreach ($family in @('IPv4','IPv6')) {
                    $addresses=@($profile.Addresses | Where-Object { ($_ -match ':') -eq ($family -eq 'IPv6') } | Select-Object -First 1)
                    if (-not $addresses.Count) { continue }
                    $probe=Invoke-SafeProbe $run $profile $addresses[0]
                    Add-TransportRecords $run $profile $addresses[0] $family $probe
                    if ($probe.Irc -eq 'ok') { $profile.Success=$true; break }
                    if ($probe.Code -eq 'DUPLICATE_ENDPOINT' -or $run.Safety.StopReason) { break }
                }
            }
            $web=Get-WebTarget $Context
            if ($web -and -not $run.Safety.StopReason -and (Wait-ProbeSlot $run ('https|'+$web))) {
                $budget=Get-TimeBudget 4000
                if ($budget -gt 0) {
                    $code=[AnomalyIrcDiagnostics.NetworkProbe]::CheckWeb($web,$budget)
                    $status=if ($code -match '^HTTP_[123]\d\d$') {'ok'} else {'warn'}
                    Add-TestRecord $run 'web' '' ([Uri]$web).Host 443 '' '' $status $code
                }
            }
        }
    } finally {
        if ($null -ne $worker) { $run.Local=Finish-LocalWorker $worker }
        Stop-ProbeSession $run
        $script:Deadline=$null
    }
    $run.Logs=@(Read-SafeLogSummary $Context.LogPath)
    $run.Elapsed=[math]::Round($clock.Elapsed.TotalSeconds,1)
    $run.Recommendations=@(Get-Recommendations $run)
    return $run
}

function Test-NetworkOnly([object]$Context) {
    return [bool]($Context.PSObject.Properties['NetworkOnly'] -and $Context.NetworkOnly)
}
function Get-CurrentLogIssues([object[]]$Events) {
    $pending=@()
    foreach ($entry in $Events) {
        if ($entry.Event -in @('helper_start','session_ready')) { $pending=@(); continue }
        if ($entry.Event -eq 'account_authenticated') { $pending=@($pending | Where-Object { $_.Code -notmatch '^sasl_' }); continue }
        if ($entry.Event -eq 'irc_registered') { $pending=@($pending | Where-Object { $_.Event -notin @('connection_error','helper_fatal','singleton_refused') -and $_.Code -notmatch '^(network_|connection_|tls_)' }); continue }
        if ($entry.Event -in @('helper_fatal','singleton_refused','connection_error','connection_blocked','channel_failed','registration_request_failed') -or $entry.Code -match '^(sasl_|channel_|registration_denied$|invalid_email$|invalid_confirmation$|reply_timeout$)') { $pending+=$entry }
    }
    return $pending
}
function Get-TestedAlternative([object]$Run) {
    $active=@($Run.Profiles | Where-Object { $_.Active } | Select-Object -First 1)
    if (-not $active.Count) { $active=@($Run.Profiles | Select-Object -First 1) }
    $candidates=@()
    if ($active.Count -and $null -ne $active[0].Suggested) { $candidates+=@($active[0].Suggested) }
    $candidates+=@($Run.Profiles | Where-Object { $_.Success -and $_.Tls })
    $candidates+=@($Run.Profiles | ForEach-Object { if ($null -ne $_.Suggested) { $_.Suggested } })
    foreach ($candidate in $candidates) { if ($candidate.Success -and $candidate.Tls) { return $candidate } }
    if ($active.Count -and $active[0].PSObject.Properties['GuestAlternative']) {
        $candidate=$active[0].GuestAlternative
        if ($null -ne $candidate -and $candidate.Success) { return $candidate }
    }
    foreach ($profile in $Run.Profiles) {
        if ($profile.Success -and -not $profile.Tls) { return $profile }
        if ($profile.PSObject.Properties['GuestAlternative'] -and $null -ne $profile.GuestAlternative -and $profile.GuestAlternative.Success) { return $profile.GuestAlternative }
    }
    return $null
}
function Get-RunVerdict([object]$Run) {
    $reasons=[Collections.Generic.List[string]]::new()
    $isNetworkOnly=Test-NetworkOnly $Run.Context
    $active=@($Run.Profiles | Where-Object { $_.Active } | Select-Object -First 1)
    if (-not $active.Count) { $active=@($Run.Profiles | Select-Object -First 1) }
    if ($active.Count -and -not $active[0].Success) { $reasons.Add(((T 'activeFailed') -f $active[0].Name)) }
    if (-not $active.Count) { $reasons.Add((T 'checkIncomplete')) }
    if ($Run.Context.Issues.Count) { $reasons.Add((T 'badConfig')) }
    if (-not $isNetworkOnly) {
        if (-not $Run.Context.SourcePath) { $reasons.Add((T 'configMissing')) }
        if (-not $Run.Context.BridgePaths.Count) { $reasons.Add((T 'bridgeMissing')) }
        $issues=@(Get-CurrentLogIssues $Run.Logs)
        if (@($issues | Where-Object { $_.Code -match '^sasl_' }).Count) { $reasons.Add((T 'authLogError')) }
        if (@($issues | Where-Object { $_.Event -eq 'channel_failed' -or $_.Code -match '^channel_' }).Count) { $reasons.Add((T 'channelLogError')) }
        if (@($issues | Where-Object { $_.Event -match '^registration_' }).Count) { $reasons.Add((T 'registrationLogError')) }
        if (@($issues | Where-Object { $_.Event -in @('helper_fatal','singleton_refused','connection_error','connection_blocked') -and $_.Code -notmatch '^(sasl_|channel_)' }).Count) { $reasons.Add((T 'bridgeLogError')) }
    }
    if ($Run.PSObject.Properties['Failure'] -and $Run.Failure) { $reasons.Add((T 'checkIncomplete')) }
    if ($Run.PSObject.Properties['Safety'] -and $Run.Safety.StopReason) { $reasons.Insert(0,(Get-SafetyMessage $Run)) }
    $problem=$reasons.Count -gt 0
    return [pscustomobject]@{Status=$(if ($problem) {'error'} else {'ok'});Title=$(if ($problem) {T 'verdictProblems'} elseif ($isNetworkOnly) {T 'verdictNetworkOk'} else {T 'verdictOk'});Reasons=@($reasons.ToArray() | Select-Object -Unique);NetworkOnly=$isNetworkOnly}
}
function Get-Recommendations([object]$Run) {
    $items=[Collections.Generic.List[string]]::new()
    if ($Run.PSObject.Properties['Safety'] -and $Run.Safety.StopReason) { return @((Get-SafetyMessage $Run)) }
    $active=@($Run.Profiles | Where-Object { $_.Active } | Select-Object -First 1)
    if ($active.Count -eq 0) { $active=@($Run.Profiles | Select-Object -First 1) }
    $full=@($Run.Profiles | Where-Object { $_.Success })
    $alternative=Get-TestedAlternative $Run
    $needNetworkFix=($active.Count -eq 0 -or -not $active[0].Success)
    if ($Run.Context.Issues.Count) { $items.Add((T 'badConfig')) }
    if ($needNetworkFix -and @($Run.Tests | Where-Object { $_.Kind -eq 'dns' -and $_.Status -eq 'error' }).Count) { $items.Add((T 'dnsAdvice')) }
    if ($needNetworkFix -and @($Run.Tests | Where-Object { $_.Kind -eq 'tls' -and $_.Status -eq 'error' }).Count) { $items.Add((T 'tlsAdvice')) }
    if ($needNetworkFix -and @($Run.Tests | Where-Object { $_.Kind -in @('irc','alternate_irc') -and $_.Status -eq 'error' }).Count) { $items.Add((T 'ircAdvice')) }
    if ($full.Count -eq 0 -and $null -eq $alternative) { $items.Add((T 'netAdvice')); $items.Add((T 'routerAdvice')) }
    $local=$Run.Local
    if ($null -ne $local) {
        $activeFailed=($active.Count -gt 0 -and -not $active[0].Success)
        if ($activeFailed -and @($local.FirewallRules).Count) { $items.Add((T 'firewallAdvice')); $ports=(@($Run.Profiles | ForEach-Object { $_.Port } | Select-Object -Unique) -join ', '); $items.Add(((T 'portAdvice') -f $ports)) }
        if ($activeFailed -and @($local.FirewallProfiles | Where-Object { $_.Enabled -eq 'True' -and $_.Outbound -eq 'Block' }).Count) { $items.Add((T 'defaultBlock')) }
        if ($activeFailed -and (@($local.Programs).Count -or @($local.Services).Count -or @($local.Drivers).Count -or @($local.Adapters).Count)) { $items.Add((T 'blockerHint')) }
        $hints=@(); if ($activeFailed) { $hints=@($local.Programs.Hint | Select-Object -Unique) }
        foreach ($hint in $hints) {
            if ($script:UiLanguage -eq 'ru') {
                switch ($hint) {
                    'dpi' { $items.Add('zapret/GoodbyeDPI: остановите обработку трафика штатным меню запуска или меню службы. Для отдельного консольного запуска завершите его окно. Затем нажмите 1 и сравните результаты.') }
                    'adguard' { $items.Add('AdGuard: временно приостановите фильтрацию в интерфейсе программы, повторите проверку клавишей 1, затем восстановите фильтрацию. Проверьте исключение для сетевого моста.') }
                    'vpn' { $items.Add('VPN/туннель: нажмите «Отключиться» в его интерфейсе и повторите проверку клавишей 1. Сравните с исходным результатом; при необходимости настройте исключение для моста.') }
                }
            } else {
                switch ($hint) {
                    'dpi' { $items.Add('zapret/GoodbyeDPI: stop traffic processing using its launcher/service menu. For a console-only launch close its own window. Select 1 and compare the results.') }
                    'adguard' { $items.Add('AdGuard: temporarily pause filtering in its interface, repeat with 1, then restore filtering. Check an exception for the bridge.') }
                    'vpn' { $items.Add('VPN/tunnel: use Disconnect in its interface and repeat with 1. Compare the results; configure a bridge exception if appropriate.') }
                }
            }
        }
    }
    $networkMode=Test-NetworkOnly $Run.Context
    $currentIssues=@(); if (-not $networkMode) { $currentIssues=@(Get-CurrentLogIssues $Run.Logs) }
    if (-not $networkMode -and -not $Run.Context.SourcePath) { $items.Insert(0,(T 'configAdvice')) }
    if (-not $networkMode -and $Run.Context.KnownInstall -and -not $Run.Context.BridgePaths.Count) { $items.Insert(0,(T 'bridgeAdvice')) }
    if ($active.Count -and (-not $active[0].Success -or ('sasl_tls_required' -in @($currentIssues.Code) -and -not $active[0].Tls))) {
        if ($null -ne $alternative) {
            if ((Get-ProfileTransport $alternative) -eq 'wss') { $items.Insert(0,((T 'wssProfileAdvice') -f (Get-AdviceProfileName $alternative),$alternative.Host,$alternative.Port,(Get-ProfileWsPath $alternative))) }
            elseif ($alternative.Tls) { $items.Insert(0,((T 'profileAdvice') -f (Get-AdviceProfileName $alternative),$alternative.Host,$alternative.Port,(T 'tlsOn'))) }
            else {
                $items.Insert(0,(T 'guestOnlyAdvice'))
                $items.Insert(0,((T 'guestProfileAdvice') -f (Get-AdviceProfileName $alternative),$alternative.Host,$alternative.Port))
            }
        }
    }
    if ($full.Count -eq 0 -and $null -eq $alternative -and @($Run.Tests | Where-Object { $_.Kind -eq 'alternate' -and $_.Status -eq 'ok' }).Count) { $items.Add((T 'plainAdvice')) }
    $codes=@($currentIssues.Code)
    if ('sasl_failed' -in $codes) { $items.Insert(0,(T 'authAdvice')) }
    if ('sasl_tls_required' -in $codes) { $items.Add((T 'authTlsAdvice')) }
    if ('sasl_unavailable' -in $codes -or 'sasl_timeout' -in $codes) { $items.Add((T 'authServiceAdvice')) }
    if ('sasl_nick_in_use' -in $codes) { $items.Add((T 'authNickAdvice')) }
    if (@($currentIssues | Where-Object { $_.Event -eq 'channel_failed' -or $_.Code -match '^channel_' }).Count) { $items.Add((T 'channelAdvice')) }
    if (@($currentIssues | Where-Object { $_.Event -match '^registration_' }).Count) { $items.Add((T 'registrationAdvice')) }
    if (@($currentIssues | Where-Object { $_.Event -eq 'singleton_refused' }).Count) { $items.Add((T 'duplicateAdvice')) }
    if ($Run.PSObject.Properties['Failure'] -and $Run.Failure) { $items.Insert(0,(T 'checkIncomplete')) }
    if ($items.Count -eq 0) { $items.Add((T 'noFixes')) }
    return @($items.ToArray() | Select-Object -Unique)
}
function Compare-DiagnosticRuns([object]$Previous,[object]$Current) {
    if ($null -eq $Previous) { return @() }
    $before=@{}; foreach ($entry in $Previous.Tests) { $before[$entry.Key]=$entry }
    $changes=@()
    foreach ($entry in $Current.Tests) {
        if (-not $before.ContainsKey($entry.Key)) { continue }
        $old=$before[$entry.Key]
        if ($old.Status -ne $entry.Status -or $old.Code -ne $entry.Code) {
            $changes += (T 'changed')+': '+$entry.Profile+' '+$entry.Server+':'+$entry.Port+' '+(T $entry.Kind)+' '+$old.Code+' -> '+$entry.Code
            if ($old.Address -and $entry.Address -and $old.Address -ne $entry.Address) { $changes += T 'routeChanged' }
        }
    }
    if (-not $changes.Count) { return @((T 'unchanged')) }
    return $changes
}

function Get-ReportText([object]$Run) {
    $lines=[Collections.Generic.List[string]]::new()
    $lines.Add((T 'title')+' '+$Run.Version)
    $verdict=Get-RunVerdict $Run
    $lines.Add('['+$verdict.Title+']')
    foreach ($reason in $verdict.Reasons) { $lines.Add('  '+$reason) }
    $lines.Add((T 'scope')+': '+$(if ($verdict.NetworkOnly) { T 'networkMode' } else { T 'addonMode' }))
    $lines.Add((T 'date')+': '+$Run.Time)
    $lines.Add((T 'admin')+': '+$(if ($Run.Admin) {T 'yes'} else {T 'no'}))
    $lines.Add((T 'elapsed')+': '+$Run.Elapsed)
    if ($null -ne $Run.Local) { $lines.Add((T 'os')+': '+$Run.Local.Os) }
    $lines.Add((T 'context')+': '+(T $Run.Context.Source)+' '+$Run.Context.SourcePath)
    $lines.Add(''); $lines.Add($(if ($null -ne (Get-TestedAlternative $Run)) {T 'netOk'} else {T 'netFail'}))
    $lines.Add((T 'separate')); $lines.Add((T 'privacy')); $lines.Add('')
    if ($Run.Context.Issues.Count) {
        $lines.Add((T 'badConfig'))
        foreach ($issue in $Run.Context.Issues) { $lines.Add('  '+$issue.Profile+' '+$issue.Code) }
    }
    if ($Run.PSObject.Properties['Safety']) { $lines.Add(('Safety: attempts={0}/12; minimum_delay=5s; repeat_delay=60s; rolling_window=10min; stop={1}; until_utc={2}' -f $Run.Safety.ConnectionCount,$Run.Safety.StopReason,$Run.Safety.BlockedUntil)) }
    foreach ($profile in $Run.Profiles) { $lines.Add(('Profile [{0}]: {1}://{2}:{3}{4}; TLS={5}' -f $profile.Name,(Get-ProfileTransport $profile),$profile.Host,$profile.Port,(Get-ProfileWsPath $profile),$profile.Tls)) }
    $lines.Add((T 'stages')+':')
    foreach ($entry in $Run.Tests) {
        $lines.Add(('[{0}] {1} [{2}] {3}:{4} {5} {6} => {7}' -f (T $entry.Status),(T $entry.Kind),$entry.Profile,$entry.Server,$entry.Port,$entry.Family,$entry.Address,$entry.Code))
        if ($null -ne $entry.Details) {
            foreach ($key in @('SocketError','CertificateErrors','ChainStatus','Protocol','Subprotocol','UpgradeStatus','IrcReason')) {
                if ($entry.Details.$key) { $lines.Add('  '+$key+'='+[string]$entry.Details.$key) }
            }
            if ($entry.Kind -in @('irc','alternate_irc') -and $entry.Status -eq 'ok') { $lines.Add('  QUIT='+[string]$entry.Details.QuitSent+'; PONG='+[string]$entry.Details.PongSent) }
        }
    }
    $lines.Add(''); $lines.Add((T 'bridge')+':')
    if ($Run.Context.BridgePaths.Count) {
        foreach ($path in $Run.Context.BridgePaths) {
            $version=''; try { $version=[Diagnostics.FileVersionInfo]::GetVersionInfo($path).FileVersion } catch {}
            $lines.Add('  '+(T 'bridgeFound')+': '+$path+' '+$version)
        }
    } elseif (Test-NetworkOnly $Run.Context) { $lines.Add((T 'filesUnknown')) }
    elseif ($Run.Context.KnownInstall) { $lines.Add((T 'bridgeMissing')) } else { $lines.Add((T 'installUnknown')) }
    $local=$Run.Local
    if ($null -ne $local) {
        $lines.Add(''); $lines.Add((T 'programs')+':')
        if (@($local.Programs).Count -eq 0 -and @($local.Services).Count -eq 0 -and @($local.Drivers).Count -eq 0 -and @($local.Adapters).Count -eq 0) { $lines.Add((T 'noBlockers')) }
        foreach ($item in @($local.Programs)) { $lines.Add('  '+$item.Name+' | '+$item.Kind+' | '+$item.State) }
        foreach ($item in @($local.Services)) { $lines.Add('  Service: '+$item.Name+' | '+$item.State) }
        foreach ($item in @($local.Drivers)) { $lines.Add('  Driver: '+$item.Name+' | '+$item.State) }
        foreach ($item in @($local.Adapters)) { $lines.Add('  Adapter: '+$item.Type+' | '+$item.State) }
        foreach ($item in @($local.Antivirus)) { $lines.Add('  Antivirus: '+$item) }
        if ($local.Proxy) { $lines.Add((T 'proxy')) }
        $lines.Add(''); $lines.Add((T 'rules')+':')
        foreach ($item in @($local.FirewallProfiles)) { $lines.Add('  '+$item.Name+' Enabled='+$item.Enabled+' Outbound='+$item.Outbound) }
        foreach ($item in @($local.FirewallRules)) { $lines.Add('  '+$item.Name+' | Program='+$item.Program+' | RemotePort='+$item.RemotePort+' | Profile='+$item.Profile+' | candidate; address='+$item.AddressMatch+'; managed='+$item.Managed) }
        if (-not $local.FirewallComplete) { $lines.Add((T 'firewallUnknown')) }
        if ($local.Status -ne 'ok') { $lines.Add((T 'localTimeout')) }
        foreach ($note in @($local.Notes)) { $lines.Add('  '+$note) }
    }
    $lines.Add(''); $lines.Add((T 'logs')+':')
    if (-not $Run.Logs.Count) { $lines.Add((T 'noLogs')) }
    foreach ($entry in $Run.Logs) { $lines.Add('  '+$entry.Time+' '+$entry.Event+' '+$entry.Code+' '+$entry.Stage) }
    $lines.Add(''); $lines.Add((T 'recommendations')+':')
    $i=0; foreach ($recommendation in @(Get-Recommendations $Run)) { $i++; $lines.Add($i.ToString()+'. '+$recommendation) }
    if ($Run.Comparison.Count) { $lines.Add(''); $lines.Add((T 'comparison')+':'); foreach ($item in $Run.Comparison) { $lines.Add($item) } }
    if ($Run.PSObject.Properties['Failure'] -and $Run.Failure) { $lines.Add(''); $lines.Add((T 'fatal')+': '+$Run.Failure) }
    return Protect-Text (($lines.ToArray() -join "`r`n")+"`r`n")
}
function Save-DiagnosticReport([object]$Run,[string]$ReportRoot) {
    if (-not $Run.ReportPath) { $Run.ReportPath=Join-Path $ReportRoot ('Game-Chat-Diagnostics-'+[DateTime]::Now.ToString('yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,6)+'.txt') }
    [IO.File]::WriteAllText($Run.ReportPath,(Get-ReportText $Run),[Text.UTF8Encoding]::new($true))
    return $Run.ReportPath
}

function Show-RunSummary([object]$Run) {
    Reset-ConsoleScreen
    Write-Ui ((T 'title')+' '+$Run.Version) -ForegroundColor Cyan
    Write-Ui ((T 'scope')+': '+$(if (Test-NetworkOnly $Run.Context) {T 'networkMode'} else {T 'addonMode'})) -ForegroundColor DarkGray
    Write-Ui ''
    $verdict=Get-RunVerdict $Run
    Write-Ui ('['+$verdict.Title+']') -ForegroundColor $(if ($verdict.Status -eq 'ok') {'Green'} else {'Red'})
    foreach ($reason in $verdict.Reasons) { Write-Ui ('  '+$reason) }
    if ($verdict.Status -eq 'ok') { Write-Ui $(if ($verdict.NetworkOnly) {T 'verifiedNetwork'} else {T 'verifiedAddon'}) }
    Write-Ui ''
    foreach ($connectionProfile in $Run.Profiles) {
        $state=if ($connectionProfile.Success) {T 'profileReady'} elseif (-not @($Run.Tests | Where-Object { $_.Profile -eq $connectionProfile.Name -and $_.Kind -in @('tcp','wss') -and $_.Status -ne 'skip' }).Count) {T 'profileUnverified'} else {T 'profileFailed'}
        $failed=@($Run.Tests | Where-Object { $_.Profile -eq $connectionProfile.Name -and $_.Kind -in @('dns','tcp','tls','wss','irc') -and $_.Status -eq 'error' -and $_.Family -ne 'TLS-candidate' } | Select-Object -Last 1)
        if (-not $connectionProfile.Success -and $failed.Count) {
            if ($failed[0].Kind -eq 'tls') { $state=T 'tcpReadyTlsFailed' }
            $state+=' ['+$failed[0].Code+']'
        }
        if ($connectionProfile.FamilyUnavailable) { $state=T 'familyUnavailable' }
        $name=$connectionProfile.Name
        if ($connectionProfile.Active) { $name+=' ('+(T 'active')+')' }
        if ($connectionProfile.ProbeOnly) { $name=T 'additional' }
        Write-Ui ('  '+$name+': '+(Get-ProfileTransport $connectionProfile)+'://'+$connectionProfile.Host+':'+$connectionProfile.Port+' — '+$state) -ForegroundColor $(if ($connectionProfile.Success) {'Green'} else {'Yellow'})
    }
    $alternative=Get-TestedAlternative $Run
    if ($null -ne $alternative -and -not $alternative.Tls -and @($Run.Profiles | Where-Object { $_.Active -and -not $_.Success }).Count) {
        Write-Ui ('  '+((T 'guestReady') -f $alternative.Host,$alternative.Port)) -ForegroundColor Yellow
    }
    Write-Ui ''
    Write-Ui (T 'actions') -ForegroundColor Cyan
    $advice=@(Get-Recommendations $Run); $index=0
    $quick=@($advice | Where-Object { $_ -ne (T 'routerAdvice') -and $_ -ne (T 'blockerHint') -and $_ -notlike ((T 'portAdvice').Split('{')[0]+'*') } | Select-Object -First 3)
    foreach ($recommendation in $quick) {
        $index++; $text=$recommendation
        foreach ($kind in @('net','firewall','tls','irc')) { if ($recommendation -eq (T ($kind+'Advice'))) { $text=T ($kind+'Quick'); break } }
        Write-Ui ($index.ToString()+'. '+(Protect-Text $text))
    }
    if ($advice.Count -gt $quick.Count) { Write-Ui (((T 'moreActions') -f ($advice.Count-$quick.Count))) -ForegroundColor DarkGray }
    if ($verdict.NetworkOnly) { Write-Ui (T 'networkNext') -ForegroundColor DarkGray }
    if ($Run.Comparison.Count) {
        Write-Ui ''
        foreach ($entry in $Run.Comparison) { Write-Ui (Protect-Text $entry) -ForegroundColor DarkGray }
    }
    Write-Ui ''; Write-Ui (T 'accountScope') -ForegroundColor DarkGray
    Write-Ui (T 'reportSaved') -ForegroundColor DarkGray
    Write-Ui ((T 'elapsed')+': '+$Run.Elapsed) -ForegroundColor DarkGray
}
function Show-RunDetails([object]$Run) {
    Reset-ConsoleScreen
    Write-Ui (T 'details') -ForegroundColor Cyan
    Write-Ui (Get-ReportText $Run)
    Write-Ui ((T 'report')+': '+$Run.ReportPath) -ForegroundColor Cyan
    Write-Ui (T 'back'); while ((Read-MenuDigit) -ne '0') {}
}
function Read-MenuDigit {
    try {
        if ([Console]::IsInputRedirected) { $line=Read-Host; if (-not $line) { return '0' }; return $line.Substring(0,1) }
        while ($true) { $key=[Console]::ReadKey($true); if ($key.KeyChar -match '^[0-9]$') { return [string]$key.KeyChar } }
    } catch { return '0' }
}
function Select-InstallationFolder {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $dialog=[Windows.Forms.FolderBrowserDialog]::new(); $dialog.Description=T 'pick'; $dialog.ShowNewFolderButton=$false
        try { if ($dialog.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) { return $dialog.SelectedPath } } finally { $dialog.Dispose() }
    } catch { Write-Ui (T 'folderError') -ForegroundColor Yellow }
    return ''
}
function Request-DiagnosticSetup([string]$CurrentGame='', [string]$CurrentAddon='') {
    while ($true) {
        Reset-ConsoleScreen
        Write-Ui ((T 'title')+' '+$script:Version) -ForegroundColor Cyan
        Write-Ui ''; Write-Ui (T 'setupTitle')
        foreach ($line in (T 'setupMenu').Split(';')) { Write-Ui $line }
        $choice=Read-MenuDigit
        if ($choice -eq '0') { return [pscustomobject]@{Exit=$true;NetworkOnly=$false;GameRoot='';AddonRoot=''} }
        if ($choice -eq '2') { return [pscustomobject]@{Exit=$false;NetworkOnly=$true;GameRoot=$CurrentGame;AddonRoot=$CurrentAddon} }
        if ($choice -eq '9') { Switch-UiLanguage; continue }
        if ($choice -ne '1') { continue }
        Write-Ui (T 'setupHint') -ForegroundColor DarkGray
        $selected=Select-InstallationFolder
        if (-not $selected) { continue }
        $isGame=Test-Path -LiteralPath (Join-Path $selected 'fsgame.ltx') -PathType Leaf
        $isAddon=Test-Path -LiteralPath (Join-Path $selected 'gamedata\configs\pf_irc_chat_profiles.ltx') -PathType Leaf
        if (-not $isGame -and -not $isAddon) {
            Write-Ui (T 'folderBad') -ForegroundColor Yellow
            Write-Ui (T 'back'); while ((Read-MenuDigit) -ne '0') {}
            continue
        }
        $selectedGame=$CurrentGame; $selectedAddon=$CurrentAddon
        if ($isGame) { $selectedGame=$selected; $selectedAddon='' }
        if ($isAddon) { $selectedAddon=$selected }
        return [pscustomobject]@{Exit=$false;NetworkOnly=$false;GameRoot=$selectedGame;AddonRoot=$selectedAddon}
    }
}
function Open-ReportFolder([string]$Folder) {
    try {
        $start=[Diagnostics.ProcessStartInfo]::new(); $start.FileName='explorer.exe'; $start.Arguments=Quote-NativeArgument $Folder; $start.UseShellExecute=$true
        [void][Diagnostics.Process]::Start($start)
    } catch { Write-Ui (T 'openFailed') -ForegroundColor Yellow }
}
function Start-ElevatedDiagnostics {
    $arguments=@('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-STA','-File',$script:EntryPath,'-Language',$Language)
    if ($GameRoot) { $arguments+=@('-GameRoot',$GameRoot) }
    if ($AddonRoot) { $arguments+=@('-AddonRoot',$AddonRoot) }
    if ($OutputDirectory) { $arguments+=@('-OutputDirectory',$OutputDirectory) }
    if ($NetworkOnly) { $arguments+='-NetworkOnly' }
    $line=($arguments | ForEach-Object { Quote-NativeArgument $_ }) -join ' '
    Write-Ui (T 'elevate')
    try { Start-Process -FilePath (Get-PowerShellPath) -Verb RunAs -ArgumentList $line -WindowStyle Normal -ErrorAction Stop | Out-Null; return $true }
    catch { Write-Ui (T 'cancelled') -ForegroundColor Yellow; return $false }
}

if ($LibraryOnly) { return }
if ($CollectLocal) {
    try {
        $inputPath=[IO.Path]::GetFullPath($WorkerInput); $outputPath=[IO.Path]::GetFullPath($WorkerOutput)
        $parent=[IO.Path]::GetDirectoryName($inputPath)
        if ([IO.Path]::GetDirectoryName($outputPath) -ne $parent -or [IO.Path]::GetFileName($parent) -notmatch '^[a-f0-9]{32}$' -or [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($parent)) -ne '.work' -or [IO.Path]::GetFileName($inputPath) -ne 'input.json' -or [IO.Path]::GetFileName($outputPath) -ne 'output.json') { throw 'INVALID_WORKER_PATH' }
        $inputData=[IO.File]::ReadAllText($inputPath,[Text.Encoding]::UTF8) | ConvertFrom-Json
        Get-LocalSnapshot $inputData $outputPath | Out-Null
        exit 0
    } catch { exit 1 }
}
Initialize-ConsoleTheme
Reset-ConsoleScreen
if (-not (Test-Administrator) -and -not $NoElevation) {
    if ($NonInteractive) { Write-Ui (T 'elevate'); exit 2 }
    if (Start-ElevatedDiagnostics) { exit 0 } else { exit 1 }
}

try {
    if (-not $NonInteractive -and -not $GameRoot -and -not $AddonRoot -and -not $NetworkOnly) {
        $setup=Request-DiagnosticSetup
        if ($setup.Exit) { exit 0 }
        $GameRoot=$setup.GameRoot; $AddonRoot=$setup.AddonRoot; $NetworkOnly=$setup.NetworkOnly
    }
    $reportRoot=Get-ReportDirectory $OutputDirectory
    $context=Get-DiagnosticContext $GameRoot $AddonRoot -NetworkOnly:$NetworkOnly
    if (-not $script:ExplicitLanguage -and $context.UiLanguage -in @('ru','en')) { $script:UiLanguage=$context.UiLanguage }
    $current=Invoke-DiagnosticRun $context $reportRoot
    $previous=$null
    [void](Save-DiagnosticReport $current $reportRoot)
    Show-RunSummary $current
    if ($NonInteractive) { exit 0 }
    while ($true) {
        Write-Ui ''; foreach ($line in (T 'menu').Split(';')) { Write-Ui $line }
        $choice=Read-MenuDigit
        if ($choice -eq '0') { break }
        switch ($choice) {
            '1' {
                $previous=$current; $context=Get-DiagnosticContext $GameRoot $AddonRoot -NetworkOnly:$NetworkOnly
                $current=Invoke-DiagnosticRun $context $reportRoot
                $current.Comparison=@(Compare-DiagnosticRuns $previous $current)
                [void](Save-DiagnosticReport $current $reportRoot); Show-RunSummary $current
            }
            '2' {
                Show-RunDetails $current
                Show-RunSummary $current
            }
            '3' { Open-ReportFolder $reportRoot }
            '5' {
                $setup=Request-DiagnosticSetup $GameRoot $AddonRoot
                if ($setup.Exit) { exit 0 }
                $GameRoot=$setup.GameRoot; $AddonRoot=$setup.AddonRoot; $NetworkOnly=$setup.NetworkOnly
                $previous=$null
                $context=Get-DiagnosticContext $GameRoot $AddonRoot -NetworkOnly:$NetworkOnly
                $current=Invoke-DiagnosticRun $context $reportRoot
                [void](Save-DiagnosticReport $current $reportRoot); Show-RunSummary $current
            }
            '9' {
                Switch-UiLanguage
                if ($current.Comparison.Count -and $null -ne $previous) { $current.Comparison=@(Compare-DiagnosticRuns $previous $current) }
                [void](Save-DiagnosticReport $current $reportRoot); Show-RunSummary $current
            }
        }
    }
    exit 0
} catch {
    Write-Ui ((T 'fatal')+': '+$_.Exception.GetType().Name) -ForegroundColor Red
    try {
        if ($null -ne $script:PartialRun -and $reportRoot) {
            $script:PartialRun.Failure=$_.Exception.GetType().Name+'; line='+$_.InvocationInfo.ScriptLineNumber
            $saved=Save-DiagnosticReport $script:PartialRun $reportRoot
            Write-Ui ((T 'report')+': '+$saved)
        }
    } catch {}
    if ($NonInteractive) { exit 1 }
    Write-Ui (T 'back'); while ((Read-MenuDigit) -ne '0') {}
    exit 1
}
