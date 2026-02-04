# modules/PathResolver.psm1
Set-StrictMode -Version Latest

<#
SYNOPSIS
  Centralized path resolution for the toolkit.

DESCRIPTION
  This module provides reliable, portable ways to resolve common user folders
  (Documents, Downloads, Desktop, Temp, etc.) without assuming fixed paths.

  It is designed to:
    - Work even if folders are redirected (OneDrive, domain policies, etc.)
    - Never block the toolkit from starting
    - Always return *something usable*, even on failure

  Every function:
    - Tries the "official" Windows API first
    - Falls back to environment variables or .NET
    - Never throws a fatal error
#>

# -------------------------------------------------------------------
# INTERNAL SAFE RESOLVER
# -------------------------------------------------------------------
# Tries multiple strategies and guarantees a string is returned.
# -------------------------------------------------------------------
function Resolve-SafePath {
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [ScriptBlock]$Primary,

        [Parameter(Mandatory)]
        [string]$Fallback
    )

    try {
        $p = & $Primary
        if ($p -and (Test-Path $p)) {
            return $p
        }
    }
    catch {
        # Swallow errors; we will return fallback
    }

    return $Fallback
}

# -------------------------------------------------------------------
# PUBLIC FUNCTIONS
# -------------------------------------------------------------------

function Get-DocumentsPath {
    return Resolve-SafePath `
        -Name "Documents" `
        -Primary { [Environment]::GetFolderPath("MyDocuments") } `
        -Fallback (Join-Path $env:USERPROFILE "Documents")
}

function Get-DownloadsPath {
    # Downloads has no direct .NET enum in older Windows, so we try registry first.
    return Resolve-SafePath `
        -Name "Downloads" `
        -Primary {
            try {
                $key = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders"
                (Get-ItemProperty -Path $key -ErrorAction Stop).'{374DE290-123F-4565-9164-39C4925E467B}'
            } catch { $null }
        } `
        -Fallback (Join-Path $env:USERPROFILE "Downloads")
}

function Get-DesktopPath {
    return Resolve-SafePath `
        -Name "Desktop" `
        -Primary { [Environment]::GetFolderPath("Desktop") } `
        -Fallback (Join-Path $env:USERPROFILE "Desktop")
}

function Get-TempPath {
    return Resolve-SafePath `
        -Name "Temp" `
        -Primary { [IO.Path]::GetTempPath() } `
        -Fallback (Join-Path $env:USERPROFILE "AppData\Local\Temp")
}

function Get-UserRoot {
    # Useful as a generic scanning root (e.g. FileManagement)
    return Resolve-SafePath `
        -Name "UserRoot" `
        -Primary { $env:USERPROFILE } `
        -Fallback "C:\Users"
}

# -------------------------------------------------------------------
# WRAPPERS FOR COMPATIBILITY WITH OTHER MODULES
# -------------------------------------------------------------------
# These exist so SystemCleanup (and future modules) can use more
# semantic names without breaking portability.
# -------------------------------------------------------------------

function Get-UserTempPath {
    # User-level temporary directory
    return Get-TempPath
}

function Get-SystemTempPath {
    # System-wide temporary directory (may require admin for full access)
    $p = Join-Path $env:WINDIR "Temp"
    if ($p -and (Test-Path $p)) {
        return $p
    }

    # Fallback to current process temp
    return $env:TEMP
}

Export-ModuleMember -Function `
    Get-DocumentsPath, `
    Get-DownloadsPath, `
    Get-DesktopPath, `
    Get-TempPath, `
    Get-UserRoot, `
    Get-UserTempPath, `
    Get-SystemTempPath
