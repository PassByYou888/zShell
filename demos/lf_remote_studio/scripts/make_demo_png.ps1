#requires -Version 5.1
<#
.SYNOPSIS
  Draws a deterministic demo PNG ("remote GPU render" stand-in) for the
  zShell LingoFuse Remote Studio demo.

.DESCRIPTION
  This is a pure vector drawing (System.Drawing gradients + shapes + text),
  not an AI-generated image. The lf_remote_studio demo runs it as a remote
  command on the execution node and pulls the produced file back over the
  zShell get_file binary channel.

.PARAMETER Out
  Output PNG path, relative to the current directory or absolute.
  Default: render_out.png

.PARAMETER Width
  Image width in pixels (default 960).

.PARAMETER Height
  Image height in pixels (default 540).
#>
param(
    [string]$Out = 'render_out.png',
    [int]$Width = 960,
    [int]$Height = 540
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Drawing

function New-Color([string]$Hex, [int]$Alpha = 255) {
    $c = [System.Drawing.ColorTranslator]::FromHtml($Hex)
    return [System.Drawing.Color]::FromArgb($Alpha, $c.R, $c.G, $c.B)
}

$bmp = New-Object System.Drawing.Bitmap($Width, $Height)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
$g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic

# 1) Diagonal gradient backdrop (deep navy -> electric blue -> violet).
$rect = New-Object System.Drawing.Rectangle(0, 0, $Width, $Height)
$bg = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, (New-Color '#0B1220'), (New-Color '#3B1D8F'), 35.0)
$g.FillRectangle($bg, $rect)
$bg.Dispose()

# 2) Faint engineering grid.
$gridPen = New-Object System.Drawing.Pen((New-Color '#FFFFFF' 22), 1)
for ($x = 0; $x -lt $Width; $x += 40) { $g.DrawLine($gridPen, $x, 0, $x, $Height) }
for ($y = 0; $y -lt $Height; $y += 40) { $g.DrawLine($gridPen, 0, $y, $Width, $y) }
$gridPen.Dispose()

# 3) Glow orbs.
$orb1 = New-Object System.Drawing.SolidBrush((New-Color '#22D3EE' 70))
$orb2 = New-Object System.Drawing.SolidBrush((New-Color '#A855F7' 70))
$orb3 = New-Object System.Drawing.SolidBrush((New-Color '#38BDF8' 55))
$g.FillEllipse($orb1, [int](-90), [int](-120), 380, 380)
$g.FillEllipse($orb2, [int]($Width - 260), [int]($Height - 250), 420, 420)
$g.FillEllipse($orb3, [int]($Width * 0.62), [int](-140), 260, 260)
$orb1.Dispose(); $orb2.Dispose(); $orb3.Dispose()

# 4) Glass card.
$cardX = 110; $cardY = 112; $cardW = $Width - 220; $cardH = 318
$cardPath = New-Object System.Drawing.Drawing2D.GraphicsPath
$r = 26
$cardPath.AddArc($cardX, $cardY, $r, $r, 180, 90)
$cardPath.AddArc($cardX + $cardW - $r, $cardY, $r, $r, 270, 90)
$cardPath.AddArc($cardX + $cardW - $r, $cardY + $cardH - $r, $r, $r, 0, 90)
$cardPath.AddArc($cardX, $cardY + $cardH - $r, $r, $r, 90, 90)
$cardPath.CloseFigure()
$cardFill = New-Object System.Drawing.SolidBrush((New-Color '#0F172A' 170))
$g.FillPath($cardFill, $cardPath)
$cardFill.Dispose()
$cardPen = New-Object System.Drawing.Pen((New-Color '#7DD3FC' 140), 2)
$g.DrawPath($cardPen, $cardPath)
$cardPen.Dispose()
$cardPath.Dispose()

