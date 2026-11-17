param([string] $Addon = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$culture = [Globalization.CultureInfo]::InvariantCulture
$layout = [xml](Get-Content -LiteralPath (Join-Path $Addon 'gamedata\configs\ui\pda_irc_chat_16.xml') -Raw)
$textures = [xml](Get-Content -LiteralPath (Join-Path $Addon 'gamedata\configs\ui\textures_descr\ui_pf_irc_controls.xml') -Raw)
$paths = @('login/auto_login','login/remember_password','settings/tls','settings/channel_show','settings/key_show',
    'settings/guard','settings/public_notify','settings/public_sound',
    'settings/private_notify','settings/private_sound',
    'settings/show_join_messages','settings/show_leave_messages','settings/show_nick_changes',
    'settings/compact_messages','settings/highlight_administrators','registration_window/page_2/remember',
    'settings/translation/manual','settings/translation/automatic')
function Number($node, [string] $attribute) {
    return [double]::Parse($node.GetAttribute($attribute), $culture)
}
foreach ($path in $paths) {
    $check = $layout.SelectSingleNode('/w/' + $path)
    $label = $layout.SelectSingleNode('/w/' + $path + '_label')
    if (-not $check -or -not $label) { throw ('Missing checkbox or label: ' + $path) }
    if ((Number $check 'width') -ne 18 -or (Number $check 'height') -ne 24 -or
        $check.texture -ne 'ui_pf_irc_checkbox') { throw ('Inconsistent checkbox: ' + $path) }
    $checkCenter = (Number $check 'y') + (Number $check 'height') / 2
    $labelCenter = (Number $label 'y') + (Number $label 'height') / 2
    # Letterica glyphs sit above the center of their text window. Match the
    # visible text rather than only the XML rectangle in the supplied screenshot.
    if ([Math]::Abs($checkCenter - ($labelCenter - 2)) -gt 0.001 -or $label.text.vert_align -ne 'c') {
        throw ('Checkbox optical alignment mismatch: ' + $path)
    }
}
if ($layout.SelectNodes('//*[texture="ui_pf_irc_checkbox"]').Count -ne $paths.Count -or
    $layout.SelectNodes('//*[texture="ui_inGame2_checkbox"]').Count -ne 0) {
    throw 'Some IRC checkboxes still use the padded stock sprite.'
}
$atlasPath = Join-Path $Addon 'gamedata\textures\ui\ui_pf_irc_checkboxes.dds'
if (-not (Test-Path -LiteralPath $atlasPath)) { throw 'The standalone checkbox atlas is missing.' }
$atlas = [IO.File]::ReadAllBytes($atlasPath)
if ($atlas.Length -lt 128 -or [Text.Encoding]::ASCII.GetString($atlas,0,4) -ne 'DDS ') {
    throw 'Invalid checkbox DDS header.'
}
$atlasHeight = [BitConverter]::ToUInt32($atlas,12)
$atlasWidth = [BitConverter]::ToUInt32($atlas,16)
$rectangles = @()
foreach ($state in @('e','h','t','d')) {
    $sprite = $textures.SelectSingleNode('//texture[@id="ui_pf_irc_checkbox_' + $state + '"]')
    if (-not $sprite -or $sprite.ParentNode.name -ne 'ui\ui_pf_irc_checkboxes' -or
        (Number $sprite 'width') -ne 56 -or (Number $sprite 'height') -ne 50) {
        throw ('Wrong checkbox atlas or sprite dimensions: ' + $state)
    }
    $x = Number $sprite 'x'; $y = Number $sprite 'y'
    $width = Number $sprite 'width'; $height = Number $sprite 'height'
    if ($x -lt 0 -or $y -lt 0 -or $x + $width -gt $atlasWidth -or $y + $height -gt $atlasHeight) {
        throw ('Checkbox UV exceeds its atlas: ' + $state)
    }
    foreach ($other in $rectangles) {
        if ($x -lt $other.x + $other.width -and $x + $width -gt $other.x -and
            $y -lt $other.y + $other.height -and $y + $height -gt $other.y) {
            throw 'Checkbox state sprites overlap.'
        }
    }
    $rectangles += @{x=$x; y=$y; width=$width; height=$height}
}
Write-Host ('PASS: all ' + $paths.Count + ' checkboxes use unchanged 18x24 bounds and optical alignment; 4 states resolve inside the standalone atlas.')

$left = $layout.SelectSingleNode('/w/settings/public_panel')
$right = $layout.SelectSingleNode('/w/settings/private_panel')
$columnOffset = (Number $right 'x') - (Number $left 'x')
if ((Number $left 'x') + (Number $left 'width') -ge (Number $right 'x') -or
    (Number $left 'width') -ne (Number $right 'width') -or
    (Number $left 'y') -ne (Number $right 'y') -or
    (Number $left 'height') -ne (Number $right 'height')) { throw 'Unequal or overlapping notification columns.' }
foreach ($suffix in @('notifications_caption','notify_label','notify','sound_label','sound')) {
    $public = $layout.SelectSingleNode('/w/settings/public_' + $suffix)
    $private = $layout.SelectSingleNode('/w/settings/private_' + $suffix)
    if ((Number $private 'x') - (Number $public 'x') -ne $columnOffset -or
        (Number $private 'y') -ne (Number $public 'y') -or
        (Number $private 'width') -ne (Number $public 'width')) { throw ('Mismatched notification rows: ' + $suffix) }
    foreach ($pair in @(@($public,$left),@($private,$right))) {
        $item = $pair[0]; $panel = $pair[1]
        if ((Number $item 'x') -lt (Number $panel 'x') -or
            (Number $item 'x') + (Number $item 'width') -gt (Number $panel 'x') + (Number $panel 'width') -or
            (Number $item 'y') -lt (Number $panel 'y') -or
            (Number $item 'y') + (Number $item 'height') -gt (Number $panel 'y') + (Number $panel 'height')) {
            throw 'Notification control exceeds its column.'
        }
    }
}
if ((Number ($layout.SelectSingleNode('/w/settings/public_sound')) 'y') -le
    (Number ($layout.SelectSingleNode('/w/settings/public_notify')) 'y') -or
    $layout.w.settings.public_notifications_caption.text.InnerText -ne 'pf_irc_settings_tab_channels' -or
    $layout.w.settings.private_notifications_caption.text.InnerText -ne 'pf_irc_notifications_private') {
    throw 'Wrong notification column headings or option order.'
}
Write-Host 'PASS: equal channel/private columns, aligned headings and rows, notify above sound, no overlaps or out-of-column controls.'
