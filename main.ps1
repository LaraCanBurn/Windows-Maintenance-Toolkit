# main.ps1
# Windows Maintenance Toolkit - main entry point.
# This script loads the required modules, reads configuration, and provides:
# - An interactive menu mode (default)
# - An automatic mode (-Auto) that runs all tasks sequentially
# - An optional dry-run override (-DryRun) that forces dry-run behavior via config
#
# GitHub hardening added:
# - Validates required folders/files exist (modules/, config.json, required modules)
# - Wraps module imports and config parsing in try/catch with clear error messages
# - Exits cleanly when something is missing or invalid
#
# Update (requested):
# - If config.json is missing, create a safe default config.json and exit with instructions.
#
# Update (requested #2):
# - Console.psm1 import is now mandatory. If it fails, main.ps1 shows the error and exits.
#
# UX updates (requested):
# - Menu uses Write-Section / Write-ToolkitLine and shows DryRun/LIVE mode
# - Prompt is styled and separated from execution output
# - Pause "Press Enter..." between actions (safe Read-Host usage)
#
# Safety/compat update (requested):
# - Inject safe defaults for optional config keys to avoid StrictMode missing-property errors.
#
# Logging update (requested):
# - Initialize centralized logging to logs/toolkit_YYYY-MM-DD.log
# - Levels + retention/max files via config.logging.*

param(
    # If set, runs all modules once and exits (no interactive menu)
    [switch]$Auto,

    # If set, forces dry-run behavior regardless of config.json defaults
    [switch]$DryRun
)

# Resolve important paths relative to this script location
$Root      = Split-Path -Parent $MyInvocation.MyCommand.Path
$Modules   = Join-Path $Root "modules"
$Logs      = Join-Path $Root "logs"
$ConfigPath = Join-Path $Root "config.json"

# ----------------------------
# Validate repository structure
# ----------------------------

# 1) Ensure the modules folder exists
if (-not (Test-Path -LiteralPath $Modules)) {
    Write-Host "[ERROR] The 'modules' folder was not found." -ForegroundColor Red
    Write-Host "Expected path: $Modules"
    Write-Host "Fix: Make sure you downloaded/cloned the full repository structure."
    exit 1
}

# 2) Ensure all required module files exist
$RequiredModules = @(
    "Console.psm1",
    "PathResolver.psm1",
    "SystemCleanup.psm1",
    "HealthDiagnostics.psm1",
    "Security.psm1",
    "Network.psm1",
    "FileManagement.psm1"
)

$MissingModules = @()
foreach ($m in $RequiredModules) {
    $p = Join-Path $Modules $m
    if (-not (Test-Path -LiteralPath $p)) {
        $MissingModules += $m
    }
}

if ($MissingModules.Count -gt 0) {
    Write-Host "[ERROR] One or more required modules are missing:" -ForegroundColor Red
    foreach ($m in $MissingModules) { Write-Host "  - $m" }
    Write-Host "Fix: Re-download the repo and ensure the 'modules' folder contains all files."
    exit 1
}

# ----------------------------
# Load Console helpers early
# ----------------------------
# IMPORTANT:
# Console is mandatory. If it fails to import (syntax/encoding errors, etc.),
# we stop here and show the reason. This avoids confusing “no colors / no functions” behavior.
try {
    Import-Module (Join-Path $Modules "Console.psm1") -Force -ErrorAction Stop
} catch {
    Write-Host "[ERROR] Failed to import modules\Console.psm1" -ForegroundColor Red
    Write-Host "Details: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Fix: Ensure Console.psm1 is valid PowerShell and saved as UTF-8." -ForegroundColor Yellow
    exit 1
}

# Small wrappers so main.ps1 can print consistently
function _MB {
    param([ValidateSet('OK','WARN','ERR','INFO')][string]$Level, [string]$Message)
    Write-Banner -Level $Level -Message $Message
}
function _ML {
    param(
        [ValidateSet('MAIN')][string]$Tag='MAIN',
        [ValidateSet('INFO','OK','WARN','ERR','DEBUG')][string]$Level='INFO',
        [string]$Message,
        [switch]$Emphasis
    )
    Write-ToolkitLine -Tag $Tag -Level $Level -Message $Message -Emphasis:$Emphasis
}

# ----------------------------
# Ensure logs directory exists
# ----------------------------
if (-not (Test-Path -LiteralPath $Logs)) {
    try {
        New-Item -ItemType Directory -Path $Logs -ErrorAction Stop | Out-Null
    } catch {
        Write-Host "[ERROR] Failed to create logs directory: $Logs" -ForegroundColor Red
        Write-Host $_.Exception.Message -ForegroundColor Red
        exit 1
    }
}

