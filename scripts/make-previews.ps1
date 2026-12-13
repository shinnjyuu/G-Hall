# Re-encode the existing Cycles stills (no renderer / desktop access).
[CmdletBinding()]
param([string]$Stills='D:\dev\tmp\ghall-cycles',[string]$Detail='D:\dev\tmp\ghall-cinema')
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Drawing
$catalog = Join-Path (Split-Path -Parent $PSScriptRoot) 'assets\catalog'
New-Item -ItemType Directory -Force -Path $catalog | Out-Null
$jpeg = [Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
function Write-Preview([string]$source,[string]$id,[int]$width,[int]$cropWidth) {
    $frame = [Drawing.Image]::FromFile($source)
    $output = [Drawing.Bitmap]::new($width, [int]($width*9/16))
    $g = [Drawing.Graphics]::FromImage($output)
    $encoder = [Drawing.Imaging.EncoderParameters]::new(1)
    try {
        $g.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $height = [int]($cropWidth*9/16)
        $rect = [Drawing.Rectangle]::new(0,0,$width,$output.Height)
        $region = [Drawing.Rectangle]::new([int](($frame.Width-$cropWidth)/2),[int](($frame.Height-$height)/2),$cropWidth,$height)
        $g.DrawImage($frame,$rect,$region,[Drawing.GraphicsUnit]::Pixel)
        $encoder.Param[0] = [Drawing.Imaging.EncoderParameter]::new([Drawing.Imaging.Encoder]::Quality,[long]90)
        $output.Save((Join-Path $catalog "$id.jpg"),$jpeg,$encoder)
    } finally {
        $g.Dispose()
        $encoder.Dispose()
        $output.Dispose()
        $frame.Dispose()
    }
}
Write-Preview "$Stills\hall_cycles.png" 'golden_hall_v1' 1280 1888
Write-Preview "$Stills\studio_cycles.png" 'pro_studio_v1' 1280 1888
Write-Preview "$Detail\control-fixed-1.jpg" 'concert_harp_v1' 640 1216
Write-Preview "$Detail\mic-macro.jpg" 'mic_xy_v1' 640 768
