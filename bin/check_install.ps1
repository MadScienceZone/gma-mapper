<#
.SYNOPSIS
Check (and optionally install) required and optional system programs,
native runtime libraries, and Python virtual environment dependencies for
GMA Mapper (gma_mapper) and GMA Die Roller (py_dieroller) on Windows.

.DESCRIPTION
By default this script is read-only and makes no changes to your system.
Compatible with Windows PowerShell 5.1 and PowerShell 7+ (pwsh).

.EXAMPLE
.\bin\check_install.ps1

.EXAMPLE
.\bin\check_install.ps1 -All

.EXAMPLE
.\bin\check_install.ps1 -Install -All
#>

[CmdletBinding()]
param(
    [switch]$Install,
    [Alias("y")]
    [switch]$Yes,
    [switch]$Sftp,
    [switch]$Dev,
    [switch]$All,
    [switch]$NoColor,
    [Alias("h")]
    [switch]$Help
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

if ($All) {
    $Sftp = $true
    $Dev = $true
}

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $ScriptDir
$VenvDir = Join-Path $RepoRoot ".venv"
$VenvScripts = Join-Path $VenvDir "Scripts"
$VenvPy = Join-Path $VenvScripts "python.exe"

function Show-Usage {
    @"
Usage: .\bin\check_install.ps1 [OPTIONS]

Check required programs, Windows native runtime libraries, and Python .venv
dependencies for GMA Mapper and GMA Die Roller on Windows.

By default this script is read-only and makes no changes to your system.

Options:
  -Install       Offer to install missing OS prerequisites (winget/choco/scoop),
                 create .venv, and install Python packages
  -Yes, -y       Auto-confirm prompts when combined with -Install
  -Sftp          Also check (and with -Install, install) SFTP support (paramiko)
  -Dev           Also check (and with -Install, install) dev tools (pytest,
                 pyinstaller, pylint)
  -All           Equivalent to -Sftp -Dev
  -NoColor       Disable colored console output
  -Help, -h      Show this help message and exit

Note:
  If PowerShell blocks script execution, run:
    powershell -ExecutionPolicy Bypass -File .\bin\check_install.ps1

Examples:
  .\bin\check_install.ps1
  .\bin\check_install.ps1 -All
  .\bin\check_install.ps1 -Install
  .\bin\check_install.ps1 -Install -All -Yes
"@ | Write-Host
}

if ($Help) {
    Show-Usage
    exit 0
}

# Disable colors if requested or NO_COLOR is set
$UseColor = (-not $NoColor) -and ([string]::IsNullOrEmpty($env:NO_COLOR))

# Mutable check state reset on each pass
$script:ReqMissing = 0
$script:OptWarnings = 0
$script:NeedVenvCreate = $false
$script:NeedPipInstall = $false
$script:PkgMgr = ""
$script:Arch = ""
$script:PythonExe = ""
$script:PythonArgs = @()
$script:PythonVer = ""
$script:ReqOsKeys = New-Object System.Collections.Generic.List[string]
$script:OptOsKeys = New-Object System.Collections.Generic.List[string]

function Write-SectionHeader {
    param([string]$Title)
    Write-Host ""
    if ($UseColor) {
        Write-Host $Title -ForegroundColor Cyan
    } else {
        Write-Host $Title
    }
}

function Write-Ok {
    param([string]$Message)
    if ($UseColor) {
        Write-Host "  [OK]   " -ForegroundColor Green -NoNewline
        Write-Host $Message
    } else {
        Write-Host "  [OK]   $Message"
    }
}

function Write-WarnItem {
    param([string]$Message)
    $script:OptWarnings++
    if ($UseColor) {
        Write-Host "  [WARN] " -ForegroundColor Yellow -NoNewline
        Write-Host $Message
    } else {
        Write-Host "  [WARN] $Message"
    }
}

function Write-MissItem {
    param([string]$Message)
    $script:ReqMissing++
    if ($UseColor) {
        Write-Host "  [MISS] " -ForegroundColor Red -NoNewline
        Write-Host $Message
    } else {
        Write-Host "  [MISS] $Message"
    }
}

function Write-InfoItem {
    param([string]$Message)
    if ($UseColor) {
        Write-Host "  [INFO] " -ForegroundColor Cyan -NoNewline
        Write-Host $Message
    } else {
        Write-Host "  [INFO] $Message"
    }
}

function Confirm-Action {
    param([string]$Prompt)
    if ($Yes) {
        Write-Host "$Prompt [y/N]: y (auto-confirmed)"
        return $true
    }
    $reply = Read-Host "$Prompt [y/N]"
    if ($reply -match '^[yY]([eE][sS])?$') {
        return $true
    }
    return $false
}

function Add-UniqueKey {
    param(
        [System.Collections.Generic.List[string]]$List,
        [string]$Key
    )
    if ([string]::IsNullOrEmpty($Key)) {
        return
    }
    if (-not $List.Contains($Key)) {
        $List.Add($Key) | Out-Null
    }
}

function Refresh-ProcessPath {
    $machinePath = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
    $userPath = [System.Environment]::GetEnvironmentVariable("Path", "User")
    $parts = @()
    if (-not [string]::IsNullOrEmpty($machinePath)) { $parts += $machinePath }
    if (-not [string]::IsNullOrEmpty($userPath)) { $parts += $userPath }
    if ($parts.Count -gt 0) {
        $env:Path = ($parts -join ";")
    }
}

function Detect-Platform {
    $script:PkgMgr = ""
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        $script:PkgMgr = "winget"
    } elseif (Get-Command choco -ErrorAction SilentlyContinue) {
        $script:PkgMgr = "choco"
    } elseif (Get-Command scoop -ErrorAction SilentlyContinue) {
        $script:PkgMgr = "scoop"
    }

    $archRaw = $env:PROCESSOR_ARCHITECTURE
    if ([string]::IsNullOrEmpty($archRaw)) {
        $archRaw = "AMD64"
    }
    if ($archRaw -match 'ARM64') {
        $script:Arch = "arm64"
    } elseif ($archRaw -match '64') {
        $script:Arch = "x64"
    } else {
        $script:Arch = "x86"
    }
}

