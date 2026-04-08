<#
.SYNOPSIS
    Show-WindowsUpdateViewer — WPF Windows Update troubleshooter.
.DESCRIPTION
    Extracted from Core.ps1. Depends on: Show-WpfDialog (Core.ps1).
#>

function Show-WindowsUpdateViewer {
    <#
    .SYNOPSIS
        WPF-based Windows Update troubleshooting viewer.
        Tabbed window: Summary, WUfB Policies, Feature Update Readiness, History.
    #>

    # ── Collect data in a runspace so the UI stays responsive ─────────────────
    $collected   = [hashtable]::Synchronized(@{})
    $sharedState = [hashtable]::Synchronized(@{ Done = $false; Error = '' })

    $gatherBlock = {
        try {
            # ── Services ──────────────────────────────────────────────────────
            $svcExpected = @{
                'wuauserv'         = @('Manual','Automatic')
                'bits'             = @('Manual','Automatic','AutomaticDelayedStart')
                'cryptsvc'         = @('Automatic')
                'msiserver'        = @('Manual')
                'TrustedInstaller' = @('Manual')
                'UsoSvc'           = @('Manual','Automatic','AutomaticDelayedStart')
                'DoSvc'            = @('Manual','Automatic','AutomaticDelayedStart')
            }
            $collected['services'] = $svcExpected.Keys | Sort-Object | ForEach-Object {
                $s = Get-Service -Name $_ -EA SilentlyContinue
                $startType = if ($s) { $s.StartType.ToString() } else { 'N/A' }
                $status    = if ($s) { $s.Status.ToString() }    else { 'Not found' }
                $expected  = $svcExpected[$_] -join ' / '
                $healthy   = if (-not $s) { $false }
                             elseif ($s.StartType.ToString() -eq 'Disabled') { $false }
                             elseif ($svcExpected[$_] -contains $s.StartType.ToString()) { $true }
                             else { $false }
                [PSCustomObject]@{
                    Name      = $_
                    Display   = if ($s) { $s.DisplayName } else { $_ }
                    Status    = $status
                    StartType = $startType
                    Expected  = $expected
                    Healthy   = $healthy
                }
            }
            $collected['svcHealthy'] = ($collected['services'] | Where-Object { -not $_.Healthy }).Count -eq 0

            # ── Last scan / install / download ────────────────────────────────
            # Event 26  (WindowsUpdateClient/Operational) = scan completed
            # Event 41  (WindowsUpdateClient/Operational) = update downloaded
            # Event 2   (Setup)                           = package installed
            $fmtDt = { param($ev)
                $e = Get-WinEvent -LogName $ev[0] -MaxEvents 500 -EA SilentlyContinue |
                     Where-Object { $_.Id -eq $ev[1] } | Select-Object -First 1
                if ($e) { $e.TimeCreated.ToString('yyyy-MM-dd HH:mm') } else { 'N/A' }
            }
            $collected['lastScan']     = & $fmtDt @('Microsoft-Windows-WindowsUpdateClient/Operational', 26)
            $collected['lastDownload'] = & $fmtDt @('Microsoft-Windows-WindowsUpdateClient/Operational', 41)
            $collected['lastInstall']  = & $fmtDt @('Setup', 2)

            # ── SoftwareDistribution folder check ─────────────────────────────
            $collected['sdExists'] = Test-Path "$env:SystemRoot\SoftwareDistribution\DataStore"

            # ── Pending updates via COM ────────────────────────────────────────
            $pendingList = @()
            try {
                $uSession  = New-Object -ComObject Microsoft.Update.Session -EA Stop
                $uSearcher = $uSession.CreateUpdateSearcher()
                $uResult   = $uSearcher.Search('IsInstalled=0 and IsHidden=0')
                foreach ($u in $uResult.Updates) {
                    $pendingList += [PSCustomObject]@{
                        Title    = $u.Title
                        KB       = if ($u.KBArticleIDs.Count -gt 0) { "KB$($u.KBArticleIDs[0])" } else { 'N/A' }
                        Size     = [Math]::Round($u.MaxDownloadSize / 1MB, 1)
                        Category = if ($u.Categories.Count -gt 0) { $u.Categories.Item(0).Name } else { 'Unknown' }
                    }
                }
            } catch { }
            $collected['pending'] = $pendingList

            # ── WUfB policies — read from MDM PolicyManager AND Group Policy ──
            # Only properties explicitly present in a hive are shown.
            # Missing = not configured; OS uses its built-in default.
            $wuMdm = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Update' -EA SilentlyContinue
            $wuGp  = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'      -EA SilentlyContinue
            $wuGpAu = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'  -EA SilentlyContinue

            $wuRows = [System.Collections.Generic.List[PSCustomObject]]::new()
            $addWuRow = {
                param($label, $mdmProp, $gpHive, $gpProp, $fmtScript)
                $mdmV = if ($wuMdm)  { $wuMdm.$mdmProp   } else { $null }
                $gpV  = if ($gpHive) { $gpHive.$gpProp    } else { $null }
                if ($null -ne $mdmV) {
                    $wuRows.Add([PSCustomObject]@{ Policy=$label; Value=(& $fmtScript $mdmV); Source='MDM/Intune' })
                } elseif ($null -ne $gpV) {
                    $wuRows.Add([PSCustomObject]@{ Policy=$label; Value=(& $fmtScript $gpV);  Source='Group Policy' })
                }
            }

            # Deferral & deadline (MDM = Update hive, GP = WindowsUpdate hive)
            & $addWuRow 'Quality Update Deferral'        'DeferQualityUpdatesPeriodInDays'       $wuGp  'DeferQualityUpdatesPeriodInDays'       { param($v) "$v day(s)" }
            & $addWuRow 'Feature Update Deferral'        'DeferFeatureUpdatesPeriodInDays'        $wuGp  'DeferFeatureUpdatesPeriodInDays'        { param($v) "$v day(s)" }
            & $addWuRow 'Quality Update Deadline'        'ConfigureDeadlineForQualityUpdates'     $wuGp  'ConfigureDeadlineForQualityUpdates'     { param($v) "$v day(s)" }
            & $addWuRow 'Feature Update Deadline'        'ConfigureDeadlineForFeatureUpdates'     $wuGp  'ConfigureDeadlineForFeatureUpdates'     { param($v) "$v day(s)" }
            & $addWuRow 'Deadline Grace Period'          'ConfigureDeadlineGracePeriod'           $wuGp  'ConfigureDeadlineGracePeriod'           { param($v) "$v day(s)" }
            & $addWuRow 'Deadline Grace Period (Driver)' 'ConfigureDeadlineGracePeriodForFeatureUpdates' $wuGp 'ConfigureDeadlineGracePeriodForFeatureUpdates' { param($v) "$v day(s)" }
            # Pause (MDM = Update hive; GP = WindowsUpdate hive)
            & $addWuRow 'Pause Quality Updates'          'PauseQualityUpdates'                    $wuGp  'PauseQualityUpdates'                    { param($v) if ([int]$v -eq 1) { 'PAUSED ⚠' } else { 'Not paused (0)' } }
            & $addWuRow 'Pause Feature Updates'          'PauseFeatureUpdates'                    $wuGp  'PauseFeatureUpdates'                    { param($v) if ([int]$v -eq 1) { 'PAUSED ⚠' } else { 'Not paused (0)' } }
            # Target version (MDM only)
            & $addWuRow 'Target Release Version'         'TargetReleaseVersion'                   $wuGp  'TargetReleaseVersion'                   { param($v) if ([int]$v -eq 1) { 'Enabled (1)' } else { "Disabled ($v)" } }
            & $addWuRow 'Target Release Version Info'    'TargetReleaseVersionInfo'               $wuGp  'TargetReleaseVersionInfo'               { param($v) "$v" }
            # Auto update (MDM = AllowAutoUpdate; GP = AU\AUOptions)
            $auMdm = if ($wuMdm) { $wuMdm.AllowAutoUpdate } else { $null }
            $auGp  = if ($wuGpAu) { $wuGpAu.AUOptions    } else { $null }
            $auFmt = { param($v) $l = switch ([int]$v) { 2{'Notify before download (2)'} 3{'Auto download, notify install (3)'} 4{'Auto download + scheduled install (4)'} 5{'Local admin chooses (5)'} 6{'Auto download + notify install — Intune (6)'} default{"Mode $v"} }; $l }
            if ($null -ne $auMdm) { $wuRows.Add([PSCustomObject]@{ Policy='Auto Update Behavior'; Value=(& $auFmt $auMdm); Source='MDM/Intune'    }) }
            elseif ($null -ne $auGp) { $wuRows.Add([PSCustomObject]@{ Policy='Auto Update Behavior'; Value=(& $auFmt $auGp);  Source='Group Policy' }) }
            # WU for Business channel (MDM = BranchReadinessLevel; GP = WindowsUpdate hive)
            & $addWuRow 'WU for Business Channel'        'BranchReadinessLevel'                   $wuGp  'BranchReadinessLevel'                   { param($v) $l = switch ([int]$v) { 2{'General Availability (2)'} 4{'Windows Insider — Release Preview (4)'} 8{'Windows Insider — Beta (8)'} 16{'Windows Insider — Dev (16)'} 32{'Windows Insider — Canary (32)'} default{"$v"} }; $l }
            # Drivers in quality updates
            & $addWuRow 'WU Drivers in Quality Updates'  'ExcludeWUDriversInQualityUpdate'        $wuGp  'ExcludeWUDriversInQualityUpdate'        { param($v) if ([int]$v -eq 1) { 'Excluded (1)' } else { 'Included (0)' } }
            # Hotpatch / rebootless updates (MDM only)
            & $addWuRow 'Hotpatch (Rebootless Updates)'  'AllowRebootlessUpdates'                 $null  $null                                    { param($v) if ([int]$v -eq 1) { 'Enabled (1)' } else { "Disabled ($v)" } }
            # Safeguard holds
            & $addWuRow 'Disable Safeguard Holds'        'DisableWUfBSafeguards'                  $wuGp  'DisableWUfBSafeguards'                  { param($v) if ([int]$v -eq 1) { 'Holds disabled ⚠ (1)' } else { 'Holds active (0)' } }
            # Enrollment flags (MDM only)
            & $addWuRow 'Feature Updates Enrolled'       'FeatureUpdateEnrolled'                  $null  $null                                    { param($v) if ([int]$v -eq 1) { 'Yes (1)' } else { "No ($v)" } }
            & $addWuRow 'Quality Updates Enrolled'       'QualityUpdateEnrolled'                  $null  $null                                    { param($v) if ([int]$v -eq 1) { 'Yes (1)' } else { "No ($v)" } }
            & $addWuRow 'Driver Updates Enrolled'        'DriverUpdateEnrolled'                   $null  $null                                    { param($v) if ([int]$v -eq 1) { 'Yes (1)' } else { "No ($v)" } }
            # GP-only settings (no MDM equivalent)
            if ($wuGpAu) {
                $noAuto = $wuGpAu.NoAutoUpdate
                if ($null -ne $noAuto) { $wuRows.Add([PSCustomObject]@{ Policy='Disable Automatic Updates'; Value=if([int]$noAuto -eq 1){'Disabled ⚠ (1)'}else{"Enabled ($noAuto)"}; Source='Group Policy' }) }
                $noUpd = $wuGpAu.NoAutoRebootWithLoggedOnUsers
                if ($null -ne $noUpd) { $wuRows.Add([PSCustomObject]@{ Policy='No Auto-Reboot with Logged-on Users'; Value=if([int]$noUpd -eq 1){'Suppressed (1)'}else{"Off ($noUpd)"}; Source='Group Policy' }) }
                $wsus = $wuGpAu.UseWUServer
                if ($null -ne $wsus) { $wuRows.Add([PSCustomObject]@{ Policy='Use WSUS Server'; Value=if([int]$wsus -eq 1){'Yes (1)'}else{"No ($wsus)"}; Source='Group Policy' }) }
            }
            if ($wuGp) {
                $wsusUrl = $wuGp.WUServer
                if ($wsusUrl) { $wuRows.Add([PSCustomObject]@{ Policy='WSUS Server URL'; Value="$wsusUrl"; Source='Group Policy' }) }
                $wsusStatUrl = $wuGp.WUStatusServer
                if ($wsusStatUrl) { $wuRows.Add([PSCustomObject]@{ Policy='WSUS Status Server URL'; Value="$wsusStatUrl"; Source='Group Policy' }) }
            }

            $collected['policies'] = if ($wuRows.Count -gt 0) { $wuRows } else { $null }

            # ── Feature update readiness ──────────────────────────────────────
            $readPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\TargetVersionUpgradeExperienceIndicators'
            $readItems = @()
            if (Test-Path $readPath) {
                Get-ChildItem $readPath -EA SilentlyContinue | ForEach-Object {
                    $p = Get-ItemProperty $_.PSPath -EA SilentlyContinue
                    if ($p.DestBuildNum) {
                        $statusColor = switch ($p.UpgEx) {
                            'Green'  { 'Ready' }
                            'Yellow' { 'Safeguard Hold' }
                            'Red'    { 'Blocked' }
                            default  { $p.UpgEx }
                        }
                        $blockReason = if ($p.GatedBlockReason -and $p.GatedBlockReason -ne '{None}') { $p.GatedBlockReason } else { '' }
                        $failedPrereqs = if ($p.FailedPrereqs -and $p.FailedPrereqs -ne '{None}') { $p.FailedPrereqs } else { '' }
                        $readItems += [PSCustomObject]@{
                            Channel       = $_.PSChildName
                            TargetVersion = $p.CurrentTargetOs
                            TargetBuild   = $p.DestBuildNum
                            Status        = $statusColor
                            BlockReason   = $blockReason
                            FailedPrereqs = $failedPrereqs
                            DataExpiry    = $p.DataExpDate
                            Assessed      = if ($p.TimestampEpochString) {
                                try { [DateTimeOffset]::FromUnixTimeSeconds([int64]$p.TimestampEpochString).LocalDateTime.ToString('yyyy-MM-dd HH:mm') } catch { 'N/A' }
                            } else { 'N/A' }
                        }
                    }
                }
            }
            $collected['readiness'] = $readItems

            # ── History from Setup log + WU event log ─────────────────────────
            $history = @()

            # Setup log (actual KB install/fail events)
            $setupEvts = Get-WinEvent -LogName 'Setup' -MaxEvents 200 -EA SilentlyContinue
            foreach ($ev in $setupEvts) {
                $typeLabel = switch ($ev.Id) {
                    1  { 'Install Started'  }
                    2  { 'Installed'        }
                    3  { 'Install Failed'   }
                    4  { 'Reboot Required'  }
                    default { $null }
                }
                if (-not $typeLabel) { continue }
                # Named XML fields: PackageName, BuildNumber, State, ErrorCode, ClientId
                $props     = $ev.Properties
                $pkgName   = if ($props.Count -ge 1) { [string]$props[0].Value } else { '' }
                $errCode   = if ($props.Count -ge 4) { [string]$props[3].Value } else { '' }
                $clientId  = if ($props.Count -ge 5) { [string]$props[4].Value } else { '' }
                $version   = if ($props.Count -ge 2) { [string]$props[1].Value } else { '' }
                $kb        = if ($pkgName -match '(KB\d+)') { $Matches[1] } else { '' }
                if ($errCode -eq '0x0') { $errCode = '' }
                $history += [PSCustomObject]@{
                    Time       = $ev.TimeCreated.ToString('yyyy-MM-dd HH:mm')
                    Source     = 'Setup'
                    Type       = $typeLabel
                    Title      = $pkgName
                    KB         = $kb
                    ErrorCode  = $errCode
                    # detail fields (used by double-click popup)
                    Version    = $version
                    UpdateGuid = ''
                    ClientId   = $clientId
                    RawMessage = $ev.Message.Trim()
                    EventId    = $ev.Id
                }
            }

            # WU Operational log (downloads, scans, failures)
            $wuEvts = Get-WinEvent -LogName 'Microsoft-Windows-WindowsUpdateClient/Operational' -MaxEvents 300 -EA SilentlyContinue
            foreach ($ev in $wuEvts) {
                $typeLabel = switch ($ev.Id) {
                    19 { 'Installed'        }
                    20 { 'Install Failed'   }
                    25 { 'Install Started'  }
                    41 { 'Downloaded'       }
                    43 { 'Download Started' }
                    26 { 'Scan Completed'   }
                    default { $null }
                }
                if (-not $typeLabel) { continue }
                # Named XML fields: updateTitle, updateGuid, updateRevisionNumber
                $props     = $ev.Properties
                $title     = if ($props.Count -ge 1) { [string]$props[0].Value } else { '' }
                $guid      = if ($props.Count -ge 2) { [string]$props[1].Value } else { '' }
                $errCode   = ''
                if ($ev.Id -eq 20 -and $ev.Message -match '(0x[0-9A-Fa-f]+)') { $errCode = $Matches[1] }
                # Fallback title from message for scan events (title will just be the count)
                if (-not $title -or $title -match '^\d+$') {
                    if ($ev.Message -match 'update "([^"]+)"') { $title = $Matches[1] }
                    else { $title = ($ev.Message -split "`n")[0].Trim() }
                }
                $kb = if ($title -match '(KB\d+)') { $Matches[1] } else { '' }

                $history += [PSCustomObject]@{
                    Time       = $ev.TimeCreated.ToString('yyyy-MM-dd HH:mm')
                    Source     = 'WU Client'
                    Type       = $typeLabel
                    Title      = $title
                    KB         = $kb
                    ErrorCode  = $errCode
                    # detail fields
                    Version    = ''
                    UpdateGuid = $guid
                    ClientId   = ''
                    RawMessage = $ev.Message.Trim()
                    EventId    = $ev.Id
                }
            }

            $collected['history'] = $history | Sort-Object Time

            # ── Delivery Optimization ─────────────────────────────────────────
            $doSnap      = Get-DeliveryOptimizationPerfSnap -EA SilentlyContinue
            $doMonth     = Get-DeliveryOptimizationPerfSnapThisMonth -EA SilentlyContinue
            $doModeMap   = @{ 0='Off (HTTP only)'; 1='LAN only'; 2='Group'; 3='Internet'; 99='Simple (no peering)'; 100='Bypass' }
            $doModeLabel = if ($doSnap) { if ($doModeMap.ContainsKey([int]$doSnap.DownloadMode)) { $doModeMap[[int]$doSnap.DownloadMode] } else { "Mode $($doSnap.DownloadMode)" } } else { 'N/A' }
            $fmtBytes    = { param($b) if ($b -ge 1GB) { "{0:N1} GB" -f ($b/1GB) } elseif ($b -ge 1MB) { "{0:N1} MB" -f ($b/1MB) } elseif ($b -ge 1KB) { "{0:N1} KB" -f ($b/1KB) } else { "$b B" } }

            $collected['doStats'] = [ordered]@{
                'Download Mode'                  = $doModeLabel
                'Active Downloads'               = if ($doSnap) { $doSnap.BackgroundDownloadCount + $doSnap.ForegroundDownloadCount } else { 'N/A' }
                'Connected Peers'                = if ($doSnap) { $doSnap.NumberOfPeers } else { 'N/A' }
                'Cache Size'                     = if ($doSnap) { & $fmtBytes $doSnap.CacheSizeBytes } else { 'N/A' }
                'Available Disk'                 = if ($doSnap) { & $fmtBytes $doSnap.AvailableDiskBytes } else { 'N/A' }
                'Downlink Speed'                 = if ($doSnap) { "{0:N0} Kbps" -f ($doSnap.DownlinkBps / 1000) } else { 'N/A' }
                'Uplink Speed'                   = if ($doSnap) { "{0:N0} Kbps" -f ($doSnap.UplinkBps / 1000) } else { 'N/A' }
            }
            $doMonthStart = if ($doMonth) { $doMonth.MonthStartDate.ToString('yyyy-MM-dd') } else { '' }
            $collected['doMonth'] = [ordered]@{
                "From CDN (since $doMonthStart)"              = if ($doMonth) { & $fmtBytes $doMonth.DownloadHttpBytes } else { 'N/A' }
                "From MCC / Cache Host (since $doMonthStart)" = if ($doMonth) { & $fmtBytes $doMonth.DownloadCacheHostBytes } else { 'N/A' }
                "From LAN Peers (since $doMonthStart)"        = if ($doMonth) { & $fmtBytes $doMonth.DownloadLanBytes } else { 'N/A' }
                "From Internet Peers (since $doMonthStart)"   = if ($doMonth) { & $fmtBytes $doMonth.DownloadInternetBytes } else { 'N/A' }
                "Uploaded to Peers (since $doMonthStart)"     = if ($doMonth) { & $fmtBytes ($doMonth.UploadLanBytes + $doMonth.UploadInternetBytes) } else { 'N/A' }
            }

            # DO transfer log from BITS Operational (event 4 = job completed)
            $doTransfers = @()
            $bitsEvts = Get-WinEvent -LogName 'Microsoft-Windows-Bits-Client/Operational' -MaxEvents 500 -EA SilentlyContinue |
                        Where-Object { $_.Id -eq 4 }
            foreach ($ev in $bitsEvts) {
                $p = $ev.Properties
                $jobName  = if ($p.Count -ge 2) { [string]$p[1].Value } else { 'Unknown' }
                $bytes    = if ($p.Count -ge 7) { try { [int64]$p[6].Value } catch { 0 } } else { 0 }
                $hresult  = if ($p.Count -ge 8) { [string]$p[7].Value } else { '' }
                $status   = if ($hresult -eq '0' -or $hresult -eq '0x0') { 'Success' } else { "Failed ($hresult)" }
                $doTransfers += [PSCustomObject]@{
                    Time    = $ev.TimeCreated.ToString('yyyy-MM-dd HH:mm')
                    Job     = $jobName
                    Size    = if ($bytes -gt 0) { & $fmtBytes $bytes } else { '—' }
                    Status  = $status
                }
            }
            $collected['doTransfers'] = $doTransfers

            # DO log analysis (peering efficiency summary)
            $doAnalysis = Get-DeliveryOptimizationLogAnalysis -EA SilentlyContinue
            $collected['doAnalysis'] = if ($doAnalysis) { [ordered]@{
                'Total Files Seen'        = $doAnalysis.TotalNumFiles
                'Peering-Eligible Files'  = $doAnalysis.NumFilesEligible
                'Files That Got Peers'    = $doAnalysis.NumFilesGotPeers
                'Overall Efficiency (%)'  = [Math]::Round($doAnalysis.OverallEfficiency * 100, 1)
                'Peering Efficiency (%)'  = [Math]::Round($doAnalysis.EfficiencyInPeeringFiles * 100, 1)
            }} else { $null }

            # DO policies — read from three sources and merge:
            #   1. MDM PolicyManager (Intune-pushed)   HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\DeliveryOptimization
            #   2. Group Policy                        HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization
            #   3. Effective live value                Get-DeliveryOptimizationPerfSnap (DownloadMode only)
            # For each known policy we show: configured value + human label + source.
            # Only properties that are actually present in the registry (not $null) are shown;
            # a missing property means "not explicitly configured — OS uses its built-in default".
            $mdmPol = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\DeliveryOptimization' -EA SilentlyContinue
            $gpPol  = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'             -EA SilentlyContinue

            # Helper: return value+source string if the property exists in either hive, else $null
            $doVal = {
                param($mdmProp, $gpProp)
                $mdmV = if ($mdmPol) { $mdmPol.$mdmProp } else { $null }
                $gpV  = if ($gpPol)  { $gpPol.$gpProp   } else { $null }
                if ($null -ne $mdmV) { [PSCustomObject]@{ V=$mdmV; Src='MDM/Intune' } }
                elseif ($null -ne $gpV) { [PSCustomObject]@{ V=$gpV;  Src='Group Policy' } }
                else { $null }
            }

            $doRows = [System.Collections.Generic.List[PSCustomObject]]::new()
            $addRow = {
                param($label, $mdmProp, $gpProp, $fmtScript)
                $r = & $doVal $mdmProp $gpProp
                if ($null -ne $r) {
                    $display = if ($fmtScript) { & $fmtScript $r.V } else { "$($r.V)" }
                    $doRows.Add([PSCustomObject]@{ Policy=$label; Value=$display; Source=$r.Src })
                }
            }

            # Download Mode — check policy hives first, use live snap only as fallback
            $dmPol = & $doVal 'DODownloadMode' 'DODownloadMode'
            if ($dmPol) {
                # Policy explicitly sets the mode
                $v = [int]$dmPol.V
                $dmLabel = if ($doModeMap.ContainsKey($v)) { $doModeMap[$v] } else { "Mode $v" }
                $doRows.Add([PSCustomObject]@{ Policy='Download Mode'; Value="$dmLabel ($v)"; Source=$dmPol.Src })
            } elseif ($doSnap) {
                # No policy — show the live effective mode with a clear note
                $v = [int]$doSnap.DownloadMode
                $dmLabel = if ($doModeMap.ContainsKey($v)) { $doModeMap[$v] } else { "Mode $v" }
                $doRows.Add([PSCustomObject]@{ Policy='Download Mode'; Value="$dmLabel ($v) [not policy-set]"; Source='Live (DO service)' })
            }

            & $addRow 'Group ID Source'            'DOGroupIdSource'               'DOGroupIdSource' {
                param($v) $l = switch ([int]$v) { 0{'Not Set (auto)'} 1{'AD Site'} 2{'Authenticated Domain SID'} 3{'DHCP Option ID (opt 234)'} 4{'DNS Suffix'} 5{'Entra ID Tenant ID'} default{"Unknown ($v)"} }; "$l ($v)"
            }
            & $addRow 'Group ID (custom GUID)'     'DOGroupId'                     'DOGroupId'       { param($v) "$v" }
            & $addRow 'Cache Host'                 'DOCacheHost'                   'DOCacheHost'     { param($v) "$v" }
            & $addRow 'Cache Host Source'          'DOCacheHostSource'             'DOCacheHostSource' {
                param($v) $l = switch ([int]$v) { 0{'Not Set'} 1{'DHCP Option 235'} 2{'DHCP Option 235 (Force)'} default{"Unknown ($v)"} }; "$l ($v)"
            }
            & $addRow 'Restrict Peer Selection By' 'DORestrictPeerSelectionBy'     'DORestrictPeerSelectionBy' {
                param($v) $l = switch ([int]$v) { 0{'None'} 1{'Subnet Mask'} 2{'Local Discovery (DNS-SD)'} default{"Unknown ($v)"} }; "$l ($v)"
            }
            & $addRow 'Max Cache Size (%)'         'DOMaxCacheSize'                'DOMaxCacheSize'              { param($v) if ([int]$v -eq 0) { "0 (default 20%)" } else { "$v %" } }
            & $addRow 'Max Cache Size (GB)'        'DOAbsoluteMaxCacheSize'        'DOAbsoluteMaxCacheSize'      { param($v) if ([int]$v -eq 0) { "0 (not set)" } else { "$v GB" } }
            & $addRow 'Max Cache Age'              'DOMaxCacheAge'                 'DOMaxCacheAge'               { param($v) if ([int]$v -eq 0) { "0 (unlimited)" } else { "$v sec ($([Math]::Round([int]$v/86400,1)) days)" } }
            & $addRow 'Min BG QoS'                 'DOMinBackgroundQos'            'DOMinBackgroundQos'          { param($v) if ([int]$v -eq 0) { "0 (default 20 MB/s)" } else { "$v KB/s" } }
            & $addRow 'Max BG Bandwidth (KB/s)'    'DOMaxBackgroundDownloadBandwidth' 'DOMaxBackgroundDownloadBandwidth' { param($v) if ([int]$v -eq 0) { "0 (dynamic)" } else { "$v KB/s" } }
            & $addRow 'Max FG Bandwidth (KB/s)'    'DOMaxForegroundDownloadBandwidth' 'DOMaxForegroundDownloadBandwidth' { param($v) if ([int]$v -eq 0) { "0 (dynamic)" } else { "$v KB/s" } }
            & $addRow 'BG Delay from HTTP (sec)'   'DODelayBackgroundDownloadFromHttp' 'DODelayBackgroundDownloadFromHttp' { param($v) if ([int]$v -eq 0) { "0 (not set)" } else { "$v sec" } }
            & $addRow 'FG Delay from HTTP (sec)'   'DODelayForegroundDownloadFromHttp' 'DODelayForegroundDownloadFromHttp' { param($v) if ([int]$v -eq 0) { "0 (not set)" } else { "$v sec" } }
            & $addRow 'Allow VPN Peer Caching'     'DOAllowVPNPeerCaching'         'DOAllowVPNPeerCaching'       { param($v) if ([int]$v -eq 1) { 'Yes (1)' } else { 'No (0)' } }
            & $addRow 'Min Battery % to Upload'    'DOMinBatteryPercentageAllowedToUpload' 'DOMinBatteryPercentageAllowedToUpload' { param($v) if ([int]$v -eq 0) { "0 (uploads on battery disabled)" } else { "$v %" } }
            & $addRow 'Monthly Upload Cap (GB)'    'DOMonthlyUploadDataCap'        'DOMonthlyUploadDataCap'      { param($v) if ([int]$v -eq 0) { "0 (unlimited)" } else { "$v GB" } }

            $collected['doPolicies'] = if ($doRows.Count -gt 0) { $doRows } else { $null }
        }
        catch { $sharedState.Error = $_.Exception.Message }
        finally { $sharedState.Done = $true }
    }

    # ── Theme-aware palette ──────────────────────────────────────────────────
    $themeTitle   = if ($Script:Theme -eq 'topnav') { '#1B2A4A' } else { '#0067C0' }
    $themeSidebar = if ($Script:Theme -eq 'topnav') { '#1B2A4A' } else { '#0E3D7A' }
    $themeSection = if ($Script:Theme -eq 'topnav') { '#131E33' } else { '#0A2E5E' }
    $minHover     = if ($Script:Theme -eq 'topnav') { '#2A4A70' } else { '#1A7DD4' }
    $minPressed   = if ($Script:Theme -eq 'topnav') { '#15223A' } else { '#0050A0' }
    $navBorder    = if ($Script:Theme -eq 'topnav') { '#2B3F5E' } else { '#1E4A8A' }
    $navHover     = if ($Script:Theme -eq 'topnav') { '#253A5E' } else { '#1A5CA0' }
    $navSelected  = if ($Script:Theme -eq 'topnav') { '#1E3050' } else { '#0F4A8A' }

    # ── Loading window ─────────────────────────────────────────────────────────
    $loadXamlStr = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="EDH - Windows Update"
        Width="360" SizeToContent="Height"
        WindowStartupLocation="CenterScreen"
        WindowStyle="None" ResizeMode="NoResize"
        Background="#F3F3F3">
    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <Border Grid.Row="0" Background="#0067C0" Padding="12,8">
            <TextBlock Text="EDH  —  Windows Update Troubleshooter"
                       Foreground="White" FontSize="13" FontWeight="SemiBold"/>
        </Border>
        <TextBlock Grid.Row="1" Text="Collecting data, please wait..."
                   FontSize="13" Margin="20,18,20,4" TextWrapping="Wrap"/>
        <ProgressBar Grid.Row="2" Name="LoadBar" IsIndeterminate="True"
                     Height="16" Margin="20,0,20,6"/>
        <TextBlock Grid.Row="3" Name="LoadStage"
                   FontSize="11" Foreground="#666" Margin="20,0,20,18"
                   TextWrapping="Wrap" Text="Checking services..."/>
    </Grid>
</Window>
'@
    $loadXamlStr = $loadXamlStr.Replace('#0067C0', $themeTitle)
    [xml]$loadXaml = $loadXamlStr
    $loadReader = [System.Xml.XmlNodeReader]::new($loadXaml)
    $loadWindow = [Windows.Markup.XamlReader]::Load($loadReader)
    Register-WpfRenderFix $loadWindow
    $loadStage  = $loadWindow.FindName('LoadStage')

    $stageLabels = @(
        'Checking services...',
        'Reading registry...',
        'Checking for pending updates...',
        'Reading WUfB policies...',
        'Checking feature update readiness...',
        'Loading update history...'
    )

    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'STA'; $rs.ThreadOptions = 'ReuseThread'; $rs.Open()
    $rs.SessionStateProxy.SetVariable('collected',   $collected)
    $rs.SessionStateProxy.SetVariable('sharedState', $sharedState)
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    $ps.AddScript($gatherBlock) | Out-Null
    $handle = $ps.BeginInvoke()

    # Pump the dispatcher while gather runs, updating the loading label
    $loadWindow.Show()
    $tickCount = 0
    while (-not $sharedState.Done) {
        [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke(
            [System.Windows.Threading.DispatcherPriority]::Background, [System.Action]{})
        Start-Sleep -Milliseconds 100
        $tickCount++
        # Advance stage label every ~1.5 s
        $idx = [Math]::Min([int]($tickCount / 15), $stageLabels.Count - 1)
        $loadStage.Text = $stageLabels[$idx]
    }
    $loadWindow.Close()

    $ps.EndInvoke($handle) | Out-Null
    $ps.Dispose(); $rs.Dispose()

    # ── Build WPF ──────────────────────────────────────────────────────────────
    $xamlStr = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="EDH - Windows Update"
        Width="1280" Height="720"
        MinWidth="900" MinHeight="520"
        WindowStartupLocation="CenterScreen"
        WindowStyle="None"
        Background="#F3F3F3">
    <Window.Resources>
        <Style x:Key="ReadRow" TargetType="ListViewItem">
            <Style.Triggers>
                <DataTrigger Binding="{Binding Status}" Value="Blocked">
                    <Setter Property="Foreground" Value="#C42B1C"/>
                    <Setter Property="FontWeight" Value="SemiBold"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding Status}" Value="Safeguard Hold">
                    <Setter Property="Foreground" Value="#9D5D00"/>
                    <Setter Property="FontWeight" Value="SemiBold"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding Status}" Value="Ready">
                    <Setter Property="Foreground" Value="#107C10"/>
                </DataTrigger>
            </Style.Triggers>
        </Style>
    </Window.Resources>

    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Title bar -->
        <Border Grid.Row="0" Background="#0067C0" Padding="12,0" Name="TitleBar">
            <DockPanel LastChildFill="True">
                <!-- Window control buttons (right side) -->
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                    <Button Name="MinimizeBtn" Content="&#x2212;" ToolTip="Minimize"
                            Width="46" Height="38" FontSize="16"
                            Background="Transparent" Foreground="White" BorderThickness="0"
                            Cursor="Hand" VerticalContentAlignment="Center" HorizontalContentAlignment="Center">
                        <Button.Style>
                            <Style TargetType="Button">
                                <Setter Property="Background" Value="Transparent"/>
                                <Setter Property="Template">
                                    <Setter.Value>
                                        <ControlTemplate TargetType="Button">
                                            <Border Background="{TemplateBinding Background}">
                                                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                            </Border>
                                            <ControlTemplate.Triggers>
                                                <Trigger Property="IsMouseOver" Value="True">
                                                    <Setter Property="Background" Value="#1A7DD4"/>
                                                </Trigger>
                                                <Trigger Property="IsPressed" Value="True">
                                                    <Setter Property="Background" Value="#0050A0"/>
                                                </Trigger>
                                            </ControlTemplate.Triggers>
                                        </ControlTemplate>
                                    </Setter.Value>
                                </Setter>
                            </Style>
                        </Button.Style>
                    </Button>
                    <Button Name="CloseWinBtn" Content="&#x2715;" ToolTip="Close"
                            Width="46" Height="38" FontSize="14"
                            Background="Transparent" Foreground="White" BorderThickness="0"
                            Cursor="Hand" VerticalContentAlignment="Center" HorizontalContentAlignment="Center">
                        <Button.Style>
                            <Style TargetType="Button">
                                <Setter Property="Background" Value="Transparent"/>
                                <Setter Property="Template">
                                    <Setter.Value>
                                        <ControlTemplate TargetType="Button">
                                            <Border Background="{TemplateBinding Background}">
                                                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                            </Border>
                                            <ControlTemplate.Triggers>
                                                <Trigger Property="IsMouseOver" Value="True">
                                                    <Setter Property="Background" Value="#C42B1C"/>
                                                </Trigger>
                                                <Trigger Property="IsPressed" Value="True">
                                                    <Setter Property="Background" Value="#A02010"/>
                                                </Trigger>
                                            </ControlTemplate.Triggers>
                                        </ControlTemplate>
                                    </Setter.Value>
                                </Setter>
                            </Style>
                        </Button.Style>
                    </Button>
                </StackPanel>
                <TextBlock Text="EDH  —  Windows Update Troubleshooter"
                           Foreground="White" FontSize="14" FontWeight="SemiBold"
                           VerticalAlignment="Center" Margin="0,0,0,0"/>
            </DockPanel>
        </Border>

        <!-- Body: left nav + right content panels -->
        <Grid Grid.Row="1">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="190"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <!-- ── Left navigation panel (full height) ────────────────────── -->
            <Grid Grid.Column="0" Background="#0E3D7A">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>
                <Border Grid.Row="0" Background="#0A2E5E" Padding="12,10">
                    <TextBlock Text="SECTIONS" Foreground="#A8C8F0"
                               FontSize="10" FontWeight="Bold"/>
                </Border>
                    <ListBox Name="WUNav" Grid.Row="1" Background="Transparent" BorderThickness="0"
                             Foreground="White" FontSize="13"
                             ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                        <ListBox.Resources>
                            <Style TargetType="ListBoxItem">
                                <Setter Property="Padding" Value="14,9"/>
                                <Setter Property="Cursor" Value="Hand"/>
                                <Setter Property="Template">
                                    <Setter.Value>
                                        <ControlTemplate TargetType="ListBoxItem">
                                            <Border Name="Bd" Background="Transparent"
                                                    Padding="{TemplateBinding Padding}"
                                                    BorderThickness="0,0,0,1" BorderBrush="#1E4A8A">
                                                <ContentPresenter/>
                                            </Border>
                                            <ControlTemplate.Triggers>
                                                <Trigger Property="IsMouseOver" Value="True">
                                                    <Setter TargetName="Bd" Property="Background" Value="#1A5CA0"/>
                                                </Trigger>
                                                <Trigger Property="IsSelected" Value="True">
                                                    <Setter TargetName="Bd" Property="Background" Value="#0F4A8A"/>
                                                    <Setter Property="FontWeight" Value="SemiBold"/>
                                                </Trigger>
                                            </ControlTemplate.Triggers>
                                        </ControlTemplate>
                                    </Setter.Value>
                                </Setter>
                            </Style>
                        </ListBox.Resources>
                        <ListBoxItem Content="Update Logs"/>
                        <ListBoxItem Content="Feature Readiness"/>
                        <ListBoxItem Content="WU Policies"/>
                        <ListBoxItem Content="Services"/>
                        <ListBoxItem Content="Delivery Optimization"/>
                    </ListBox>
            </Grid><!-- end left nav Grid -->

            <!-- ── Right content area ─────────────────────────────────────── -->
            <Grid Grid.Column="1">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>

                <!-- Summary strip (inside right column, matching Event Log Hub) -->
                <Border Grid.Row="0" Background="White" BorderBrush="#D0D0D0"
                        BorderThickness="1" CornerRadius="4" Margin="12,10,12,0" Padding="12,10">
                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>
                        <StackPanel Grid.Column="0" Margin="0,0,10,0">
                            <TextBlock Text="Health"          FontSize="11" Foreground="#666"/>
                            <TextBlock Name="SumService"      FontSize="13" FontWeight="SemiBold" TextWrapping="Wrap" Foreground="#222" Cursor="Hand" TextDecorations="Underline"/>
                        </StackPanel>
                        <StackPanel Grid.Column="1" Margin="0,0,10,0">
                            <TextBlock Text="Last Scan"       FontSize="11" Foreground="#666"/>
                            <TextBlock Name="SumScan"         FontSize="13" FontWeight="SemiBold" TextWrapping="Wrap" Foreground="#222"/>
                        </StackPanel>
                        <StackPanel Grid.Column="2" Margin="0,0,10,0">
                            <TextBlock Text="Last Download"   FontSize="11" Foreground="#666"/>
                            <TextBlock Name="SumDownload"     FontSize="13" FontWeight="SemiBold" TextWrapping="Wrap" Foreground="#222"/>
                        </StackPanel>
                        <StackPanel Grid.Column="3" Margin="0,0,10,0">
                            <TextBlock Text="Last Install"    FontSize="11" Foreground="#666"/>
                            <TextBlock Name="SumInstall"      FontSize="13" FontWeight="SemiBold" TextWrapping="Wrap" Foreground="#222"/>
                        </StackPanel>
                        <StackPanel Grid.Column="4">
                            <TextBlock Text="Pending Updates" FontSize="11" Foreground="#666"/>
                            <TextBlock Name="SumPending"      FontSize="13" FontWeight="SemiBold" TextWrapping="Wrap" Foreground="#222"/>
                        </StackPanel>
                    </Grid>
                </Border>

                <!-- Page container (all pages stacked, visibility-swapped by code) -->
                <Grid Grid.Row="1" Margin="0,8,0,0">

                <!-- PAGE 0: Update Logs -->
                <Grid Name="PageLogs" Visibility="Visible">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <Border Grid.Row="0" Background="#E8E8E8" BorderBrush="#D0D0D0"
                            BorderThickness="0,0,0,1" Margin="12,8,12,0" Padding="8,6">
                        <WrapPanel>
                            <TextBlock Text="Type:" VerticalAlignment="Center" Margin="0,0,6,0" Foreground="#333"/>
                            <ComboBox Name="FilterType" Width="140" Margin="0,0,14,0" SelectedIndex="0">
                                <ComboBoxItem Content="All"/>
                                <ComboBoxItem Content="Installed"/>
                                <ComboBoxItem Content="Install Failed"/>
                                <ComboBoxItem Content="Reboot Required"/>
                                <ComboBoxItem Content="Downloaded"/>
                                <ComboBoxItem Content="Scan Completed"/>
                            </ComboBox>
                            <TextBlock Text="Source:" VerticalAlignment="Center" Margin="0,0,6,0" Foreground="#333"/>
                            <ComboBox Name="FilterSource" Width="110" Margin="0,0,14,0" SelectedIndex="0">
                                <ComboBoxItem Content="All"/>
                                <ComboBoxItem Content="Setup"/>
                                <ComboBoxItem Content="WU Client"/>
                            </ComboBox>
                            <TextBlock Text="Search:" VerticalAlignment="Center" Margin="0,0,6,0" Foreground="#333"/>
                            <TextBox Name="FilterSearch" Width="180" Margin="0,0,12,0"
                                     VerticalContentAlignment="Center" Padding="4,2"/>
                            <Button Name="ApplyFilter" Content="Apply" Padding="10,3" Margin="0,0,6,0"/>
                            <Button Name="ClearFilter" Content="Clear" Padding="10,3"/>
                        </WrapPanel>
                    </Border>
                    <ListView Name="HistoryList" Grid.Row="1" Margin="12,0,12,0"
                              BorderBrush="#CCC" BorderThickness="1"
                              FontFamily="Consolas" FontSize="11"
                              VirtualizingPanel.IsVirtualizing="True"
                              VirtualizingPanel.VirtualizationMode="Recycling"
                              ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                        <ListView.View>
                            <GridView>
                                <GridViewColumn Header="Time"   Width="130" DisplayMemberBinding="{Binding Time}"/>
                                <GridViewColumn Header="Source" Width="80"  DisplayMemberBinding="{Binding Source}"/>
                                <GridViewColumn Header="Type"   Width="120" DisplayMemberBinding="{Binding Type}"/>
                                <GridViewColumn Header="KB"     Width="80"  DisplayMemberBinding="{Binding KB}"/>
                                <GridViewColumn Header="Update" Width="580" DisplayMemberBinding="{Binding Title}"/>
                                <GridViewColumn Header="Error"  Width="90"  DisplayMemberBinding="{Binding ErrorCode}"/>
                            </GridView>
                        </ListView.View>
                        <ListView.ItemContainerStyle>
                            <Style TargetType="ListViewItem">
                                <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
                                <Setter Property="Padding" Value="0"/>
                                <Setter Property="Margin" Value="0"/>
                                <Setter Property="Template">
                                    <Setter.Value>
                                        <ControlTemplate TargetType="ListViewItem">
                                            <Border Background="{TemplateBinding Background}"
                                                    BorderBrush="{TemplateBinding BorderBrush}"
                                                    BorderThickness="{TemplateBinding BorderThickness}">
                                                <StackPanel>
                                                    <GridViewRowPresenter
                                                        Columns="{Binding Path=View.Columns, RelativeSource={RelativeSource AncestorType=ListView}}"
                                                        Content="{TemplateBinding Content}"
                                                        Margin="0,3,0,3"/>
                                                    <Border x:Name="expandPanel"
                                                            Visibility="Collapsed"
                                                            Margin="4,0,4,6" Background="#F7F9FF"
                                                            BorderBrush="#BFD0F0" BorderThickness="0,1,0,0"
                                                            Padding="8,6">
                                                        <TextBlock Text="{Binding ToolTip}" FontFamily="Consolas"
                                                                   FontSize="11" Foreground="#1A1A2E"
                                                                   TextWrapping="Wrap"/>
                                                    </Border>
                                                </StackPanel>
                                            </Border>
                                            <ControlTemplate.Triggers>
                                                <Trigger Property="IsSelected" Value="True">
                                                    <Setter Property="Background" Value="#E8F0FE"/>
                                                    <Setter TargetName="expandPanel" Property="Visibility" Value="Visible"/>
                                                </Trigger>
                                                <Trigger Property="IsMouseOver" Value="True">
                                                    <Setter Property="Background" Value="#F0F4FF"/>
                                                </Trigger>
                                            </ControlTemplate.Triggers>
                                        </ControlTemplate>
                                    </Setter.Value>
                                </Setter>
                                <Style.Triggers>
                                    <DataTrigger Binding="{Binding Type}" Value="Install Failed">
                                        <Setter Property="Foreground" Value="#C42B1C"/>
                                        <Setter Property="FontWeight" Value="SemiBold"/>
                                    </DataTrigger>
                                    <DataTrigger Binding="{Binding Type}" Value="Installed">
                                        <Setter Property="Foreground" Value="#107C10"/>
                                    </DataTrigger>
                                    <DataTrigger Binding="{Binding Type}" Value="Reboot Required">
                                        <Setter Property="Foreground" Value="#9D5D00"/>
                                        <Setter Property="FontWeight" Value="SemiBold"/>
                                    </DataTrigger>
                                    <DataTrigger Binding="{Binding Type}" Value="Downloaded">
                                        <Setter Property="Foreground" Value="#005FB8"/>
                                    </DataTrigger>
                                </Style.Triggers>
                            </Style>
                        </ListView.ItemContainerStyle>
                    </ListView>
                </Grid>

                <!-- PAGE 1: Feature Update Readiness -->
                <Grid Name="PageReadiness" Visibility="Collapsed">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <ListView Name="ReadinessList" Grid.Row="0" Margin="12,0,12,0"
                              BorderBrush="#CCC" BorderThickness="1"
                              FontFamily="Consolas" FontSize="11"
                              ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                              ItemContainerStyle="{StaticResource ReadRow}">
                        <ListView.View>
                            <GridView>
                                <GridViewColumn Header="Channel"       Width="110" DisplayMemberBinding="{Binding Channel}"/>
                                <GridViewColumn Header="Target"        Width="80"  DisplayMemberBinding="{Binding TargetVersion}"/>
                                <GridViewColumn Header="Build"         Width="60"  DisplayMemberBinding="{Binding TargetBuild}"/>
                                <GridViewColumn Header="Status"        Width="120" DisplayMemberBinding="{Binding Status}"/>
                                <GridViewColumn Header="Block Reason"  Width="220" DisplayMemberBinding="{Binding BlockReason}"/>
                                <GridViewColumn Header="Failed Prereqs" Width="220" DisplayMemberBinding="{Binding FailedPrereqs}"/>
                                <GridViewColumn Header="Assessed"      Width="130" DisplayMemberBinding="{Binding Assessed}"/>
                                <GridViewColumn Header="Data Expiry"   Width="100" DisplayMemberBinding="{Binding DataExpiry}"/>
                            </GridView>
                        </ListView.View>
                    </ListView>
                    <Border Grid.Row="1" Background="#FFF8E5" BorderBrush="#F0C060"
                            BorderThickness="1" CornerRadius="3" Margin="12,6,12,6" Padding="8,5">
                        <TextBlock TextWrapping="Wrap" FontSize="11" Foreground="#7A4F00">
                            Safeguard Holds are set by Microsoft when a known driver/app incompatibility is detected.
                            The device will not receive the feature update until the hold is lifted — this is by design.
                        </TextBlock>
                    </Border>
                </Grid>

                <!-- PAGE 2: WU Policy Configurations -->
                <Grid Name="PagePolicies" Visibility="Collapsed">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <ListView Name="PolicyList" Grid.Row="0" Margin="12,0,12,0"
                              BorderBrush="#CCC" BorderThickness="1"
                              FontFamily="Consolas" FontSize="11"
                              VirtualizingPanel.IsVirtualizing="True"
                              VirtualizingPanel.VirtualizationMode="Recycling"
                              ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                        <ListView.View>
                            <GridView>
                                <GridViewColumn Header="Policy" Width="260" DisplayMemberBinding="{Binding Policy}"/>
                                <GridViewColumn Header="Value"  Width="280" DisplayMemberBinding="{Binding Value}"/>
                                <GridViewColumn Header="Source" Width="130" DisplayMemberBinding="{Binding Source}"/>
                            </GridView>
                        </ListView.View>
                    </ListView>
                    <Border Grid.Row="1" Background="#FFF8E5" BorderBrush="#F0C060"
                            BorderThickness="1" CornerRadius="3" Margin="12,6,12,6" Padding="8,5">
                        <TextBlock TextWrapping="Wrap" FontSize="11" Foreground="#7A4F00">
                            Only policies explicitly configured via MDM/Intune or Group Policy are shown — missing entries use the OS built-in default.
                            A paused or heavily deferred device may appear compliant in Intune but never install updates.
                        </TextBlock>
                    </Border>
                </Grid>

                <!-- PAGE 3: Services -->
                <Grid Name="PageServices" Visibility="Collapsed">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <ListView Name="ServiceList" Grid.Row="0" Margin="12,0,12,0"
                              BorderBrush="#CCC" BorderThickness="1"
                              FontFamily="Segoe UI" FontSize="12"
                              ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                        <ListView.View>
                            <GridView>
                                <GridViewColumn Header="Service"        Width="220" DisplayMemberBinding="{Binding Display}"/>
                                <GridViewColumn Header="Name"           Width="140" DisplayMemberBinding="{Binding Name}"/>
                                <GridViewColumn Header="Status"         Width="90"  DisplayMemberBinding="{Binding Status}"/>
                                <GridViewColumn Header="Start Type"     Width="120" DisplayMemberBinding="{Binding StartType}"/>
                                <GridViewColumn Header="Expected"       Width="120" DisplayMemberBinding="{Binding Expected}"/>
                                <GridViewColumn Header="Health"         Width="80"  DisplayMemberBinding="{Binding HealthLabel}"/>
                            </GridView>
                        </ListView.View>
                    </ListView>
                    <Border Grid.Row="1" Background="#FFF8E5" BorderBrush="#F0C060"
                            BorderThickness="1" CornerRadius="3" Margin="12,6,12,6" Padding="8,5">
                        <TextBlock TextWrapping="Wrap" FontSize="11" Foreground="#7A4F00">
                            Most WU services (wuauserv, BITS, msiserver, TrustedInstaller) have a Manual start type and are started on demand — it is normal for them to be Stopped at idle.
                            A service is marked unhealthy only if its startup type is Disabled or unexpected for correct WU operation.
                        </TextBlock>
                    </Border>
                </Grid>

                <!-- PAGE 4: Delivery Optimization -->
                <Grid Name="PageDO" Visibility="Collapsed">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <!-- DO inner left nav -->
                    <Grid Grid.Row="0">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="160"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>
                        <Border Grid.Column="0" Background="#1A1A2E" CornerRadius="0">
                            <DockPanel>
                                <Border DockPanel.Dock="Top" Background="#12122A" Padding="10,8">
                                    <TextBlock Text="DO SECTIONS" Foreground="#8898C8"
                                               FontSize="10" FontWeight="Bold"/>
                                </Border>
                                <ListBox Name="DONav" Background="Transparent" BorderThickness="0"
                                         Foreground="White" FontSize="12" Margin="0,4,0,4">
                                    <ListBox.Resources>
                                        <Style TargetType="ListBoxItem">
                                            <Setter Property="Padding" Value="12,8"/>
                                            <Setter Property="Cursor" Value="Hand"/>
                                            <Setter Property="Template">
                                                <Setter.Value>
                                                    <ControlTemplate TargetType="ListBoxItem">
                                                        <Border Name="Bd" Background="Transparent"
                                                                Padding="{TemplateBinding Padding}">
                                                            <ContentPresenter/>
                                                        </Border>
                                                        <ControlTemplate.Triggers>
                                                            <Trigger Property="IsMouseOver" Value="True">
                                                                <Setter TargetName="Bd" Property="Background" Value="#2A2A4E"/>
                                                            </Trigger>
                                                            <Trigger Property="IsSelected" Value="True">
                                                                <Setter TargetName="Bd" Property="Background" Value="#1E1E3C"/>
                                                                <Setter Property="FontWeight" Value="SemiBold"/>
                                                            </Trigger>
                                                        </ControlTemplate.Triggers>
                                                    </ControlTemplate>
                                                </Setter.Value>
                                            </Setter>
                                        </Style>
                                    </ListBox.Resources>
                                    <ListBoxItem Content="Transfer Log"/>
                                    <ListBoxItem Content="Statistics"/>
                                    <ListBoxItem Content="DO Policies"/>
                                </ListBox>
                            </DockPanel>
                        </Border>
                        <Border Grid.Column="1" Background="White">
                            <!-- DO Transfer Log -->
                            <ListView Name="DOTransferList" Visibility="Visible" Margin="0"
                                      BorderBrush="#CCC" BorderThickness="1"
                                      FontFamily="Consolas" FontSize="11"
                                      VirtualizingPanel.IsVirtualizing="True"
                                      VirtualizingPanel.VirtualizationMode="Recycling">
                                <ListView.View>
                                    <GridView>
                                        <GridViewColumn Header="Time"   Width="130" DisplayMemberBinding="{Binding Time}"/>
                                        <GridViewColumn Header="Job"    Width="360" DisplayMemberBinding="{Binding Job}"/>
                                        <GridViewColumn Header="Size"   Width="90"  DisplayMemberBinding="{Binding Size}"/>
                                        <GridViewColumn Header="Status" Width="140" DisplayMemberBinding="{Binding Status}"/>
                                    </GridView>
                                </ListView.View>
                            </ListView>
                        </Border>
                        <!-- DO Statistics (overlaid, swapped by code) -->
                        <Border Grid.Column="1" Background="White" Name="DOStatsPage" Visibility="Collapsed">
                            <ScrollViewer VerticalScrollBarVisibility="Auto">
                                <StackPanel Margin="14,12,14,12">
                                    <TextBlock Text="Current Status" FontSize="13" FontWeight="SemiBold" Margin="0,0,0,6"/>
                                    <StackPanel Name="DOStatsPanel" Margin="0,0,0,14"/>
                                    <TextBlock Text="This Month" FontSize="13" FontWeight="SemiBold" Margin="0,0,0,6"/>
                                    <StackPanel Name="DOMonthPanel" Margin="0,0,0,14"/>
                                    <TextBlock Text="Peering Efficiency (Log Analysis)" FontSize="13" FontWeight="SemiBold" Margin="0,0,0,6"/>
                                    <StackPanel Name="DOAnalysisPanel" Margin="0,0,0,8"/>
                                </StackPanel>
                            </ScrollViewer>
                        </Border>
                        <!-- DO Policies (overlaid, swapped by code) -->
                        <Grid Grid.Column="1" Background="White" Name="DOPoliciesPage" Visibility="Collapsed">
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>
                            <TextBlock Grid.Row="0" TextWrapping="Wrap" FontSize="11" Foreground="#555"
                                       Margin="12,6,12,4">
                                Only policies explicitly configured via MDM/Intune or Group Policy are shown.
                                Missing entries are not configured — the OS uses its built-in default.
                            </TextBlock>
                            <ListView Grid.Row="1" Name="DOPoliciesList" Margin="0"
                                      BorderBrush="#CCC" BorderThickness="1"
                                      FontFamily="Consolas" FontSize="11"
                                      VirtualizingPanel.IsVirtualizing="True"
                                      VirtualizingPanel.VirtualizationMode="Recycling">
                                <ListView.View>
                                    <GridView>
                                        <GridViewColumn Header="Policy" Width="230" DisplayMemberBinding="{Binding Policy}"/>
                                        <GridViewColumn Header="Value"  Width="240" DisplayMemberBinding="{Binding Value}"/>
                                        <GridViewColumn Header="Source" Width="130" DisplayMemberBinding="{Binding Source}"/>
                                    </GridView>
                                </ListView.View>
                            </ListView>
                        </Grid>
                    </Grid>
                    <Border Grid.Row="1" Background="#FFF8E5" BorderBrush="#F0C060" BorderThickness="1"
                            CornerRadius="3" Padding="8,5" Margin="12,6,12,6">
                        <TextBlock TextWrapping="Wrap" FontSize="11" Foreground="#7A4F00">
                            Transfer Log shows completed BITS jobs (source: Bits-Client/Operational, event 4). Download Mode 2 (Group) peers within a group defined by the Group ID Source policy — e.g. DHCP Option 234, AD Site, DNS Suffix, or Entra ID Tenant.
                        </TextBlock>
                    </Border>
                </Grid><!-- end PageDO -->

                </Grid><!-- end page container Grid -->
            </Grid><!-- end right column Grid -->
        </Grid><!-- end body Grid -->

        <!-- Footer -->
        <Border Grid.Row="2" Background="#E8E8E8" BorderBrush="#D0D0D0"
                BorderThickness="0,1,0,0" Padding="12,8">
            <DockPanel LastChildFill="False">
                <Button Name="PendingBtn" Content="Show Pending Updates" Padding="14,4" DockPanel.Dock="Left"/>
                <TextBlock Name="StatusBar" VerticalAlignment="Center" Margin="12,0,0,0"
                           FontSize="11" Foreground="#555" DockPanel.Dock="Left"/>
            </DockPanel>
        </Border>
    </Grid>
