# modules/Network.psm1
Set-StrictMode -Version Latest

<#
SYNOPSIS
  Network module for Windows Maintenance Toolkit.

DESCRIPTION
  This module provides three main features:
    1) Network adapter & IP information (IPv4, Gateway, DNS)
    2) Connectivity checks (ping to configured targets)
    3) Optional local network scan (simple ping sweep for /24 networks)

  It is designed to be:
    - Safe by default (local scan disabled unless enabled in config.json)
    - Robust (errors are caught and shown as warnings; the toolkit keeps running)
    - Portable (works on most Windows installations; falls back when some cmdlets are unavailable)

NOTES
  The local scan is intentionally limited to /24 CIDR (e.g. 192.168.1.0/24) as a safe starter.
  You can later expand CIDR support with a proper CIDR parser.
#>

# -------------------------------------------------------------------
# Console Output Helpers
# -------------------------------------------------------------------
# These helpers make output consistent and readable across the toolkit.
# If Console.psm1 is loaded, we use its functions (colored/pastel output).
# If not, we fall back to Write-Host to avoid breaking execution.
# -------------------------------------------------------------------

function _WT {
    param(
        [Parameter(Mandatory)][string]$Tag,
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO','OK','WARN','ERR','DEBUG')][string]$Level = 'INFO',
        [switch]$Emphasis
    )

    if (Get-Command Write-ToolkitLine -ErrorAction SilentlyContinue) {
        Write-ToolkitLine -Tag $Tag -Message $Message -Level $Level -Emphasis:$Emphasis
    }
    else {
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
    }
    else {
        Write-Host ""
        Write-Host "=== [$Tag] $Title ==="
    }
}

