<#
.SYNOPSIS
    Check or install IBM Plex Mono OpenType fonts for the current Windows user.
.DESCRIPTION
    Invoked by install.sh under MSYS2 so Windows-specific font handling stays out of
    the POSIX bootstrapper. Supports -Check to test whether IBM Plex Mono is already
    installed (system-wide or registered per-user in HKCU), or -ArchivePath to extract
    and register all .otf variants from an @ibm/plex-mono release zip without elevation.
.PARAMETER Check
    Exit 0 if IBM Plex Mono is already installed and registered; exit 1 otherwise.
.PARAMETER ArchivePath
    Path to a downloaded ibm-plex-mono.zip archive to extract and install.
.PARAMETER FontDir
    Target per-user font directory (defaults to %LOCALAPPDATA%\Microsoft\Windows\Fonts).
#>
[CmdletBinding(DefaultParameterSetName = 'Install')]
param(
    [Parameter(Mandatory = $true, ParameterSetName = 'Check')]
    [switch]$Check,

    [Parameter(Mandatory = $true, ParameterSetName = 'Install')]
    [ValidateNotNullOrEmpty()]
    [string]$ArchivePath,

    [Parameter(ParameterSetName = 'Check')]
    [Parameter(ParameterSetName = 'Install')]
    [string]$FontDir = (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$regPath = 'HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'

function Test-IbmPlexMonoInstalled([string]$UserFontDir) {
    $sysFonts = Join-Path $env:WINDIR 'Fonts'
    if ((Test-Path (Join-Path $sysFonts 'IBMPlexMono-Regular.otf')) -or
        (Test-Path (Join-Path $sysFonts 'IBMPlexMono-Regular.ttf'))) {
        return $true
    }

    $regularPath = Join-Path $UserFontDir 'IBMPlexMono-Regular.otf'
    if (-not (Test-Path $regularPath) -or -not (Test-Path $regPath)) {
        return $false
    }

    $props = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
    if ($null -eq $props) {
        return $false
    }
    foreach ($p in $props.PSObject.Properties) {
        if ($p.Name -notmatch '^PS' -and "$($p.Value)" -like '*IBMPlexMono-Regular.otf') {
            return $true
        }
    }
    return $false
}

if ($Check) {
    if (Test-IbmPlexMonoInstalled $FontDir) { exit 0 }
    exit 1
}

if (-not (Test-Path -LiteralPath $ArchivePath -PathType Leaf)) {
    throw "Font archive not found: $ArchivePath"
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -Namespace Win32 -Name FontNative -MemberDefinition '
  [System.Runtime.InteropServices.DllImport("gdi32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
  public static extern int AddFontResourceW(string lpszFilename);
  [System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
  public static extern bool SendNotifyMessageW(System.IntPtr hWnd, uint Msg, System.UIntPtr wParam, System.IntPtr lParam);
'

New-Item -ItemType Directory -Path $FontDir -Force | Out-Null
if (-not (Test-Path $regPath)) {
    New-Item -Path $regPath -Force | Out-Null
}

$installed = 0
$zip = [System.IO.Compression.ZipFile]::OpenRead($ArchivePath)
try {
    # Register Regular last so an interrupted run won't look complete to -Check.
    $entries = @(
        $zip.Entries |
            Where-Object { $_.FullName -like 'ibm-plex-mono/fonts/complete/otf/*.otf' } |
            Sort-Object { $_.Name -eq 'IBMPlexMono-Regular.otf' }, Name
    )
    foreach ($entry in $entries) {
        # Guard against zip-slip: extract using basename only.
        $fileName = [System.IO.Path]::GetFileName($entry.Name)
        if (-not $fileName -or $fileName -notlike '*.otf') {
            continue
        }
        $destPath = Join-Path $FontDir $fileName
        if (-not (Test-Path -LiteralPath $destPath)) {
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destPath, $false)
        } else {
            try {
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destPath, $true)
            } catch [System.IO.IOException] {
                # DirectWrite/GDI memory-maps active fonts; keep the in-use file and ensure registration below.
            }
        }

        $stem  = [System.IO.Path]::GetFileNameWithoutExtension($fileName)
        $style = $stem -replace '^IBMPlexMono-?', ''
        $style = ($style -replace 'Italic$', ' Italic').Trim()
        $displayName = if ($style -and $style -ne 'Regular') { "IBM Plex Mono $style" } else { 'IBM Plex Mono' }
        $regName = "$displayName (OpenType)"

        New-ItemProperty -Path $regPath -Name $regName -Value $destPath -PropertyType String -Force | Out-Null
        [void][Win32.FontNative]::AddFontResourceW($destPath)
        $installed++
    }
} finally {
    $zip.Dispose()
}

if ($installed -eq 0) {
    throw "No IBM Plex Mono .otf files found in archive: $ArchivePath"
}

# Broadcast WM_FONTCHANGE (0x001D) to HWND_BROADCAST (0xFFFF)
[void][Win32.FontNative]::SendNotifyMessageW([System.IntPtr]0xFFFF, 0x001D, [System.UIntPtr]::Zero, [System.IntPtr]::Zero)
