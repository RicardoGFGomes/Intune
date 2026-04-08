# Endpoint Diagnostics Hub

## 📋 Description

A comprehensive WPF-based **troubleshooting and diagnostics toolkit** for Windows devices managed by Microsoft Intune. Endpoint Diagnostics Hub (EDH) brings together device information, event logs, Windows Update insights, service monitoring, and built-in diagnostic tools into a single, tabbed interface — designed to be run locally on managed endpoints.

---

## 🎯 Intent

Streamline endpoint troubleshooting by providing a unified interface that:

- **Displays device identity and enrollment details** including Entra join type, device ID, tenant info, and MDM enrollment URLs
- **Monitors critical Windows services** required for Intune management (IME, dmwappushservice, DiagTrack, etc.) with expected vs. actual startup type validation
- **Aggregates Intune and Entra event logs** in a searchable, filterable viewer with severity-based row styling and event deduplication
- **Browses and searches log files** from Intune Management Extension, Microsoft Defender, BitLocker, LAPS, AppLocker, and more
- **Provides Windows Update diagnostics** including update history, WUfB policies, feature update readiness, Delivery Optimization stats, and service health
- **Tracks IME activity** with a color-coded timeline of app installations, script executions, and compliance evaluations
- **Integrates built-in tools** like DSRegTool, Intune Connectivity tester, and SyncMLViewer with SHA-256 hash validation and auto-download
- **Offers quick-access launchers** for MMC snap-ins, registry keys, diagnostic scripts, and maintenance tasks
- **Supports system tray mode** for always-available background access with Company Portal sync, policy report generation, and IME service restart

---

## ⚙️ Prerequisites

- **PowerShell 7+** (`pwsh.exe`) — the launcher will display a friendly error if running on an older version
- **Run as Administrator** — the batch launchers request elevation automatically
- **Windows 11** with Intune enrollment (for full functionality)

---

## 📁 Project Structure

```
IntuneDiagnosticsHub/
├── Start-EndpointDiagnosticsHub.ps1   # Main bootstrapper script
├── Start.bat                          # Launch in window mode (elevated)
├── Start-withTray.bat                 # Launch in system tray mode (elevated)
├── config.json                        # Settings, tool hashes, services, event log sources
├── bin/                               # Downloaded diagnostic tools (DSRegTool, SyncMLViewer, etc.)
├── img/                               # UI icons and images
└── lib/                               # PowerShell modules
    ├── MainWindow.ps1                 # Main tabbed WPF window (all 6 tabs)
    ├── SystemInfo.ps1                 # Standalone system information viewer
    ├── EventLogConfig.ps1             # Event log source configuration loader
    ├── ToolManager.ps1                # Tool download, hash validation, and launch
    ├── TrayMenu.ps1                   # System tray NotifyIcon and context menu
    ├── UIHelpers.ps1                  # WPF dialogs, progress windows, secure download
    └── WindowsUpdate.ps1              # Windows Update data collection and UI
```

---

## 🖥️ Tabs

### Overview
Device summary with four information panels: Identity & Enrollment, Hardware & Storage, Operating System, and Network. Provides a quick snapshot of the device's state and management configuration.

<!-- Add screenshot of the Overview tab here -->
![Overview Tab](../docs/Pictures/EndpointDiagnosticsHub_Overview.png)

### Toolbox
Quick-access widgets organized into sections: Windows Services monitoring, MMC Snap-ins, Intune Registry keys, diagnostic Scripts, integrated Tools (DSRegTool, SyncMLViewer, Intune Connectivity), and Maintenance tasks. Includes an update notification banner.

<!-- Add screenshot of the Toolbox tab here -->
![Toolbox Tab](../docs/Pictures/EndpointDiagnosticsHub_Toolbox.png)

### Log Files
Dual-pane log file browser with a tree navigation on the left and a searchable log viewer on the right. Supports text search, level filtering (Error, Warning, Info, Verbose), and tail mode for real-time monitoring. Rows are color-coded by severity.

