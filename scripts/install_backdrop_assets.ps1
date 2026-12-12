<#
.SYNOPSIS
    Import outer cover (2:3) and inner wide (4:3) Xuan-paper backdrop images into Resources\Assets.xcassets.

.EXAMPLE
    powershell -NoProfile -STA -ExecutionPolicy Bypass -File .\scripts\install_backdrop_assets.ps1

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install_backdrop_assets.ps1 `
        -CompactPath "$env:USERPROFILE\Downloads\outer-2x3.jpg" `
        -WidePath "$env:USERPROFILE\Downloads\inner-4x3.jpg"
#>
[CmdletBinding()]
param(
    [string] $CompactPath,
    [string] $WidePath,
    [ValidateRange(60, 100)]
    [int] $JpegQuality = 90
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$assetsRoot = Join-Path $repoRoot 'Resources\Assets.xcassets'
if (-not (Test-Path -LiteralPath $assetsRoot -PathType Container)) {
    throw "Assets.xcassets directory not found: $assetsRoot"
}

function Select-ImageFile([string] $Title) {
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Title = $Title
    $dialog.Filter = 'Image Files (*.png;*.jpg;*.jpeg;*.webp)|*.png;*.jpg;*.jpeg;*.webp|All Files (*.*)|*.*'
    $downloads = Join-Path $env:USERPROFILE 'Downloads'
    if (Test-Path -LiteralPath $downloads -PathType Container) {
        $dialog.InitialDirectory = $downloads
    }
    try {
        if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
            throw "Canceled: $Title"
        }
        return $dialog.FileName
    } finally {
        $dialog.Dispose()
    }
}

function Get-ImageDimensions([string] $Path) {
    try {
        Add-Type -AssemblyName System.Drawing -ErrorAction Stop
        $img = [System.Drawing.Image]::FromFile($Path)
        try {
            return [PSCustomObject]@{ Width = $img.Width; Height = $img.Height }
        } finally {
            $img.Dispose()
        }
    } catch {
        return $null
    }
}

function Save-OptimizedImage([string] $SourcePath, [string] $TargetDir, [string] $BaseName, [int] $Quality) {
    New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
    Get-ChildItem -LiteralPath $TargetDir -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne 'Contents.json' } |
        Remove-Item -Force

    $ext = ([IO.Path]::GetExtension($SourcePath)).ToLowerInvariant()
    $outputFileName = "$BaseName.jpg"
    $outputPath = Join-Path $TargetDir $outputFileName

    $encoded = $false
    try {
        Add-Type -AssemblyName System.Drawing -ErrorAction Stop
        $jpegCodec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() |
            Where-Object { $_.MimeType -eq 'image/jpeg' } |
            Select-Object -First 1
        if ($jpegCodec) {
            $img = [System.Drawing.Image]::FromFile($SourcePath)
            try {
                $encParams = New-Object System.Drawing.Imaging.EncoderParameters(1)
                $encParams.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter(
                    [System.Drawing.Imaging.Encoder]::Quality,
                    [long]$Quality
                )
                $img.Save($outputPath, $jpegCodec, $encParams)
                $encoded = $true
            } finally {
                $img.Dispose()
            }
        }
    } catch {
        $encoded = $false
    }

    if (-not $encoded -and $ext -eq '.webp') {
        $py = Get-Command python -ErrorAction SilentlyContinue
        if ($py) {
            $pyCode = "from PIL import Image; import sys; Image.open(sys.argv[1]).convert('RGB').save(sys.argv[2], 'JPEG', quality=int(sys.argv[3]))"
            & $py.Source -c $pyCode $SourcePath $outputPath $Quality 2>$null
            if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $outputPath)) {
                $encoded = $true
            }
        }
    }

    if (-not $encoded) {
        if ($ext -notin @('.jpg', '.jpeg', '.png')) {
            throw "Unsupported image format ($ext). Please convert to JPG or PNG first: $SourcePath"
        }
        $outputFileName = "$BaseName$ext"
        $outputPath = Join-Path $TargetDir $outputFileName
        Copy-Item -LiteralPath $SourcePath -Destination $outputPath -Force
    }

    $contentsJson = @"
{
  "images" : [
    {
      "filename" : "$outputFileName",
      "idiom" : "universal",
      "scale" : "1x"
    },
    {
      "idiom" : "universal",
      "scale" : "2x"
    },
    {
      "idiom" : "universal",
      "scale" : "3x"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
"@
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText((Join-Path $TargetDir 'Contents.json'), $contentsJson, $utf8NoBom)

    $dim = Get-ImageDimensions $outputPath
    $sizeKB = [Math]::Round((Get-Item -LiteralPath $outputPath).Length / 1KB, 1)
    return [PSCustomObject]@{
        FilePath = $outputPath
        FileName = $outputFileName
        SizeKB   = $sizeKB
        Dim      = $dim
    }
}

if (-not $CompactPath) {
    $CompactPath = Select-ImageFile '[1/2] Select OUTER Cover Screen Backdrop (2:3 Portrait)'
}
if (-not $WidePath) {
    $WidePath = Select-ImageFile '[2/2] Select INNER Wide Screen Backdrop (4:3 Landscape)'
}

$CompactPath = (Resolve-Path -LiteralPath $CompactPath).Path
$WidePath = (Resolve-Path -LiteralPath $WidePath).Path

$compactDim = Get-ImageDimensions $CompactPath
$wideDim = Get-ImageDimensions $WidePath

if ($compactDim -and $wideDim) {
    if ($compactDim.Width -gt $compactDim.Height -and $wideDim.Height -gt $wideDim.Width) {
        Write-Warning 'Detected swapped orientations; auto-swapping compact (portrait) and wide (landscape) images.'
        $tmpPath = $CompactPath; $CompactPath = $WidePath; $WidePath = $tmpPath
        $tmpDim = $compactDim; $compactDim = $wideDim; $wideDim = $tmpDim
    }
}

$compactDir = Join-Path $assetsRoot 'ShelfPaperBackdropCompact.imageset'
$wideDir = Join-Path $assetsRoot 'ShelfPaperBackdropWide.imageset'

$compactOut = Save-OptimizedImage -SourcePath $CompactPath -TargetDir $compactDir -BaseName 'shelf-paper-compact' -Quality $JpegQuality
$wideOut = Save-OptimizedImage -SourcePath $WidePath -TargetDir $wideDir -BaseName 'shelf-paper-wide' -Quality $JpegQuality

Write-Host ''
Write-Host 'Backdrop assets installed successfully into Resources\Assets.xcassets:' -ForegroundColor Green
$cInfo = if ($compactOut.Dim) { "$($compactOut.Dim.Width)x$($compactOut.Dim.Height)" } else { 'imported' }
$wInfo = if ($wideOut.Dim) { "$($wideOut.Dim.Width)x$($wideOut.Dim.Height)" } else { 'imported' }
Write-Host "  - ShelfPaperBackdropCompact (Outer 2:3): $($compactOut.FileName) [$cInfo, $($compactOut.SizeKB) KB]"
Write-Host "  - ShelfPaperBackdropWide    (Inner 4:3): $($wideOut.FileName) [$wInfo, $($wideOut.SizeKB) KB]"
Write-Host ''
Write-Host 'AppAmbientBackdrop will load these assets automatically. Run git status and push to build.' -ForegroundColor Cyan
