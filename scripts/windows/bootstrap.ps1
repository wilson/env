<#
.SYNOPSIS
    One-time Windows bootstrap for this dotfiles repository (Windows PowerShell 5.1+ / PowerShell 7+).
.DESCRIPTION
    Idempotently installs Scoop and native Windows tools (Git, MSYS2, Neovim, Neovide,
    Mise, Luacheck, WezTerm nightly), configures unified HOME/XDG/MSYS2 User environment
    variables, checks Windows Developer Mode (needed for unprivileged NTFS symlinks), and
    installs core MSYS2 CLANG64 shell/build packages (zsh, make, rsync, curl, openssh, man-db, clang, tree-sitter, ruby).

    After running this script, open WezTerm (which boots into MSYS2 CLANG64 zsh)
    and run ~/.dotfiles/install.sh.
.PARAMETER DryRun
    Preview planned actions without modifying the system.
#>
[CmdletBinding()]
param(
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-Info([string]$Message) { Write-Host "==> $Message" }
function Write-Dry([string]$Message)  { Write-Host "[dry-run] $Message" }
function Write-Warn([string]$Message) { Write-Warning $Message }

function Get-ScoopRoot {
    if ($env:SCOOP) { return $env:SCOOP.TrimEnd('\') }
    return (Join-Path $env:USERPROFILE 'scoop')
}

function Test-DeveloperMode {
    $regPath = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
    try {
        $val = (Get-ItemProperty -Path $regPath -Name 'AllowDevelopmentWithoutDevLicense' -ErrorAction Stop).AllowDevelopmentWithoutDevLicense
        return ($val -eq 1)
    } catch {
        return $false
    }
}

function Set-UserEnvVar([string]$Name, [string]$Value) {
    $current = [Environment]::GetEnvironmentVariable($Name, 'User')
    if ($current -eq $Value) {
        return
    }
    if ($DryRun) {
        Write-Dry "Would set User env $Name = $Value"
        return
    }
    Write-Info "Setting User env $Name = $Value"
    [Environment]::SetEnvironmentVariable($Name, $Value, 'User')
    Set-Item -Path "Env:$Name" -Value $Value
}

function Ensure-Scoop {
    if (Get-Command scoop -ErrorAction SilentlyContinue) {
        return
    }
    if ($DryRun) {
        Write-Dry "Would install Scoop from https://get.scoop.sh"
        return
    }
    Write-Info "Installing Scoop"
    $currentPolicy = Get-ExecutionPolicy -Scope CurrentUser
    if ($currentPolicy -notin @('RemoteSigned', 'Unrestricted', 'Bypass')) {
        # PowerShell emits a non-terminating error when Process scope (-ExecutionPolicy Bypass)
        # overrides CurrentUser even though CurrentUser was updated; verify the result directly.
        Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser -Force -ErrorAction SilentlyContinue
        if ((Get-ExecutionPolicy -Scope CurrentUser) -ne 'RemoteSigned') {
            throw "Failed to set CurrentUser execution policy to RemoteSigned."
        }
    }
    Invoke-RestMethod -Uri 'https://get.scoop.sh' | Invoke-Expression

    $shims = Join-Path (Get-ScoopRoot) 'shims'
    if ($env:Path -notlike "*$shims*") {
        $env:Path = "$shims;$env:Path"
    }
}

function Ensure-ScoopBucket([string]$Name) {
    if ($DryRun -and -not (Get-Command scoop -ErrorAction SilentlyContinue)) {
        Write-Dry "Would add Scoop bucket: $Name"
        return
    }
    $existing = & scoop bucket list 2>$null | Out-String
    if ($existing -match "(?m)^\s*$([regex]::Escape($Name))\b") {
        return
    }
    if ($DryRun) {
        Write-Dry "Would add Scoop bucket: $Name"
        return
    }
    Write-Info "Adding Scoop bucket: $Name"
    & scoop bucket add $Name
    if ($LASTEXITCODE -ne 0) { throw "Failed to add Scoop bucket '$Name'." }
}

function Ensure-ScoopApp([string]$Spec) {
    $appName = ($Spec -split '/')[-1]
    $appDir = Join-Path (Join-Path (Get-ScoopRoot) 'apps') $appName
    if (Test-Path $appDir) {
        return
    }
    if ($DryRun) {
        Write-Dry "Would install Scoop app: $Spec"
        return
    }
    Write-Info "Installing Scoop app: $Spec"
    & scoop install $Spec
    if ($LASTEXITCODE -ne 0) { throw "Failed to install Scoop app '$Spec'." }
}

function Ensure-Msys2Nsswitch {
    $nsswitch = Join-Path (Get-ScoopRoot) 'apps\msys2\current\etc\nsswitch.conf'
    if (-not (Test-Path $nsswitch)) {
        if ($DryRun) {
            Write-Dry "Would configure MSYS2 /etc/nsswitch.conf (db_home: windows)"
            return
        }
        throw "Expected MSYS2 nsswitch.conf at $nsswitch after Scoop install."
    }

    $content = [System.IO.File]::ReadAllText($nsswitch)
    if ($content -match '(?m)^db_home:\s*windows\b') {
        return
    }
    if ($DryRun) {
        Write-Dry "Would update $nsswitch to set 'db_home: windows' so getpwuid() (OpenSSH, etc.) uses %USERPROFILE%"
        return
    }

    Write-Info "Configuring MSYS2 /etc/nsswitch.conf (db_home: windows)"
    if ($content -match '(?m)^db_home:.*$') {
        $updated = [regex]::Replace($content, '(?m)^db_home:.*$', 'db_home: windows')
    } else {
        $updated = $content.TrimEnd("`r", "`n") + "`ndb_home: windows`n"
    }
    [System.IO.File]::WriteAllText($nsswitch, $updated, (New-Object System.Text.UTF8Encoding $false))
}

function Invoke-Msys2Bash([string]$MsysBash, [string]$Command) {
    $hadMsystem  = Test-Path Env:MSYSTEM
    $prevMsystem = if ($hadMsystem) { $env:MSYSTEM } else { $null }
    $hadChere    = Test-Path Env:CHERE_INVOKING
    $prevChere   = if ($hadChere) { $env:CHERE_INVOKING } else { $null }
    try {
        $env:MSYSTEM = 'CLANG64'
        $env:CHERE_INVOKING = '1'
        & $MsysBash -lc $Command
    } finally {
        if ($hadMsystem) { $env:MSYSTEM = $prevMsystem } else { Remove-Item Env:MSYSTEM -ErrorAction SilentlyContinue }
        if ($hadChere)   { $env:CHERE_INVOKING = $prevChere } else { Remove-Item Env:CHERE_INVOKING -ErrorAction SilentlyContinue }
    }
}

function Ensure-Msys2Packages {
    $msysRoot   = Join-Path (Get-ScoopRoot) 'apps\msys2\current'
    $msysBash   = Join-Path $msysRoot 'usr\bin\bash.exe'
    $msysPacman = Join-Path $msysRoot 'usr\bin\pacman.exe'
    $pkgs = @('zsh', 'make', 'rsync', 'curl', 'openssh', 'man-db', 'mingw-w64-clang-x86_64-clang', 'mingw-w64-clang-x86_64-tree-sitter', 'mingw-w64-clang-x86_64-ruby')

    if (-not (Test-Path $msysBash) -or -not (Test-Path $msysPacman)) {
        if ($DryRun) {
            Write-Dry "Would upgrade MSYS2 and install CLANG64 packages via pacman: $($pkgs -join ' ')"
            return
        }
        throw "Expected MSYS2 bash and pacman under $msysRoot after Scoop install."
    }

    # Check installed packages before syncing so re-runs are fast, offline-safe no-ops
    # and never trigger partial upgrades (`pacman -Sy <pkg>` breaks version-pinned deps).
    $missingRaw = @(& $msysPacman -T @pkgs | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    if ($LASTEXITCODE -eq 0) {
        return
    }
    if ($LASTEXITCODE -ne 127) {
        throw "MSYS2 pacman package check failed (exit code $LASTEXITCODE)."
    }

    $missing = @($pkgs | Where-Object { $_ -in $missingRaw })
    if ($missing.Count -eq 0) {
        throw "MSYS2 pacman reported unexpected missing packages: $($missingRaw -join ', ')"
    }

    if ($DryRun) {
        Write-Dry "Would upgrade MSYS2 and install missing CLANG64 packages via pacman: $($missing -join ' ')"
        return
    }

    $keyringGpg = Join-Path $msysRoot 'etc\pacman.d\gnupg\pubring.gpg'
    $keyringKbx = Join-Path $msysRoot 'etc\pacman.d\gnupg\pubring.kbx'
    if (-not (Test-Path $keyringGpg) -and -not (Test-Path $keyringKbx)) {
        Write-Info "Initializing MSYS2 pacman keyring"
        Invoke-Msys2Bash $msysBash 'pacman-key --init && pacman-key --populate msys2 && (gpgconf --kill all >/dev/null 2>&1 || true)'
        if ($LASTEXITCODE -ne 0) { throw "MSYS2 pacman keyring initialization failed." }
    }

    # Full two-pass upgrade avoids partial-upgrade dependency breaks (e.g. gcc vs cc-libs)
    # and handles MSYS2 core runtime updates that require starting a fresh MSYS2 process.
    Write-Info "Synchronizing and upgrading MSYS2 packages"
    Invoke-Msys2Bash $msysBash 'pacman -Syu --noconfirm'
    if ($LASTEXITCODE -ne 0) { throw "MSYS2 pacman system upgrade failed." }

    Write-Info "Installing missing MSYS2 CLANG64 packages: $($missing -join ' ')"
    $missingList = $missing -join ' '
    Invoke-Msys2Bash $msysBash "pacman -Su --needed --noconfirm $missingList"
    if ($LASTEXITCODE -ne 0) { throw "MSYS2 pacman install failed." }
}

# 1. Check Developer Mode (required for unprivileged NTFS symlinks in install.sh)
Write-Info "Checking Windows Developer Mode"
if (-not (Test-DeveloperMode)) {
    Write-Warn "Windows Developer Mode is disabled. Enable Settings -> System -> For developers -> Developer Mode so MSYS2 'ln -s' and Scoop can create native NTFS symlinks without elevation."
}

# 2. Unify HOME, XDG dirs, and MSYS2 settings across native Windows apps and MSYS2 shells
Write-Info "Checking Windows User environment variables"
$homeDir = $env:USERPROFILE.TrimEnd('\')
Set-UserEnvVar 'HOME'            $homeDir
Set-UserEnvVar 'XDG_CONFIG_HOME' "$homeDir\.config"
Set-UserEnvVar 'XDG_DATA_HOME'   "$homeDir\.local\share"
Set-UserEnvVar 'XDG_CACHE_HOME'  "$homeDir\.cache"
Set-UserEnvVar 'XDG_STATE_HOME'  "$homeDir\.local\state"
Set-UserEnvVar 'MSYS'            'winsymlinks:nativestrict'
Set-UserEnvVar 'MSYS2_PATH_TYPE' 'inherit'

# 3. Bootstrap Scoop and native Windows tools (install git first so buckets work)
Ensure-Scoop
Ensure-ScoopApp 'git'
Ensure-ScoopBucket 'extras'
Ensure-ScoopBucket 'versions'

foreach ($app in @('msys2', 'neovim', 'extras/neovide', 'mise', 'luacheck', 'versions/wezterm-nightly')) {
    Ensure-ScoopApp $app
}

# 4. Align MSYS2 passwd home dir with %USERPROFILE% and install CLANG64 packages
Ensure-Msys2Nsswitch
Ensure-Msys2Packages

if ($DryRun) {
    Write-Info "Dry run complete (no changes were made)."
} else {
    $msysShell = Join-Path (Get-ScoopRoot) 'apps\msys2\current\msys2_shell.cmd'
    Write-Host ""
    Write-Info "Windows bootstrap complete."
    Write-Host "Next steps:"
    Write-Host "  1. Ensure Developer Mode is enabled if warned above."
    Write-Host "  2. Clone your dotfiles to $homeDir\.dotfiles (if not already present)."
    Write-Host "  3. Start MSYS2 CLANG64 (& '$msysShell' -clang64 -shell zsh) and run: ~/.dotfiles/install.sh"
    Write-Host "  4. Launch WezTerm (configured by wezterm.lua to open MSYS2 CLANG64 zsh directly)."
}
