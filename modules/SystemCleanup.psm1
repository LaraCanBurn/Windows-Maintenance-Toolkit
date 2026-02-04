# modules/SystemCleanup.psm1
# Module responsible for system cleanup tasks.

Set-StrictMode -Version Latest

# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------

function Test-IsAdmin {
    <#
    .SYNOPSIS
        Returns $true if the current PowerShell session is elevated (Administrator).
    #>
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $p  = New-Object Security.Principal.WindowsPrincipal($id)
        return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Get-ToolkitConfigValue {
    <#
    .SYNOPSIS
        Safely reads a nested property from a config object without breaking StrictMode.

    .DESCRIPTION
        With Set-StrictMode -Version Latest, accessing a missing property throws.
        This helper walks an object using PSObject.Properties and returns $Default
        if any node is missing or null.

    .PARAMETER Object
        Root config object (ConvertFrom-Json output).

    .PARAMETER Path
        Array of property names to traverse (e.g. @('cleanup','minAgeDays')).

    .PARAMETER Default
        Value returned when the path does not exist.
    #>
    param(
        [Parameter(Mandatory)] $Object,
        [Parameter(Mandatory)] [string[]] $Path,
        $Default = $null
    )

    $current = $Object
    foreach ($key in $Path) {
        if ($null -eq $current) { return $Default }

        # StrictMode-safe: check if property exists
        $prop = $current.PSObject.Properties[$key]
        if ($null -eq $prop) { return $Default }

        $current = $prop.Value
    }

    if ($null -eq $current) { return $Default }
    return $current
}

function Format-Bytes {
    <#
    .SYNOPSIS
        Formats bytes as KB/MB/GB with 2 decimals.
    #>
    param([Parameter(Mandatory)][long]$Bytes)

    if ($Bytes -lt 1024) { return "$Bytes B" }
    $kb = 1024.0
    $mb = $kb * 1024
    $gb = $mb * 1024

    if ($Bytes -ge $gb) { return ("{0:N2} GB" -f ($Bytes / $gb)) }
    if ($Bytes -ge $mb) { return ("{0:N2} MB" -f ($Bytes / $mb)) }
    return ("{0:N2} KB" -f ($Bytes / $kb))
}

function Remove-OldItems {
    <#
    SYNOPSIS
        Scans a folder for files older than MinAgeDays and optionally deletes them.
        Also scans for empty folders and optionally removes them.

    OUTPUTS
        PSCustomObject with counters:
            CandidateFiles, CandidateBytes, FilesDeleted, BytesDeleted, EmptyDirsFound, DirsRemoved, Warnings, Errors
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][int]$MinAgeDays,
        [Parameter(Mandatory)][bool]$DryRun,
        [Parameter(Mandatory)][bool]$ShowExamples,
        [Parameter(Mandatory)][int]$MaxItemsToShow,
        [Parameter(Mandatory)][int]$MaxDirsToShow
    )

    $now = Get-Date
    $cutoff = $now.AddDays(-1 * $MinAgeDays)

    $warnings = 0
    $errors   = 0

    $candidateFiles = @()
    $candidateBytes = 0L
    $filesDeleted   = 0
    $bytesDeleted   = 0L

    $emptyDirsFound = 0
    $dirsRemoved    = 0

    try {
        if (-not (Test-Path -LiteralPath $Path)) {
            return [pscustomobject]@{
                CandidateFiles = 0
                CandidateBytes = 0L
                FilesDeleted   = 0
                BytesDeleted   = 0L
                EmptyDirsFound = 0
                DirsRemoved    = 0
                Warnings       = 1
                Errors         = 0
                Notes          = "PathNotFound:$Path"
            }
        }

        # Collect candidate files
        try {
            $candidateFiles = Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -lt $cutoff }
        } catch {
            $errors++
            $candidateFiles = @()
        }

        foreach ($f in $candidateFiles) {
            # Some items can throw on Length if inaccessible: protect
            try { $candidateBytes += [long]$f.Length } catch { $warnings++ }
        }

        # Optionally show examples (first N only)
        if ($ShowExamples) {
            $count = @($candidateFiles).Count
            if ($count -gt 0) {
                if ($count -gt $MaxItemsToShow) {
                    Write-Host "[CLEANUP] Too many items to list ($count). Showing first $MaxItemsToShow."
                }
                @($candidateFiles | Select-Object -First $MaxItemsToShow) | ForEach-Object {
                    if ($DryRun) {
                        Write-Host "[CLEANUP] DryRun: would delete file: $($_.FullName)"
                    } else {
                        Write-Host "[CLEANUP] Deleting file: $($_.FullName)"
                    }
                }
            }
        } else {
            Write-Host "[CLEANUP] Examples disabled (ShowExamples=false)."
        }

        # Delete candidate files
        foreach ($f in $candidateFiles) {
            if ($DryRun) { continue }
            try {
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                $filesDeleted++
                try { $bytesDeleted += [long]$f.Length } catch { }
            } catch {
                $warnings++
            }
        }

        # Find empty dirs (deep first)
        try {
            $dirs = Get-ChildItem -LiteralPath $Path -Directory -Recurse -Force -ErrorAction SilentlyContinue |
                Sort-Object FullName -Descending
        } catch {
            $dirs = @()
            $warnings++
        }

        $emptyDirs = @()
        foreach ($d in $dirs) {
            try {
                $hasAnything = Get-ChildItem -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue | Select-Object -First 1
                if (-not $hasAnything) { $emptyDirs += $d }
            } catch {
                $warnings++
            }
        }

        $emptyDirsFound = @($emptyDirs).Count

        if ($ShowExamples -and $emptyDirsFound -gt 0) {
            if ($emptyDirsFound -gt $MaxDirsToShow) {
                Write-Host "[CLEANUP] Too many empty dirs to list ($emptyDirsFound). Showing first $MaxDirsToShow."
            }
            @($emptyDirs | Select-Object -First $MaxDirsToShow) | ForEach-Object {
                if ($DryRun) {
                    Write-Host "[CLEANUP] DryRun: would remove empty dir: $($_.FullName)"
                } else {
                    Write-Host "[CLEANUP] Removing empty dir: $($_.FullName)"
                }
            }
        }

        foreach ($d in $emptyDirs) {
            if ($DryRun) { continue }
            try {
                Remove-Item -LiteralPath $d.FullName -Force -Recurse -ErrorAction Stop
                $dirsRemoved++
            } catch {
                $warnings++
            }
        }

        return [pscustomobject]@{
            CandidateFiles = @($candidateFiles).Count
            CandidateBytes = $candidateBytes
            FilesDeleted   = $filesDeleted
            BytesDeleted   = $bytesDeleted
            EmptyDirsFound = $emptyDirsFound
            DirsRemoved    = $dirsRemoved
            Warnings       = $warnings
            Errors         = $errors
            Notes          = ""
        }

    } catch {
        return [pscustomobject]@{
            CandidateFiles = 0
            CandidateBytes = 0L
            FilesDeleted   = 0
            BytesDeleted   = 0L
            EmptyDirsFound = 0
            DirsRemoved    = 0
            Warnings       = 0
            Errors         = 1
            Notes          = "UnhandledException"
        }
    }
}