# 5) Flow diagram inside the card: agent node -> TCP mesh -> GPU node -> file back.
function Draw-Node([string]$Label, [string]$Sub, [int]$X, [int]$Y, [int]$W, [int]$H, [string]$FillHex, [string]$EdgeHex) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $rr = 18
    $p.AddArc($X, $Y, $rr, $rr, 180, 90)
    $p.AddArc($X + $W - $rr, $Y, $rr, $rr, 270, 90)
    $p.AddArc($X + $W - $rr, $Y + $H - $rr, $rr, $rr, 0, 90)
    $p.AddArc($X, $Y + $H - $rr, $rr, $rr, 90, 90)
    $p.CloseFigure()
    $fb = New-Object System.Drawing.SolidBrush((New-Color $FillHex 235))
    $g.FillPath($fb, $p)
    $fb.Dispose()
    $ep = New-Object System.Drawing.Pen((New-Color $EdgeHex 255), 2)
    $g.DrawPath($ep, $p)
    $ep.Dispose()
    $p.Dispose()
    $f1 = New-Object System.Drawing.Font('Segoe UI', 17, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
    $f2 = New-Object System.Drawing.Font('Segoe UI', 12, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
    $white = New-Object System.Drawing.SolidBrush((New-Color '#F8FAFC'))
    $muted = New-Object System.Drawing.SolidBrush((New-Color '#CBD5E1'))
    $g.DrawString($Label, $f1, $white, (New-Object System.Drawing.RectangleF($X, ($Y + 26), $W, 30)), $sf)
    $g.DrawString($Sub, $f2, $muted, (New-Object System.Drawing.RectangleF($X, ($Y + 58), $W, 24)), $sf)
    $f1.Dispose(); $f2.Dispose(); $sf.Dispose(); $white.Dispose(); $muted.Dispose()
}

function Draw-Arrow([int]$X1, [int]$Y1, [int]$X2, [int]$Y2, [string]$Hex) {
    $pen = New-Object System.Drawing.Pen((New-Color $Hex 255), 3)
    $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::ArrowAnchor
    $g.DrawLine($pen, $X1, $Y1, $X2, $Y2)
    $pen.Dispose()
}

$nodeY = $cardY + 74
$nodeH = 96
$nodeW = 190
Draw-Node 'Agent node' 'no GPU, runs zShell client' $cardX  $nodeY $nodeW $nodeH '#155E75' '#67E8F9'
Draw-Node 'LingoFuse TCP' 'app: ZShell - 12 APIs' ($cardX + 236) $nodeY 188 $nodeH '#312E81' '#A5B4FC'
Draw-Node 'GPU node' 'executes + returns files' ($cardX + 460) $nodeY $nodeW $nodeH '#065F46' '#6EE7B7'
Draw-Arrow ($cardX + 190) ($nodeY + 48) ($cardX + 232) ($nodeY + 48) '#67E8F9'
Draw-Arrow ($cardX + 424) ($nodeY + 48) ($cardX + 456) ($nodeY + 48) '#6EE7B7'

# return path under the nodes
$retPen = New-Object System.Drawing.Pen((New-Color '#FBBF24' 235), 3)
$retPen.EndCap = [System.Drawing.Drawing2D.LineCap]::ArrowAnchor
$retY = $nodeY + $nodeH + 30
$g.DrawLines($retPen, @(
    (New-Object System.Drawing.Point(($cardX + 555), ($nodeY + $nodeH))),
    (New-Object System.Drawing.Point(($cardX + 555), $retY)),
    (New-Object System.Drawing.Point(($cardX + 95), $retY)),
    (New-Object System.Drawing.Point(($cardX + 95), ($nodeY + $nodeH + 2)))
))
$retPen.Dispose()
$f3 = New-Object System.Drawing.Font('Segoe UI', 13, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
$amber = New-Object System.Drawing.SolidBrush((New-Color '#FDE68A'))
$sf3 = New-Object System.Drawing.StringFormat
$sf3.Alignment = [System.Drawing.StringAlignment]::Center
$g.DrawString('get_file  binary channel  -  artifact returned to the agent node', $f3, $amber, (New-Object System.Drawing.RectangleF($cardX, ($retY - 30), $cardW, 22)), $sf3)
$f3.Dispose(); $amber.Dispose(); $sf3.Dispose()

# 6) Title block above the card.
$fTitle = New-Object System.Drawing.Font('Segoe UI', 40, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
$fSub = New-Object System.Drawing.Font('Segoe UI', 17, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
$whiteBrush = New-Object System.Drawing.SolidBrush((New-Color '#F8FAFC'))
$softBrush = New-Object System.Drawing.SolidBrush((New-Color '#E0E7FF'))
$g.DrawString('zShell  x  LingoFuse', $fTitle, $whiteBrush, 64, 36)
$g.DrawString('Remote execution over a TCP mesh: one command in, an image out.', $fSub, $softBrush, 68, 82)
$fTitle.Dispose(); $fSub.Dispose()

# 7) Footer strip.
$fFoot = New-Object System.Drawing.Font('Consolas', 14, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
$footBrush = New-Object System.Drawing.SolidBrush((New-Color '#CBD5E1'))
$g.DrawString(("render_out.png  -  {0} x {1}  -  demo artifact drawn by make_demo_png.ps1" -f $Width, $Height), $fFoot, $footBrush, 64, ($Height - 46))
$fFoot.Dispose()
$footBrush.Dispose(); $whiteBrush.Dispose(); $softBrush.Dispose()

$outPath = $Out
if (-not [System.IO.Path]::IsPathRooted($outPath)) {
    $outPath = Join-Path (Get-Location).Path $outPath
}
$outDir = Split-Path -Parent $outPath
if ($outDir -and -not (Test-Path -LiteralPath $outDir)) {
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
}
$bmp.Save($outPath, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose()
$bmp.Dispose()

$size = (Get-Item -LiteralPath $outPath).Length
Write-Output ("render ok: {0} ({1}x{2}, {3} bytes)" -f (Split-Path -Leaf $outPath), $Width, $Height, $size)
exit 0