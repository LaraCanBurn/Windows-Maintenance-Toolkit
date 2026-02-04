# modules/FileManagement.psm1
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

function Invoke-FileManagement {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $Config
    )

    # Safer defaults for GitHub users (in case keys are missing)
    $dryRun = $false
    if ($null -ne $Config.dryRunByDefault) { $dryRun = [bool]$Config.dryRunByDefault }

    $topN = 20
    if ($Config.files -and $null -ne $Config.files.largeFilesTopN) { $topN = [int]$Config.files.largeFilesTopN }

    $organizeEnabled = $false
    if ($Config.files -and $null -ne $Config.files.organizeEnabled) { $organizeEnabled = [bool]$Config.files.organizeEnabled }

    _WS -Tag 'FILES' -Title 'File Management'
    _WT -Tag 'FILES' -Level INFO -Message "Starting File Management. DryRun=$dryRun"

    # Safer default scan: user profile BUT exclude AppData (huge + noisy + permission issues)
    try {
        # NOTE:
        # - Get-UserProfilePath does NOT exist in PathResolver in your current toolkit.
        # - The portable equivalent already available is Get-UserRoot (returns $env:USERPROFILE safely).
        # - Using Get-UserRoot fixes the runtime error and keeps the same behavior.
        $root = Get-UserRoot  # from PathResolver
        _WT -Tag 'FILES' -Level WARN -Message "Scanning for large files under: $root (excluding AppData). This can take time."

        $results = Get-ChildItem -Path $root -File -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notmatch "\\AppData\\" } |
            Sort-Object Length -Descending |
            Select-Object -First $topN `
                @{n="SizeGB"; e={[math]::Round($_.Length/1GB, 2)}}, `
                @{n="SizeMB"; e={[math]::Round($_.Length/1MB, 2)}}, `
                FullName

        _WT -Tag 'FILES' -Level OK -Message "Top $topN largest files:" -Emphasis
        $results | Format-Table -AutoSize | Out-String | Write-Host
    } catch {
        _WT -Tag 'FILES' -Level WARN -Message "Large file scan failed: $($_.Exception.Message)"
    }

    # Optional: organize downloads (disabled by default)
    if (-not $organizeEnabled) {
        _WT -Tag 'FILES' -Level INFO -Message "Organization disabled in config. Skipping."
        return
    }

    # Use PathResolver for Downloads (portable)
    $downloads = Get-DownloadsPath
    if (-not $downloads -or -not (Test-Path -LiteralPath $downloads)) {
        _WT -Tag 'FILES' -Level WARN -Message "Downloads folder not found/resolved. Skipping organization."
        return
    }

    $mapping = @{
        ".jpg"="Images"; ".jpeg"="Images"; ".png"="Images"; ".gif"="Images"; ".webp"="Images"
        ".mp4"="Videos"; ".mkv"="Videos"; ".mov"="Videos"
        ".pdf"="Documents"; ".docx"="Documents"; ".xlsx"="Documents"; ".pptx"="Documents"; ".txt"="Documents"
        ".zip"="Archives"; ".rar"="Archives"; ".7z"="Archives"
    }

    _WT -Tag 'FILES' -Level INFO -Message "Organizing Downloads by file type... ($downloads)"

    try {
        $files = Get-ChildItem -LiteralPath $downloads -File -ErrorAction SilentlyContinue
        foreach ($f in $files) {
            $ext = $f.Extension.ToLowerInvariant()
            $folder = if ($mapping.ContainsKey($ext)) { $mapping[$ext] } else { "Other" }
            $destDir = Join-Path $downloads $folder
            $dest = Join-Path $destDir $f.Name

            if ($dryRun) {
                _WT -Tag 'FILES' -Level WARN -Message "DryRun: would move '$($f.Name)' -> '$folder\'"
                continue
            }

            if (-not (Test-Path -LiteralPath $destDir)) {
                New-Item -ItemType Directory -Path $destDir -ErrorAction SilentlyContinue | Out-Null
            }

            Move-Item -LiteralPath $f.FullName -Destination $dest -Force -ErrorAction Stop
            _WT -Tag 'FILES' -Level OK -Message "Moved '$($f.Name)' -> '$folder\'"
        }

        _WT -Tag 'FILES' -Level OK -Message "Organization complete." -Emphasis
    } catch {
        _WT -Tag 'FILES' -Level WARN -Message "Organization failed: $($_.Exception.Message)"
    }
}

Export-ModuleMember -Function Invoke-FileManagement
