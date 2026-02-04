# modules/Console.psm1
Set-StrictMode -Version Latest

<#
.SYNOPSIS
  Console helpers for consistent, readable output across terminals.

.DESCRIPTION
  Goals:
    - Colors for levels: OK (green), WARN (yellow), ERR (red), INFO (cyan), DEBUG (gray)
    - Consistent tags: [CLEANUP], [DIAG], [SEC], [NET], [FILES], [MAIN]
    - Works reliably in VS Code PowerShell terminal and classic Windows PowerShell.
    - Avoids Unicode box drawing characters to prevent encoding issues on GitHub/Windows.

  IMPORTANT:
    - We do NOT define a parameter named "Verbose" in Set-ToolkitConsoleOptions because
      "Verbose" is a reserved common parameter in advanced functions (CmdletBinding()).

  UPDATE (Logging):
    - Optional logging to file with levels and retention/rotation.
    - Centralized in Write-ToolkitLine so modules don't need to change.
#>

# -----------------------------------------------------------------------------
# Module options / state
# -----------------------------------------------------------------------------

# When true, DEBUG lines will be printed to the console.
$script:ToolkitVerbose = $false

# Logging state
$script:LogEnabled    = $false
$script:LogLevel      = "info"     # info|warn|error|debug
$script:LogFile       = $null
$script:LogsDir       = $null

function Set-ToolkitConsoleOptions {
    [CmdletBinding()]
    param(
        # Use ToolkitVerbose (not Verbose) to avoid conflict with PowerShell common parameters.
        [bool]$ToolkitVerbose = $false,

        # Kept for compatibility with callers that pass -NoAnsi (we don't use ANSI here).
        [bool]$NoAnsi = $false
    )

    $script:ToolkitVerbose = $ToolkitVerbose
    # $NoAnsi is intentionally ignored in this implementation (no ANSI used).
}

# -----------------------------------------------------------------------------
# Logging helpers
# -----------------------------------------------------------------------------

function Initialize-ToolkitLogging {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$LogsDir,

        [ValidateSet("debug","info","warn","error")]
        [string]$Level = "info",

        # Delete logs older than this many days (0 disables age-based cleanup)
        [int]$RetentionDays = 14,

        # Keep at most this many log files (0 disables count-based cleanup)
        [int]$MaxFiles = 30,

        # Enable/disable logging globally
        [bool]$Enabled = $true
    )

    $script:LogsDir = $LogsDir
    $script:LogLevel = $Level.ToLowerInvariant()
    $script:LogEnabled = [bool]$Enabled

    if (-not $script:LogEnabled) {
        $script:LogFile = $null
        return
    }

    try {
        if (-not (Test-Path -LiteralPath $script:LogsDir)) {
            New-Item -ItemType Directory -Path $script:LogsDir -ErrorAction Stop | Out-Null
        }

        # Log file per day
        $date = (Get-Date).ToString("yyyy-MM-dd")
        $script:LogFile = Join-Path $script:LogsDir ("toolkit_{0}.log" -f $date)

        # Touch file (ensure it exists)
        if (-not (Test-Path -LiteralPath $script:LogFile)) {
            New-Item -ItemType File -Path $script:LogFile -ErrorAction Stop | Out-Null
        }

        # Rotation: remove old files by age
        if ($RetentionDays -gt 0) {
            $threshold = (Get-Date).AddDays(-1 * $RetentionDays)
            Get-ChildItem -LiteralPath $script:LogsDir -Filter "toolkit_*.log" -File -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -lt $threshold } |
                ForEach-Object {
                    try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop } catch { }
                }
        }

        # Rotation: keep last N files (by LastWriteTime)
        if ($MaxFiles -gt 0) {
            $files = Get-ChildItem -LiteralPath $script:LogsDir -Filter "toolkit_*.log" -File -ErrorAction SilentlyContinue |
                     Sort-Object LastWriteTime -Descending
            if ($files.Count -gt $MaxFiles) {
                $toDelete = $files | Select-Object -Skip $MaxFiles
                foreach ($f in $toDelete) {
                    try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop } catch { }
                }
            }
        }
    } catch {
        # If logging initialization fails, do not crash the toolkit.
        $script:LogEnabled = $false
        $script:LogFile = $null
    }
}

function Get-ToolkitLogLevelRank {
    param([string]$Level)
    switch ($Level.ToLowerInvariant()) {
        "debug" { 0 }
        "info"  { 1 }
        "warn"  { 2 }
        "error" { 3 }
        default { 1 }
    }
}

function Write-ToolkitLog {
    param(
        [string]$Tag,
        [string]$Level,
        [string]$Message
    )

    if (-not $script:LogEnabled -or -not $script:LogFile) { return }

    # Level filtering (only write if Level >= configured level)
    $msgRank  = Get-ToolkitLogLevelRank $Level
    $confRank = Get-ToolkitLogLevelRank $script:LogLevel
    if ($msgRank -lt $confRank) { return }

    try {
        $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        $line = "[{0}] [{1}] [{2}] {3}" -f $ts, $Level.ToUpperInvariant(), $Tag, $Message
        Add-Content -LiteralPath $script:LogFile -Value $line -Encoding UTF8
    } catch {
        # Logging should never crash execution
    }
}

