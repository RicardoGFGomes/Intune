<#
.SYNOPSIS
    Endpoint Diagnostics Hub - Troubleshooting tool for Windows/Intune.

.DESCRIPTION
    Bootstrapper that loads all libraries and launches the Endpoint Diagnostics Hub.
    Run this script to start EDH.

    Use -Tray to run as a system tray application instead.

.PARAMETER Tray
    Run as a system tray application instead of opening the EDH window directly.

.NOTES
    Requires: PowerShell 7+ (pwsh.exe) with .NET (WPF/WinForms)
#>

param(
    [switch]$Tray
)

#Requires -Version 7.0

# --- PowerShell 7 check (friendly message for users who bypass #Requires) ---
if ($PSVersionTable.PSVersion.Major -lt 7) {
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show(
        "Endpoint Diagnostics Hub requires PowerShell 7 or later.`n`n" +
        "Current version: $($PSVersionTable.PSVersion)`n`n" +
        "Please install PowerShell 7 from:`nhttps://aka.ms/powershell-release?tag=stable",
        'EDH - PowerShell 7 Required',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error
    ) | Out-Null
    exit 1
}

# --- Paths ---
$Script:RootPath   = $PSScriptRoot
$Script:LibPath    = Join-Path $RootPath 'lib'
$Script:ImagesPath = Join-Path $RootPath 'img'
$Script:BinPath    = Join-Path $RootPath 'bin'
$Script:Version    = '1.0.0'

# --- Load assemblies ---
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName PresentationFramework

# --- WPF rendering: force software mode ──────────────────────────────────
# On VMs with Microsoft Basic Display Adapter (Hyper-V, etc.) the DWM
# hardware compositor can leave WindowStyle="None" windows blank until a
# mouse hover triggers a hit-test repaint.  Switching the entire process
# to software rendering before any window is created eliminates this.
try {
    [System.Windows.Media.RenderOptions]::ProcessRenderMode =
        [System.Windows.Interop.RenderMode]::SoftwareOnly
} catch {}

# --- Quick theme read for splash accent ---
try { $Script:_splashTheme = (Get-Content (Join-Path $RootPath 'config.json') -Raw | ConvertFrom-Json).settings.theme } catch {}
$splashAccent = if ($Script:_splashTheme -eq 'topnav') { '#2E78D2' } else { '#0067C0' }