<!-- Add screenshot of the Log Files tab here -->
![Log Files Tab](../docs/Pictures/EndpointDiagnosticsHub_LogFiles.png)

### Event Viewer
Dual-pane event log viewer sourcing from Intune, Entra ID, Microsoft Defender, BitLocker, LAPS, AppLocker, and system logs. Features search, date range filtering, level filters, repeated event deduplication with count badges, and inline event detail expansion.

<!-- Add screenshot of the Event Viewer tab here -->
![Event Viewer Tab](../docs/Pictures/EndpointDiagnosticsHub_EventViewer.png)

### Windows Updates
Multi-page view covering: Update Logs (history with type/KB/version filters), Feature Update Readiness (Appraiser status and safeguard holds), WUfB Policies (MDM and Group Policy deferrals and pause state), and Delivery Optimization (transfer log, stats, policies, and settings).

<!-- Add screenshot of the Windows Updates tab here -->
![Windows Updates Tab](../docs/Pictures/EndpointDiagnosticsHub_WindowsUpdates.png)

### IME Timeline
Activity timeline for Intune Management Extension operations. Filter by type, status, and date range. Events are color-coded by outcome (green for success, red for failure, orange for pending, blue for informational) with counters for quick status overview.

<!-- Add screenshot of the IME Timeline tab here -->
![IME Timeline Tab](../docs/Pictures/EndpointDiagnosticsHub_IMETimeline.png)

### EPM Timeline
Activity timeline for Endpoint Privilege Management elevation events. Displays approved, denied, and pending elevation requests parsed from EPM logs. Filter by type (Elevation, Consent UI, Policy Sync, Service), status (Approved, Auto-Approved, Denied, Support Approval, Failed, Warning, Info), date range, and search text. Includes summary counters and inline detail expansion. Shows a friendly overlay when the EPM Agent is not installed on the device.

<!-- Add screenshot of the EPM Timeline tab here -->
![EPM Timeline Tab](../docs/Pictures/EndpointDiagnosticsHub_EPMTimeline.png)

---

## 🚀 Usage

Download the entire `IntuneDiagnosticsHub` folder to your device, then launch using one of the batch files:

**Window mode** (opens the main EDH window):

```bat
Start.bat
```

**System tray mode** (runs in the background with a tray icon):

```bat
Start-withTray.bat
```

Alternatively, run the PowerShell script directly:

```powershell
# Window mode
pwsh.exe -STA -ExecutionPolicy Bypass -File .\Start-EndpointDiagnosticsHub.ps1

# System tray mode
pwsh.exe -STA -ExecutionPolicy Bypass -File .\Start-EndpointDiagnosticsHub.ps1 -Tray
```

---

## 🔧 Configuration

The `config.json` file controls:

| Section | Description |
|---------|-------------|
| `settings.theme` | UI theme (`topnav`) |
| `settings.autoCheckUpdates` | Automatic update check on launch |
| `settings.cleanupOnClose` | Clean up temporary files on exit |
| `tools.builtIn` | Built-in tools with SHA-256 hashes, download URLs, and descriptions |
| `tools.custom` | User-defined custom tools |
| `monitoredServices` | Windows services to monitor with recommended startup types |
| `eventLogSources` | Hierarchical event log sources for the Event Viewer tab |

---

## 🙏 Kudos

Special thanks to **Petri Paavola** and his [Get-IntuneManagementExtensionDiagnostics](https://github.com/petripaavola/Get-IntuneManagementExtensionDiagnostics) project, which served as an inspiration for the IME log parsing and timeline visualization approach used in this tool. His work on analyzing Intune Management Extension logs and presenting events in a timeline format was a key reference when building both the IME and EPM Timeline tabs.

---

## ⚠️ Disclaimer

This tool is provided **as-is** without any warranty or support. The author assumes no responsibility for any issues, damages, or unintended consequences arising from the use of this tool. Use it at your own risk.

This project is offered to the public for educational and testing purposes. No official support, maintenance, or updates are guaranteed. By using this tool, you acknowledge and accept these terms.
