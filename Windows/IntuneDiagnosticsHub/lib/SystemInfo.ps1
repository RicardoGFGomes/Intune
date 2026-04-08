<#
.SYNOPSIS
    Show-SystemInfo — System information viewer.
#>

function Show-SystemInfo {
    <#
    .SYNOPSIS
        Opens a WPF window with Device information always visible at the top,
        and a tab control below for OS, Hardware, Storage, Network and Identity
        — all populated from local WMI/CIM, registry and dsregcmd.
    #>

    # ── Collect data via the shared progress window ───────────────────────────
    $collected = [hashtable]::Synchronized(@{})

    Show-WpfProgress `
        -Title  'System Info' `
        -Stages @(
            @{ Label = 'Reading device information...';  Weight = 20 }
            @{ Label = 'Reading OS and hardware...';     Weight = 20 }
            @{ Label = 'Reading storage and network...'; Weight = 30 }
            @{ Label = 'Reading identity details...';    Weight = 30 }
        ) `
        -Variables @{ collected = $collected } `
        -SuccessMessage 'Done — opening System Info.' `
        -AutoCloseDelay 600 `
        -ScriptBlock {
            # Stage 0 — Device
            $sharedState.StageIndex = 0
            $cs   = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
            $bios = Get-CimInstance -ClassName Win32_BIOS           -ErrorAction SilentlyContinue
            $collected['devHostname'] = $env:COMPUTERNAME
            $collected['devMfr']      = if ($cs)   { $cs.Manufacturer }   else { 'N/A' }
            $collected['devModel']    = if ($cs)   { $cs.Model }          else { 'N/A' }
            $collected['devSerial']   = if ($bios) { $bios.SerialNumber } else { 'N/A' }
            $collected['devBiosVer']  = if ($bios) { "$($bios.Manufacturer) — $($bios.SMBIOSBIOSVersion)" } else { 'N/A' }

            # Stage 1 — OS + Hardware
            $sharedState.StageIndex = 1
            $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
            $collected['osEdition']  = if ($os) { $os.Caption }         else { 'N/A' }
            $collected['osBuild']    = if ($os) { $os.BuildNumber }     else { 'N/A' }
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
            if ($cs -and $cs.TotalPhysicalMemory -gt 0) {
                $ramBytes = [double]$cs.TotalPhysicalMemory
            } elseif ($os -and $os.TotalVisibleMemorySize -gt 0) {
                $ramBytes = [double]$os.TotalVisibleMemorySize * 1024
            } else {
                $physMem = Get-CimInstance -ClassName Win32_PhysicalMemory -ErrorAction SilentlyContinue
                if ($physMem) { $ramBytes = [double]($physMem | Measure-Object -Property Capacity -Sum).Sum }
            }
            $collected['ramGB'] = [Math]::Round($ramBytes / 1073741824, 1)
            $gpu = Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue |
                       Where-Object { $_.Name -notmatch 'Microsoft Basic|Remote Desktop' } |
                       ForEach-Object { $_.Name } | Select-Object -First 1
            $collected['gpu'] = if ($gpu) { $gpu } else { 'N/A' }

            # Stage 2 — Storage + Network + Compliance
            $sharedState.StageIndex = 2
            $collected['drives'] = @(Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue |
                ForEach-Object {
                    $totalGB = [Math]::Round($_.Size      / 1GB, 1)
                    $freeGB  = [Math]::Round($_.FreeSpace / 1GB, 1)
                    $usedPct = if ($_.Size -gt 0) { [Math]::Round((($_.Size - $_.FreeSpace) / $_.Size) * 100) } else { 0 }
                    $label   = if ($_.VolumeName) { "$($_.DeviceID) — $($_.VolumeName)" } else { $_.DeviceID }
                    [pscustomobject]@{ Label = $label; TotalGB = $totalGB; FreeGB = $freeGB; UsedPct = $usedPct }
                })
            $collected['adapters'] = @(Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' -ErrorAction SilentlyContinue |
                ForEach-Object {
                    $ipv4 = ($_.IPAddress | Where-Object { $_ -match '^\d{1,3}\.' }) -join ', '
                    [pscustomobject]@{
                        Name    = $_.Description
                        IPv4    = if ($ipv4)                   { $ipv4 }                              else { 'N/A' }
                        MAC     = if ($_.MACAddress)           { $_.MACAddress }                      else { 'N/A' }
                        DHCP    = if ($_.DHCPEnabled)          { 'Enabled' }                          else { 'Disabled' }
                        Gateway = if ($_.DefaultIPGateway)     { $_.DefaultIPGateway -join ', ' }     else { 'N/A' }
                        DNS     = if ($_.DNSServerSearchOrder) { $_.DNSServerSearchOrder -join ', ' } else { 'N/A' }
                    }
                })
            # Resolve MDM sync timestamps from the OMA-DM event logs
            # Sync log Event 209  = OMA-DM session ended successfully (matches Settings app)
            # Admin log Event 813/814 = policy applied
            $fmtEvt = { param($e) if ($e) { $e.TimeCreated.ToString('yyyy-MM-dd HH:mm') } else { 'N/A' } }
            try {
                $syncEvents  = Get-WinEvent -LogName 'Microsoft-Windows-DeviceManagement-Enterprise-Diagnostics-Provider/Sync'  -MaxEvents 200 -ErrorAction SilentlyContinue
                $adminEvents = Get-WinEvent -LogName 'Microsoft-Windows-DeviceManagement-Enterprise-Diagnostics-Provider/Admin' -MaxEvents 500 -ErrorAction SilentlyContinue
                $collected['lastSync']       = & $fmtEvt ($syncEvents  | Where-Object { $_.Id -eq 209       } | Select-Object -First 1)
                $collected['lastPolicySync'] = & $fmtEvt ($adminEvents | Where-Object { $_.Id -in 813, 814  } | Select-Object -First 1)
            } catch {
                $collected['lastSync']       = 'N/A'
                $collected['lastPolicySync'] = 'N/A'
            }
            $imeSvc = Get-Service -Name 'IntuneManagementExtension' -ErrorAction SilentlyContinue
            $collected['imeStatus']    = if ($imeSvc) { $imeSvc.Status.ToString() }    else { 'Not installed' }
            $collected['imeStart']     = if ($imeSvc) { $imeSvc.StartType.ToString() } else { 'N/A' }
            $collected['imeIsRunning'] = ($imeSvc -and $imeSvc.Status -eq 'Running')
            $enrollPath = 'HKLM:\SOFTWARE\Microsoft\Enrollments'
            $collected['enrollId'] = if (Test-Path $enrollPath) {
                $id = (Get-ChildItem $enrollPath -ErrorAction SilentlyContinue |
                    Where-Object { (Get-ItemProperty $_.PSPath -Name 'EnrollmentType' -ErrorAction SilentlyContinue).EnrollmentType -eq 6 } |
                    Select-Object -First 1).PSChildName
                if ($id) { $id } else { 'N/A' }
            } else { 'N/A' }

            # Stage 3 — Identity
            $sharedState.StageIndex = 3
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

            return @{ Success = $true; Error = '' }
        }

    # Unpack collected data
    $devHostname    = $collected['devHostname']
    $devMfr         = $collected['devMfr']
    $devModel       = $collected['devModel']
    $devSerial      = $collected['devSerial']
    $devBiosVer     = $collected['devBiosVer']
    $osEdition      = $collected['osEdition']
    $osBuild        = $collected['osBuild']
    $osVersion      = $collected['osVersion']
    $osFullBuild    = $collected['osFullBuild']
    $osLatestKb     = $collected['osLatestKb']
    $osInstall      = $collected['osInstall']
    $osLastBoot     = $collected['osLastBoot']
    $osArch         = $collected['osArch']
    $cpuName        = $collected['cpuName']
    $cpuCores       = $collected['cpuCores']
    $rawRam         = $collected['ramGB']
    $ramGB          = if ($rawRam -is [double] -and $rawRam -gt 0) { $rawRam } `
                      elseif ($rawRam -is [float] -and $rawRam -gt 0) { [double]$rawRam } `
                      else { 'N/A' }
    $gpu            = $collected['gpu']
    $drives         = $collected['drives']
    $adapters       = $collected['adapters']
    $lastSync       = $collected['lastSync']
    $lastPolicySync = $collected['lastPolicySync']
    $imeStatus      = $collected['imeStatus']
    $imeStart       = $collected['imeStart']
    $imeIsRunning   = $collected['imeIsRunning']
    $enrollId       = $collected['enrollId']
    $idJoinType     = $collected['idJoinType']
    $idDeviceId     = $collected['idDeviceId']
    $idTenantId     = $collected['idTenantId']
    $idTenantName   = $collected['idTenantName']
    $idUpn          = $collected['idUpn']
    $idMdmUrl       = $collected['idMdmUrl']
    $idComplUrl     = $collected['idComplUrl']
    $idPrtStatus    = $collected['idPrtStatus']

    # ── Build WPF ─────────────────────────────────────────────────────────────

    $xamlStr = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="EDH - System Info"
        Width="1100" Height="700"
        MinWidth="780" MinHeight="480"
        WindowStartupLocation="CenterScreen"
        WindowStyle="None"
        Background="#F3F3F3">
    <Window.Resources>
        <Style x:Key="NavItem" TargetType="ListBoxItem">
            <Setter Property="Foreground"  Value="#D6E8FF"/>
            <Setter Property="Background"  Value="Transparent"/>
            <Setter Property="Padding"     Value="14,9"/>
            <Setter Property="FontSize"    Value="12"/>
            <Setter Property="Cursor"      Value="Hand"/>
            <Setter Property="BorderThickness" Value="0,0,0,1"/>
            <Setter Property="BorderBrush" Value="#2A5EA8"/>
            <Setter Property="HorizontalContentAlignment" Value="Left"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ListBoxItem">
                        <Border Name="Bd"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                Padding="{TemplateBinding Padding}">
                            <TextBlock Text="{TemplateBinding Content}"
                                       Foreground="{TemplateBinding Foreground}"
                                       FontSize="{TemplateBinding FontSize}"
                                       TextWrapping="Wrap"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#1A5CA0"/>
                            </Trigger>
                            <Trigger Property="IsSelected" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#0F4A8A"/>
                                <Setter Property="Foreground" Value="White"/>
                                <Setter Property="FontWeight" Value="SemiBold"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Title bar -->
        <Border Grid.Row="0" Background="#0067C0" Padding="12,8" Name="TitleBar">
            <DockPanel>
                <TextBlock Text="EDH  —  System Info"
                           Foreground="White" FontSize="14" FontWeight="SemiBold"
                           VerticalAlignment="Center"/>
                <Button Name="CopyAllButton" Content="Copy All"
                        DockPanel.Dock="Right" Padding="8,2"
                        Foreground="White" Background="Transparent"
                        BorderBrush="#80FFFFFF" BorderThickness="1"
                        FontSize="11" VerticalAlignment="Center" HorizontalAlignment="Right"/>
            </DockPanel>
        </Border>

        <!-- Body: left nav + right content -->
        <Grid Grid.Row="1">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="190"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <!-- ── Left nav panel (full height) ── -->
            <Grid Grid.Column="0" Background="#0E3D7A">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>
                <Border Grid.Row="0" Background="#0A2E5E" Padding="12,10">
                    <TextBlock Text="SECTIONS" Foreground="#A8C8F0"
                               FontSize="10" FontWeight="Bold"/>
                </Border>
                <ListBox Name="SysNav" Grid.Row="1"
                         Background="Transparent" BorderThickness="0"
                         ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                         ItemContainerStyle="{StaticResource NavItem}">
                    <ListBoxItem Content="Identity"/>
                    <ListBoxItem Content="OS"/>
                    <ListBoxItem Content="Hardware"/>
                    <ListBoxItem Content="Network"/>
                </ListBox>
            </Grid>

            <!-- ── Right content column ── -->
            <Grid Grid.Column="1">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>

                <!-- Device summary strip (always visible) -->
                <Border Grid.Row="0" Background="White" BorderBrush="#D0D0D0"
                        BorderThickness="1" CornerRadius="4" Margin="10,10,10,0" Padding="12,10">
                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>
                        <StackPanel Grid.Column="0" Margin="0,0,8,0">
                            <TextBlock Text="Hostname"      FontSize="11" Foreground="#666"/>
                            <TextBlock Name="SumHostname"   FontSize="13" FontWeight="SemiBold" TextWrapping="Wrap"/>
                        </StackPanel>
                        <StackPanel Grid.Column="1" Margin="0,0,8,0">
                            <TextBlock Text="Model"         FontSize="11" Foreground="#666"/>
                            <TextBlock Name="SumModel"      FontSize="13" FontWeight="SemiBold" TextWrapping="Wrap"/>
                        </StackPanel>
                        <StackPanel Grid.Column="2" Margin="0,0,8,0">
                            <TextBlock Text="OS Build"      FontSize="11" Foreground="#666"/>
                            <TextBlock Name="SumBuild"      FontSize="13" FontWeight="SemiBold" TextWrapping="Wrap"/>
                        </StackPanel>
                        <StackPanel Grid.Column="3" Margin="0,0,8,0">
                            <TextBlock Text="RAM"           FontSize="11" Foreground="#666"/>
                            <TextBlock Name="SumRAM"        FontSize="13" FontWeight="SemiBold" TextWrapping="Wrap"/>
                        </StackPanel>
                        <StackPanel Grid.Column="4">
                            <TextBlock Text="IME Service"   FontSize="11" Foreground="#666"/>
                            <TextBlock Name="SumIME"        FontSize="13" FontWeight="SemiBold" TextWrapping="Wrap"/>
                        </StackPanel>
                    </Grid>
                </Border>

                <!-- Pages (stacked, visibility-swapped by code) -->
                <Grid Grid.Row="1" Margin="0,8,0,0">

                    <!-- PAGE 0: Identity -->
                    <ScrollViewer Name="PageIdentity" Visibility="Visible"
                                  VerticalScrollBarVisibility="Auto"
                                  HorizontalScrollBarVisibility="Disabled">
                        <StackPanel Name="PanelIdentity" Margin="14,6,14,10"/>
                    </ScrollViewer>

                    <!-- PAGE 1: OS -->
                    <ScrollViewer Name="PageOS" Visibility="Collapsed"
                                  VerticalScrollBarVisibility="Auto"
                                  HorizontalScrollBarVisibility="Disabled">
                        <StackPanel Name="PanelOS" Margin="14,6,14,10"/>
                    </ScrollViewer>

                    <!-- PAGE 2: Hardware -->
                    <ScrollViewer Name="PageHW" Visibility="Collapsed"
                                  VerticalScrollBarVisibility="Auto"
                                  HorizontalScrollBarVisibility="Disabled">
                        <StackPanel Name="PanelHW" Margin="14,6,14,10"/>
                    </ScrollViewer>

                    <!-- PAGE 3: Network -->
                    <ScrollViewer Name="PageNetwork" Visibility="Collapsed"
                                  VerticalScrollBarVisibility="Auto"
                                  HorizontalScrollBarVisibility="Disabled">
                        <StackPanel Name="PanelNetwork" Margin="14,6,14,10"/>
                    </ScrollViewer>

                </Grid>
            </Grid>
        </Grid>

        <!-- Footer -->
        <Border Grid.Row="2" Background="#E8E8E8" BorderBrush="#D0D0D0"
                BorderThickness="0,1,0,0" Padding="12,8">
            <Button Name="CloseButton" Content="Close" Width="80"
                    HorizontalAlignment="Right" IsDefault="True" IsCancel="True"/>
        </Border>
    </Grid>
</Window>
'@

    # ── Theme-aware palette ───────────────────────────────────────────────────
    $themeTitle   = if ($Script:Theme -eq 'topnav') { '#1B2A4A' } else { '#0067C0' }
    $themeSidebar = if ($Script:Theme -eq 'topnav') { '#1B2A4A' } else { '#0E3D7A' }
    $themeSection = if ($Script:Theme -eq 'topnav') { '#131E33' } else { '#0A2E5E' }
    $themeAccent  = if ($Script:Theme -eq 'topnav') { '#2E78D2' } else { '#0067C0' }
    $navBorder    = if ($Script:Theme -eq 'topnav') { '#2B3F5E' } else { '#2A5EA8' }
    $navHover     = if ($Script:Theme -eq 'topnav') { '#253A5E' } else { '#1A5CA0' }
    $navSelected  = if ($Script:Theme -eq 'topnav') { '#1E3050' } else { '#0F4A8A' }
    $xamlStr = $xamlStr.Replace('#0067C0', $themeTitle)
    $xamlStr = $xamlStr.Replace('#0E3D7A', $themeSidebar)
    $xamlStr = $xamlStr.Replace('#0A2E5E', $themeSection)
    $xamlStr = $xamlStr.Replace('#2A5EA8', $navBorder)
    $xamlStr = $xamlStr.Replace('#1A5CA0', $navHover)
    $xamlStr = $xamlStr.Replace('#0F4A8A', $navSelected)
    [xml]$xaml = $xamlStr

    $reader = [System.Xml.XmlNodeReader]::new($xaml)
    $window = [Windows.Markup.XamlReader]::Load($reader)
    Register-WpfRenderFix $window

    $window.FindName('TitleBar').Add_MouseLeftButtonDown({ $window.DragMove() })
    $window.FindName('CloseButton').Add_Click({ $window.Close() })

    # ── Left nav page switching ───────────────────────────────────────────────
    $sysNav     = $window.FindName('SysNav')
    $pageIdent  = $window.FindName('PageIdentity')
    $pageOS     = $window.FindName('PageOS')
    $pageHW     = $window.FindName('PageHW')
    $pageNet    = $window.FindName('PageNetwork')
    $allPages   = @($pageIdent, $pageOS, $pageHW, $pageNet)

    $sysNav.Add_SelectionChanged({
        $idx = $sysNav.SelectedIndex
        foreach ($p in $allPages) { $p.Visibility = 'Collapsed' }
        $allPages[$idx].Visibility = 'Visible'
    })

    # ── Populate summary strip ────────────────────────────────────────────────
    $bc = [System.Windows.Media.BrushConverter]::new()
    $window.FindName('SumHostname').Text = $devHostname
    $window.FindName('SumModel').Text    = "$devMfr $devModel".Trim()
    $window.FindName('SumBuild').Text    = if ($osVersion -and $osVersion -ne 'N/A') { "$osVersion ($osFullBuild)" } else { $osFullBuild }
    $window.FindName('SumRAM').Text      = if ($ramGB -eq 'N/A') { 'N/A' } else { "$ramGB GB" }
    $sumIME = $window.FindName('SumIME')
    $sumIME.Text       = $imeStatus
    $sumIME.Foreground = if ($imeIsRunning) { $bc.ConvertFromString('#107C10') } else { $bc.ConvertFromString('#C42B1C') }

    # ── Shared WPF builder helpers ────────────────────────────────────────────

    $addSubSection = {
        param($panel, [string]$title)
        $tb            = [System.Windows.Controls.TextBlock]::new()
        $tb.Text       = $title
        $tb.FontWeight = [System.Windows.FontWeights]::SemiBold
        $tb.FontSize   = 12
        $tb.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($themeAccent)
        $tb.Margin     = [System.Windows.Thickness]::new(0, 10, 0, 3)
        [void]$panel.Children.Add($tb)
    }

    $addRow = {
        param($panel, [string]$label, [string]$value)
        $grid = [System.Windows.Controls.Grid]::new()
        $c0   = [System.Windows.Controls.ColumnDefinition]::new()
        $c0.Width = [System.Windows.GridLength]::new(185)
        $c1   = [System.Windows.Controls.ColumnDefinition]::new()
        $c1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        [void]$grid.ColumnDefinitions.Add($c0)
        [void]$grid.ColumnDefinitions.Add($c1)

        $lbl            = [System.Windows.Controls.TextBlock]::new()
        $lbl.Text       = $label
        $lbl.FontWeight = [System.Windows.FontWeights]::SemiBold
        $lbl.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#333333')
        $lbl.VerticalAlignment = [System.Windows.VerticalAlignment]::Top
        [System.Windows.Controls.Grid]::SetColumn($lbl, 0)

        $val              = [System.Windows.Controls.TextBlock]::new()
        $val.Text         = $value
        $val.TextWrapping = [System.Windows.TextWrapping]::Wrap
        $val.VerticalAlignment = [System.Windows.VerticalAlignment]::Top
        [System.Windows.Controls.Grid]::SetColumn($val, 1)

        [void]$grid.Children.Add($lbl)
        [void]$grid.Children.Add($val)

        $border                 = [System.Windows.Controls.Border]::new()
        $border.BorderBrush     = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#EEEEEE')
        $border.BorderThickness = [System.Windows.Thickness]::new(0, 0, 0, 1)
        $border.Padding         = [System.Windows.Thickness]::new(2, 5, 2, 5)
        $border.Child           = $grid
        [void]$panel.Children.Add($border)
    }

    $addDriveBar = {
        param($panel, $drive)
        $outerBorder                 = [System.Windows.Controls.Border]::new()
        $outerBorder.BorderBrush     = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#EEEEEE')
        $outerBorder.BorderThickness = [System.Windows.Thickness]::new(0, 0, 0, 1)
        $outerBorder.Padding         = [System.Windows.Thickness]::new(2, 7, 2, 7)

        $sp  = [System.Windows.Controls.StackPanel]::new()
        $hg  = [System.Windows.Controls.Grid]::new()
        $hc0 = [System.Windows.Controls.ColumnDefinition]::new()
        $hc0.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        $hc1 = [System.Windows.Controls.ColumnDefinition]::new()
        $hc1.Width = [System.Windows.GridLength]::Auto
        [void]$hg.ColumnDefinitions.Add($hc0)
        [void]$hg.ColumnDefinitions.Add($hc1)

        $lName            = [System.Windows.Controls.TextBlock]::new()
        $lName.Text       = $drive.Label
        $lName.FontWeight = [System.Windows.FontWeights]::SemiBold
        [System.Windows.Controls.Grid]::SetColumn($lName, 0)

        $usedGB    = [Math]::Round($drive.TotalGB - $drive.FreeGB, 1)
        $lStats    = [System.Windows.Controls.TextBlock]::new()
        $lStats.Text      = "$usedGB GB used of $($drive.TotalGB) GB  ($($drive.FreeGB) GB free — $($drive.UsedPct)%)"
        $lStats.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#555555')
        $lStats.FontSize  = 11
        [System.Windows.Controls.Grid]::SetColumn($lStats, 1)

        [void]$hg.Children.Add($lName)
        [void]$hg.Children.Add($lStats)
        [void]$sp.Children.Add($hg)

        $fillColor             = if ($drive.UsedPct -ge 90) { '#C42B1C' } elseif ($drive.UsedPct -ge 75) { '#9D5D00' } else { $themeAccent }
        $barOuter              = [System.Windows.Controls.Border]::new()
        $barOuter.Background   = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#E0E0E0')
        $barOuter.Height       = 9
        $barOuter.CornerRadius = [System.Windows.CornerRadius]::new(4)
        $barOuter.Margin       = [System.Windows.Thickness]::new(0, 4, 0, 0)

        $barInner                     = [System.Windows.Controls.Border]::new()
        $barInner.Background          = [System.Windows.Media.BrushConverter]::new().ConvertFromString($fillColor)
        $barInner.CornerRadius        = [System.Windows.CornerRadius]::new(4)
        $barInner.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Left

        $barGrid = [System.Windows.Controls.Grid]::new()
        [void]$barGrid.Children.Add($barInner)
        $barOuter.Child = $barGrid

        $capturedBar = $barInner
        $capturedPct = $drive.UsedPct
        $barGrid.Add_SizeChanged({ $capturedBar.Width = ($barGrid.ActualWidth * $capturedPct / 100) }.GetNewClosure())

        [void]$sp.Children.Add($barOuter)
        $outerBorder.Child = $sp
        [void]$panel.Children.Add($outerBorder)
    }

    # ── Populate panels ───────────────────────────────────────────────────────

    $pOS = $window.FindName('PanelOS')
    $osEditionDisplay = if ($osVersion -and $osVersion -ne 'N/A') { "$osEdition ($osVersion)" } else { $osEdition }
    [void](& $addRow $pOS 'Edition'          $osEditionDisplay)
    [void](& $addRow $pOS 'Cumulative Update' $osLatestKb)
    [void](& $addRow $pOS 'Build'            $osFullBuild)
    [void](& $addRow $pOS 'Architecture'     $osArch)
    [void](& $addRow $pOS 'Install Date'     $osInstall)
    [void](& $addRow $pOS 'Last Boot'        $osLastBoot)


    $pHW = $window.FindName('PanelHW')
    [void](& $addSubSection $pHW 'General')
    [void](& $addRow $pHW 'CPU'             $cpuName)
    [void](& $addRow $pHW 'Cores / Threads' $cpuCores)
    $ramDisplay = if ($ramGB -eq 'N/A') { 'N/A' } else { "$ramGB GB" }
    [void](& $addRow $pHW 'Total RAM'       $ramDisplay)
    [void](& $addRow $pHW 'GPU'             $gpu)

    [void](& $addSubSection $pHW 'Storage')
    if ($drives.Count -gt 0) {
        foreach ($d in $drives) { [void](& $addDriveBar $pHW $d) }
    } else {
        [void](& $addRow $pHW 'Drives' 'No fixed drives found')
    }

    $pNet = $window.FindName('PanelNetwork')
    if ($adapters.Count -gt 0) {
        for ($i = 0; $i -lt $adapters.Count; $i++) {
            [void](& $addSubSection $pNet "Adapter $($i + 1) — $($adapters[$i].Name)")
            [void](& $addRow $pNet 'IPv4 Address'    $adapters[$i].IPv4)
            [void](& $addRow $pNet 'MAC Address'     $adapters[$i].MAC)
            [void](& $addRow $pNet 'DHCP'            $adapters[$i].DHCP)
            [void](& $addRow $pNet 'Default Gateway' $adapters[$i].Gateway)
            [void](& $addRow $pNet 'DNS Servers'     $adapters[$i].DNS)
        }
    } else {
        [void](& $addRow $pNet 'Adapters' 'No active network adapters found')
    }

    $pIdentity = $window.FindName('PanelIdentity')
    [void](& $addSubSection $pIdentity 'Device')
    [void](& $addRow $pIdentity 'Serial Number'      $devSerial)
    [void](& $addRow $pIdentity 'BIOS'               $devBiosVer)
    [void](& $addRow $pIdentity 'Last MDM Check-in'  $lastSync)
    [void](& $addRow $pIdentity 'Last Policy Change' $lastPolicySync)
    [void](& $addSubSection $pIdentity 'Entra ID / Azure AD')
    [void](& $addRow $pIdentity 'Join Type'       $idJoinType)
    [void](& $addRow $pIdentity 'Device ID'       $idDeviceId)
    [void](& $addRow $pIdentity 'Tenant ID'       $idTenantId)
    [void](& $addRow $pIdentity 'Tenant Name'     $idTenantName)
    [void](& $addRow $pIdentity 'User (UPN)'      $idUpn)
    [void](& $addRow $pIdentity 'PRT Status'      $idPrtStatus)
    [void](& $addSubSection $pIdentity 'MDM Enrollment')
    [void](& $addRow $pIdentity 'MDM URL'         $idMdmUrl)
    [void](& $addRow $pIdentity 'Compliance URL'  $idComplUrl)
    [void](& $addRow $pIdentity 'Enrollment ID'   $enrollId)

    # ── Copy All ──────────────────────────────────────────────────────────────
    $window.FindName('CopyAllButton').Add_Click({
        $sb = [System.Text.StringBuilder]::new()
        $sb.AppendLine("=== EDH System Info - $(Get-Date -Format 'yyyy-MM-dd HH:mm') ===") | Out-Null
        $sb.AppendLine() | Out-Null
        $sb.AppendLine('[Device]')                                               | Out-Null
        $sb.AppendLine("Hostname         : $devHostname")                        | Out-Null
        $sb.AppendLine("Manufacturer     : $devMfr")                            | Out-Null
        $sb.AppendLine("Model            : $devModel")                          | Out-Null
        $sb.AppendLine("Serial Number    : $devSerial")                         | Out-Null
        $sb.AppendLine("BIOS             : $devBiosVer")                        | Out-Null
        $sb.AppendLine("IME Service      : $imeStatus")                         | Out-Null
        $sb.AppendLine("IME Start Type   : $imeStart")                          | Out-Null
        $sb.AppendLine("Last Check-in    : $lastSync")                          | Out-Null
        $sb.AppendLine("Last Policy Change: $lastPolicySync")                   | Out-Null
        $sb.AppendLine()                                                         | Out-Null
        $sb.AppendLine('[Operating System]')                                     | Out-Null
        $sb.AppendLine("Edition          : $osEditionDisplay")                  | Out-Null
        $sb.AppendLine("Build            : $osFullBuild")                       | Out-Null
        $sb.AppendLine("Architecture     : $osArch")                            | Out-Null
        $sb.AppendLine("Install Date     : $osInstall")                         | Out-Null
        $sb.AppendLine("Last Boot        : $osLastBoot")                        | Out-Null
        $sb.AppendLine("Cumulative Update : $osLatestKb")                       | Out-Null
        $sb.AppendLine()                                                         | Out-Null
        $sb.AppendLine('[Hardware]')                                             | Out-Null
        $sb.AppendLine("CPU              : $cpuName")                           | Out-Null
        $sb.AppendLine("Cores / Threads  : $cpuCores")                         | Out-Null
        $sb.AppendLine("Total RAM        : $(if ($ramGB -eq 'N/A') { 'N/A' } else { "$ramGB GB" })")  | Out-Null
        $sb.AppendLine("GPU              : $gpu")                               | Out-Null
        $sb.AppendLine()                                                         | Out-Null
        $sb.AppendLine('[Storage]')                                              | Out-Null
        foreach ($d in $drives) {
            $usedGB = [Math]::Round($d.TotalGB - $d.FreeGB, 1)
            $sb.AppendLine("$($d.Label) : $usedGB GB used / $($d.TotalGB) GB total ($($d.FreeGB) GB free, $($d.UsedPct)% used)") | Out-Null
        }
        $sb.AppendLine()                                                         | Out-Null
        $sb.AppendLine('[Network]')                                              | Out-Null
        foreach ($a in $adapters) {
            $sb.AppendLine("  Adapter  : $($a.Name)")    | Out-Null
            $sb.AppendLine("  IPv4     : $($a.IPv4)")    | Out-Null
            $sb.AppendLine("  MAC      : $($a.MAC)")     | Out-Null
            $sb.AppendLine("  DHCP     : $($a.DHCP)")    | Out-Null
            $sb.AppendLine("  Gateway  : $($a.Gateway)") | Out-Null
            $sb.AppendLine("  DNS      : $($a.DNS)")     | Out-Null
            $sb.AppendLine()                              | Out-Null
        }
        $sb.AppendLine('[Identity]')                                             | Out-Null
        $sb.AppendLine("Join Type        : $idJoinType")                        | Out-Null
        $sb.AppendLine("Device ID        : $idDeviceId")                        | Out-Null
        $sb.AppendLine("Tenant ID        : $idTenantId")                        | Out-Null
        $sb.AppendLine("Tenant Name      : $idTenantName")                      | Out-Null
        $sb.AppendLine("User (UPN)       : $idUpn")                             | Out-Null
        $sb.AppendLine("PRT Status       : $idPrtStatus")                       | Out-Null
        $sb.AppendLine("MDM URL          : $idMdmUrl")                          | Out-Null
        $sb.AppendLine("Compliance URL   : $idComplUrl")                        | Out-Null
        $sb.AppendLine("Enrollment ID    : $enrollId")                          | Out-Null
        [System.Windows.Clipboard]::SetText($sb.ToString())
        Show-WpfDialog -Heading 'Copied' `
                       -Message 'All system information has been copied to the clipboard.' `
                       -Type    'Information'
    })

    $window.Add_ContentRendered({ $sysNav.SelectedIndex = 0 })
    $window.ShowDialog() | Out-Null
}










