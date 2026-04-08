<#
.SYNOPSIS
    EDH UI - System tray icon, context menu, and WPF integration.
#>

function Initialize-EDHTray {
    <#
    .SYNOPSIS
        Creates the system tray (NotifyIcon) with context menu and starts the application loop.
    #>

    # --- Tray icon ---
    # Try to load a custom icon from Images folder; fall back to a default system icon
    $iconPath = Join-Path $Script:ImagesPath 'logo.ico'
    if (Test-Path $iconPath) {
        $icon = New-Object System.Drawing.Icon($iconPath)
    }
    else {
        # Use the default PowerShell/application icon as fallback
        $icon = [System.Drawing.SystemIcons]::Application
    }

    $Script:NotifyIcon = New-Object System.Windows.Forms.NotifyIcon
    $Script:NotifyIcon.Icon    = $icon
    $Script:NotifyIcon.Text    = 'Endpoint Diagnostics Hub'
    $Script:NotifyIcon.Visible = $true

    # --- Context menu ---
    $contextMenu = New-Object System.Windows.Forms.ContextMenuStrip
    $contextMenu.ImageScalingSize = New-Object System.Drawing.Size(20, 20)

    # Open Company Portal (clicking the label opens the app; arrow expands the submenu)
    $menuCompanyPortal = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuCompanyPortal.Text = 'Open Company Portal'
    $companyPortalIconPath = Join-Path $Script:ImagesPath 'companyportal.png'
    if (Test-Path $companyPortalIconPath) {
        $menuCompanyPortal.Image = [System.Drawing.Image]::FromFile($companyPortalIconPath)
    }
    $menuCompanyPortal.Add_Click({ Invoke-OpenCompanyPortal })

    # Load the restart icon once and reuse it across submenu items
    $imeIconPath  = Join-Path $Script:ImagesPath 'restart.png'
    $restartImage = if (Test-Path $imeIconPath) { [System.Drawing.Image]::FromFile($imeIconPath) } else { $null }

    # Submenu: Sync Company Portal Apps
    $menuSyncApps = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuSyncApps.Text  = 'Sync Company Portal Apps'
    $menuSyncApps.Image = $restartImage
    $menuSyncApps.Add_Click({ Invoke-SyncApplications })
    $menuCompanyPortal.DropDownItems.Add($menuSyncApps) | Out-Null

    # Submenu: Sync Compliance Policies
    $menuSyncCompliance = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuSyncCompliance.Text  = 'Sync Compliance Policies'
    $menuSyncCompliance.Image = $restartImage
    $menuSyncCompliance.Add_Click({ Invoke-SyncCompliance })
    $menuCompanyPortal.DropDownItems.Add($menuSyncCompliance) | Out-Null

    $contextMenu.Items.Add($menuCompanyPortal) | Out-Null

    # Policy Reports
    $logsIconPath = Join-Path $Script:ImagesPath 'logs.png'
    $menuPolicyReport = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuPolicyReport.Text = 'Policy Reports'
    if (Test-Path $logsIconPath) {
        $menuPolicyReport.Image = [System.Drawing.Image]::FromFile($logsIconPath)
    }

    # Submenu: 1. Generate for this device
    $menuReportDevice = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuReportDevice.Text = 'Generate for this device'
    $menuReportDevice.Add_Click({ Invoke-GeneratePolicyReport })
    $menuPolicyReport.DropDownItems.Add($menuReportDevice) | Out-Null

    # Submenu: 2. Generate from file
    $menuReportFile = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuReportFile.Text = 'Generate from file'
    $menuReportFile.Add_Click({ Invoke-GeneratePolicyReport -FromFile })
    $menuPolicyReport.DropDownItems.Add($menuReportFile) | Out-Null

    # Submenu: 3. Export report (XML)
    $menuReportExportXml = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuReportExportXml.Text = 'Export report (XML)'
    $menuReportExportXml.Add_Click({ Invoke-ExportMDMDiagnostics })
    $menuPolicyReport.DropDownItems.Add($menuReportExportXml) | Out-Null

    # Submenu: 4. Export report (ZIP)
    $menuReportExportZip = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuReportExportZip.Text = 'Export report (ZIP)'
    $menuReportExportZip.Add_Click({ Invoke-ExportMDMDiagnosticsZip })
    $menuPolicyReport.DropDownItems.Add($menuReportExportZip) | Out-Null

    $contextMenu.Items.Add($menuPolicyReport) | Out-Null

    # Endpoint Diagnostics Hub
    $menuUnifiedLog = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuUnifiedLog.Text = 'Endpoint Diagnostics Hub'
    $edhIconPath = Join-Path $Script:ImagesPath 'troubleshooting.png'
    if (Test-Path $edhIconPath) {
        $menuUnifiedLog.Image = [System.Drawing.Image]::FromFile($edhIconPath)
    }
    $menuUnifiedLog.Add_Click({ Show-EndpointDiagnosticCenter })
    $contextMenu.Items.Add($menuUnifiedLog) | Out-Null

    # Restart IME Service
    $menuRestartIME = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuRestartIME.Text  = 'Restart IME Service'
    $menuRestartIME.Image = $restartImage
    $menuRestartIME.Add_Click({ Invoke-RestartIMEService })
    $contextMenu.Items.Add($menuRestartIME) | Out-Null

    # Separator
    $contextMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null

    # Exit
    $menuExit = New-Object System.Windows.Forms.ToolStripMenuItem
    $menuExit.Text = 'Exit'
    $exitIconPath = Join-Path $Script:ImagesPath 'exit.png'
    if (Test-Path $exitIconPath) {
        $menuExit.Image = [System.Drawing.Image]::FromFile($exitIconPath)
    }
    $menuExit.Add_Click({ Invoke-ExitEDH })
    $contextMenu.Items.Add($menuExit) | Out-Null

    $Script:NotifyIcon.ContextMenuStrip = $contextMenu

    # Show the context menu on left-click as well (not just right-click)
    $Script:NotifyIcon.Add_MouseClick({
        param($sender, $e)
        if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
            # Use reflection to invoke the private ShowContextMenu method
            $mi = $sender.GetType().GetMethod('ShowContextMenu',
                [System.Reflection.BindingFlags]'Instance,NonPublic')
            $mi.Invoke($sender, $null)
        }
    })

    # --- Application loop ---
    # Use a hidden ApplicationContext so the app stays alive in the tray
    [System.Windows.Forms.Application]::Run(
        (New-Object System.Windows.Forms.ApplicationContext)
    )
}

function Invoke-ExitEDH {
    <#
    .SYNOPSIS
        Cleans up the tray icon and exits the application.
    #>
    $Script:NotifyIcon.Visible = $false
    $Script:NotifyIcon.Dispose()
    [System.Windows.Forms.Application]::Exit()
}