# -----------------------------------------------------------------------------
# Core output functions
# -----------------------------------------------------------------------------

function Write-ToolkitLine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet("CLEANUP","DIAG","SEC","NET","FILES","MAIN")]
        [string]$Tag,

        [Parameter(Mandatory)]
        [string]$Message,

        [ValidateSet("INFO","OK","WARN","ERR","DEBUG")]
        [string]$Level = "INFO",

        # Emphasis is a styling hint. In classic console, we keep it the same color.
        [switch]$Emphasis
    )

    if ($Level -eq "DEBUG" -and -not $script:ToolkitVerbose) {
        return
    }

    # Log first (plain text)
    $logLevel = switch ($Level) {
        "OK"   { "info" }
        "INFO" { "info" }
        "WARN" { "warn" }
        "ERR"  { "error" }
        "DEBUG"{ "debug" }
        default{ "info" }
    }
    Write-ToolkitLog -Tag $Tag -Level $logLevel -Message $Message

    $prefix = "[$Tag] "

    # Reliable colors in VSCode/Windows PowerShell
    $fc = switch ($Level) {
        "OK"    { "Green" }
        "WARN"  { "Yellow" }
        "ERR"   { "Red" }
        "DEBUG" { "DarkGray" }
        default { "Cyan" } # INFO
    }

    Write-Host ($prefix + $Message) -ForegroundColor $fc
}

function Write-Section {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet("CLEANUP","DIAG","SEC","NET","FILES","MAIN")]
        [string]$Tag,

        [Parameter(Mandatory)]
        [string]$Title
    )

    Write-Host ""
    $line = ("=" * 70)
    Write-Host $line -ForegroundColor DarkGray
    Write-Host ("=== [$Tag] $Title ===") -ForegroundColor Cyan
    Write-Host $line -ForegroundColor DarkGray
}

function Write-Separator {
    [CmdletBinding()]
    param(
        [int]$Width = 60
    )
    $line = ("-" * $Width)
    Write-Host $line -ForegroundColor DarkGray
}

# -----------------------------------------------------------------------------
# Convenience helpers
# -----------------------------------------------------------------------------

function Write-KV {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet("CLEANUP","DIAG","SEC","NET","FILES","MAIN")]
        [string]$Tag,

        [Parameter(Mandatory)]
        [string]$Key,

        [Parameter(Mandatory)]
        [string]$Value,

        [ValidateSet("INFO","OK","WARN","ERR","DEBUG")]
        [string]$Level = "INFO"
    )

    Write-ToolkitLine -Tag $Tag -Level $Level -Message ("{0}: {1}" -f $Key, $Value)
}

function Write-Table {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet("CLEANUP","DIAG","SEC","NET","FILES","MAIN")]
        [string]$Tag,

        [Parameter(Mandatory)]
        [object[]]$Rows,

        [string[]]$Property = @(),

        [ValidateSet("INFO","OK","WARN","ERR","DEBUG")]
        [string]$Level = "INFO"
    )

    if (-not $Rows -or $Rows.Count -eq 0) {
        Write-ToolkitLine -Tag $Tag -Level $Level -Message "No data."
        return
    }

    $text =
        if ($Property -and $Property.Count -gt 0) {
            $Rows | Select-Object -Property $Property | Format-Table -AutoSize | Out-String
        } else {
            $Rows | Format-Table -AutoSize | Out-String
        }

    # Tables are printed as plain text for readability (you can also log them if desired later)
    Write-Host $text
}

function Write-Banner {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet("OK","WARN","ERR","INFO")]
        [string]$Level,

        [Parameter(Mandatory)]
        [string]$Message
    )

    Write-Host ""
    $line = ("=" * 70)

    $fc = switch ($Level) {
        "OK"    { "Green" }
        "WARN"  { "Yellow" }
        "ERR"   { "Red" }
        default { "Cyan" }
    }

    Write-Host $line -ForegroundColor DarkGray
    Write-Host $Message -ForegroundColor $fc
    Write-Host $line -ForegroundColor DarkGray

    # Also write banner to log
    $logLevel = switch ($Level) {
        "OK"   { "info" }
        "INFO" { "info" }
        "WARN" { "warn" }
        "ERR"  { "error" }
        default{ "info" }
    }
    Write-ToolkitLog -Tag "MAIN" -Level $logLevel -Message $Message
}

Export-ModuleMember -Function `
    Set-ToolkitConsoleOptions, `
    Initialize-ToolkitLogging, `
    Write-ToolkitLine, `
    Write-Section, `
    Write-Separator, `
    Write-KV, `
    Write-Table, `
    Write-Banner