</Window>
'@

    # ── Apply theme colours ──────────────────────────────────────────────────
    $xamlStr = $xamlStr.Replace('#0067C0', $themeTitle)
    $xamlStr = $xamlStr.Replace('#0E3D7A', $themeSidebar)
    $xamlStr = $xamlStr.Replace('#0A2E5E', $themeSection)
    $xamlStr = $xamlStr.Replace('#1A7DD4', $minHover)
    $xamlStr = $xamlStr.Replace('#0050A0', $minPressed)
    $xamlStr = $xamlStr.Replace('#1E4A8A', $navBorder)
    $xamlStr = $xamlStr.Replace('#1A5CA0', $navHover)
    $xamlStr = $xamlStr.Replace('#0F4A8A', $navSelected)
    [xml]$xaml = $xamlStr

    $reader  = [System.Xml.XmlNodeReader]::new($xaml)
    $window  = [Windows.Markup.XamlReader]::Load($reader)
    Register-WpfRenderFix $window
    $bc      = [System.Windows.Media.BrushConverter]::new()
    $green   = $bc.ConvertFromString('#107C10')
    $red     = $bc.ConvertFromString('#C42B1C')
    $orange  = $bc.ConvertFromString('#9D5D00')

    # ── Summary strip ──────────────────────────────────────────────────────────
    $isHealthy = $collected['svcHealthy']
    $svcLbl = $window.FindName('SumService')
    $svcLbl.Text       = if ($isHealthy) { 'Healthy' } else { 'Unhealthy' }
    $svcLbl.Foreground = if ($isHealthy) { $green } else { $red }
    $window.FindName('SumScan').Text     = $collected['lastScan']
    $window.FindName('SumDownload').Text = $collected['lastDownload']
    $window.FindName('SumInstall').Text  = $collected['lastInstall']
    $pendCount = @($collected['pending'] | Where-Object { $_ }).Count
    $pendLbl   = $window.FindName('SumPending')
    $pendLbl.Text       = $pendCount
    $pendLbl.Foreground = if ($pendCount -gt 0) { $orange } else { $green }

    # ── Services ──────────────────────────────────────────────────────────────
    $svcList = $window.FindName('ServiceList')
    foreach ($s in $collected['services']) {
        $s | Add-Member -NotePropertyName HealthLabel -NotePropertyValue (if ($s.Healthy) { 'OK' } else { 'Issue' }) -Force
        $svcList.Items.Add($s) | Out-Null
    }

    # ── WUfB Policies ─────────────────────────────────────────────────────────
    $polList = $window.FindName('PolicyList')
    if ($collected['policies']) {
        foreach ($row in $collected['policies']) {
            $polList.Items.Add($row) | Out-Null
        }
    } else {
        $polList.Items.Add([PSCustomObject]@{ Policy='Status'; Value='No WU policies found in MDM or Group Policy'; Source='—' }) | Out-Null
    }

    # ── Feature Update Readiness ──────────────────────────────────────────────
    $readList = $window.FindName('ReadinessList')
    if ($collected['readiness'].Count -gt 0) {
        foreach ($r in $collected['readiness']) { $readList.Items.Add($r) | Out-Null }
    } else {
        $readList.Items.Add([PSCustomObject]@{
            Channel='N/A'; TargetVersion='N/A'; TargetBuild='N/A'
            Status='Not available'; BlockReason=''; FailedPrereqs=''; Assessed=''; DataExpiry=''
        }) | Out-Null
    }

    # ── Delivery Optimization ─────────────────────────────────────────────────
    $addKV = {
        param($panel, $label, $value)
        $sp = [System.Windows.Controls.StackPanel]::new()
        $sp.Orientation = 'Horizontal'
        $sp.Margin      = [System.Windows.Thickness]::new(0,0,0,4)
        $lbl = [System.Windows.Controls.TextBlock]::new()
        $lbl.Text       = "${label}:"
        $lbl.FontWeight = [System.Windows.FontWeights]::SemiBold
        $lbl.Width      = 260
        $lbl.Foreground = [System.Windows.Media.Brushes]::DimGray
        $lbl.FontSize   = 12
        $val = [System.Windows.Controls.TextBlock]::new()
        $val.Text        = [string]$value
        $val.TextWrapping = 'Wrap'
        $val.MaxWidth    = 400
        $val.FontSize    = 12
        [void]$sp.Children.Add($lbl)
        [void]$sp.Children.Add($val)
        [void]$panel.Children.Add($sp)
    }
    $doStatsPanel    = $window.FindName('DOStatsPanel')
    $doMonthPanel    = $window.FindName('DOMonthPanel')
    $doAnalysisPanel = $window.FindName('DOAnalysisPanel')
    $doPoliciesList  = $window.FindName('DOPoliciesList')
    foreach ($kv in $collected['doStats'].GetEnumerator())    { & $addKV $doStatsPanel    $kv.Key $kv.Value }
    foreach ($kv in $collected['doMonth'].GetEnumerator())    { & $addKV $doMonthPanel    $kv.Key $kv.Value }
    if ($collected['doAnalysis']) {
        foreach ($kv in $collected['doAnalysis'].GetEnumerator()) { & $addKV $doAnalysisPanel $kv.Key $kv.Value }
    } else {
        & $addKV $doAnalysisPanel 'Status' 'No analysis data available'
    }
    if ($collected['doPolicies']) {
        foreach ($row in $collected['doPolicies']) { $doPoliciesList.Items.Add($row) | Out-Null }
    } else {
        $doPoliciesList.Items.Add([PSCustomObject]@{ Policy='Status'; Value='No DO policies found in MDM or Group Policy'; Source='—' }) | Out-Null
    }
    # ── DO Transfer Log ───────────────────────────────────────────────────────
    $doTransferList = $window.FindName('DOTransferList')
    if ($collected['doTransfers'] -and $collected['doTransfers'].Count -gt 0) {
        foreach ($t in $collected['doTransfers']) { $doTransferList.Items.Add($t) | Out-Null }
    } else {
        $doTransferList.Items.Add([PSCustomObject]@{
            Time   = '—'
            Job    = 'No completed BITS transfers found in event log'
            Size   = '—'
            Status = '—'
        }) | Out-Null
    }

    # ── Auto-fill last data column on ListViews to use remaining width ───────
    $registerFillColumn = {
        param([System.Windows.Controls.ListView] $lv, [int] $fillIndex)
        $lv.Add_SizeChanged({
            param($sender, $e)
            $gv = $sender.View
            if (-not $gv -or $gv.Columns.Count -eq 0) { return }
            $fixedWidth = 0
            for ($i = 0; $i -lt $gv.Columns.Count; $i++) {
                if ($i -ne $fillIndex) { $fixedWidth += $gv.Columns[$i].ActualWidth }
            }
            $available = $sender.ActualWidth - $fixedWidth - [System.Windows.SystemParameters]::VerticalScrollBarWidth - 4
            if ($available -gt 100) { $gv.Columns[$fillIndex].Width = $available }
        }.GetNewClosure())
    }
    $histListCtrl     = $window.FindName('HistoryList')
    $readinessCtrl    = $window.FindName('ReadinessList')
    $policyCtrl       = $window.FindName('PolicyList')
    $serviceCtrl      = $window.FindName('ServiceList')
    & $registerFillColumn $histListCtrl   4   # Update column
    & $registerFillColumn $readinessCtrl  4   # Block Reason column
    & $registerFillColumn $policyCtrl     1   # Value column
    & $registerFillColumn $serviceCtrl    0   # Service column

    # ── Update History (Logs page) ────────────────────────────────────────────
    $histList     = $window.FindName('HistoryList')
    $statusBar    = $window.FindName('StatusBar')
    $filterType   = $window.FindName('FilterType')
    $filterSource = $window.FindName('FilterSource')
    $filterSearch = $window.FindName('FilterSearch')
    $applyFilter  = $window.FindName('ApplyFilter')
    $clearFilter  = $window.FindName('ClearFilter')
    $allHistory   = $collected['history']

    $loadHistory = {
        $histList.Items.Clear()
        $tf = ($filterType.SelectedItem).Content
        $sf = ($filterSource.SelectedItem).Content
        $kw = $filterSearch.Text.Trim()
        $filtered = $allHistory
        if ($tf -ne 'All')  { $filtered = $filtered | Where-Object { $_.Type   -eq $tf } }
        if ($sf -ne 'All')  { $filtered = $filtered | Where-Object { $_.Source -eq $sf } }
        if ($kw -ne '')     { $filtered = $filtered | Where-Object { $_.Title -like "*$kw*" -or $_.KB -like "*$kw*" } }
        foreach ($row in $filtered) {
            $parts = @()
            if ($row.Title)      { $parts += $row.Title }
            if ($row.Version)    { $parts += "Version   : $($row.Version)" }
            if ($row.ClientId)   { $parts += "Client ID : $($row.ClientId)" }
            if ($row.UpdateGuid) { $parts += "GUID      : $($row.UpdateGuid)" }
            if ($row.ErrorCode)  { $parts += "Error     : $($row.ErrorCode)" }
            if ($row.RawMessage) { $parts += ''; $parts += $row.RawMessage }
            $row | Add-Member -NotePropertyName ToolTip -NotePropertyValue (($parts -join "`n").Trim()) -Force
            $histList.Items.Add($row) | Out-Null
        }
        $statusBar.Text = "$($histList.Items.Count) event(s) shown."
        if ($histList.Items.Count -gt 0) {
            $histList.ScrollIntoView($histList.Items[$histList.Items.Count - 1])
        }
    }

    # ── Health click — navigate to Services page ─────────────────────────────
    $svcLbl.Add_MouseLeftButtonDown({ $wuNav.SelectedIndex = 3 })

    # ── Pending updates popup ─────────────────────────────────────────────────
    $showPending = {
        $pending = $collected['pending']
        if ($pending.Count -eq 0) {
            Show-WpfDialog -Heading 'Pending Updates' -Message 'No pending updates found.' -Type 'Information'
            return
        }
        $pendXamlStr = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="Pending Updates" Width="820" Height="420"
        WindowStartupLocation="CenterOwner" WindowStyle="None" Background="#F3F3F3">
    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <Border Grid.Row="0" Background="#0067C0" Padding="12,8" Name="PTitleBar">
            <TextBlock Text="Pending Updates" Foreground="White" FontSize="13" FontWeight="SemiBold"/>
        </Border>
        <ListView Name="PendingList" Grid.Row="1" Margin="0">
            <ListView.View>
                <GridView>
                    <GridViewColumn Header="KB"        Width="90"  DisplayMemberBinding="{Binding KB}"/>
                    <GridViewColumn Header="Category"  Width="160" DisplayMemberBinding="{Binding Category}"/>
                    <GridViewColumn Header="Size (MB)" Width="90"  DisplayMemberBinding="{Binding Size}"/>
                    <GridViewColumn Header="Title"     Width="440" DisplayMemberBinding="{Binding Title}"/>
                </GridView>
            </ListView.View>
        </ListView>
        <Border Grid.Row="2" Background="#E8E8E8" BorderBrush="#D0D0D0"
                BorderThickness="0,1,0,0" Padding="10,8">
            <Button Name="PCloseBtn" Content="Close" Width="80"
                    HorizontalAlignment="Right" IsCancel="True"/>
        </Border>
    </Grid>
</Window>
'@
        $pendXamlStr = $pendXamlStr.Replace('#0067C0', $themeTitle)
        [xml]$pendXaml = $pendXamlStr
        $pReader = [System.Xml.XmlNodeReader]::new($pendXaml)
        $pWindow = [Windows.Markup.XamlReader]::Load($pReader)
        Register-WpfRenderFix $pWindow
        $pWindow.Owner = $window
        $pList = $pWindow.FindName('PendingList')
        foreach ($u in $pending) { $pList.Items.Add($u) | Out-Null }
        $pWindow.FindName('PTitleBar').Add_MouseLeftButtonDown({ $pWindow.DragMove() })
        $pWindow.FindName('PCloseBtn').Add_Click({ $pWindow.Close() })
        $pWindow.ShowDialog() | Out-Null
    }

    # ── Left nav: page switching ──────────────────────────────────────────────
    $wuNav       = $window.FindName('WUNav')
    $doNav       = $window.FindName('DONav')
    $pageLogs    = $window.FindName('PageLogs')
    $pageReady   = $window.FindName('PageReadiness')
    $pagePols    = $window.FindName('PagePolicies')
    $pageSvcs    = $window.FindName('PageServices')
    $pageDO      = $window.FindName('PageDO')
    $doXferList  = $window.FindName('DOTransferList')
    $doStatsPage = $window.FindName('DOStatsPage')
    $doPoliciesPage = $window.FindName('DOPoliciesPage')
    $allPages    = @($pageLogs, $pageReady, $pagePols, $pageSvcs, $pageDO)

    $showPage = {
        param($page)
        foreach ($p in $allPages) { $p.Visibility = 'Collapsed' }
        $page.Visibility = 'Visible'
    }

    $showDOPage = {
        param($idx)
        $doXferList.Visibility   = if ($idx -eq 0) { 'Visible' } else { 'Collapsed' }
        $doStatsPage.Visibility  = if ($idx -eq 1) { 'Visible' } else { 'Collapsed' }
        $doPoliciesPage.Visibility = if ($idx -eq 2) { 'Visible' } else { 'Collapsed' }
    }

    $wuNav.Add_SelectionChanged({
        $idx = $wuNav.SelectedIndex
        switch ($idx) {
            0 { & $showPage $pageLogs  }
            1 { & $showPage $pageReady }
            2 { & $showPage $pagePols  }
            3 { & $showPage $pageSvcs  }
            4 { & $showPage $pageDO; if ($doNav.SelectedIndex -lt 0) { $doNav.SelectedIndex = 0 } }
        }
    })

    $doNav.Add_SelectionChanged({
        & $showDOPage $doNav.SelectedIndex
    })

    # Default selection
    $wuNav.SelectedIndex = 0
    $doNav.SelectedIndex = 0

    # ── Wire up ────────────────────────────────────────────────────────────────
    $histList.Add_PreviewMouseLeftButtonDown({
        param($s, $e)
        $hit = $histList.InputHitTest($e.GetPosition($histList))
        $item = $hit
        while ($item -and $item -isnot [System.Windows.Controls.ListViewItem]) {
            $item = [System.Windows.Media.VisualTreeHelper]::GetParent($item)
        }
        if ($item -and $item.IsSelected) {
            $item.IsSelected = $false
            $e.Handled = $true
        }
    })
    $applyFilter.Add_Click({ & $loadHistory })
    $clearFilter.Add_Click({
        $filterType.SelectedIndex = 0; $filterSource.SelectedIndex = 0; $filterSearch.Text = ''
        & $loadHistory
    })
    $window.FindName('PendingBtn').Add_Click({ & $showPending })
    $window.FindName('MinimizeBtn').Add_Click({ $window.WindowState = 'Minimized' })
    $window.FindName('CloseWinBtn').Add_Click({ $window.Close() })
    $window.FindName('TitleBar').Add_MouseLeftButtonDown({ $window.DragMove() })
    $window.Add_ContentRendered({ & $loadHistory })

    $window.ShowDialog() | Out-Null
}