function Get-OsInstallCommand {
    param([string]$Key)
    switch ("$($script:PkgMgr):$Key") {
        "winget:python3" {
            return "winget install --id Python.Python.3.12 -e --source winget"
        }
        "winget:vcredist" {
            if ($script:Arch -eq "arm64") {
                return "winget install --id Microsoft.VCRedist.2015+.arm64 -e --source winget"
            }
            return "winget install --id Microsoft.VCRedist.2015+.x64 -e --source winget"
        }
        "winget:git" {
            return "winget install --id Git.Git -e --source winget"
        }
        "choco:python3" {
            return "choco install python312 -y"
        }
        "choco:vcredist" {
            return "choco install vcredist140 -y"
        }
        "choco:git" {
            return "choco install git -y"
        }
        "scoop:python3" {
            return "scoop install python"
        }
        "scoop:vcredist" {
            return "scoop install vcredist2022"
        }
        "scoop:git" {
            return "scoop install git"
        }
        default {
            switch ($Key) {
                "python3"  { return "# Download Python 3.12+ from https://www.python.org/downloads/windows/" }
                "vcredist" { return "# Download Visual C++ Redistributable from https://aka.ms/vs/17/release/vc_redist.x64.exe" }
                "git"      { return "# Download Git for Windows from https://git-scm.com/download/win" }
                default    { return "# Install manually: $Key" }
            }
        }
    }
}

function Invoke-OsInstallKey {
    param([string]$Key)
    switch ("$($script:PkgMgr):$Key") {
        "winget:python3" {
            & winget install --id Python.Python.3.12 -e --source winget | Out-Host
            return ($LASTEXITCODE -eq 0)
        }
        "winget:vcredist" {
            $vcId = "Microsoft.VCRedist.2015+.x64"
            if ($script:Arch -eq "arm64") {
                $vcId = "Microsoft.VCRedist.2015+.arm64"
            }
            & winget install --id $vcId -e --source winget | Out-Host
            return ($LASTEXITCODE -eq 0)
        }
        "winget:git" {
            & winget install --id Git.Git -e --source winget | Out-Host
            return ($LASTEXITCODE -eq 0)
        }
        "choco:python3" {
            & choco install python312 -y | Out-Host
            return ($LASTEXITCODE -eq 0)
        }
        "choco:vcredist" {
            & choco install vcredist140 -y | Out-Host
            return ($LASTEXITCODE -eq 0)
        }
        "choco:git" {
            & choco install git -y | Out-Host
            return ($LASTEXITCODE -eq 0)
        }
        "scoop:python3" {
            & scoop install python | Out-Host
            return ($LASTEXITCODE -eq 0)
        }
        "scoop:vcredist" {
            & scoop install vcredist2022 | Out-Host
            return ($LASTEXITCODE -eq 0)
        }
        "scoop:git" {
            & scoop install git | Out-Host
            return ($LASTEXITCODE -eq 0)
        }
        default {
            Write-Host "  No supported package manager available for '$Key'."
            Write-Host "  $(Get-OsInstallCommand -Key $Key)"
            return $false
        }
    }
}

