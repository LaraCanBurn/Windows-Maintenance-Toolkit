# modules/Security.psm1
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

function Invoke-Security {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $Config
    )

    # Safer defaults for GitHub users (in case keys are missing)
    $dryRun = $false
    if ($null -ne $Config.dryRunByDefault) { $dryRun = [bool]$Config.dryRunByDefault }

    $isAdmin = Test-IsAdmin

    _WS -Tag 'SEC' -Title 'Security'
    _WT -Tag 'SEC' -Level INFO -Message "Starting Security checks. Admin=$isAdmin DryRun=$dryRun"

    # Firewall status (safe)
    try {
        if (Get-Command Get-NetFirewallProfile -ErrorAction SilentlyContinue) {
            $profiles = Get-NetFirewallProfile | Select-Object Name, Enabled, DefaultInboundAction, DefaultOutboundAction
            _WT -Tag 'SEC' -Level OK -Message "Firewall profiles:" -Emphasis
            $profiles | Format-Table -AutoSize | Out-String | Write-Host
        } else {
            _WT -Tag 'SEC' -Level WARN -Message "Get-NetFirewallProfile not available on this system."
        }
    } catch {
        _WT -Tag 'SEC' -Level WARN -Message "Failed to read firewall status: $($_.Exception.Message)"
    }

    # Startup items (safe)
    try {
        _WT -Tag 'SEC' -Level OK -Message "Startup items (registry/common locations):" -Emphasis

        $runPaths = @(
            "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run",
            "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run"
        )

        foreach ($rp in $runPaths) {
            if (Test-Path $rp) {
                _WT -Tag 'SEC' -Level INFO -Message "  [$rp]"

                $props = Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue |
                         Select-Object * -ExcludeProperty PSPath,PSParentPath,PSChildName,PSDrive,PSProvider

                # Only show real entries (non-empty values)
                $shownAny = $false
                foreach ($p in $props.PSObject.Properties) {
                    if ($p.Name -like 'PS*') { continue }

                    $val = $p.Value
                    if ($null -eq $val) { continue }
                    if (($val -is [string]) -and [string]::IsNullOrWhiteSpace($val)) { continue }

                    $shownAny = $true
                    Write-Host ("    {0} = {1}" -f $p.Name, $val)
                }

                if (-not $shownAny) {
                    _WT -Tag 'SEC' -Level INFO -Message "    (no entries)"
                }
            }
        }
    } catch {
        _WT -Tag 'SEC' -Level WARN -Message "Failed to list startup items: $($_.Exception.Message)"
    }

    # Local users (safe-ish; admin gives more)
    try {
        if (Get-Command Get-LocalUser -ErrorAction SilentlyContinue) {
            _WT -Tag 'SEC' -Level OK -Message "Local users:" -Emphasis
            Get-LocalUser | Select-Object Name, Enabled, LastLogon | Format-Table -AutoSize | Out-String | Write-Host
        } else {
            _WT -Tag 'SEC' -Level WARN -Message "Get-LocalUser not available (older Windows / missing module)."
        }
    } catch {
        _WT -Tag 'SEC' -Level WARN -Message "Failed to list local users: $($_.Exception.Message)"
    }

    # Defender scan (admin recommended)
    $wantDefenderScan = $true
    try {
        if (-not (Get-Command Start-MpScan -ErrorAction SilentlyContinue)) {
            _WT -Tag 'SEC' -Level WARN -Message "Defender cmdlets not available (Start-MpScan). Skipping Defender scan."
            $wantDefenderScan = $false
        }
    } catch {
        $wantDefenderScan = $false
    }

    if ($wantDefenderScan) {
        if (-not $isAdmin) {
            _WT -Tag 'SEC' -Level WARN -Message "Defender scan may require Administrator depending on policy/config. Attempting anyway."
        }

        if ($dryRun) {
            _WT -Tag 'SEC' -Level WARN -Message "DryRun: would run Windows Defender Quick Scan."
        } else {
            try {
                _WT -Tag 'SEC' -Level INFO -Message "Running Windows Defender Quick Scan..."
                Start-MpScan -ScanType QuickScan | Out-Null
                _WT -Tag 'SEC' -Level OK -Message "Defender scan started."
            } catch {
                _WT -Tag 'SEC' -Level WARN -Message "Defender scan failed: $($_.Exception.Message)"
            }
        }
    }

    _WT -Tag 'SEC' -Level OK -Message "Security module complete." -Emphasis
}

Export-ModuleMember -Function Invoke-Security