# -----------------------------------------------------------------------------
# Main entry point
# -----------------------------------------------------------------------------

function Invoke-SystemCleanup {
    <#
    .SYNOPSIS
        Runs system cleanup tasks (safe by default) and returns a result object
        suitable for a final "Run everything" summary report.

    .PARAMETER Config
        The toolkit config object (ConvertFrom-Json output).

    .OUTPUTS
        PSCustomObject:
            Module, Status, Summary, Details
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $Config
    )

    # ---------------------------
    # Read config safely (StrictMode-safe)
    # ---------------------------

    $isAdmin = Test-IsAdmin

    $safeMode = [bool](Get-ToolkitConfigValue -Object $Config -Path @('safeMode') -Default $true)
    $dryRun   = [bool](Get-ToolkitConfigValue -Object $Config -Path @('dryRunByDefault') -Default $false)

    $minDays  = [int](Get-ToolkitConfigValue -Object $Config -Path @('cleanup','minAgeDays') -Default 3)

    # Optional UX controls (safe defaults)
    $showExamples = [bool](Get-ToolkitConfigValue -Object $Config -Path @('cleanup','showExamples') -Default $true)
    $maxItems     = [int](Get-ToolkitConfigValue -Object $Config -Path @('cleanup','maxItemsToShow') -Default 25)
    $maxDirs      = [int](Get-ToolkitConfigValue -Object $Config -Path @('cleanup','maxDirsToShow') -Default 25)

    # Cleanup toggles (safe defaults: conservative)
    $enableUserTemp   = [bool](Get-ToolkitConfigValue -Object $Config -Path @('cleanup','enableUserTemp') -Default $true)
    $enableSystemTemp = [bool](Get-ToolkitConfigValue -Object $Config -Path @('cleanup','enableSystemTemp') -Default $false)

    # Extra paths
    $extraPaths = Get-ToolkitConfigValue -Object $Config -Path @('cleanup','extraPaths') -Default @()
    if ($null -eq $extraPaths) { $extraPaths = @() }

    # Safety override: allow live cleanup in SafeMode?
    $allowLiveInSafeMode = [bool](Get-ToolkitConfigValue -Object $Config -Path @('cleanup','allowLiveInSafeMode') -Default $false)

    # If SafeMode is ON and DryRun is OFF, force DryRun unless override is enabled
    $notes = @()
    if ($safeMode -and -not $dryRun -and -not $allowLiveInSafeMode) {
        Write-Host "[CLEANUP] SafeMode=True and DryRun=False. For safety, forcing DryRun. (Set cleanup.allowLiveInSafeMode=true to override)"
        $dryRun = $true
        $notes += "SafeModeForcedDryRun"
    }

    # ---------------------------
    # Execute cleanup
    # ---------------------------

    Write-Host ""
    Write-Host "======================================================================"
    Write-Host "=== [CLEANUP] System Cleanup ==="
    Write-Host "======================================================================"
    Write-Host "[CLEANUP] Starting. SafeMode=$safeMode DryRun=$dryRun Admin=$isAdmin"

    $pathsProcessed = 0
    $totalCandidateFiles = 0
    $totalCandidateBytes = 0L
    $totalFilesDeleted   = 0
    $totalBytesDeleted   = 0L
    $totalEmptyDirs      = 0
    $totalDirsRemoved    = 0
    $warnings            = 0
    $errors              = 0

    # User temp
    if ($enableUserTemp) {
        $userTemp = [string]$env:TEMP
        if ([string]::IsNullOrWhiteSpace($userTemp)) {
            $warnings++
            $notes += "UserTempMissing"
        } else {
            Write-Host "[CLEANUP] User temp: $userTemp"
            $pathsProcessed++
            $r = Remove-OldItems -Path $userTemp -MinAgeDays $minDays -DryRun $dryRun -ShowExamples $showExamples -MaxItemsToShow $maxItems -MaxDirsToShow $maxDirs
            $totalCandidateFiles += $r.CandidateFiles
            $totalCandidateBytes += $r.CandidateBytes
            $totalFilesDeleted   += $r.FilesDeleted
            $totalBytesDeleted   += $r.BytesDeleted
            $totalEmptyDirs      += $r.EmptyDirsFound
            $totalDirsRemoved    += $r.DirsRemoved
            $warnings            += $r.Warnings
            $errors              += $r.Errors
            if ($r.Notes) { $notes += $r.Notes }
        }
    } else {
        $notes += "UserTempDisabled"
    }

    # System temp (may require admin depending on policies)
    if ($enableSystemTemp) {
        $sysTemp = Join-Path $env:WINDIR 'Temp'
        Write-Host "[CLEANUP] System temp: $sysTemp"
        $pathsProcessed++
        $r = Remove-OldItems -Path $sysTemp -MinAgeDays $minDays -DryRun $dryRun -ShowExamples $showExamples -MaxItemsToShow $maxItems -MaxDirsToShow $maxDirs
        $totalCandidateFiles += $r.CandidateFiles
        $totalCandidateBytes += $r.CandidateBytes
        $totalFilesDeleted   += $r.FilesDeleted
        $totalBytesDeleted   += $r.BytesDeleted
        $totalEmptyDirs      += $r.EmptyDirsFound
        $totalDirsRemoved    += $r.DirsRemoved
        $warnings            += $r.Warnings
        $errors              += $r.Errors
        if ($r.Notes) { $notes += $r.Notes }
    } else {
        $notes += "SystemTempDisabled"
    }

    # Extra paths from config
    foreach ($p in @($extraPaths)) {
        if ([string]::IsNullOrWhiteSpace([string]$p)) { continue }
        Write-Host "[CLEANUP] Extra path: $p"
        $pathsProcessed++
        $r = Remove-OldItems -Path ([string]$p) -MinAgeDays $minDays -DryRun $dryRun -ShowExamples $showExamples -MaxItemsToShow $maxItems -MaxDirsToShow $maxDirs
        $totalCandidateFiles += $r.CandidateFiles
        $totalCandidateBytes += $r.CandidateBytes
        $totalFilesDeleted   += $r.FilesDeleted
        $totalBytesDeleted   += $r.BytesDeleted
        $totalEmptyDirs      += $r.EmptyDirsFound
        $totalDirsRemoved    += $r.DirsRemoved
        $warnings            += $r.Warnings
        $errors              += $r.Errors
        if ($r.Notes) { $notes += $r.Notes }
    }

    # ---------------------------
    # Build result object
    # ---------------------------

    $candidateSize = Format-Bytes -Bytes $totalCandidateBytes
    $deletedSize   = Format-Bytes -Bytes $totalBytesDeleted

    if ($dryRun) {
        $summary = "DryRun: would remove $totalCandidateFiles files (~$candidateSize), empty dirs: $totalEmptyDirs"
    } else {
        $summary = "Removed $totalFilesDeleted files (~$deletedSize), removed dirs: $totalDirsRemoved (candidates were $totalCandidateFiles files)"
    }

    $status = "OK"
    if ($errors -gt 0) { $status = "FAIL" }
    elseif ($warnings -gt 0 -or @($notes).Count -gt 0) { $status = "WARN" }

    Write-Host "[CLEANUP] Candidates: $totalCandidateFiles files (~$candidateSize) older than $minDays days"
    Write-Host "[CLEANUP] Empty directories found: $totalEmptyDirs"
    Write-Host "[CLEANUP] Complete."

    return [pscustomobject]@{
        Module  = "Cleanup"
        Status  = $status
        Summary = $summary
        Details = [pscustomobject]@{
            DryRun              = $dryRun
            SafeMode            = $safeMode
            AllowLiveInSafeMode = $allowLiveInSafeMode
            IsAdmin             = $isAdmin
            PathsProcessed      = $pathsProcessed

            CandidateFiles      = $totalCandidateFiles
            CandidateBytes      = $totalCandidateBytes
            CandidateSize       = $candidateSize

            EmptyDirsFound      = $totalEmptyDirs

            FilesDeleted        = $totalFilesDeleted
            BytesDeleted        = $totalBytesDeleted
            DeletedSize         = $deletedSize

            DirsRemoved         = $totalDirsRemoved

            Warnings            = $warnings
            Errors              = $errors

            Notes               = (@($notes) | Where-Object { $_ } | Select-Object -Unique) -join ';'
        }
    }
}

# Expose the cleanup function to consumers of the module
Export-ModuleMember -Function Invoke-SystemCleanup