# --- Show splash screen early (window mode only) ---
if (-not $Tray) {
    $splashXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        WindowStartupLocation="CenterScreen" ResizeMode="NoResize"
        Width="340" Height="250" Topmost="True" ShowInTaskbar="False">
    <Border CornerRadius="12" Background="White" Padding="30,24">
        <Border.Effect>
            <DropShadowEffect BlurRadius="32" ShadowDepth="2" Opacity="0.45" Color="#000"/>
        </Border.Effect>
        <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
            <Image Name="SplashLogo" Width="48" Height="48"
                   HorizontalAlignment="Center" Margin="0,0,0,12"
                   RenderOptions.BitmapScalingMode="HighQuality"/>
            <TextBlock Text="Endpoint Diagnostics Hub"
                       FontSize="16" FontWeight="SemiBold" Foreground="$splashAccent"
                       HorizontalAlignment="Center" Margin="0,0,0,16"/>
            <ProgressBar Name="SplashProgress" Width="200" Height="4"
                         Minimum="0" Maximum="100" Value="0"
                         Foreground="$splashAccent" Background="#E0E4EA" BorderThickness="0"/>
            <TextBlock Name="SplashStatus" Text="Initializing..." FontSize="11" Foreground="#888"
                       HorizontalAlignment="Center" Margin="0,12,0,0"/>
        </StackPanel>
    </Border>
</Window>
"@
    $Script:SplashWindow = [System.Windows.Markup.XamlReader]::Parse($splashXaml)
    $Script:SplashProgress = $Script:SplashWindow.FindName('SplashProgress')
    $Script:SplashStatus   = $Script:SplashWindow.FindName('SplashStatus')

    # Load the .ico as a BitmapFrame (WPF-native icon decoding)
    $logoPath = Join-Path $ImagesPath 'logo.ico'
    if (Test-Path -LiteralPath $logoPath) {
        try {
            $iconStream = [System.IO.File]::OpenRead($logoPath)
            $decoder    = [System.Windows.Media.Imaging.BitmapDecoder]::Create(
                $iconStream,
                [System.Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat,
                [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            )
            # Pick the largest frame for best quality
            $bestFrame = $decoder.Frames | Sort-Object PixelWidth -Descending | Select-Object -First 1
            $Script:SplashWindow.FindName('SplashLogo').Source = $bestFrame
            $iconStream.Dispose()
        } catch {}
    }
    $Script:SplashWindow.Show()
    [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke(
        [System.Windows.Threading.DispatcherPriority]::Render, [Action]{}
    )
}

# Helper: update splash progress bar and status text
function Update-SplashProgress {
    param([int]$Percent, [string]$Status)
    if ($Script:SplashWindow) {
        $Script:SplashProgress.Value = $Percent
        $Script:SplashStatus.Text    = $Status
        [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke(
            [System.Windows.Threading.DispatcherPriority]::Render, [Action]{}
        )
    }
}

# --- Dot-source libraries ---
Update-SplashProgress -Percent 10 -Status 'Loading libraries...'
try {
    . (Join-Path $LibPath 'ToolManager.ps1')    # 1. config.json hashes + bin helpers + tool launchers
    . (Join-Path $LibPath 'UIHelpers.ps1')      # 2. WPF dialogs, secure downloads, actions, script runner
    . (Join-Path $LibPath 'SystemInfo.ps1')     # 3. Show-SystemInfo
    . (Join-Path $LibPath 'EventLogConfig.ps1') # 4. Event log source catalogue loader (config.json)
    . (Join-Path $LibPath 'MainWindow.ps1')     # 5. Show-EndpointDiagnosticCenter (main EDH window)
    . (Join-Path $LibPath 'TrayMenu.ps1')       # 6. System tray icon + context menu
} catch {
    [System.Windows.Forms.MessageBox]::Show(
        "EDH failed to load a required library file.`n`n$($_.Exception.Message)`n`nPlease ensure none of the lib/ files are missing or corrupted.",
        'Endpoint Diagnostics Hub — Fatal Error', 'OK', 'Error')
    exit 1
}

# --- Load theme preference from config ---
Update-SplashProgress -Percent 30 -Status 'Loading configuration...'
try {
    $cfgTheme = (Get-Content (Join-Path $RootPath 'config.json') -Raw | ConvertFrom-Json).settings.theme
} catch { $cfgTheme = $null }
$Script:Theme = if ($cfgTheme -and $cfgTheme -ne '') { $cfgTheme } else { 'fluent' }

# --- Check prerequisites before anything else ---
Update-SplashProgress -Percent 40 -Status 'Checking prerequisites...'
Test-Prerequisites

# --- Pre-collect overview system info during splash (window mode only) ---
if (-not $Tray) {
    Update-SplashProgress -Percent 50 -Status 'Gathering system information...'

    $Script:OverviewPreCollected = [hashtable]::Synchronized(@{})
    $ovPreRs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $ovPreRs.Open()
    $ovPreRs.SessionStateProxy.SetVariable('collected', $Script:OverviewPreCollected)
    $Script:_splash_ov_rs = $ovPreRs

    $ovPrePs = [System.Management.Automation.PowerShell]::Create()
    $ovPrePs.Runspace = $ovPreRs
    $Script:_splash_ov_ps = $ovPrePs

    [void]$ovPrePs.AddScript({
        # Device
        $cs   = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
        $bios = Get-CimInstance -ClassName Win32_BIOS           -ErrorAction SilentlyContinue
        $collected['devHostname'] = $env:COMPUTERNAME
        $collected['devMfr']      = if ($cs)   { $cs.Manufacturer }   else { 'N/A' }
        $collected['devModel']    = if ($cs)   { $cs.Model }          else { 'N/A' }
        $collected['devSerial']   = if ($bios) { $bios.SerialNumber } else { 'N/A' }
        $collected['devBiosVer']  = if ($bios) { "$($bios.Manufacturer) — $($bios.SMBIOSBIOSVersion)" } else { 'N/A' }

        # OS + Hardware
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
        $collected['osEdition']  = if ($os) { $os.Caption }     else { 'N/A' }
        $collected['osBuild']    = if ($os) { $os.BuildNumber } else { 'N/A' }
        $collected['osVersion']  = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name DisplayVersion -ErrorAction SilentlyContinue).DisplayVersion
        if (-not $collected['osVersion']) { $collected['osVersion'] = 'N/A' }
        $ubr = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name UBR -ErrorAction SilentlyContinue).UBR
        $collected['osFullBuild'] = if ($os -and $ubr) { "$($os.BuildNumber).$ubr" } elseif ($os) { $os.BuildNumber } else { 'N/A' }
        $collected['osLatestKb'] = try {
            $wuSession  = New-Object -ComObject Microsoft.Update.Session -ErrorAction Stop
            $wuSearcher = $wuSession.CreateUpdateSearcher()
            $wuHistory  = $wuSearcher.QueryHistory(0, $wuSearcher.GetTotalHistoryCount())
            $latestCu   = $wuHistory | Where-Object { $_.ResultCode -eq 2 -and $_.Title -match '^\d{4}-\d{2}\s' } |
                              Sort-Object Date -Descending | Select-Object -First 1
            if ($latestCu) { ($latestCu.Title -replace '\s*\(\d+\.\d+\)\s*$').Trim() } else { 'N/A' }
        } catch { 'N/A' }
        $collected['osInstall']  = if ($os) { $os.InstallDate.ToString('yyyy-MM-dd') }          else { 'N/A' }
        $collected['osLastBoot'] = if ($os) { $os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm') } else { 'N/A' }
        $collected['osArch']     = if ($os) { $os.OSArchitecture } else { 'N/A' }
        $cpu = Get-CimInstance -ClassName Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        $collected['cpuName']  = if ($cpu) { $cpu.Name.Trim() } else { 'N/A' }
        $collected['cpuCores'] = if ($cpu) { "$($cpu.NumberOfCores) cores / $($cpu.NumberOfLogicalProcessors) threads" } else { 'N/A' }
        $ramBytes = [double]0
        if ($cs -and $cs.TotalPhysicalMemory -gt 0) { $ramBytes = [double]$cs.TotalPhysicalMemory }
        elseif ($os -and $os.TotalVisibleMemorySize -gt 0) { $ramBytes = [double]$os.TotalVisibleMemorySize * 1024 }
        else { $physMem = Get-CimInstance -ClassName Win32_PhysicalMemory -ErrorAction SilentlyContinue; if ($physMem) { $ramBytes = [double]($physMem | Measure-Object -Property Capacity -Sum).Sum } }
        $collected['ramGB'] = [Math]::Round($ramBytes / 1073741824, 1)
        $gpu = Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue |
                   Where-Object { $_.Name -notmatch 'Microsoft Basic|Remote Desktop' } |
                   ForEach-Object { $_.Name } | Select-Object -First 1
        $collected['gpu'] = if ($gpu) { $gpu } else { 'N/A' }

        # Storage (with BitLocker status)
        $blVolumes = @{}
        try {
            $blVols = Get-BitLockerVolume -ErrorAction SilentlyContinue
            if ($blVols) {
                foreach ($v in $blVols) {
                    $blVolumes[$v.MountPoint.TrimEnd('\\')] = ($v.ProtectionStatus -eq 'On')
                }
            }
        } catch {
            try {
                $bdeOutput = & manage-bde.exe -status 2>$null
                $currentDrive = $null
                foreach ($line in $bdeOutput) {
                    if ($line -match '^\s*Volume\s+(\w:)') { $currentDrive = $Matches[1] }
                    if ($currentDrive -and $line -match 'Protection Status:\s*(Protection On|Protection Off)') {
                        $blVolumes[$currentDrive] = ($Matches[1] -eq 'Protection On')
                    }
                }
            } catch {}
        }

        $collected['drives'] = @(Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue |
            ForEach-Object {
                $totalGB = [Math]::Round($_.Size / 1GB, 1)
                $freeGB  = [Math]::Round($_.FreeSpace / 1GB, 1)
                $usedPct = if ($_.Size -gt 0) { [Math]::Round((($_.Size - $_.FreeSpace) / $_.Size) * 100) } else { 0 }
                $label   = if ($_.VolumeName) { "$($_.DeviceID) — $($_.VolumeName)" } else { $_.DeviceID }
                $encrypted = if ($blVolumes.ContainsKey($_.DeviceID)) { $blVolumes[$_.DeviceID] } else { $false }
                [pscustomobject]@{ Label = $label; TotalGB = $totalGB; FreeGB = $freeGB; UsedPct = $usedPct; Encrypted = $encrypted }
            })

        # TPM
        $collected['tpmPresent'] = $false
        $collected['tpmVersion'] = 'N/A'
        try {
            $tpm = Get-CimInstance -Namespace 'ROOT/CIMV2/Security/MicrosoftTpm' -ClassName Win32_Tpm -ErrorAction SilentlyContinue
            if ($tpm) {
                $collected['tpmPresent'] = $tpm.IsEnabled_InitialValue
                $ver = $tpm.SpecVersion
                if ($ver) { $collected['tpmVersion'] = ($ver -split ',')[0].Trim() }
            }
        } catch {}

        # Secure Boot
        $collected['secureBoot'] = try { Confirm-SecureBootUEFI -ErrorAction SilentlyContinue } catch { $null }

        # Network (with DHCP interface options raw bytes)
        $dhcpBaseKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
        $collected['adapters'] = @(Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' -ErrorAction SilentlyContinue |
            ForEach-Object {
                $ips    = @($_.IPAddress | Where-Object { $_ -match '^\d{1,3}\.' })
                $masks  = @($_.IPSubnet  | Where-Object { $_ -match '^\d{1,3}\.' })
                $cidrList = @()
                for ($idx = 0; $idx -lt $ips.Count; $idx++) {
                    $ip   = $ips[$idx]
                    $mask = if ($idx -lt $masks.Count) { $masks[$idx] } else { $null }
                    if ($mask) {
                        $prefix = 0
                        foreach ($octet in ($mask -split '\.')) { $b = [int]$octet; while ($b -gt 0) { $prefix += $b -band 1; $b = $b -shr 1 } }
                        $cidrList += "$ip/$prefix"
                    } else { $cidrList += $ip }
                }
                $ipv4 = $cidrList -join ', '
                $guid = $_.SettingID
                $dhcpEnabled = $_.DHCPEnabled
                $dhcpRaw = $null
                $dhcpServer = $null
                $dhcpLease  = $null
                if ($dhcpEnabled -and $guid) {
                    $ifKey = Join-Path $dhcpBaseKey $guid
                    if (Test-Path $ifKey) {
                        $ifProps = Get-ItemProperty $ifKey -ErrorAction SilentlyContinue
                        $dhcpRaw    = $ifProps.DhcpInterfaceOptions
                        $dhcpServer = $ifProps.DhcpServer
                        if ($ifProps.LeaseTerminatesTime) {
                            $epoch = [datetime]'1970-01-01T00:00:00Z'
                            $dhcpLease = $epoch.AddSeconds($ifProps.LeaseTerminatesTime).ToLocalTime().ToString('yyyy-MM-dd HH:mm')
                        }
                    }
                }
                [pscustomobject]@{
                    Name       = $_.Description
                    IPv4       = if ($ipv4)                   { $ipv4 }                              else { 'N/A' }
                    MAC        = if ($_.MACAddress)           { $_.MACAddress }                      else { 'N/A' }
                    DHCP       = if ($dhcpEnabled)            { 'Enabled' }                          else { 'Disabled' }
                    Gateway    = if ($_.DefaultIPGateway)     { $_.DefaultIPGateway -join ', ' }     else { 'N/A' }
                    DNS        = if ($_.DNSServerSearchOrder) { $_.DNSServerSearchOrder -join ', ' } else { 'N/A' }
                    DhcpRaw    = $dhcpRaw
                    DhcpServer = $dhcpServer
                    DhcpLease  = $dhcpLease
                }
            })

        # MDM sync — read from OMADM ConnInfo registry (same source as Windows Settings)
        $fmtEvt = { param($e) if ($e) { $e.TimeCreated.ToString('yyyy-MM-dd HH:mm') } else { 'N/A' } }
        $enrollPath = 'HKLM:\SOFTWARE\Microsoft\Enrollments'
        $collected['enrollId'] = if (Test-Path $enrollPath) {
            $id = (Get-ChildItem $enrollPath -ErrorAction SilentlyContinue |
                Where-Object { (Get-ItemProperty $_.PSPath -Name 'EnrollmentType' -ErrorAction SilentlyContinue).EnrollmentType -eq 6 } |
                Select-Object -First 1).PSChildName
            if ($id) { $id } else { 'N/A' }
        } else { 'N/A' }
        try {
            $lastSyncTime = 'N/A'
            $lastSyncSuccess = 'N/A'
            if ($collected['enrollId'] -ne 'N/A') {
                $connInfo = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Provisioning\OMADM\Accounts\$($collected['enrollId'])\Protected\ConnInfo" -ErrorAction SilentlyContinue
                if ($connInfo.ServerLastAccessTime) {
                    $dt = [datetime]::ParseExact($connInfo.ServerLastAccessTime, 'yyyyMMdd\THHmmss\Z', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None)
                    $lastSyncTime = $dt.ToString('yyyy-MM-dd HH:mm')
                }
                if ($connInfo.ServerLastSuccessTime) {
                    $dt2 = [datetime]::ParseExact($connInfo.ServerLastSuccessTime, 'yyyyMMdd\THHmmss\Z', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None)
                    $lastSyncSuccess = $dt2.ToString('yyyy-MM-dd HH:mm')
                }
            }
            # Fallback to event log
            if ($lastSyncTime -eq 'N/A') {
                $syncEvents = Get-WinEvent -LogName 'Microsoft-Windows-DeviceManagement-Enterprise-Diagnostics-Provider/Sync' -MaxEvents 200 -ErrorAction SilentlyContinue
                $lastSyncTime = & $fmtEvt ($syncEvents | Where-Object { $_.Id -eq 209 } | Select-Object -First 1)
            }
            $collected['lastSync'] = $lastSyncTime
            $collected['lastSyncSuccess'] = $lastSyncSuccess
            $adminEvents = Get-WinEvent -LogName 'Microsoft-Windows-DeviceManagement-Enterprise-Diagnostics-Provider/Admin' -MaxEvents 500 -ErrorAction SilentlyContinue
            $collected['lastPolicySync'] = & $fmtEvt ($adminEvents | Where-Object { $_.Id -in 813, 814 } | Select-Object -First 1)
        } catch { $collected['lastSync'] = 'N/A'; $collected['lastSyncSuccess'] = 'N/A'; $collected['lastPolicySync'] = 'N/A' }
        $imeSvc = Get-Service -Name 'IntuneManagementExtension' -ErrorAction SilentlyContinue
        $collected['imeStatus']    = if ($imeSvc) { $imeSvc.Status.ToString() }    else { 'Not installed' }
        $collected['imeStart']     = if ($imeSvc) { $imeSvc.StartType.ToString() } else { 'N/A' }
        $collected['imeIsRunning'] = ($imeSvc -and $imeSvc.Status -eq 'Running')

        # Identity (dsregcmd)
        $dsregRaw   = & dsregcmd.exe /status 2>$null
        $dsregParse = @{}
        $dsregRaw | ForEach-Object {
            if ($_ -match '^\s+(\S[\w\s]+?)\s*:\s*(.+)$') { $dsregParse[$Matches[1].Trim()] = $Matches[2].Trim() }
        }
        $collected['idJoinType'] = switch ($true) {
            ($dsregParse['AzureAdJoined'] -eq 'YES' -and $dsregParse['DomainJoined'] -eq 'YES') { 'Hybrid Azure AD Joined' }
            ($dsregParse['AzureAdJoined'] -eq 'YES')   { 'Azure AD Joined' }
            ($dsregParse['WorkplaceJoined'] -eq 'YES') { 'Workplace Joined (Registered)' }
            default { 'Not Joined' }
        }
        $collected['idDeviceId']   = if ($dsregParse['DeviceId'])         { $dsregParse['DeviceId'] }         else { 'N/A' }
        $collected['idTenantId']   = if ($dsregParse['TenantId'])         { $dsregParse['TenantId'] }         else { 'N/A' }
        $collected['idTenantName'] = if ($dsregParse['TenantName'])       { $dsregParse['TenantName'] }       else { 'N/A' }
        $idUpnRaw = $dsregParse['Executing Account Name']
        $collected['idUpn']        = if ($idUpnRaw -match ',\s*(\S+@\S+)') { $Matches[1] } elseif ($idUpnRaw) { $idUpnRaw } else { 'N/A' }
        $collected['idMdmUrl']     = if ($dsregParse['MdmUrl'])           { $dsregParse['MdmUrl'] }           else { 'N/A' }
        $collected['idComplUrl']   = if ($dsregParse['MdmComplianceUrl']) { $dsregParse['MdmComplianceUrl'] } else { 'N/A' }
        $collected['idPrtStatus']  = if ($dsregParse['AzureAdPrt'])       { $dsregParse['AzureAdPrt'] }       else { 'N/A' }
    })

    $Script:_splash_ov_asyncResult = $ovPrePs.BeginInvoke()

    # Poll the background collection while updating splash progress
    while (-not $Script:_splash_ov_asyncResult.IsCompleted) {
        Update-SplashProgress -Percent 70 -Status 'Gathering system information...'
        # Pump WPF dispatcher to keep splash responsive
        [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke(
            [System.Windows.Threading.DispatcherPriority]::Background, [Action]{}
        )
        Start-Sleep -Milliseconds 100
    }

    # Finish up
    try { $ovPrePs.EndInvoke($Script:_splash_ov_asyncResult) } catch {}
    try { $ovPrePs.Dispose() } catch {}
    try { $ovPreRs.Dispose() } catch {}
    $Script:_splash_ov_ps          = $null
    $Script:_splash_ov_rs          = $null
    $Script:_splash_ov_asyncResult = $null

    Update-SplashProgress -Percent 85 -Status 'Launching Endpoint Diagnostics Hub...'

    # --- Check for tool updates during splash (if enabled) ---
    try {
        $cfgForUpdate = Get-Content (Join-Path $RootPath 'config.json') -Raw | ConvertFrom-Json
    } catch { $cfgForUpdate = $null }

    if ($cfgForUpdate -and $cfgForUpdate.settings.autoCheckUpdates -eq $true -and $cfgForUpdate.tools.custom -and $cfgForUpdate.tools.custom.Count -gt 0) {
        Update-SplashProgress -Percent 88 -Status 'Checking for tool updates...'

        $Script:AvailableUpdates = [System.Collections.ArrayList]::Synchronized([System.Collections.ArrayList]::new())
        $updateCheckRs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $updateCheckRs.Open()
        $updateCheckRs.SessionStateProxy.SetVariable('updates', $Script:AvailableUpdates)
        $updateCheckRs.SessionStateProxy.SetVariable('tools', $cfgForUpdate.tools.custom)

        $updateCheckPs = [System.Management.Automation.PowerShell]::Create()
        $updateCheckPs.Runspace = $updateCheckRs
        [void]$updateCheckPs.AddScript({
            [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
            $headers = @{ 'User-Agent' = 'EDH/1.0'; 'Accept' = 'application/vnd.github+json' }

            foreach ($ct in $tools) {
                try {
                    if ($ct.sourceType -eq 'GitHubRelease' -and $ct.repoUrl) {
                        # Check latest release tag vs installed version
                        $apiPath = $ct.repoUrl -replace '/$', '' -replace '^https://github\.com/', ''
                        $apiUrl  = "https://api.github.com/repos/$apiPath/releases/latest"
                        $release = Invoke-RestMethod -Uri $apiUrl -Headers $headers -ErrorAction Stop
                        $latestTag = $release.tag_name
                        if ($latestTag -and $ct.installedVersion -and $latestTag -ne $ct.installedVersion) {
                            [void]$updates.Add(@{
                                Name       = $ct.name
                                SourceType = 'GitHubRelease'
                                Current    = $ct.installedVersion
                                Latest     = $latestTag
                            })
                        }
                    }
                    elseif ($ct.sourceType -eq 'GitHubFile' -and $ct.fileUrl) {
                        # Check file's git blob SHA vs installed commit SHA
                        $fileUrl = $ct.fileUrl
                        $apiUrl  = $null
                        if ($fileUrl -match '^https://github\.com/([^/]+)/([^/]+)/blob/([^/]+)/(.+)$') {
                            $apiUrl = "https://api.github.com/repos/$($Matches[1])/$($Matches[2])/contents/$($Matches[4])?ref=$($Matches[3])"
                        }
                        elseif ($fileUrl -match '^https://raw\.githubusercontent\.com/([^/]+)/([^/]+)/(refs/heads/)?([^/]+)/(.+)$') {
                            $apiUrl = "https://api.github.com/repos/$($Matches[1])/$($Matches[2])/contents/$($Matches[5])?ref=$($Matches[4])"
                        }
                        if ($apiUrl -and $ct.installedCommitSha) {
                            $contentsResp = Invoke-RestMethod -Uri $apiUrl -Headers $headers -ErrorAction Stop
                            if ($contentsResp.sha -and $contentsResp.sha -ne $ct.installedCommitSha) {
                                [void]$updates.Add(@{
                                    Name       = $ct.name
                                    SourceType = 'GitHubFile'
                                    Current    = $ct.installedCommitSha.Substring(0, 7)
                                    Latest     = $contentsResp.sha.Substring(0, 7)
                                })
                            }
                        }
                    }
                    elseif ($ct.sourceType -eq 'PSGallery' -and $ct.scriptName) {
                        # Check PSGallery for newer version
                        $latest = Find-Script -Name $ct.scriptName -ErrorAction SilentlyContinue
                        if ($latest -and $ct.installedVersion) {
                            $latestVer = $latest.Version.ToString()
                            if ($latestVer -ne $ct.installedVersion) {
                                [void]$updates.Add(@{
                                    Name       = $ct.name
                                    SourceType = 'PSGallery'
                                    Current    = $ct.installedVersion
                                    Latest     = $latestVer
                                })
                            }
                        }
                    }
                } catch {}
            }
        })

        $updateAsyncResult = $updateCheckPs.BeginInvoke()

        # Poll with a timeout (max 10 seconds to avoid blocking startup)
        $updateTimeout = [datetime]::Now.AddSeconds(10)
        while (-not $updateAsyncResult.IsCompleted -and [datetime]::Now -lt $updateTimeout) {
            [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke(
                [System.Windows.Threading.DispatcherPriority]::Background, [Action]{}
            )
            Start-Sleep -Milliseconds 100
        }

        try { $updateCheckPs.EndInvoke($updateAsyncResult) } catch {}
        try { $updateCheckPs.Dispose() } catch {}
        try { $updateCheckRs.Dispose() } catch {}
    }

    Update-SplashProgress -Percent 95 -Status 'Launching Endpoint Diagnostics Hub...'
}

# --- Launch ---
if ($Tray) {
    Initialize-EDHTray
} else {
    Show-EndpointDiagnosticCenter
}