function Test-PythonCandidate {
    param(
        [string]$Exe,
        [string[]]$ExtraArgs
    )
    # Skip Microsoft Store zero-byte stubs under WindowsApps
    if ($Exe -like "*\WindowsApps\python*.exe") {
        return $null
    }
    try {
        # Avoid embedded double quotes because Windows PowerShell 5.1 strips them from native args.
        $probeCode = "import sys; print('{0}.{1}.{2}|{3}'.format(sys.version_info[0], sys.version_info[1], sys.version_info[2], sys.executable)); sys.exit(0 if sys.version_info >= (3, 11) else 1)"
        $allArgs = @()
        if ($null -ne $ExtraArgs -and $ExtraArgs.Count -gt 0) {
            $allArgs += $ExtraArgs
        }
        $allArgs += @("-c", $probeCode)
        $out = & $Exe @allArgs 2>$null
        $code = $LASTEXITCODE
        if ($null -eq $out) {
            return $null
        }
        $lines = @($out)
        if ($lines.Count -eq 0 -or $null -eq $lines[0]) {
            return $null
        }
        $firstLine = $lines[0].ToString().Trim()
        if ([string]::IsNullOrEmpty($firstLine)) {
            return $null
        }
        # Use [char[]] overload for Windows PowerShell 5.1 (.NET Framework 4.x) compatibility
        $parts = $firstLine.Split([char[]]@('|'), 2)
        if ($parts.Count -lt 2) {
            return $null
        }
        return [PSCustomObject]@{
            Ok         = ($code -eq 0)
            Version    = $parts[0]
            Executable = $parts[1]
        }
    } catch {
        return $null
    }
}

function Find-Python3 {
    $script:PythonExe = ""
    $script:PythonArgs = @()
    $script:PythonVer = ""
    $fallback = $null

    # Prefer official Windows py launcher first (bypasses Store aliases)
    $pyCmd = Get-Command py -ErrorAction SilentlyContinue
    if ($null -ne $pyCmd) {
        foreach ($flag in @("-3.14", "-3.13", "-3.12", "-3.11", "-3")) {
            $res = Test-PythonCandidate -Exe $pyCmd.Source -ExtraArgs @($flag)
            if ($null -ne $res) {
                if ($res.Ok) {
                    $script:PythonExe = $res.Executable
                    $script:PythonArgs = @()
                    $script:PythonVer = $res.Version
                    return $true
                }
                if ($null -eq $fallback) {
                    $fallback = $res
                }
            }
        }
    }

    # Next check python / python3 on PATH
    foreach ($name in @("python", "python3")) {
        $cmds = Get-Command $name -All -ErrorAction SilentlyContinue
        foreach ($cmd in $cmds) {
            if ($cmd.CommandType -ne "Application") {
                continue
            }
            $res = Test-PythonCandidate -Exe $cmd.Source -ExtraArgs @()
            if ($null -ne $res) {
                if ($res.Ok) {
                    $script:PythonExe = $res.Executable
                    $script:PythonArgs = @()
                    $script:PythonVer = $res.Version
                    return $true
                }
                if ($null -eq $fallback) {
                    $fallback = $res
                }
            }
        }
    }

    # Finally scan standard Windows Python install locations in case PATH has not refreshed yet
    $stdPaths = @()
    if (-not [string]::IsNullOrEmpty($env:LOCALAPPDATA)) {
        $pyLauncher = Join-Path $env:LOCALAPPDATA "Programs\Python\Launcher\py.exe"
        if (Test-Path $pyLauncher) {
            foreach ($flag in @("-3.14", "-3.13", "-3.12", "-3.11", "-3")) {
                $res = Test-PythonCandidate -Exe $pyLauncher -ExtraArgs @($flag)
                if ($null -ne $res) {
                    if ($res.Ok) {
                        $script:PythonExe = $res.Executable
                        $script:PythonArgs = @()
                        $script:PythonVer = $res.Version
                        return $true
                    }
                    if ($null -eq $fallback) {
                        $fallback = $res
                    }
                }
            }
        }
        $localRoot = Join-Path $env:LOCALAPPDATA "Programs\Python"
        if (Test-Path $localRoot) {
            $stdPaths += @(Get-ChildItem -Path $localRoot -Filter "Python3*" -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | ForEach-Object { Join-Path $_.FullName "python.exe" })
        }
    }
    if (-not [string]::IsNullOrEmpty($env:ProgramFiles)) {
        $stdPaths += @(Get-ChildItem -Path $env:ProgramFiles -Filter "Python3*" -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | ForEach-Object { Join-Path $_.FullName "python.exe" })
    }
    foreach ($candidate in $stdPaths) {
        if (Test-Path $candidate) {
            $res = Test-PythonCandidate -Exe $candidate -ExtraArgs @()
            if ($null -ne $res) {
                if ($res.Ok) {
                    $script:PythonExe = $res.Executable
                    $script:PythonArgs = @()
                    $script:PythonVer = $res.Version
                    return $true
                }
                if ($null -eq $fallback) {
                    $fallback = $res
                }
            }
        }
    }

    if ($null -ne $fallback) {
        $script:PythonExe = $fallback.Executable
        $script:PythonVer = $fallback.Version
    }
    return $false
}