# ----------------------------
# Ensure config.json exists
# ----------------------------
# If it doesn't exist, create a default safe config.json and exit with instructions.
if (-not (Test-Path -LiteralPath $ConfigPath)) {
    _MB -Level WARN -Message 'config.json was not found. Creating a safe default configuration...'

    try {
        $defaultJson = @'
{
  "safeMode": true,
  "dryRunByDefault": false,
  "cleanup": {
    "enableUserTemp": true,
    "enableSystemTemp": false,
    "minAgeDays": 3,
    "extraPaths": [],
    "showExamples": false,
    "maxItemsToShow": 25,
    "maxDirsToShow": 25
    "allowLiveInSafeMode": false
  },
  "disk": {
    "freeSpaceAlertGB": 10
  },
  "network": {
    "pingTargets": ["8.8.8.8", "1.1.1.1"],
    "localScan": {
      "enabled": false,
      "cidr": "192.168.1.0/24"
    }
  },
  "files": {
    "largeFilesTopN": 20,
    "organizeEnabled": false
  },
  "ui": {
    "verbose": false,
    "noAnsi": false
  },
  "logging": {
    "enabled": true,
    "level": "info",
    "retentionDays": 14,
    "maxFiles": 30
  }
}
'@

        # Write UTF-8 without BOM (more compatible across editors/tools)
        [System.IO.File]::WriteAllText(
            $ConfigPath,
            $defaultJson,
            (New-Object System.Text.UTF8Encoding($false))
        )

        _MB -Level OK -Message 'A default config.json has been created at:'
        _ML -Level OK -Message "    $ConfigPath"
        _ML -Level INFO -Message 'Next steps:' -Emphasis
        _ML -Level INFO -Message '  1) Open config.json and review the settings.'
        _ML -Level INFO -Message '  2) Run the toolkit again.'
        _ML -Level WARN -Message 'Tip: For the safest first run, use:'
        _ML -Level WARN -Message '  .\main.ps1 -DryRun'
        exit 0
    }
    catch {
        Write-Host "[ERROR] Failed to create config.json." -ForegroundColor Red
        Write-Host "Details: $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }
}

# ----------------------------
# Import toolkit modules (safe)
# ----------------------------
try {
    # Import toolkit modules (same order as before)
    Import-Module (Join-Path $Modules "PathResolver.psm1")      -Force -ErrorAction Stop
    Import-Module (Join-Path $Modules "SystemCleanup.psm1")     -Force -ErrorAction Stop
    Import-Module (Join-Path $Modules "HealthDiagnostics.psm1") -Force -ErrorAction Stop
    Import-Module (Join-Path $Modules "Security.psm1")          -Force -ErrorAction Stop
    Import-Module (Join-Path $Modules "Network.psm1")           -Force -ErrorAction Stop
    Import-Module (Join-Path $Modules "FileManagement.psm1")    -Force -ErrorAction Stop
} catch {
    Write-Host "[ERROR] Failed to import one or more modules." -ForegroundColor Red
    Write-Host "Details: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Fix: Ensure PowerShell can access the files and that the repo is complete." -ForegroundColor Yellow
    exit 1
}

# ----------------------------
# Load configuration from JSON (safe)
# ----------------------------
try {
    $Config = Get-Content -LiteralPath $ConfigPath -Raw -ErrorAction Stop | ConvertFrom-Json
} catch {
    Write-Host "[ERROR] Failed to read or parse config.json." -ForegroundColor Red
    Write-Host "Details: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Fix: Validate that config.json is valid JSON (no trailing commas, correct quotes, etc.)." -ForegroundColor Yellow
    exit 1
}

# ----------------------------
# Inject safe defaults (avoids StrictMode missing-property errors)
# ----------------------------

# Root level defaults
if (-not $Config.PSObject.Properties.Match('safeMode')) {
    $Config | Add-Member -NotePropertyName safeMode -NotePropertyValue $true -Force
}
if (-not $Config.PSObject.Properties.Match('dryRunByDefault')) {
    $Config | Add-Member -NotePropertyName dryRunByDefault -NotePropertyValue $false -Force
}

# cleanup defaults
if (-not $Config.PSObject.Properties.Match('cleanup')) {
    $Config | Add-Member -NotePropertyName cleanup -NotePropertyValue ([pscustomobject]@{}) -Force
}
if (-not $Config.cleanup.PSObject.Properties.Match('showExamples')) {
    $Config.cleanup | Add-Member -NotePropertyName showExamples -NotePropertyValue $false -Force
}
if (-not $Config.cleanup.PSObject.Properties.Match('maxItemsToShow')) {
    $Config.cleanup | Add-Member -NotePropertyName maxItemsToShow -NotePropertyValue 25 -Force
}
if (-not $Config.cleanup.PSObject.Properties.Match('maxDirsToShow')) {
    $Config.cleanup | Add-Member -NotePropertyName maxDirsToShow -NotePropertyValue 25 -Force
}

# ui defaults (optional)
if (-not $Config.PSObject.Properties.Match('ui')) {
    $Config | Add-Member -NotePropertyName ui -NotePropertyValue ([pscustomobject]@{}) -Force
}
if (-not $Config.ui.PSObject.Properties.Match('verbose')) {
    $Config.ui | Add-Member -NotePropertyName verbose -NotePropertyValue $false -Force
}
if (-not $Config.ui.PSObject.Properties.Match('noAnsi')) {
    $Config.ui | Add-Member -NotePropertyName noAnsi -NotePropertyValue $false -Force
}

# logging defaults (new)
if (-not $Config.PSObject.Properties.Match('logging')) {
    $Config | Add-Member -NotePropertyName logging -NotePropertyValue ([pscustomobject]@{}) -Force
}
if (-not $Config.logging.PSObject.Properties.Match('enabled')) {
    $Config.logging | Add-Member -NotePropertyName enabled -NotePropertyValue $true -Force
}
if (-not $Config.logging.PSObject.Properties.Match('level')) {
    $Config.logging | Add-Member -NotePropertyName level -NotePropertyValue "info" -Force
}
if (-not $Config.logging.PSObject.Properties.Match('retentionDays')) {
    $Config.logging | Add-Member -NotePropertyName retentionDays -NotePropertyValue 14 -Force
}
if (-not $Config.logging.PSObject.Properties.Match('maxFiles')) {
    $Config.logging | Add-Member -NotePropertyName maxFiles -NotePropertyValue 30 -Force
}

# Apply UI options
try {
    # IMPORTANT: use ToolkitVerbose (NOT Verbose) to avoid the reserved common parameter conflict
    Set-ToolkitConsoleOptions -ToolkitVerbose:([bool]$Config.ui.verbose) -NoAnsi:([bool]$Config.ui.noAnsi)
} catch { }

# If -DryRun was passed, override the configuration to enable dry-run by default
if ($DryRun) { $Config.dryRunByDefault = $true }

# Initialize logging (centralized in Console.psm1)
try {
    Initialize-ToolkitLogging `
        -LogsDir $Logs `
        -Enabled ([bool]$Config.logging.enabled) `
        -Level ($Config.logging.level) `
        -RetentionDays ([int]$Config.logging.retentionDays) `
        -MaxFiles ([int]$Config.logging.maxFiles)

    if ([bool]$Config.logging.enabled) {
        _ML -Level OK -Message "Logging enabled ($($Config.logging.level)) -> $Logs"
    } else {
        _ML -Level WARN -Message "Logging disabled via config.logging.enabled"
    }
} catch {
    _ML -Level WARN -Message "Logging could not be initialized. Continuing without file logging."
}

# Effective mode used for UI
$script:EffectiveDryRun = [bool]$Config.dryRunByDefault

function Show-Menu {
    # Visual menu using Console.psm1 helpers (no change in logic/flow)
    Write-Section -Tag MAIN -Title "Windows Maintenance Toolkit"

    # Show current mode clearly
    if ($script:EffectiveDryRun) {
        Write-ToolkitLine -Tag MAIN -Level WARN -Message "MODE: DRY RUN (no changes will be made)"
    } else {
        Write-ToolkitLine -Tag MAIN -Level OK -Message "MODE: LIVE (changes may be applied)"
    }

    Write-Separator -Width 70

    Write-ToolkitLine -Tag MAIN -Level INFO -Message "1) Cleanup"
    Write-ToolkitLine -Tag MAIN -Level INFO -Message "2) Diagnostics"
    Write-ToolkitLine -Tag MAIN -Level INFO -Message "3) Security"
    Write-ToolkitLine -Tag MAIN -Level INFO -Message "4) Network"
    Write-ToolkitLine -Tag MAIN -Level INFO -Message "5) Files"
    Write-ToolkitLine -Tag MAIN -Level OK   -Message "6) Run everything" -Emphasis

    Write-Separator -Width 70
    Write-ToolkitLine -Tag MAIN -Level WARN -Message "0) Exit"

    Write-Host ""
}

# Automatic mode: run everything once and exit
if ($Auto) {
    Invoke-SystemCleanup     -Config $Config
    Invoke-HealthDiagnostics -Config $Config
    Invoke-Security          -Config $Config
    Invoke-Network           -Config $Config
    Invoke-FileManagement    -Config $Config
    exit
}

# Interactive mode: show menu until the user chooses "0"
do {
    Show-Menu

    # Styled prompt
    Write-ToolkitLine -Tag MAIN -Level INFO -Message "Choose an option:"
    $opt = Read-Host ">>"

    # Visual separation before running a task
    Write-Separator -Width 70

    # Execute the selected option
    switch ($opt) {
        "1" { Invoke-SystemCleanup -Config $Config }
        "2" { Invoke-HealthDiagnostics -Config $Config }
        "3" { Invoke-Security -Config $Config }
        "4" { Invoke-Network -Config $Config }
        "5" { Invoke-FileManagement -Config $Config }
        "6" {
            Invoke-SystemCleanup     -Config $Config
            Invoke-HealthDiagnostics -Config $Config
            Invoke-Security          -Config $Config
            Invoke-Network           -Config $Config
            Invoke-FileManagement    -Config $Config
        }
        "0" { }
        default {
            Write-ToolkitLine -Tag MAIN -Level WARN -Message "Invalid option. Please choose 0-6."
        }
    }

    if ($opt -ne "0") {
        Write-Separator -Width 70
        Write-ToolkitLine -Tag MAIN -Level INFO -Message "Press Enter to return to the menu..."
        # Read-Host cannot accept an empty prompt string in some hosts.
        [void](Read-Host)
    }

} while ($opt -ne "0")
