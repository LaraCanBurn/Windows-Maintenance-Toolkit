# Windows Maintenance & Network Toolkit (PowerShell)

A modular PowerShell toolkit for Windows **maintenance**,
**diagnostics**, **security checks**, **network visibility**, and **file
management**.

Designed to be **portable and GitHub-friendly**: - No hardcoded paths
like `C:\Users\...` - Uses environment variables and Windows *Known
Folders* where possible - Defaults to **safe operations**
(non-destructive) with optional advanced modes

It also includes a `.bat` launcher to simplify running with
Administrator privileges.

------------------------------------------------------------------------

## Features

### System Maintenance

-   Clean user temp files (default)
-   Optional system temp cleaning (admin-only, disabled by default)
-   Disk free space summary + low space alert threshold
-   Foundations for future features such as drive optimization

### Health & Diagnostics

-   Basic system report:
    -   OS version
    -   Uptime
    -   CPU / RAM
    -   Disk usage
-   Optional integrity checks (Administrator recommended):
    -   `sfc /scannow`
    -   `DISM /Online /Cleanup-Image /RestoreHealth`

### Security

-   Firewall profile status
-   Startup items listing (common registry locations)
-   Local user listing (when available)
-   Optional Windows Defender Quick Scan (`Start-MpScan`) if supported

### Network

-   IP configuration summary
-   Connectivity tests (ping targets from config)
-   Optional local ping sweep (disabled by default)

### File Management

-   Finds the top *N* largest files under the user profile (safe
    default)
-   Optional Downloads folder organization by file type (disabled by
    default)

### Quality-of-life

-   Interactive menu mode
-   Automatic mode (`-Auto`) to run a full routine
-   Dry-run support (`-DryRun` or config flag)
-   JSON configuration (`config.json`)
-   Modular architecture (`modules/*.psm1`)

------------------------------------------------------------------------

## Project Structure

    Windows-Maintenance-Toolkit/
    ├─ README.md
    ├─ RunToolkit.bat
    ├─ main.ps1
    ├─ config.json
    ├─ modules/
    │  ├─ PathResolver.psm1
    │  ├─ SystemCleanup.psm1
    │  ├─ HealthDiagnostics.psm1
    │  ├─ Security.psm1
    │  ├─ Network.psm1
    │  └─ FileManagement.psm1
    └─ logs/
       └─ .gitkeep

------------------------------------------------------------------------

## Requirements

-   Windows 10/11 recommended\
-   PowerShell 5.1+ (Windows PowerShell) or PowerShell 7+\
-   Administrator privileges recommended for some tasks (SFC, DISM, some
    security/network operations)

------------------------------------------------------------------------

## Quick Start

### Option A: Use the BAT launcher (recommended)

1.  Clone or download the repository.
2.  Double-click `RunToolkit.bat`.
3.  Choose tasks from the interactive menu.

### Option B: Run PowerShell directly

From the repository folder:

``` powershell
.\main.ps1
```

Run everything in automatic mode:

``` powershell
.\main.ps1 -Auto
```

Run in dry-run mode (no changes will be made):

``` powershell
.\main.ps1 -DryRun
```

> Tip: If PowerShell execution policies block scripts, use the BAT
> launcher, or run PowerShell as Administrator and execute:\
> `Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser`

------------------------------------------------------------------------

## Configuration (`config.json`)

This toolkit avoids hardcoded paths. Instead, it uses: - Environment
variables (e.g., `%TEMP%`, `%LOCALAPPDATA%`, `%SystemRoot%`) - Known
Folders resolution (where implemented) - Safe defaults

Key configuration fields:

-   `safeMode`\
    When `true`, only safe operations run by default.
-   `dryRunByDefault`\
    When `true`, modules log what they *would* do without changing
    anything.
-   `cleanup.minAgeDays`\
    Skip deleting very recent files to reduce risk.
-   `network.localScan.enabled`\
    Disabled by default. Users must explicitly enable it.
-   `network.pingTargets`\
    List of endpoints for basic connectivity checks.
-   `files.organizeEnabled`\
    Disabled by default.

The idea is that **out of the box, the toolkit is safe**.\
Users can progressively enable more advanced or intrusive features.

------------------------------------------------------------------------

## Safety Philosophy

This repository is intended for **legitimate system administration and
maintenance**.

Defaults are conservative: - No registry modifications - No aggressive
browser/profile cleaning - Local network scanning is **opt-in** -
Destructive actions should respect Dry-Run and Safe Mode

When extending this project, prefer: - `-WhatIf` / Dry Run modes -
Confirmations for destructive tasks - Clear logging of what was changed

------------------------------------------------------------------------

## Roadmap / Ideas

-   Better Known Folder support for Downloads/Documents/Desktop on all
    Windows versions
-   Recycle Bin cleanup module
-   Browser cache cleanup (opt-in, safe subset)
-   Duplicate file detection (hash-based, opt-in)
-   Reporting to HTML/JSON summaries
-   Scheduled tasks (Task Scheduler integration)
-   Proper CIDR parsing (beyond `/24`)
-   Code signing guidance for corporate environments

------------------------------------------------------------------------

## Contributing

Pull requests are welcome.

Guidelines: - Keep modules independent and expose a single `Invoke-*`
entry point. - Avoid hardcoded paths. - Keep safe defaults. - Make risky
actions opt-in and document them clearly.

------------------------------------------------------------------------

## Disclaimer

Use this toolkit only on systems and networks you own or where you have
explicit authorization.

You are responsible for any changes this software performs.

