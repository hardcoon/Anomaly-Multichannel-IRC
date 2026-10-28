$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$scale = 4
$bitmap = [Drawing.Bitmap]::new(128 * $scale, 64 * $scale)
$graphics = [Drawing.Graphics]::FromImage($bitmap)
$graphics.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
$graphics.ScaleTransform($scale, $scale)
try {
    foreach ($row in 0..1) {
        foreach ($state in 0..3) {
            $tone = @(155, 205, 195, 85)[$state]
            $pen = [Drawing.Pen]::new([Drawing.Color]::FromArgb(255, $tone, $tone, $tone), 1.6)
            $pen.StartCap = [Drawing.Drawing2D.LineCap]::Round
            $pen.EndCap = [Drawing.Drawing2D.LineCap]::Round
            $path = [Drawing.Drawing2D.GraphicsPath]::new()
            $x = $state * 32
            $y = $row * 32
            try {
                $path.AddBezier($x+5, $y+16, $x+11, $y+6, $x+21, $y+6, $x+27, $y+16)
                $path.AddBezier($x+27, $y+16, $x+21, $y+26, $x+11, $y+26, $x+5, $y+16)
                $graphics.DrawPath($pen, $path)
                $graphics.DrawEllipse($pen, $x+12, $y+12, 8, 8)
                if ($row -eq 1) { $graphics.DrawLine($pen, $x+7, $y+26, $x+25, $y+6) }
            } finally { $path.Dispose(); $pen.Dispose() }
        }
    }
    $result = [Drawing.Bitmap]::new(128, 64)
    $downsample = [Drawing.Graphics]::FromImage($result)
    try {
        $downsample.CompositingMode = [Drawing.Drawing2D.CompositingMode]::SourceCopy
        $downsample.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $downsample.DrawImage($bitmap, 0, 0, 128, 64)
    } finally { $downsample.Dispose() }
    $target = Join-Path (Split-Path -Parent $PSScriptRoot) 'gamedata\textures\ui\pf_irc_password_eye.dds'
    $stream = [IO.File]::Create($target)
    $writer = [IO.BinaryWriter]::new($stream)
    try {
        $writer.Write([Text.Encoding]::ASCII.GetBytes('DDS '))
        # Uncompressed A8R8G8B8 DDS: small UI atlas, no extra user runtime.
        $header = [uint32[]]@(124, 0x100F, 64, 128, 512, 0, 0)
        $header += [uint32[]]::new(11)
        $header += [uint32[]]@(32, 0x41, 0, 32, 0x00FF0000, 0x0000FF00, 0x000000FF, 4278190080, 0x1000, 0, 0, 0, 0)
        foreach ($value in $header) { $writer.Write($value) }
        for ($iy = 0; $iy -lt 64; $iy++) {
            for ($ix = 0; $ix -lt 128; $ix++) {
                $pixel = $result.GetPixel($ix, $iy)
                $writer.Write([byte]$pixel.B); $writer.Write([byte]$pixel.G)
                $writer.Write([byte]$pixel.R); $writer.Write([byte]$pixel.A)
            }
        }
    } finally { $writer.Dispose(); $result.Dispose() }
    Write-Host ('Built ' + $target)
} finally { $graphics.Dispose(); $bitmap.Dispose() }