function Get-PipTarget {
    $extras = ""
    if ($Dev -and $Sftp) {
        $extras = "[dev,sftp]"
    } elseif ($Dev) {
        $extras = "[dev]"
    } elseif ($Sftp) {
        $extras = "[sftp]"
    }
    return "${RepoRoot}${extras}"
}

function Invoke-Checks {
    $script:ReqMissing = 0
    $script:OptWarnings = 0
    $script:NeedVenvCreate = $false
    $script:NeedPipInstall = $false
    $script:ReqOsKeys.Clear()
    $script:OptOsKeys.Clear()

    Detect-Platform

    Write-SectionHeader "1. Platform & PowerShell Environment"
    Write-InfoItem "Repository: $RepoRoot"
    $osVer = [System.Environment]::OSVersion.VersionString
    Write-InfoItem "OS: $osVer ($($script:Arch))"
    $editionLabel = if ($PSVersionTable.ContainsKey("PSEdition")) { $PSVersionTable.PSEdition } else { "Desktop" }
    Write-InfoItem "PowerShell: $($PSVersionTable.PSVersion) ($editionLabel)"
    $execPol = Get-ExecutionPolicy
    Write-InfoItem "ExecutionPolicy: $execPol"
    if (-not [string]::IsNullOrEmpty($script:PkgMgr)) {
        Write-InfoItem "Package manager: $($script:PkgMgr)"
    } else {
        Write-WarnItem "No supported package manager (winget/choco/scoop) detected"
    }

    Write-SectionHeader "2. Core Programs & Python Tooling"
    if (Find-Python3) {
        Write-Ok "Python $($script:PythonVer) ($($script:PythonExe)) >= 3.11"
        & $script:PythonExe -c "import venv, ensurepip" 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-Ok "Python venv + ensurepip available"
        } else {
            Write-MissItem "Python venv/ensurepip missing (reinstall Python 3.11+ with pip/venv enabled)"
            Add-UniqueKey -List $script:ReqOsKeys -Key "python3"
        }
    } else {
        if (-not [string]::IsNullOrEmpty($script:PythonExe)) {
            Write-MissItem "Python $($script:PythonVer) ($($script:PythonExe)) is older than required 3.11+"
        } else {
            Write-MissItem "Python 3.11+ not found on PATH or via py launcher"
        }
        Add-UniqueKey -List $script:ReqOsKeys -Key "python3"
    }

    $gitCmd = Get-Command git -ErrorAction SilentlyContinue
    if ($null -ne $gitCmd) {
        $gitVer = (& git --version 2>$null | Select-Object -First 1)
        Write-Ok "git ($gitVer)"
    } else {
        Write-WarnItem "git not found (recommended for repo updates)"
        Add-UniqueKey -List $script:OptOsKeys -Key "git"
    }

    $uploadMissing = @()
    foreach ($tool in @("ssh", "scp")) {
        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
            $uploadMissing += $tool
        }
    }
    if ($uploadMissing.Count -eq 0) {
        Write-Ok "Optional GM upload CLI tools present (ssh, scp)"
    } else {
        Write-InfoItem "Optional GM upload CLI tools not found: $($uploadMissing -join ', ') (only needed if uploading maps without paramiko)"
    }

    Write-SectionHeader "3. Windows Native Runtime Libraries"
    $sys32 = [System.Environment]::GetFolderPath("System")
    $vc140 = Join-Path $sys32 "vcruntime140.dll"
    $vc140_1 = Join-Path $sys32 "vcruntime140_1.dll"
    if ((Test-Path $vc140) -and (Test-Path $vc140_1)) {
        Write-Ok "Microsoft Visual C++ 2015-2022 Redistributable (vcruntime140.dll, vcruntime140_1.dll)"
    } elseif (Test-Path $vc140) {
        Write-WarnItem "vcruntime140_1.dll not found in System32 (recommended for PySide6 / cryptography wheels)"
        Add-UniqueKey -List $script:OptOsKeys -Key "vcredist"
    } else {
        Write-MissItem "Visual C++ 2015-2022 Redistributable (vcruntime140.dll) missing in System32"
        Add-UniqueKey -List $script:ReqOsKeys -Key "vcredist"
    }

    Write-SectionHeader "4. Virtual Environment & Python Packages (.venv)"
    if (Test-Path $VenvPy) {
        $venvProbe = Test-PythonCandidate -Exe $VenvPy -ExtraArgs @()
        if ($null -ne $venvProbe -and $venvProbe.Ok) {
            Write-Ok ".venv present (Python $($venvProbe.Version))"
        } else {
            Write-MissItem ".venv Python is missing or older than 3.11 ($VenvPy)"
            $script:NeedVenvCreate = $true
        }
    } else {
        Write-MissItem ".venv not found at $VenvDir"
        $script:NeedVenvCreate = $true
        $script:NeedPipInstall = $true
    }

    if ((Test-Path $VenvPy) -and (-not $script:NeedVenvCreate)) {
        $pyCheckScript = @'
import importlib
import importlib.metadata as md
import re
import sys

check_sftp = sys.argv[1] == "1"
check_dev = sys.argv[2] == "1"

def parse_ver(v):
    nums = [int(x) for x in re.findall(r"\d+", v)[:3]]
    while len(nums) < 3:
        nums.append(0)
    return tuple(nums)

def check_dist(dist, min_ver, required=True):
    try:
        ver = md.version(dist)
    except md.PackageNotFoundError:
        tag = "MISS" if required else "WARN"
        print(f"{tag}|{dist} not installed (requires >= {min_ver})")
        return False
    if parse_ver(ver) < parse_ver(min_ver):
        tag = "MISS" if required else "WARN"
        print(f"{tag}|{dist} {ver} is older than required >= {min_ver}")
        return False
    print(f"OK|{dist} {ver} (>= {min_ver})")
    return True

def check_import(mod, label=None, required=True):
    name = label or mod
    try:
        importlib.import_module(mod)
        print(f"OK|import {name}")
        return True
    except Exception as exc:
        tag = "MISS" if required else "WARN"
        print(f"{tag}|failed to import {name}: {exc}")
        return False

check_dist("PySide6", "6.6.0", True)
check_import("PySide6.QtWidgets", "PySide6.QtWidgets", True)
check_import("PySide6.QtNetwork", "PySide6.QtNetwork", True)
check_import("PySide6.QtMultimedia", "PySide6.QtMultimedia", True)
check_dist("httpx", "0.27.0", True)
check_dist("cryptography", "42.0.0", True)
check_import("gma_mapper", "gma_mapper", True)
check_import("py_dieroller", "py_dieroller", True)

if check_sftp:
    check_dist("paramiko", "3.4.0", True)
else:
    try:
        print(f"OK|paramiko {md.version('paramiko')} (optional SFTP)")
    except md.PackageNotFoundError:
        print("INFO|paramiko not installed (optional; pass -Sftp to require/install)")

if check_dev:
    check_dist("pytest", "8.0.0", True)
    check_dist("pyinstaller", "6.0.0", True)
    check_dist("pylint", "3.0.0", True)
'@
        $sftpArg = if ($Sftp) { "1" } else { "0" }
        $devArg = if ($Dev) { "1" } else { "0" }
        $pkgLines = $pyCheckScript | & $VenvPy - $sftpArg $devArg 2>&1
        if ($null -ne $pkgLines) {
            foreach ($line in @($pkgLines)) {
                if ($null -eq $line) {
                    continue
                }
                $text = $line.ToString()
                if ($text -notmatch '^(OK|WARN|INFO|MISS)\|(.*)$') {
                    continue
                }
                $tag = $Matches[1]
                $msg = $Matches[2]
                switch ($tag) {
                    "OK"   { Write-Ok $msg }
                    "WARN" { Write-WarnItem $msg }
                    "INFO" { Write-InfoItem $msg }
                    "MISS" {
                        Write-MissItem $msg
                        $script:NeedPipInstall = $true
                    }
                }
            }
        }

        foreach ($ep in @("gma-mapper.exe", "gma-mapper-gui.exe", "py-dieroller.exe", "py-roll.exe")) {
            $epPath = Join-Path $VenvScripts $ep
            if (Test-Path $epPath) {
                Write-Ok "Entry point .venv\Scripts\$ep"
            } else {
                Write-MissItem "Entry point .venv\Scripts\$ep missing (re-run pip install -e .)"
                $script:NeedPipInstall = $true
            }
        }

        if (-not $script:NeedPipInstall) {
            $prevQpa = $env:QT_QPA_PLATFORM
            try {
                $env:QT_QPA_PLATFORM = "offscreen"
                & $VenvPy -c "from PySide6.QtWidgets import QApplication; app = QApplication([]); app.quit()" 2>$null
                if ($LASTEXITCODE -eq 0) {
                    Write-Ok "Headless Qt smoke test (QT_QPA_PLATFORM=offscreen)"
                } else {
                    Write-MissItem "Headless Qt smoke test failed (PySide6 could not initialize QApplication)"
                }
            } finally {
                if ($null -eq $prevQpa) {
                    Remove-Item Env:QT_QPA_PLATFORM -ErrorAction SilentlyContinue
                } else {
                    $env:QT_QPA_PLATFORM = $prevQpa
                }
            }
        }
    }

    Write-SectionHeader "5. Repository Launchers"
    foreach ($launcher in @("py_mapper.py", "py_dieroller.py")) {
        $launcherPath = Join-Path (Join-Path $RepoRoot "bin") $launcher
        if (Test-Path $launcherPath) {
            Write-Ok "bin\$launcher present"
        } else {
            Write-WarnItem "bin\$launcher not found"
        }
    }
}