function Invoke-Network {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $Config
    )

    # ---------------------------------------------------------------
    # Read and normalize configuration values (safe defaults)
    # ---------------------------------------------------------------

    $dryRun = $false
    if ($null -ne $Config.dryRunByDefault) {
        $dryRun = [bool]$Config.dryRunByDefault
    }

    _WS -Tag 'NET' -Title 'Network'
    _WT -Tag 'NET' -Level INFO -Message "Starting Network module. DryRun=$dryRun"

    # ---------------------------------------------------------------
    # 1) ADAPTER & IP INFORMATION
    # ---------------------------------------------------------------

    try {
        $virtualRegex = '(VMware|VirtualBox|Hyper-V|vEthernet|WSL|TAP|TUN|OpenVPN|WireGuard)'

        if ((Get-Command Get-NetAdapter -ErrorAction SilentlyContinue) -and
            (Get-Command Get-NetIPConfiguration -ErrorAction SilentlyContinue)) {

            $adapters = Get-NetAdapter -ErrorAction SilentlyContinue
            $ipcfg    = Get-NetIPConfiguration -ErrorAction SilentlyContinue

            $rows = foreach ($a in $adapters) {
                $match = $ipcfg | Where-Object { $_.InterfaceAlias -eq $a.Name } | Select-Object -First 1
                $isVirtual = ($a.InterfaceDescription -match $virtualRegex) -or ($a.Name -match $virtualRegex)

                [pscustomobject]@{
                    Interface = $a.Name
                    Virtual   = if ($isVirtual) { 'YES' } else { 'NO' }
                    IPv4      = if ($match -and $match.IPv4Address) { ($match.IPv4Address.IPAddress -join ',') } else { '' }
                    Gateway   = if ($match -and $match.IPv4DefaultGateway) { ($match.IPv4DefaultGateway.NextHop -join ',') } else { '' }
                    DNS       = if ($match -and $match.DnsServer) { ($match.DnsServer.ServerAddresses -join ',') } else { '' }
                }
            }

            _WT -Tag 'NET' -Level OK -Message "IP configuration (Virtual=YES/NO):" -Emphasis
            $rows | Sort-Object Virtual, Interface | Format-Table -AutoSize | Out-String | Write-Host
        }
        elseif (Get-Command Get-NetIPConfiguration -ErrorAction SilentlyContinue) {
            $simple = Get-NetIPConfiguration |
                Select-Object InterfaceAlias, IPv4Address, IPv4DefaultGateway, DnsServer

            _WT -Tag 'NET' -Level OK -Message "IP configuration:" -Emphasis
            $simple | Format-Table -AutoSize | Out-String | Write-Host
        }
        else {
            _WT -Tag 'NET' -Level WARN -Message "Get-NetIPConfiguration not available on this system."
        }
    }
    catch {
        _WT -Tag 'NET' -Level WARN -Message "Failed to read IP configuration: $($_.Exception.Message)"
    }

    # ---------------------------------------------------------------
    # 2) CONNECTIVITY CHECKS (PING)
    # ---------------------------------------------------------------

    try {
        $targets = @()
        if ($Config.network -and $Config.network.pingTargets) {
            $targets = @($Config.network.pingTargets)
        }

        if (-not $targets -or $targets.Count -eq 0) {
            _WT -Tag 'NET' -Level INFO -Message "No ping targets configured. Skipping connectivity test."
        }
        else {
            _WT -Tag 'NET' -Level OK -Message "Connectivity test (ping):" -Emphasis

            foreach ($t in $targets) {
                $ok = Test-Connection -ComputerName $t -Count 1 -Quiet -ErrorAction SilentlyContinue
                if ($ok) {
                    _WT -Tag 'NET' -Level OK -Message "  $t => OK"
                } else {
                    _WT -Tag 'NET' -Level ERR -Message "  $t => FAIL"
                }
            }
        }
    }
    catch {
        _WT -Tag 'NET' -Level WARN -Message "Ping tests failed: $($_.Exception.Message)"
    }

    # ---------------------------------------------------------------
    # 3) OPTIONAL LOCAL NETWORK SCAN (PING SWEEP)
    # ---------------------------------------------------------------

    $scanEnabled = $false
    $cidr = $null

    if ($Config.network -and $Config.network.localScan) {
        if ($null -ne $Config.network.localScan.enabled) {
            $scanEnabled = [bool]$Config.network.localScan.enabled
        }
        if ($Config.network.localScan.cidr) {
            $cidr = [string]$Config.network.localScan.cidr
        }
    }

    if (-not $scanEnabled) {
        _WT -Tag 'NET' -Level INFO -Message "Local scan disabled in config. Skipping."
        return
    }

    if ($dryRun) {
        _WT -Tag 'NET' -Level WARN -Message "DryRun: would perform a local ping sweep on $cidr"
        return
    }

    # Very simple CIDR handling limited to /24 for a safe starter implementation.
    # (You can expand later using a proper CIDR parser.)
    try {
        if (-not $cidr -or $cidr -notmatch '^\d{1,3}(\.\d{1,3}){3}\/24$') {
            _WT -Tag 'NET' -Level WARN -Message "Current implementation supports only /24 CIDR (e.g., 192.168.1.0/24). Skipping."
            return
        }

        $baseIp = $cidr.Split('/')[0]
        $octets = $baseIp.Split('.')
        $prefix = "$($octets[0]).$($octets[1]).$($octets[2])."

        _WT -Tag 'NET' -Level WARN -Message "Scanning $cidr (ping sweep)... This may take time."
        _WT -Tag 'NET' -Level INFO -Message "Live progress is shown periodically; alive hosts are summarized at the end."

        $alive = New-Object System.Collections.Generic.List[string]

        # Progress tuning
        $totalHosts = 254
        $progressEvery = 25   # show a progress update every N IPs
        $maxAliveToShow = 50  # limit output at the end to avoid flooding

        for ($i = 1; $i -le 254; $i++) {
            $ip = $prefix + $i
            if (Test-Connection -ComputerName $ip -Count 1 -Quiet -ErrorAction SilentlyContinue) {
                $alive.Add($ip) | Out-Null
            }

            if (($i % $progressEvery) -eq 0 -or $i -eq 254) {
                $pct = [math]::Round(($i / $totalHosts) * 100, 0)
                _WT -Tag 'NET' -Level INFO -Message ("Progress: {0}/{1} ({2}%) | Alive so far: {3}" -f $i, $totalHosts, $pct, $alive.Count)
            }
        }

        _WT -Tag 'NET' -Level OK -Message "Scan complete. Found $($alive.Count) host(s)." -Emphasis

        if ($alive.Count -gt 0) {
            $toShow = if ($alive.Count -le $maxAliveToShow) { $alive } else { $alive | Select-Object -First $maxAliveToShow }

            if ($alive.Count -gt $maxAliveToShow) {
                _WT -Tag 'NET' -Level WARN -Message "Showing first $maxAliveToShow alive host(s). ($($alive.Count - $maxAliveToShow) more not shown)"
            } else {
                _WT -Tag 'NET' -Level OK -Message "Alive hosts:" -Emphasis
            }

            $toShow |
                ForEach-Object { [pscustomobject]@{ AliveHost = $_ } } |
                Format-Table -AutoSize |
                Out-String | Write-Host
        }
    }
    catch {
        _WT -Tag 'NET' -Level WARN -Message "Local scan failed: $($_.Exception.Message)"
    }
}

Export-ModuleMember -Function Invoke-Network
