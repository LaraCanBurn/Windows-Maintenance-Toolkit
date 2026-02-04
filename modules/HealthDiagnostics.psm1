# modules/HealthDiagnostics.psm1
Set-StrictMode -Version Latest

# --- Console output helpers (works with or without Console.psm1) ---
function _WT {
    param(
        [Parameter(Mandatory)][string]$Tag,
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO','OK','WARN','ERR','DEBUG')][string]$Level = 'INFO',
        [switch]$Emphasis
    )
    if (Get-Command Write-ToolkitLine -ErrorAction SilentlyContinue) {
        Write-ToolkitLine -Tag $Tag -Message $Message -Level $Level -Emphasis:$Emphasis
    } else {
        Write-Host "[$Tag] $Message"
    }
}

function _WS {
    param(
        [Parameter(Mandatory)][string]$Tag,
        [Parameter(Mandatory)][string]$Title
    )
    if (Get-Command Write-Section -ErrorAction SilentlyContinue) {
        Write-Section -Tag $Tag -Title $Title
    } else {
        Write-Host ""
        Write-Host "=== [$Tag] $Title ==="
    }
}
# --- end helpers ---

function Test-IsAdmin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $p  = New-Object Security.Principal.WindowsPrincipal($id)
        return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Invoke-HealthDiagnostics {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $Config
    )

    # Safer defaults (for GitHub users editing config.json)
    $dryRun = $false
    if ($null -ne $Config.dryRunByDefault) { $dryRun = [bool]$Config.dryRunByDefault }

    $isAdmin = Test-IsAdmin

    _WS -Tag 'DIAG' -Title 'Health Diagnostics'
    _WT -Tag 'DIAG' -Level INFO -Message "Starting Health Diagnostics. Admin=$isAdmin DryRun=$dryRun"

    # ---------------------------------------------------------------
    # OS / SYSTEM INFO
    # ---------------------------------------------------------------
    try {
        $os = Get-CimInstance Win32_OperatingSystem
        $uptime = (Get-Date) - $os.LastBootUpTime

        _WT -Tag 'DIAG' -Level OK -Message ("OS: {0} ({1})" -f $os.Caption, $os.Version)
        _WT -Tag 'DIAG' -Level OK -Message ("Uptime: {0:N2} hours" -f $uptime.TotalHours)
    } catch {
        _WT -Tag 'DIAG' -Level WARN -Message "Failed to read OS info: $($_.Exception.Message)"
    }

    # ---------------------------------------------------------------
    # CPU / RAM
    # ---------------------------------------------------------------
    try {
        $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1 -ExpandProperty Name
        $ramBytes = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
        $ramGB = [math]::Round($ramBytes / 1GB, 2)

        _WT -Tag 'DIAG' -Level OK -Message "CPU: $cpu"
        _WT -Tag 'DIAG' -Level OK -Message "RAM: $ramGB GB"
    } catch {
        _WT -Tag 'DIAG' -Level WARN -Message "Failed to read CPU/RAM info: $($_.Exception.Message)"
    }

    # ---------------------------------------------------------------
    # DISKS
    # ---------------------------------------------------------------
    try {
        $disks = Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" |
            Select-Object DeviceID,
                @{n='FreeGB'; e={ [math]::Round($_.FreeSpace / 1GB, 2) }},
                @{n='SizeGB'; e={ [math]::Round($_.Size / 1GB, 2) }}

        _WT -Tag 'DIAG' -Level OK -Message "Disks:" -Emphasis
        $disks | Format-Table -AutoSize | Out-String | Write-Host
    } catch {
        _WT -Tag 'DIAG' -Level WARN -Message "Failed to read disk info: $($_.Exception.Message)"
    }

    # ---------------------------------------------------------------
    # INTEGRITY CHECKS (SFC / DISM)
    # ---------------------------------------------------------------
    # These typically require Administrator privileges.
    # In DryRun mode, we only announce what would be executed.
    # ---------------------------------------------------------------

    if (-not $isAdmin) {
        _WT -Tag 'DIAG' -Level WARN -Message "SFC/DISM typically require Administrator."
        _WT -Tag 'DIAG' -Level WARN -Message "Skipping integrity checks."
        return
    }

    if ($dryRun) {
        _WT -Tag 'DIAG' -Level WARN -Message "DryRun: would execute 'sfc /scannow'."
        _WT -Tag 'DIAG' -Level WARN -Message "DryRun: would execute DISM health checks."
        return
    }

    try {
        _WT -Tag 'DIAG' -Level INFO -Message "Running SFC (system file checker)..."
        Start-Process -FilePath "sfc.exe" -ArgumentList "/scannow" -Wait -NoNewWindow
        _WT -Tag 'DIAG' -Level OK -Message "SFC completed."
    } catch {
        _WT -Tag 'DIAG' -Level WARN -Message "SFC failed: $($_.Exception.Message)"
    }

    try {
        _WT -Tag 'DIAG' -Level INFO -Message "Running DISM health restore..."
        Start-Process -FilePath "dism.exe" -ArgumentList "/Online /Cleanup-Image /RestoreHealth" -Wait -NoNewWindow
        _WT -Tag 'DIAG' -Level OK -Message "DISM completed."
    } catch {
        _WT -Tag 'DIAG' -Level WARN -Message "DISM failed: $($_.Exception.Message)"
    }
}

Export-ModuleMember -Function Invoke-HealthDiagnostics