function Invoke-GuidedInstall {
    Write-SectionHeader "Guided Installation"
    $didAnything = $false

    foreach ($key in $script:ReqOsKeys) {
        $cmd = Get-OsInstallCommand -Key $key
        Write-Host ""
        Write-Host "Required Windows prerequisite ($key):"
        Write-Host "  $cmd"
        if ([string]::IsNullOrEmpty($script:PkgMgr)) {
            continue
        }
        if (Confirm-Action -Prompt "Install '$key' now using $($script:PkgMgr)?") {
            if (Invoke-OsInstallKey -Key $key) {
                $didAnything = $true
                Refresh-ProcessPath
                if ($key -eq "python3") {
                    $null = Find-Python3
                }
            }
        }
    }

    foreach ($key in $script:OptOsKeys) {
        $cmd = Get-OsInstallCommand -Key $key
        Write-Host ""
        Write-Host "Optional Windows prerequisite ($key):"
        Write-Host "  $cmd"
        if ([string]::IsNullOrEmpty($script:PkgMgr)) {
            continue
        }
        if (Confirm-Action -Prompt "Install optional '$key' now using $($script:PkgMgr)?") {
            if (Invoke-OsInstallKey -Key $key) {
                $didAnything = $true
                Refresh-ProcessPath
            }
        }
    }

    if ($script:NeedVenvCreate) {
        if (-not (Find-Python3)) {
            Write-Host ""
            Write-Host "Cannot create .venv: Python 3.11+ is still not available." -ForegroundColor Red
            Write-Host "If you just installed Python, open a new PowerShell window and re-run this script."
            return
        }
        Write-Host ""
        Write-Host "Create virtual environment:"
        Write-Host "  $($script:PythonExe) -m venv $VenvDir"
        if (Confirm-Action -Prompt "Create .venv now?") {
            & $script:PythonExe -m venv $VenvDir
            if ($LASTEXITCODE -ne 0) {
                return
            }
            $didAnything = $true
            $script:NeedPipInstall = $true
        }
    }

    if ($script:NeedPipInstall -and (Test-Path $VenvPy)) {
        $pipTarget = Get-PipTarget
        $extraNote = ""
        if ($Dev) {
            $extraNote = " pylint"
        }
        Write-Host ""
        Write-Host "Install Python dependencies into .venv:"
        Write-Host "  $VenvPy -m pip install --upgrade pip setuptools wheel"
        Write-Host "  $VenvPy -m pip install -e `"$pipTarget`"$extraNote"
        if (Confirm-Action -Prompt "Install Python packages into .venv now?") {
            & $VenvPy -m pip install --upgrade pip setuptools wheel
            if ($LASTEXITCODE -ne 0) {
                return
            }
            if ($Dev) {
                & $VenvPy -m pip install -e $pipTarget pylint
            } else {
                & $VenvPy -m pip install -e $pipTarget
            }
            if ($LASTEXITCODE -ne 0) {
                return
            }
            $didAnything = $true
        }
    }

    if ($didAnything) {
        Write-SectionHeader "Re-verifying Environment After Installation"
        Invoke-Checks
    } else {
        Write-InfoItem "No installation steps were executed."
    }
}

function Write-Summary {
    Write-SectionHeader "Summary"
    if ($script:ReqMissing -eq 0) {
        $msg = "All required dependencies are satisfied"
        if ($script:OptWarnings -gt 0) {
            $msg = "$msg ($($script:OptWarnings) optional warning(s))."
        } else {
            $msg = "$msg."
        }
        if ($UseColor) {
            Write-Host "  $msg" -ForegroundColor Green
        } else {
            Write-Host "  $msg"
        }
        Write-Host ""
        Write-Host "  Launch commands:"
        Write-Host "    $VenvScripts\gma-mapper.exe"
        Write-Host "    $VenvScripts\py-dieroller.exe"
        Write-Host "    $VenvScripts\py-roll.exe --help"
        Write-Host "    python $RepoRoot\bin\py_mapper.py"
        Write-Host "    python $RepoRoot\bin\py_dieroller.py"
    } else {
        $msg = "$($script:ReqMissing) required item(s) missing"
        if ($script:OptWarnings -gt 0) {
            $msg = "$msg, $($script:OptWarnings) optional warning(s)."
        } else {
            $msg = "$msg."
        }
        if ($UseColor) {
            Write-Host "  $msg" -ForegroundColor Red
        } else {
            Write-Host "  $msg"
        }

        if (-not $Install) {
            Write-Host ""
            Write-Host "  Suggested remediation:"
            foreach ($key in $script:ReqOsKeys) {
                Write-Host "    $(Get-OsInstallCommand -Key $key)"
            }
            if ($script:NeedVenvCreate) {
                Write-Host "    python -m venv $VenvDir"
            }
            if ($script:NeedPipInstall) {
                $pipTarget = Get-PipTarget
                if ($Dev) {
                    Write-Host "    $VenvPy -m pip install -e `"$pipTarget`" pylint"
                } else {
                    Write-Host "    $VenvPy -m pip install -e `"$pipTarget`""
                }
            }
            $flags = ""
            if ($Sftp) { $flags += " -Sftp" }
            if ($Dev)  { $flags += " -Dev" }
            Write-Host ""
            Write-Host "  Or run guided installation:"
            Write-Host "    .\bin\check_install.ps1 -Install$flags"
        }
    }

    if (($script:ReqMissing -eq 0) -and ($script:OptOsKeys.Count -gt 0) -and (-not $Install)) {
        Write-Host ""
        Write-Host "  Optional Windows prerequisites:"
        foreach ($key in $script:OptOsKeys) {
            Write-Host "    $(Get-OsInstallCommand -Key $key)"
        }
    }
}

# Main execution
Invoke-Checks

if ($Install -and (($script:ReqMissing -gt 0) -or ($script:OptOsKeys.Count -gt 0))) {
    Invoke-GuidedInstall
}

Write-Summary

if ($script:ReqMissing -eq 0) {
    exit 0
}
exit 1
