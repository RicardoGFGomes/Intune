<#
.SYNOPSIS
    EDH Actions - Functions executed by each menu item.
#>

# ---------------------------------------------------------------------------
# Log Sources catalogue
# Add an entry here for every log folder you want to appear under Log Files.
# 'Label'  - the submenu heading shown in the UI
# 'Path'   - single folder path (string)
# 'Paths'  - multiple folder paths (array of hashtables with 'Label' + 'Path')
#            Use 'Paths' when a product spreads logs across more than one folder.
# ---------------------------------------------------------------------------
$Script:LogSources = @(
    @{
        Label = 'Intune Management Extension'
        Path  = "$env:ProgramData\Microsoft\IntuneManagementExtension\Logs"
    },
    @{
        Label = 'Elevated Privilege Management'
        Path  = "$env:ProgramFiles\Microsoft EPM Agent\Logs"
    },
    @{
        Label = 'Device Inventory Agent'
        Path  = "$env:ProgramFiles\Microsoft Device Inventory Agent\Logs"
    },
    @{
        Label = 'Configuration Manager Agent'
        Paths = @(
            @{ Label = 'CCM Logs';        Path = "$env:windir\ccm\logs" },
            @{ Label = 'CCMSetup Logs';   Path = "$env:windir\ccmsetup\logs" }
        )
    }
)

# ---------------------------------------------------------------------------
# WPF rendering fix for WindowStyle="None" windows.
# On VMs with Basic Display Adapter the initial paint may not reach the
# screen.  After the Loaded event completes we schedule a deferred
# Topmost toggle at Background priority — this forces DWM to fully
# recomposite the window surface.
# ---------------------------------------------------------------------------
function Register-WpfRenderFix {
    param([System.Windows.Window] $Window)
    $Window.Add_Loaded({
        $this.UpdateLayout()
        $this.InvalidateVisual()
        $w = $this
        $action = { $w.Topmost = $true; $w.Topmost = $false }.GetNewClosure()
        $this.Dispatcher.BeginInvoke(
            [System.Windows.Threading.DispatcherPriority]::Background,
            [Action]$action
        )
    })
}

function Show-WpfDialog {
    <#
    .SYNOPSIS
        Displays a reusable WPF message dialog.

    .PARAMETER Title
        The window title bar text.

    .PARAMETER Heading
        Bold heading text shown at the top of the dialog.

    .PARAMETER Message
        The body message shown below the heading.

    .PARAMETER Type
        The dialog type: 'Error', 'Warning', or 'Information'. Controls the accent colour. Defaults to 'Information'.
    #>
    param(
        [string] $Title   = 'Endpoint Diagnostics Hub',
        [string] $Heading = '',
        [string] $Message = '',
        [ValidateSet('Error', 'Warning', 'Information')]
        [string] $Type    = 'Information'
    )

    $themeAccent = if ($Script:Theme -eq 'topnav') { '#2E78D2' } else { '#0067C0' }
    $accentColour = switch ($Type) {
        'Error'       { '#C42B1C' }
        'Warning'     { '#9D5D00' }
        'Information' { $themeAccent }
    }

    $iconChar = switch ($Type) {
        'Error'       { '&#x2716;' }
        'Warning'     { '&#x26A0;' }
        'Information' { '&#x2139;' }
    }

    # Escape XML special characters in user-supplied strings
    # NOTE: Message is set via code-behind so that \n renders as real line breaks.
    $safeHeading = [System.Security.SecurityElement]::Escape($Heading)
    $safeTitle   = [System.Security.SecurityElement]::Escape($Title)

    $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$safeTitle"
        Width="460" SizeToContent="Height"
        WindowStartupLocation="CenterScreen"
        ResizeMode="NoResize"
        WindowStyle="None"
        AllowsTransparency="True" Background="Transparent">
    <Border Background="White" CornerRadius="8" Margin="16"
            BorderBrush="#E0E0E0" BorderThickness="1">
        <Border.Effect>
            <DropShadowEffect BlurRadius="20" ShadowDepth="4" Opacity="0.25" Color="#000000"/>
        </Border.Effect>
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <!-- Header with icon -->
            <Border Grid.Row="0" Padding="20,18,20,0" Name="TitleBar">
                <StackPanel Orientation="Horizontal">
                    <Border Width="36" Height="36" CornerRadius="18"
                            Background="$accentColour" Margin="0,0,14,0">
                        <TextBlock Text="$iconChar" Foreground="White"
                                   FontSize="18" HorizontalAlignment="Center"
                                   VerticalAlignment="Center"/>
                    </Border>
                    <StackPanel VerticalAlignment="Center">
                        <TextBlock Text="$safeHeading" FontWeight="SemiBold" FontSize="14"
                                   Foreground="#1A1A1A" TextWrapping="Wrap" MaxWidth="340"/>
                        <TextBlock Text="$safeTitle" FontSize="11"
                                   Foreground="#888888" Margin="0,2,0,0"/>
                    </StackPanel>
                </StackPanel>
            </Border>

            <!-- Body: Text set via code-behind to preserve newlines -->
            <TextBlock Grid.Row="1" Name="BodyText" TextWrapping="Wrap" VerticalAlignment="Top"
                       Foreground="#444444" FontSize="13"
                       Margin="20,12,20,0"/>

            <!-- Footer -->
            <Border Grid.Row="2" Padding="20,16">
                <Button Content="OK" Width="90" Height="32" HorizontalAlignment="Right"
                        IsDefault="True" IsCancel="True" Name="OkButton"
                        Background="$accentColour" Foreground="White" FontWeight="SemiBold"
                        BorderThickness="0" Cursor="Hand"/>
            </Border>
        </Grid>
    </Border>
</Window>
"@

    $reader = [System.Xml.XmlNodeReader]::new([xml] $xaml)
    $window = [Windows.Markup.XamlReader]::Load($reader)
    Register-WpfRenderFix $window

    $window.FindName('BodyText').Text = $Message
    $window.FindName('TitleBar').Add_MouseLeftButtonDown({ $window.DragMove() })
    $window.FindName('OkButton').Add_Click({ $window.Close() })

    $window.ShowDialog() | Out-Null
}

function Show-WpfConfirm {
    <#
    .SYNOPSIS
        Displays a reusable WPF Yes/No confirmation dialog.

    .PARAMETER Title
        The window title (not shown in the chrome, used for accessibility).

    .PARAMETER Heading
        Bold heading text shown at the top of the dialog.

    .PARAMETER Message
        The body message shown below the heading.

    .PARAMETER Type
        The dialog type: 'Error', 'Warning', or 'Information'. Controls the accent colour. Defaults to 'Warning'.

    .OUTPUTS
        $true if the user clicked Yes, $false if No.
    #>
    param(
        [string] $Title   = 'Endpoint Diagnostics Hub',
        [string] $Heading = '',
        [string] $Message = '',
        [ValidateSet('Error', 'Warning', 'Information')]
        [string] $Type    = 'Warning'
    )

    $themeAccent = if ($Script:Theme -eq 'topnav') { '#2E78D2' } else { '#0067C0' }
    $accentColour = switch ($Type) {
        'Error'       { '#C42B1C' }
        'Warning'     { '#9D5D00' }
        'Information' { $themeAccent }
    }

    $iconChar = switch ($Type) {
        'Error'       { '&#x2716;' }
        'Warning'     { '&#x26A0;' }
        'Information' { '&#x2139;' }
    }

    $safeHeading = [System.Security.SecurityElement]::Escape($Heading)
    $safeTitle   = [System.Security.SecurityElement]::Escape($Title)

    $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$safeTitle"
        Width="460" SizeToContent="Height"
        WindowStartupLocation="CenterScreen"
        ResizeMode="NoResize"
        WindowStyle="None"
        AllowsTransparency="True" Background="Transparent">
    <Border Background="White" CornerRadius="8" Margin="16"
            BorderBrush="#E0E0E0" BorderThickness="1">
        <Border.Effect>
            <DropShadowEffect BlurRadius="20" ShadowDepth="4" Opacity="0.25" Color="#000000"/>
        </Border.Effect>
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <!-- Header with icon -->
            <Border Grid.Row="0" Padding="20,18,20,0" Name="TitleBar">
                <StackPanel Orientation="Horizontal">
                    <Border Width="36" Height="36" CornerRadius="18"
                            Background="$accentColour" Margin="0,0,14,0">
                        <TextBlock Text="$iconChar" Foreground="White"
                                   FontSize="18" HorizontalAlignment="Center"
                                   VerticalAlignment="Center"/>
                    </Border>
                    <StackPanel VerticalAlignment="Center">
                        <TextBlock Text="$safeHeading" FontWeight="SemiBold" FontSize="14"
                                   Foreground="#1A1A1A" TextWrapping="Wrap" MaxWidth="340"/>
                        <TextBlock Text="$safeTitle" FontSize="11"
                                   Foreground="#888888" Margin="0,2,0,0"/>
                    </StackPanel>
                </StackPanel>
            </Border>

            <!-- Body: Text set via code-behind to preserve newlines -->
            <TextBlock Grid.Row="1" Name="BodyText" TextWrapping="Wrap" VerticalAlignment="Top"
                       Foreground="#444444" FontSize="13"
                       Margin="20,12,20,0"/>

            <!-- Footer -->
            <Border Grid.Row="2" Padding="20,16">
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                    <Button Content="Yes" Width="90" Height="32" Margin="0,0,8,0"
                            IsDefault="True" Name="YesButton"
                            Background="$accentColour" Foreground="White" FontWeight="SemiBold"
                            BorderThickness="0" Cursor="Hand"/>
                    <Button Content="No"  Width="90" Height="32"
                            IsCancel="True" Name="NoButton"
                            Background="#E5E5E5" Foreground="#333333"
                            BorderThickness="0" Cursor="Hand"/>
                </StackPanel>
            </Border>
        </Grid>
    </Border>
</Window>
"@

    $reader  = [System.Xml.XmlNodeReader]::new([xml] $xaml)
    $window  = [Windows.Markup.XamlReader]::Load($reader)
    Register-WpfRenderFix $window
    $window.Tag = $false

    $window.FindName('BodyText').Text = $Message
    $window.FindName('TitleBar').Add_MouseLeftButtonDown({ $window.DragMove() })
    $window.FindName('YesButton').Add_Click({ $window.Tag = $true;  $window.Close() })
    $window.FindName('NoButton').Add_Click({  $window.Tag = $false; $window.Close() })

    $window.ShowDialog() | Out-Null
    return $window.Tag
}

function Show-WpfProgress {
    <#
    .SYNOPSIS
        Displays a reusable WPF progress window that runs a task in the background.

    .DESCRIPTION
        Runs the provided ScriptBlock on a background Runspace while showing a
        progress bar and status label. The bar animates through each stage
        proportionally. On success it reaches 100% and auto-closes; on failure
        it closes and delegates to Show-WpfDialog.

    .PARAMETER Title
        The window title bar text.

    .PARAMETER Stages
        An ordered array of hashtables, each with:
            Label  - Status text shown while that stage is active.
            Weight - Relative weight used to distribute the 0-100 progress range.
        Example:
            @(
                @{ Label = 'Stopping service...'; Weight = 50 },
                @{ Label = 'Starting service...'; Weight = 50 }
            )

    .PARAMETER ScriptBlock
        The background work to execute. Receives a single argument: the Stages
        array (so it can report back which stage it has reached by index via the
        shared $stageIndex variable in the runspace).
        Must return a hashtable: @{ Success = $true/$false; Error = '' }

    .PARAMETER Variables
        Optional hashtable of additional variables to pass into the runspace.
        Example: @{ serviceName = 'IntuneManagementExtension' }

    .PARAMETER SuccessMessage
        Optional status text shown when the job completes successfully.
        Defaults to 'Completed successfully.'

    .PARAMETER AutoCloseDelay
        Milliseconds to wait before auto-closing the window on success.
        Defaults to 1500.
    #>
    param(
        [string]      $Title           = 'Endpoint Diagnostics Hub',
        [array]       $Stages          = @(@{ Label = 'Working...'; Weight = 100 }),
        [scriptblock] $ScriptBlock,
        [hashtable]   $Variables       = @{},
        [string]      $SuccessMessage  = 'Completed successfully.',
        [int]         $AutoCloseDelay  = 3500
    )

    # Pre-calculate the progress range boundaries for each stage
    $totalWeight   = ($Stages | Measure-Object -Property Weight -Sum).Sum
    $stageRanges   = @()   # array of [startPct, endPct] per stage
    $running       = 0
    foreach ($s in $Stages) {
        $share        = [Math]::Round(($s.Weight / $totalWeight) * 99)   # reserve last 1% for completion
        $stageRanges += @{ Start = $running; End = $running + $share }
        $running     += $share
    }

    # --- Build the progress window ---
    $safeTitle = [System.Security.SecurityElement]::Escape($Title)
    $progressAccent = if ($Script:Theme -eq 'topnav') { '#2E78D2' } else { '#0067C0' }
    $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$safeTitle"
        Width="460" SizeToContent="Height"
        WindowStartupLocation="CenterScreen"
        ResizeMode="NoResize"
        WindowStyle="None"
        AllowsTransparency="True" Background="Transparent">
    <Border Background="White" CornerRadius="8" Margin="16"
            BorderBrush="#E0E0E0" BorderThickness="1">
        <Border.Effect>
            <DropShadowEffect BlurRadius="20" ShadowDepth="4" Opacity="0.25" Color="#000000"/>
        </Border.Effect>
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <!-- Header with icon -->
            <Border Grid.Row="0" Padding="20,18,20,0" Name="TitleBar">
                <StackPanel Orientation="Horizontal">
                    <Border Width="36" Height="36" CornerRadius="18"
                            Background="$progressAccent" Margin="0,0,14,0">
                        <TextBlock Text="&#x2139;" Foreground="White"
                                   FontSize="18" HorizontalAlignment="Center"
                                   VerticalAlignment="Center"/>
                    </Border>
                    <StackPanel VerticalAlignment="Center">
                        <TextBlock Text="$safeTitle" FontWeight="SemiBold" FontSize="14"
                                   Foreground="#1A1A1A"/>
                        <TextBlock Text="Processing..." FontSize="11"
                                   Foreground="#888888" Margin="0,2,0,0"/>
                    </StackPanel>
                </StackPanel>
            </Border>

            <!-- Status + progress -->
            <TextBlock Grid.Row="1" Name="StatusText"
                       FontSize="13" TextWrapping="Wrap" Foreground="#444444"
                       Margin="20,14,20,4" Text="Preparing..."/>

            <ProgressBar Grid.Row="2" Name="ProgressBar"
                         Height="18" Minimum="0" Maximum="100" Value="0"
                         Margin="20,0,20,0"/>

            <TextBlock Grid.Row="3" Name="PercentText"
                       FontSize="11" HorizontalAlignment="Right" Foreground="#888888"
                       Margin="20,4,20,0" Text="0%"/>

            <!-- Inline error -->
            <TextBlock Grid.Row="4" Name="ErrorText"
                       FontSize="12" Foreground="#C42B1C" TextWrapping="Wrap"
                       Margin="20,8,20,0" Visibility="Collapsed"/>

            <!-- Footer -->
            <Border Grid.Row="5" Padding="20,16" Margin="0,6,0,0">
                <Button Name="CloseButton" Content="Close"
                        Width="90" Height="32" HorizontalAlignment="Right"
                        Background="$progressAccent" Foreground="White" FontWeight="SemiBold"
                        BorderThickness="0" Cursor="Hand"
                        Visibility="Collapsed"/>
            </Border>
        </Grid>
    </Border>
</Window>
"@

    $reader      = [System.Xml.XmlNodeReader]::new([xml] $xaml)
    $window      = [Windows.Markup.XamlReader]::Load($reader)
    Register-WpfRenderFix $window
    $statusText  = $window.FindName('StatusText')
    $progressBar = $window.FindName('ProgressBar')
    $percentText = $window.FindName('PercentText')
    $errorText   = $window.FindName('ErrorText')
    $closeButton = $window.FindName('CloseButton')

    $window.FindName('TitleBar').Add_MouseLeftButtonDown({ $window.DragMove() })
    $closeButton.Add_Click({ $window.Close() })

    $setProgress = {
        param([string]$Status, [int]$Percent)
        $statusText.Text   = $Status
        $progressBar.Value = $Percent
        $percentText.Text  = "$Percent%"
    }

    # --- Launch the background runspace ---
    $runspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $runspace.Open()

    # Shared state object — a reference type both the UI thread and the runspace can see
    $sharedState = [hashtable]::Synchronized(@{ StageIndex = 0 })
    $runspace.SessionStateProxy.SetVariable('sharedState', $sharedState)

    # Inject shared helpers — functions and trusted hashes are not inherited by runspaces
    $runspace.SessionStateProxy.SetVariable('Script:TrustedHashes', $Script:TrustedHashes)
    foreach ($kv in $Variables.GetEnumerator()) {
        $runspace.SessionStateProxy.SetVariable($kv.Key, $kv.Value)
    }

    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $runspace
    # Combine the Invoke-SecureDownload definition with the caller's script into one
    # pipeline so the function is available when the ScriptBlock runs.
    $combinedScript = "function Invoke-SecureDownload {`n$((Get-Command Invoke-SecureDownload).Definition)`n}`n& {`n$ScriptBlock`n}"
    $ps.AddScript($combinedScript) | Out-Null

    $asyncResult = $ps.BeginInvoke()

    # --- DispatcherTimer polls the job every 100 ms on the UI thread ---
    $tickElapsed = 0
    $timer          = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(100)

    $timer.Add_Tick({
        $tickElapsed++

        if (-not $asyncResult.IsCompleted) {
            # Read the stage index written by the background ScriptBlock
            $currentStage = $sharedState.StageIndex
            if ($currentStage -ge $stageRanges.Count) { $currentStage = $stageRanges.Count - 1 }

            $range      = $stageRanges[$currentStage]
            $stageLabel = $Stages[$currentStage].Label

            # Animate within the stage's range (2% per tick, capped at end - 1)
            $animated = [Math]::Min($range.End - 1, $range.Start + ($tickElapsed * 2))
            & $setProgress $stageLabel ([int]$animated)
            return
        }

        $timer.Stop()

        # Use -Last 1 to get the result hashtable regardless of any stray pipeline
        # output that earlier cmdlets (New-Item, etc.) may have emitted before it.
        $allOutput = $ps.EndInvoke($asyncResult)
        $jobResult = $allOutput | Where-Object { $_ -is [hashtable] -and $_.ContainsKey('Success') } | Select-Object -Last 1
        if ($null -eq $jobResult) { $jobResult = @{ Success = $false; Error = 'Background task returned no result.' } }
        $ps.Dispose()
        $runspace.Dispose()

        if ($jobResult.Success) {
            & $setProgress $SuccessMessage 100

            $capturedWindow      = $window
            $closeTimer          = New-Object System.Windows.Threading.DispatcherTimer
            $closeTimer.Interval = [TimeSpan]::FromMilliseconds($AutoCloseDelay)
            $closeTimer.Add_Tick({
                $closeTimer.Stop()
                $capturedWindow.Close()
            }.GetNewClosure())
            $closeTimer.Start()
        }
        else {
            # Show the error inline — keep the window open so the user can read it
            $statusText.Text                = 'Operation failed.'
            $progressBar.Foreground         = [System.Windows.Media.Brushes]::Firebrick
            $errorText.Text                 = $jobResult.Error
            $errorText.Visibility           = [System.Windows.Visibility]::Visible
            $closeButton.Visibility         = [System.Windows.Visibility]::Visible
        }
    })

    $window.Add_ContentRendered({ $timer.Start() })
    $window.ShowDialog() | Out-Null
}

# ---------------------------------------------------------------------------
# Tool Update Check & Update Flow
# ---------------------------------------------------------------------------

function Invoke-ToolUpdateCheck {
    <#
    .SYNOPSIS
        Checks all custom tools for available updates.
        Shows a "Checking..." dialog with an indeterminate progress bar while
        the check runs in a background runspace.  Returns an array of update
        entries (or an empty array).
    #>
    param(
        [Parameter(Mandatory)]
        [array] $Tools
    )

    $themeAccent = if ($Script:Theme -eq 'topnav') { '#2E78D2' } else { '#0067C0' }

    $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Endpoint Diagnostics Hub"
        Width="420" SizeToContent="Height"
        WindowStartupLocation="CenterScreen"
        ResizeMode="NoResize"
        WindowStyle="None"
        AllowsTransparency="True" Background="Transparent">
    <Border Background="White" CornerRadius="8" Margin="16"
            BorderBrush="#E0E0E0" BorderThickness="1">
        <Border.Effect>
            <DropShadowEffect BlurRadius="20" ShadowDepth="4" Opacity="0.25" Color="#000000"/>
        </Border.Effect>
        <StackPanel Margin="24,20">
            <StackPanel Orientation="Horizontal" Margin="0,0,0,14" Name="TitleBar">
                <Border Width="32" Height="32" CornerRadius="16"
                        Background="$themeAccent" Margin="0,0,12,0">
                    <TextBlock Text="&#x1F50D;" Foreground="White" FontSize="15"
                               HorizontalAlignment="Center" VerticalAlignment="Center"/>
                </Border>
                <TextBlock Text="Checking for updates..." FontWeight="SemiBold" FontSize="14"
                           Foreground="#1A1A1A" VerticalAlignment="Center"/>
            </StackPanel>
            <ProgressBar IsIndeterminate="True" Height="16" Margin="0,0,0,8"/>
            <TextBlock Name="CheckStatus" Text="Querying tool sources..." FontSize="11"
                       Foreground="#888" HorizontalAlignment="Center"/>
        </StackPanel>
    </Border>
</Window>
"@

    $reader  = [System.Xml.XmlNodeReader]::new([xml] $xaml)
    $window  = [Windows.Markup.XamlReader]::Load($reader)
    Register-WpfRenderFix $window

    $window.FindName('TitleBar').Add_MouseLeftButtonDown({ $window.DragMove() })

    # Synchronized list to collect results from the background runspace
    $updateResults = [System.Collections.ArrayList]::Synchronized(
        [System.Collections.ArrayList]::new()
    )

    # Background runspace for the check
    $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $rs.Open()
    $rs.SessionStateProxy.SetVariable('updates', $updateResults)
    $rs.SessionStateProxy.SetVariable('tools',   $Tools)

    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript({
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
        $headers = @{ 'User-Agent' = 'EDH/1.0'; 'Accept' = 'application/vnd.github+json' }

        foreach ($ct in $tools) {
            try {
                if ($ct.sourceType -eq 'GitHubRelease' -and $ct.repoUrl) {
                    $apiPath = $ct.repoUrl -replace '/$', '' -replace '^https://github\.com/', ''
                    $apiUrl  = "https://api.github.com/repos/$apiPath/releases/latest"
                    $release = Invoke-RestMethod -Uri $apiUrl -Headers $headers -ErrorAction Stop
                    $latestTag = $release.tag_name
                    if ($latestTag -and $ct.installedVersion -and $latestTag -ne $ct.installedVersion) {
                        [void]$updates.Add(@{
                            Name = $ct.name; SourceType = 'GitHubRelease'
                            Current = $ct.installedVersion; Latest = $latestTag
                        })
                    }
                }
                elseif ($ct.sourceType -eq 'GitHubFile' -and $ct.fileUrl) {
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
                                Name = $ct.name; SourceType = 'GitHubFile'
                                Current = $ct.installedCommitSha.Substring(0, 7)
                                Latest  = $contentsResp.sha.Substring(0, 7)
                            })
                        }
                    }
                }
                elseif ($ct.sourceType -eq 'PSGallery' -and $ct.scriptName) {
                    $latest = Find-Script -Name $ct.scriptName -ErrorAction SilentlyContinue
                    if ($latest -and $ct.installedVersion) {
                        $latestVer = $latest.Version.ToString()
                        if ($latestVer -ne $ct.installedVersion) {
                            [void]$updates.Add(@{
                                Name = $ct.name; SourceType = 'PSGallery'
                                Current = $ct.installedVersion; Latest = $latestVer
                            })
                        }
                    }
                }
            } catch {}
        }
    })

    $asyncResult = $ps.BeginInvoke()

    # Poll from the UI thread — close when done or after 15 seconds
    $timeout = [datetime]::Now.AddSeconds(15)
    $timer          = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(200)
    $timer.Add_Tick({
        if ($asyncResult.IsCompleted -or [datetime]::Now -ge $timeout) {
            $timer.Stop()
            try { $ps.EndInvoke($asyncResult) } catch {}
            try { $ps.Dispose() } catch {}
            try { $rs.Dispose() } catch {}
            $window.Close()
        }
    }.GetNewClosure())

    $window.Add_ContentRendered({ $timer.Start() })
    $window.ShowDialog() | Out-Null

    # Return the collected updates as a plain array
    return @($updateResults)
}

function Invoke-ToolUpdateFlow {
    <#
    .SYNOPSIS
        Orchestrates the full update flow: check → confirm → update.
        Used both by the manual "Check for Updates" button and by the
        auto-check on startup.

    .PARAMETER PreComputedUpdates
        If supplied (from the splash-time auto-check), the check phase is
        skipped and these results are used directly.
    #>
    param(
        [array] $PreComputedUpdates = @()
    )

    $configPath = Join-Path $Script:RootPath 'config.json'
    if (-not (Test-Path -LiteralPath $configPath)) {
        Show-WpfDialog -Heading 'Config not found' -Message "config.json was not found. Unable to check for updates." -Type 'Error'
        return
    }
    try {
        $cfg = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
    } catch {
        Show-WpfDialog -Heading 'Configuration Error' -Message "config.json could not be parsed:`n$($_.Exception.Message)" -Type 'Error'
        return
    }

    if (-not $cfg.tools.custom -or $cfg.tools.custom.Count -eq 0) {
        Show-WpfDialog -Heading 'No custom tools configured' `
                       -Message 'Add custom tools via Settings before checking for updates.' `
                       -Type 'Information'
        return
    }

    # ── Phase 1: Check ──────────────────────────────────────────────────────
    $updates = if ($PreComputedUpdates.Count -gt 0) {
        $PreComputedUpdates
    } else {
        Invoke-ToolUpdateCheck -Tools $cfg.tools.custom
    }

    if ($null -eq $updates -or $updates.Count -eq 0) {
        Show-WpfDialog -Heading 'All tools are up to date' `
                       -Message 'No updates were found for your custom tools.' `
                       -Type 'Information'
        return
    }

    # ── Phase 2: Confirm ────────────────────────────────────────────────────
    $lines = foreach ($u in $updates) {
        "$([char]0x2022) $($u.Name):  $($u.Current)  $([char]0x2192)  $($u.Latest)"
    }
    $count   = $updates.Count
    $heading = "$count tool update$(if ($count -gt 1) { 's' }) available"
    $msg     = ($lines -join "`n") + "`n`nDo you want to update now?"

    $confirmed = Show-WpfConfirm -Heading $heading -Message $msg -Type 'Information'
    if (-not $confirmed) { return }

    # ── Phase 3: Execute Updates ────────────────────────────────────────────
    $stages = foreach ($u in $updates) {
        @{ Label = "Updating $($u.Name)..."; Weight = 100 }
    }

    Show-WpfProgress -Title 'Updating Tools' -Stages $stages `
        -SuccessMessage 'All tools updated successfully.' `
        -Variables @{
            updates    = $updates
            configPath = $configPath
            rootPath   = $Script:RootPath
        } `
        -ScriptBlock {
            $binDir = Join-Path $rootPath 'bin'
            try {
                $cfg = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
            } catch {
                $sharedState.Error = "config.json could not be parsed: $($_.Exception.Message)"
                return
            }
            [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
            $headers = @{ 'User-Agent' = 'EDH/1.0'; 'Accept' = 'application/vnd.github+json' }
            $errors  = @()

            for ($i = 0; $i -lt $updates.Count; $i++) {
                $sharedState.StageIndex = $i
                $u    = $updates[$i]
                $tool = $cfg.tools.custom | Where-Object { $_.name -eq $u.Name } | Select-Object -First 1
                if (-not $tool) { $errors += "Tool '$($u.Name)' not found in config."; continue }

                try {
                    switch ($u.SourceType) {
                        # ── PSGallery ────────────────────────────────────
                        'PSGallery' {
                            Install-Script -Name $tool.scriptName -Force -Scope CurrentUser `
                                           -Confirm:$false -ErrorAction Stop
                            $installed = Get-InstalledScript -Name $tool.scriptName -ErrorAction SilentlyContinue
                            if ($installed) {
                                $tool.installedVersion = $installed.Version.ToString()
                            }
                        }
                        # ── GitHubFile ───────────────────────────────────
                        'GitHubFile' {
                            $rawUrl = $tool.fileUrl
                            if ($rawUrl -match '^https://github\.com/([^/]+)/([^/]+)/blob/(.+)$') {
                                $rawUrl = "https://raw.githubusercontent.com/$($Matches[1])/$($Matches[2])/refs/heads/$($Matches[3])"
                            }
                            $destPath  = Join-Path $binDir $tool.file
                            $parentDir = Split-Path $destPath -Parent
                            if (-not (Test-Path $parentDir)) {
                                New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
                            }

                            Invoke-SecureDownload -Uri $rawUrl -OutFile $destPath -MinBytes 100
                            $tool.hash          = (Get-FileHash -LiteralPath $destPath -Algorithm SHA256).Hash
                            $tool.hashConfirmed = $false
                            Unblock-File -LiteralPath $destPath -ErrorAction SilentlyContinue

                            # Update commit SHA
                            $fileUrl = $tool.fileUrl
                            $apiUrl  = $null
                            if ($fileUrl -match '^https://github\.com/([^/]+)/([^/]+)/blob/([^/]+)/(.+)$') {
                                $apiUrl = "https://api.github.com/repos/$($Matches[1])/$($Matches[2])/contents/$($Matches[4])?ref=$($Matches[3])"
                            }
                            elseif ($fileUrl -match '^https://raw\.githubusercontent\.com/([^/]+)/([^/]+)/(refs/heads/)?([^/]+)/(.+)$') {
                                $apiUrl = "https://api.github.com/repos/$($Matches[1])/$($Matches[2])/contents/$($Matches[5])?ref=$($Matches[4])"
                            }
                            if ($apiUrl) {
                                $resp = Invoke-RestMethod -Uri $apiUrl -Headers $headers -ErrorAction SilentlyContinue
                                if ($resp.sha) { $tool.installedCommitSha = $resp.sha }
                            }
                        }
                        # ── GitHubRelease ────────────────────────────────
                        'GitHubRelease' {
                            $repoUrl = $tool.repoUrl -replace '/$', ''
                            $apiPath = $repoUrl -replace '^https://github\.com/', ''
                            $apiUrl  = "https://api.github.com/repos/$apiPath/releases/latest"

                            $release = Invoke-RestMethod -Uri $apiUrl -Headers $headers -ErrorAction Stop

                            if (-not $release.assets -or $release.assets.Count -eq 0) {
                                throw 'No release assets found.'
                            }

                            # Auto-select asset matching current filename
                            $currentFile = ($tool.file -split '[/\\]')[-1]
                            $asset = $release.assets |
                                Where-Object { $_.name -eq $currentFile } |
                                Select-Object -First 1
                            if (-not $asset) {
                                $ext   = [System.IO.Path]::GetExtension($currentFile)
                                $asset = $release.assets |
                                    Where-Object { $_.name -like "*$ext" } |
                                    Select-Object -First 1
                            }
                            if (-not $asset -and $release.assets.Count -eq 1) {
                                $asset = $release.assets[0]
                            }
                            if (-not $asset) {
                                throw 'Could not determine which release asset to download.'
                            }

                            $fileName = $asset.name
                            $ext      = [System.IO.Path]::GetExtension($fileName).ToLower()

                            if ($ext -eq '.zip') {
                                # ZIP: download, extract, replace
                                $tmpZip = Join-Path $env:TEMP "WH_$($tool.name)-update.zip"
                                $tmpDir = Join-Path $env:TEMP "WH_$($tool.name)-extract-upd"

                                Invoke-SecureDownload -Uri $asset.browser_download_url `
                                                      -OutFile $tmpZip -MinBytes 1024
                                if (Test-Path $tmpDir) { Remove-Item $tmpDir -Recurse -Force }
                                Expand-Archive -LiteralPath $tmpZip -DestinationPath $tmpDir `
                                               -Force -ErrorAction Stop

                                $mainFile = Get-ChildItem -Path $tmpDir -Recurse |
                                    Where-Object { $_.Extension -in '.exe','.ps1' } |
                                    Sort-Object  { if ($_.Extension -eq '.exe') { 0 } else { 1 } } |
                                    Select-Object -First 1

                                if (-not $mainFile) {
                                    Remove-Item $tmpZip, $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
                                    throw 'No .exe or .ps1 found in zip.'
                                }

                                $newHash = (Get-FileHash -LiteralPath $mainFile.FullName -Algorithm SHA256).Hash

                                $toolDir = Join-Path $binDir $tool.name
                                if (Test-Path $toolDir) { Remove-Item $toolDir -Recurse -Force }
                                New-Item -ItemType Directory -Path $toolDir -Force | Out-Null

                                $items   = Get-ChildItem -Path $tmpDir
                                $srcRoot = if ($items.Count -eq 1 -and $items[0].PSIsContainer) {
                                    $items[0].FullName } else { $tmpDir }
                                Get-ChildItem -Path $srcRoot |
                                    Copy-Item -Destination $toolDir -Recurse -Force
                                Get-ChildItem -Path $toolDir -Recurse -File | ForEach-Object {
                                    Unblock-File -LiteralPath $_.FullName -ErrorAction SilentlyContinue
                                }

                                $tool.hash             = $newHash
                                $tool.hashConfirmed    = $false
                                $tool.file             = "$($tool.name)/$($mainFile.Name)"
                                $tool.installedVersion = if ($release.tag_name) { $release.tag_name } else { 'latest' }

                                Remove-Item $tmpZip, $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
                            }
                            else {
                                # Direct file download
                                $destPath = Join-Path $binDir $tool.file
                                Invoke-SecureDownload -Uri $asset.browser_download_url `
                                                      -OutFile $destPath -MinBytes 100
                                $tool.hash             = (Get-FileHash -LiteralPath $destPath -Algorithm SHA256).Hash
                                $tool.hashConfirmed    = $false
                                $tool.installedVersion = if ($release.tag_name) { $release.tag_name } else { 'latest' }
                                Unblock-File -LiteralPath $destPath -ErrorAction SilentlyContinue
                            }
                        }
                    }
                } catch {
                    $errors += "$($u.Name): $($_.Exception.Message)"
                }
            }

            # Save updated config
            $cfg | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $configPath -Encoding UTF8

            if ($errors.Count -gt 0) {
                @{ Success = $false; Error = "Some tools failed to update:`n" + ($errors -join "`n") }
            } else {
                @{ Success = $true }
            }
        }
}

function Test-Prerequisites {
    <#
    .SYNOPSIS
        Checks all prerequisites required to run Endpoint Diagnostics Hub.
        If any prerequisite is not met, corrective action is taken automatically.
    #>

    # --- Prerequisite: Elevation (Administrator) ---
    $currentIdentity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $currentPrincipal = [Security.Principal.WindowsPrincipal] $currentIdentity

    if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        # Relaunch the current script elevated and exit the current (non-elevated) process
        $scriptPath = $Script:RootPath | Join-Path -ChildPath 'Start-EndpointDiagnosticsHub.ps1'

        try {
            Start-Process -FilePath 'powershell.exe' `
                          -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$scriptPath`"" `
                          -Verb RunAs `
                          -WindowStyle Hidden `
                          -ErrorAction Stop
        }
        catch {
            # UAC was declined or an error occurred — show a WPF dialog instead of a console error
            Show-WpfDialog -Title   'Administrator Required' `
                           -Heading 'Administrator privileges are required' `
                           -Message $_.Exception.Message `
                           -Type    'Error'
        }

        exit
    }
}

function Invoke-OpenCompanyPortal {
    <#
    .SYNOPSIS
        Launches the Company Portal UWP app.
    #>
    try {
        Start-Process 'shell:AppsFolder\Microsoft.CompanyPortal_8wekyb3d8bbwe!App'
    }
    catch {
        Show-WpfDialog -Heading 'Failed to open Company Portal' `
                       -Message $_.Exception.Message `
                       -Type    'Error'
    }
}

function Invoke-SyncApplications {
    <#
    .SYNOPSIS
        Triggers an Intune application sync via the intunemanagementextension:// URI scheme.
    #>
    try {
        Start-Process 'intunemanagementextension://syncapp' -ErrorAction Stop
    }
    catch {
        Show-WpfDialog -Heading 'Failed to Sync Applications' `
                       -Message $_.Exception.Message `
                       -Type    'Error'
    }
}

function Invoke-SyncCompliance {
    <#
    .SYNOPSIS
        Triggers an Intune compliance policy sync via the intunemanagementextension:// URI scheme.
    #>
    try {
        Start-Process 'intunemanagementextension://synccompliance' -ErrorAction Stop
    }
    catch {
        Show-WpfDialog -Heading 'Failed to Sync Compliance' `
                       -Message $_.Exception.Message `
                       -Type    'Error'
    }
}

function Invoke-SecureDownload {
    <#
    .SYNOPSIS
        Downloads a file over TLS 1.2 with the following security checks:
          • The download URI must resolve to a trusted GitHub host
            (github.com or raw.githubusercontent.com) — any redirect to a
            different host is rejected.
          • The downloaded file must meet a minimum byte-size threshold to
            catch truncated/empty responses.
          • For script files (.ps1), an optional expected SHA-256 hash can be
            supplied.  When provided the hash is verified and, on mismatch, the
            file is deleted and the caller receives an error — execution is
            never allowed to proceed with a tampered file.
          • For binary files the caller can request a signature check
            (Authenticode); only Valid or NotSigned (for unsigned tools) is
            accepted — HashMismatch / UnknownError abort the operation.

    .PARAMETER Uri
        The HTTPS download URL.  Must be under github.com or raw.githubusercontent.com.

    .PARAMETER OutFile
        Full path where the downloaded file will be saved.

    .PARAMETER MinBytes
        Minimum acceptable file size in bytes.  Default 1024.

    .PARAMETER ExpectedSha256
        If supplied, the SHA-256 hash of the downloaded file is compared to this
        value (hex string, case-insensitive).  Mismatch = hard error.

    .PARAMETER CheckSignature
        If set, verifies the Authenticode signature on the downloaded file.
        Only 'Valid' is accepted; anything else (including NotSigned) is an error.

    .OUTPUTS
        Returns $true on success.  Throws a descriptive string on any failure
        so callers can surface it cleanly inside Show-WpfProgress ScriptBlocks.
    #>
    param(
        [Parameter(Mandatory)] [string] $Uri,
        [Parameter(Mandatory)] [string] $OutFile,
        [int]    $MinBytes       = 1024,
        [string] $ExpectedSha256 = '',
        [switch] $CheckSignature
    )

    # ── 1. Host allowlist ────────────────────────────────────────────────────────
    $allowedHosts = @('github.com', 'raw.githubusercontent.com', 'objects.githubusercontent.com', 'codeload.github.com', 'releases.githubusercontent.com')
    $parsedUri    = [System.Uri]$Uri
    if ($parsedUri.Host -notin $allowedHosts) {
        throw "Download rejected: host '$($parsedUri.Host)' is not in the trusted allowlist. Only GitHub sources are permitted."
    }

    # ── 2. Enforce TLS 1.2 ──────────────────────────────────────────────────────
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12

    # ── 3. Download with redirect-host verification ──────────────────────────────
    # Use HttpWebRequest so we can inspect the final URI after redirects
    $req                  = [System.Net.HttpWebRequest]::Create($Uri)
    $req.Method           = 'GET'
    $req.UserAgent        = 'EDH/1.0'
    $req.AllowAutoRedirect= $true
    $req.Timeout          = 60000

    $resp = $req.GetResponse()
    try {
        $finalHost = ([System.Uri]$resp.ResponseUri).Host
        if ($finalHost -notin $allowedHosts) {
            throw "Download rejected: redirect led to '$finalHost' which is outside the trusted allowlist. Possible hijack."
        }

        $respStream = $resp.GetResponseStream()
        $fileStream = [System.IO.File]::Create($OutFile)
        try { $respStream.CopyTo($fileStream) }
        finally { $fileStream.Dispose(); $respStream.Dispose() }
    }
    finally { $resp.Dispose() }

    # ── 4. Minimum size check ────────────────────────────────────────────────────
    $actualSize = (Get-Item -LiteralPath $OutFile).Length
    if ($actualSize -lt $MinBytes) {
        Remove-Item $OutFile -Force -ErrorAction SilentlyContinue
        throw "Downloaded file is suspiciously small ($actualSize bytes, expected at least $MinBytes bytes). Download may be incomplete or the server returned an error page."
    }

    # ── 5. SHA-256 hash verification ─────────────────────────────────────────────
    if ($ExpectedSha256 -ne '') {
        $actualHash = (Get-FileHash -LiteralPath $OutFile -Algorithm SHA256).Hash
        if ($actualHash -ne $ExpectedSha256.ToUpper()) {
            Remove-Item $OutFile -Force -ErrorAction SilentlyContinue
            throw ("SHA-256 hash mismatch — the downloaded file does not match the expected hash.`n`n" +
                   "Expected : $($ExpectedSha256.ToUpper())`n" +
                   "Actual   : $actualHash`n`n" +
                   "The file has been deleted. This may indicate the source file was updated " +
                   "or tampered with. Do not run this tool until the expected hash is reviewed and updated.")
        }
    }

    # ── 6. Authenticode signature check (optional, for EXEs) ────────────────────
    if ($CheckSignature) {
        $sig = Get-AuthenticodeSignature -LiteralPath $OutFile
        if ($sig.Status -ne [System.Management.Automation.SignatureStatus]::Valid) {
            Remove-Item $OutFile -Force -ErrorAction SilentlyContinue
            throw ("Authenticode signature verification failed (Status: $($sig.Status)).`n`n" +
                   "The downloaded executable has been deleted. " +
                   "Only digitally signed binaries are accepted when signature checking is enabled.")
        }
    }

    return $true
}

function Invoke-EnsurePsModule {
    <#
    .SYNOPSIS
        Checks whether a PowerShell module is installed and, if not, offers to
        install it via Install-Module. Returns $true if the module is (now) available.

    .PARAMETER ModuleName
        The PowerShell Gallery module name to check / install.
    #>
    param(
        [Parameter(Mandatory)] [string] $ModuleName
    )

    if ($null -ne (Get-Module -ListAvailable -Name $ModuleName)) { return $true }

    $confirmed = Show-WpfConfirm `
        -Title   "Module Required" `
        -Heading "Module '$ModuleName' is not installed" `
        -Message "The '$ModuleName' PowerShell module is required.`n`nWould you like to install it now?" `
        -Type    'Warning'

    if (-not $confirmed) { return $false }

    Show-WpfProgress `
        -Title          "Installing Module" `
        -SuccessMessage "Module '$ModuleName' installed successfully." `
        -AutoCloseDelay 2000 `
        -Variables      @{ moduleName = $ModuleName } `
        -Stages         @(
            @{ Label = "Installing '$ModuleName' module..."; Weight = 100 }
        ) `
        -ScriptBlock {
            $result = @{ Success = $false; Error = '' }
            try {
                $sharedState.StageIndex = 0
                Install-Module -Name $moduleName -Force -Scope CurrentUser -ErrorAction Stop
                $result.Success = $true
            }
            catch { $result.Error = $_.Exception.Message }
            return $result
        }

    return ($null -ne (Get-Module -ListAvailable -Name $ModuleName))
}

function Invoke-EnsurePsScript {
    <#
    .SYNOPSIS
        Checks whether a PowerShell Gallery script is installed (i.e. its .ps1 exists
        in any known Scripts path) and, if not, offers to install it via Install-Script.
        Returns the full path to the script if available, or $null.

    .PARAMETER ScriptName
        The PowerShell Gallery script name (without .ps1 extension).
    #>
    param(
        [Parameter(Mandatory)] [string] $ScriptName
    )

    # Helper: search all known CurrentUser Scripts locations (PS5 and PS7)
    $findScript = {
        param([string] $Name)
        $candidates = @(
            (Join-Path ([Environment]::GetFolderPath('MyDocuments')) "WindowsPowerShell\Scripts\$Name.ps1"),  # PS5
            (Join-Path ([Environment]::GetFolderPath('MyDocuments')) "PowerShell\Scripts\$Name.ps1"),         # PS7
            (Join-Path $env:USERPROFILE "Documents\WindowsPowerShell\Scripts\$Name.ps1"),
            (Join-Path $env:USERPROFILE "Documents\PowerShell\Scripts\$Name.ps1")
        ) | Select-Object -Unique
        return ($candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1)
    }

    $existing = & $findScript $ScriptName
    if ($existing) { return $existing }

    $confirmed = Show-WpfConfirm `
        -Title   "Script Required" `
        -Heading "'$ScriptName' script is not installed" `
        -Message "The '$ScriptName' PowerShell script is required.`n`nWould you like to install it now from the PowerShell Gallery?" `
        -Type    'Warning'

    if (-not $confirmed) { return $null }

    Show-WpfProgress `
        -Title          "Installing Script" `
        -SuccessMessage "'$ScriptName' installed successfully." `
        -AutoCloseDelay 2000 `
        -Variables      @{ scriptName = $ScriptName } `
        -Stages         @(
            @{ Label = "Installing '$ScriptName' script..."; Weight = 100 }
        ) `
        -ScriptBlock {
            $result = @{ Success = $false; Error = '' }
            try {
                $sharedState.StageIndex = 0
                Install-Script -Name $scriptName -Force -Scope CurrentUser `
                               -Confirm:$false -ErrorAction Stop
                $result.Success = $true
            }
            catch { $result.Error = $_.Exception.Message }
            return $result
        }

    # Re-check all paths after installation
    $installed = & $findScript $ScriptName
    if ($installed) { return $installed }

    # Last resort: ask Get-InstalledScript for the actual location
    try {
        $info = Get-InstalledScript -Name $ScriptName -ErrorAction Stop
        $candidate = Join-Path $info.InstalledLocation "$ScriptName.ps1"
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    catch { }

    return $null
}

function Show-WpfScriptRunner {
    <#
    .SYNOPSIS
        Opens a WPF console window and runs a ScriptBlock, streaming its output
        line-by-line in real time via a thread-safe queue and a DispatcherTimer.

    .PARAMETER Title
        Window title.

    .PARAMETER ScriptBlock
        The PowerShell code to run.

    .PARAMETER Variables
        Optional hashtable of variables to inject into the runspace.

    .PARAMETER BackAction
        Optional scriptblock to invoke when the user clicks the "Back" button.
        When provided, a "◀ Back" button is shown in the toolbar (enabled only
        after the script completes). Clicking it closes the window and runs the
        callback, allowing callers to re-show a picker or loop back.
    #>
    param(
        [string]      $Title       = 'Script Runner',
        [Parameter(Mandatory)]
        [scriptblock] $ScriptBlock,
        [hashtable]   $Variables   = @{},
        [scriptblock] $BackAction  = $null
    )

    try {
        $safeTitle = [System.Security.SecurityElement]::Escape($Title)
        $themeTitle = if ($Script:Theme -eq 'topnav') { '#1B2A4A' } else { '#0067C0' }

        $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$safeTitle"
        Width="1400" Height="700"
        MinWidth="700" MinHeight="400"
        WindowStartupLocation="CenterScreen"
        WindowStyle="None"
        Background="#F3F3F3">
    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <Border Grid.Row="0" Background="$themeTitle" Padding="12,8" Name="TitleBar">
            <TextBlock Text="$safeTitle" Foreground="White" FontSize="13" FontWeight="SemiBold"/>
        </Border>
        <ScrollViewer Grid.Row="1" Name="OutputScroller"
                      VerticalScrollBarVisibility="Auto"
                      HorizontalScrollBarVisibility="Auto"
                      Background="#1E1E1E"
                      Padding="0">
            <TextBlock Name="OutputText"
                       FontFamily="Consolas" FontSize="12"
                       Foreground="#D4D4D4" Background="#1E1E1E"
                       TextWrapping="NoWrap"
                       Padding="10"/>
        </ScrollViewer>
        <Border Grid.Row="2" Background="#E0E0E0" BorderBrush="#D0D0D0"
                BorderThickness="0,1,0,0" Padding="10,4">
            <TextBlock Name="StatusText" Text="Running..." FontSize="11" Foreground="#555"/>
        </Border>
        <Border Grid.Row="3" Background="#E8E8E8" BorderBrush="#D0D0D0"
                BorderThickness="0,1,0,0" Padding="12,8">
            <DockPanel>
                <Button Name="CopyButton"  Content="Copy Output" Padding="10,4" DockPanel.Dock="Left"/>
                <Button Name="CloseButton" Content="Cancel" Width="80" Padding="10,4"
                        DockPanel.Dock="Right" HorizontalAlignment="Right"/>
                <Button Name="BackButton"  Content="Back" Width="90" Padding="10,4"
                        DockPanel.Dock="Right" HorizontalAlignment="Right"
                        Margin="0,0,8,0" IsEnabled="False" Visibility="Collapsed"/>
            </DockPanel>
        </Border>
    </Grid>
</Window>
"@

        $reader        = [System.Xml.XmlNodeReader]::new([xml] $xaml)
        $window        = [Windows.Markup.XamlReader]::Load($reader)
        Register-WpfRenderFix $window
        $outputText    = $window.FindName('OutputText')
        $outputScroller= $window.FindName('OutputScroller')
        $statusText    = $window.FindName('StatusText')
        $closeButton   = $window.FindName('CloseButton')
        $copyButton    = $window.FindName('CopyButton')
        $backButton    = $window.FindName('BackButton')

        $window.FindName('TitleBar').Add_MouseLeftButtonDown({ $window.DragMove() })
        $script:_srRunning = $true
        $closeButton.Add_Click({ $window.Close() })
        $copyButton.Add_Click({ [System.Windows.Clipboard]::SetText($outputText.Text) })

        # Show and wire the Back button only when a BackAction was supplied
        $script:backRequested = $false
        if ($null -ne $BackAction) {
            $backButton.Visibility = [System.Windows.Visibility]::Visible
            $backButton.Add_Click({
                $script:backRequested = $true
                $window.Close()
            })
        }

        # Thread-safe queue — runspace enqueues lines, timer dequeues on UI thread
        $outputQueue = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()

        # --- Launch runspace ---
        $runspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $runspace.Open()
        $runspace.SessionStateProxy.SetVariable('outputQueue', $outputQueue)
        # Ensure Write-Host surfaces through the Information stream
        $runspace.SessionStateProxy.SetVariable('InformationPreference', 'Continue')
        # Keep verbose and debug silent to avoid noise from imported modules
        $runspace.SessionStateProxy.SetVariable('VerbosePreference',     'SilentlyContinue')
        $runspace.SessionStateProxy.SetVariable('DebugPreference',       'SilentlyContinue')
        # Inject shared helpers — functions and trusted hashes are not inherited by runspaces
        $runspace.SessionStateProxy.SetVariable('Script:TrustedHashes', $Script:TrustedHashes)
        foreach ($kv in $Variables.GetEnumerator()) {
            $runspace.SessionStateProxy.SetVariable($kv.Key, $kv.Value)
        }

        $ps          = [System.Management.Automation.PowerShell]::Create()
        $ps.Runspace = $runspace
        # Combine the Invoke-SecureDownload definition with the caller's script into one
        # pipeline so the function is available when the ScriptBlock runs.
        $combinedScript = "function Invoke-SecureDownload {`n$((Get-Command Invoke-SecureDownload).Definition)`n}`n& {`n$ScriptBlock`n}"
        $ps.AddScript($combinedScript) | Out-Null

        # Intercept all output streams via PSDataCollection events
        $psOutput = [System.Management.Automation.PSDataCollection[psobject]]::new()
        $psOutput.Add_DataAdded({
            param($src, $e)
            $outputQueue.Enqueue($src[$e.Index].ToString())
        })
        $ps.Streams.Error.Add_DataAdded({
            param($src, $e)
            $outputQueue.Enqueue("ERROR: $($src[$e.Index].ToString())")
        })
        $ps.Streams.Warning.Add_DataAdded({
            param($src, $e)
            $outputQueue.Enqueue("WARNING: $($src[$e.Index].ToString())")
        })
        $ps.Streams.Information.Add_DataAdded({
            param($src, $e)
            $msgData = $src[$e.Index].MessageData
            $line    = if ($msgData -is [string]) { $msgData } else { $msgData.ToString() }
            $outputQueue.Enqueue($line)
        })

        $asyncResult = $ps.BeginInvoke(
            [System.Management.Automation.PSDataCollection[psobject]]::new(),
            $psOutput
        )

        # --- DispatcherTimer drains the queue into the TextBox every 100 ms ---
        $timer          = New-Object System.Windows.Threading.DispatcherTimer
        $timer.Interval = [TimeSpan]::FromMilliseconds(100)

        $timer.Add_Tick({
            $line = $null
            $changed = $false
            while ($outputQueue.TryDequeue([ref]$line)) {
                $outputText.Text += "$line`n"
                $changed = $true
            }
            if ($changed) { $outputScroller.ScrollToEnd() }

            if ($asyncResult.IsCompleted) {
                $timer.Stop()
                $line = $null
                while ($outputQueue.TryDequeue([ref]$line)) {
                    $outputText.Text += "$line`n"
                }
                $outputScroller.ScrollToEnd()

                $errorCount = $ps.Streams.Error.Count
                $ps.Dispose()
                $runspace.Dispose()

                if ($errorCount -eq 0) {
                    $statusText.Text       = 'Completed successfully.'
                    $statusText.Foreground = [System.Windows.Media.Brushes]::DarkGreen
                }
                else {
                    $statusText.Text       = "Completed with $errorCount error(s). See output above."
                    $statusText.Foreground = [System.Windows.Media.Brushes]::Firebrick
                }
                $script:_srRunning = $false
                $closeButton.Content = 'Close'
                if ($null -ne $BackAction) { $backButton.IsEnabled = $true }
            }
        })

        $window.Add_ContentRendered({ $timer.Start() })
        $window.Add_Closed({
            $timer.Stop()
            if ($script:_srRunning) {
                $script:_srRunning = $false
                # BeginStop is non-blocking; dispose on callback
                try {
                    $ps.BeginStop({ param($ar)
                        try { $ps.EndStop($ar) } catch {}
                        try { $ps.Dispose() } catch {}
                        try { $runspace.Dispose() } catch {}
                    }, $null)
                } catch {
                    try { $ps.Dispose() } catch {}
                    try { $runspace.Dispose() } catch {}
                }
            }
        })
        $window.ShowDialog() | Out-Null

        # If the user clicked Back, invoke the callback (outside the window's dispatcher)
        if ($script:backRequested -and $null -ne $BackAction) {
            & $BackAction
        }
    }
    catch {
        Show-WpfDialog -Heading 'Script Runner Error' `
                       -Message $_.Exception.Message `
                       -Type    'Error'
    }
}

function Invoke-RunPsScript {
    <#
    .SYNOPSIS
        Generic launcher for PS-module/script-backed commands under the Scripts menu.
        Checks the module/script is installed (offering to install if not), then
        opens Show-WpfScriptRunner to execute the given ScriptBlock with live output.

    .PARAMETER Title
        Friendly title shown in the runner window.

    .PARAMETER ModuleName
        PowerShell Gallery module that must be present before running.
        Pass $null or '' to skip the module check.

    .PARAMETER ScriptName
        PowerShell Gallery script (Install-Script) that must be present before running.
        When provided, the resolved script path is injected as $scriptPath into the runspace.
        Pass $null or '' to skip the script check.

    .PARAMETER ScriptBlock
        The code to run inside the live output window.

    .PARAMETER Variables
        Optional variables to pass into the runspace.
    #>
    param(
        [Parameter(Mandatory)] [string]      $Title,
        [string]                             $ModuleName  = '',
        [string]                             $ScriptName  = '',
        [Parameter(Mandatory)] [scriptblock] $ScriptBlock,
        [hashtable]                          $Variables   = @{},
        [scriptblock]                        $BackAction  = $null
    )

    if ($ModuleName -ne '') {
        $ready = Invoke-EnsurePsModule -ModuleName $ModuleName
        if (-not $ready) { return }
    }

    if ($ScriptName -ne '') {
        $resolvedPath = Invoke-EnsurePsScript -ScriptName $ScriptName
        if (-not $resolvedPath) { return }
        # Inject the resolved path so the ScriptBlock can call it directly
        $Variables = $Variables + @{ scriptPath = $resolvedPath }
    }

    Show-WpfScriptRunner -Title       $Title `
                         -ScriptBlock $ScriptBlock `
                         -Variables   $Variables `
                         -BackAction  $BackAction
}

function Invoke-GeneratePolicyReport {
    <#
    .SYNOPSIS
        Generates an Intune policy report using the IntuneDebug module.

    .PARAMETER FromFile
        If specified, prompts the user to pick an existing export file instead of
        querying the local device.
    #>
    param(
        [switch] $FromFile
    )

    $moduleName = 'IntuneDebug'

    # --- From File: ask the user to pick an MDM diagnostics XML file ---
    if ($FromFile) {
        Add-Type -AssemblyName System.Windows.Forms
        $picker                  = New-Object System.Windows.Forms.OpenFileDialog
        $picker.Title            = 'Select MDM Diagnostics Report (XML)'
        $picker.Filter           = 'XML Files (*.xml)|*.xml|All Files (*.*)|*.*'
        $picker.InitialDirectory = [Environment]::GetFolderPath('Desktop')

        if ($picker.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }

        $selectedDir = [System.IO.Path]::GetDirectoryName($picker.FileName)

        Show-WpfProgress `
            -Title          'Generating Policy Report' `
            -SuccessMessage 'Report generated successfully.' `
            -AutoCloseDelay 2000 `
            -Variables      @{ moduleName = $moduleName; selectedDir = $selectedDir } `
            -Stages         @(
                @{ Label = 'Generating policy report from file...'; Weight = 100 }
            ) `
            -ScriptBlock {
                $result = @{ Success = $false; Error = '' }
                try {
                    $sharedState.StageIndex = 0
                    Import-Module -Name $moduleName -Force -ErrorAction Stop
                    Get-MDMPolicyReport -MDMDiagReportPath $selectedDir -ErrorAction Stop
                    $result.Success = $true
                }
                catch { $result.Error = $_.Exception.Message }
                return $result
            }
        return
    }

    # --- For This Device: ensure module then run ---
    if (-not (Invoke-EnsurePsModule -ModuleName $moduleName)) { return }

    Show-WpfProgress `
        -Title          'Generating Policy Report' `
        -SuccessMessage 'Report generated successfully.' `
        -AutoCloseDelay 2000 `
        -Variables      @{ moduleName = $moduleName } `
        -Stages         @(
            @{ Label = 'Generating policy report for this device...'; Weight = 100 }
        ) `
        -ScriptBlock {
            $result = @{ Success = $false; Error = '' }
            try {
                $sharedState.StageIndex = 0
                Import-Module -Name $moduleName -Force -ErrorAction Stop
                Get-MDMPolicyReport -ErrorAction Stop
                $result.Success = $true
            }
            catch { $result.Error = $_.Exception.Message }
            return $result
        }
}

function Invoke-ExportMDMDiagnostics {
    <#
    .SYNOPSIS
        Runs mdmdiagnosticstool.exe to export MDM diagnostics to a ZIP file in a
        user-selected folder, then opens that folder on completion.
    #>

    # Ask the user to pick an output folder
    Add-Type -AssemblyName System.Windows.Forms
    $folderPicker                       = New-Object System.Windows.Forms.FolderBrowserDialog
    $folderPicker.Description           = 'Select a folder to save the MDM Diagnostics export'
    $folderPicker.ShowNewFolderButton   = $true
    $folderPicker.SelectedPath          = [Environment]::GetFolderPath('MyDocuments')

    if ($folderPicker.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }

    $outputFolder = $folderPicker.SelectedPath

    Show-WpfProgress `
        -Title          'Exporting MDM Diagnostics' `
        -SuccessMessage 'Export completed successfully. Opening folder...' `
        -AutoCloseDelay 2000 `
        -Variables      @{ outputFolder = $outputFolder } `
        -Stages         @(
            @{ Label = 'Collecting diagnostics data...'; Weight = 100 }
        ) `
        -ScriptBlock {
            $result = @{ Success = $false; Error = '' }
            try {
                $sharedState.StageIndex = 0
                $mdmTool = Join-Path $env:SystemRoot 'System32\mdmdiagnosticstool.exe'
                $proc = Start-Process -FilePath $mdmTool `
                    -ArgumentList "-out `"$outputFolder`"" `
                    -Wait -PassThru -NoNewWindow -ErrorAction Stop
                if ($proc.ExitCode -ne 0) {
                    throw "mdmdiagnosticstool.exe exited with code $($proc.ExitCode)."
                }
                $result.Success = $true
            }
            catch {
                $result.Error = $_.Exception.Message
            }
            return $result
        }

    # Open the output folder so the user can access the files straight away
    if (Test-Path $outputFolder) {
        Start-Process 'explorer.exe' -ArgumentList "`"$outputFolder`""
    }
}

function Invoke-ExportMDMDiagnosticsZip {
    <#
    .SYNOPSIS
        Runs mdmdiagnosticstool.exe to export MDM diagnostics as a ZIP file
        (DeviceEnrollment, DeviceProvisioning, Autopilot) to a user-selected folder,
        then opens that folder on completion.
    #>

    # Ask the user to pick an output folder
    Add-Type -AssemblyName System.Windows.Forms
    $folderPicker                     = New-Object System.Windows.Forms.FolderBrowserDialog
    $folderPicker.Description         = 'Select a folder to save the MDM Diagnostics ZIP'
    $folderPicker.ShowNewFolderButton  = $true
    $folderPicker.SelectedPath         = [Environment]::GetFolderPath('MyDocuments')

    if ($folderPicker.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }

    $outputFolder = $folderPicker.SelectedPath
    $outputZip    = Join-Path $outputFolder 'MDMDiagnosticsData.zip'

    Show-WpfProgress `
        -Title          'Exporting MDM Diagnostics (ZIP)' `
        -SuccessMessage 'Export completed successfully. Opening folder...' `
        -AutoCloseDelay 2000 `
        -Variables      @{ outputZip = $outputZip; outputFolder = $outputFolder } `
        -Stages         @(
            @{ Label = 'Collecting diagnostics data...'; Weight = 100 }
        ) `
        -ScriptBlock {
            $result = @{ Success = $false; Error = '' }
            try {
                $sharedState.StageIndex = 0
                $mdmTool = Join-Path $env:SystemRoot 'System32\mdmdiagnosticstool.exe'
                $proc = Start-Process -FilePath $mdmTool `
                    -ArgumentList "-area `"DeviceEnrollment;DeviceProvisioning;Autopilot`" -zip `"$outputZip`"" `
                    -Wait -PassThru -NoNewWindow -ErrorAction Stop
                if ($proc.ExitCode -ne 0) {
                    throw "mdmdiagnosticstool.exe exited with code $($proc.ExitCode)."
                }
                $result.Success = $true
            }
            catch {
                $result.Error = $_.Exception.Message
            }
            return $result
        }

    # Open the output folder so the user can access the ZIP straight away
    if (Test-Path $outputFolder) {
        Start-Process 'explorer.exe' -ArgumentList "`"$outputFolder`""
    }
}

function Invoke-RestartIMEService {
    <#
    .SYNOPSIS
        Restarts the Microsoft Intune Management Extension service (IntuneManagementExtension)
        and displays a WPF progress window tracking each stage.
    #>
    $serviceName = 'IntuneManagementExtension'

    Show-WpfProgress `
        -Title          'Restart IME Service' `
        -SuccessMessage 'IME Service restarted successfully.' `
        -Variables      @{ serviceName = $serviceName } `
        -Stages         @(
            @{ Label = 'Stopping service...'; Weight = 50 },
            @{ Label = 'Starting service...'; Weight = 50 }
        ) `
        -ScriptBlock {
            $result = @{ Success = $false; Error = '' }
            try {
                $sharedState.StageIndex = 0
                Stop-Service  -Name $serviceName -Force -ErrorAction Stop

                $sharedState.StageIndex = 1
                Start-Service -Name $serviceName       -ErrorAction Stop

                $result.Success = $true
            }
            catch {
                $result.Error = "Make sure you are running as Administrator.`n`n$($_.Exception.Message)"
            }
            return $result
        }
}

function Invoke-OpenMmc {
    <#
    .SYNOPSIS
        Opens a specific MMC snap-in.

    .PARAMETER Snap
        Which snap-in to open. Accepted values:
            Services          - services.msc
            UserCerts         - certmgr.msc  (current user certificates)
            MachineCerts      - certlm.msc   (local machine certificates)
            TaskScheduler     - taskschd.msc
            ComputerManagement- compmgmt.msc
            LocalGroupPolicy  - gpedit.msc
            Rsop              - rsop.msc
    #>
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Services', 'UserCerts', 'MachineCerts', 'TaskScheduler', 'ComputerManagement', 'LocalGroupPolicy', 'Rsop')]
        [string] $Snap
    )

    $target = switch ($Snap) {
        'Services'          { 'services.msc'  }
        'UserCerts'         { 'certmgr.msc'   }
        'MachineCerts'      { 'certlm.msc'    }
        'TaskScheduler'     { 'taskschd.msc'  }
        'ComputerManagement'{ 'compmgmt.msc'  }
        'LocalGroupPolicy'  { 'gpedit.msc'    }
        'Rsop'              { 'rsop.msc'      }
    }

    try {
        # .msc snap-ins must be launched through mmc.exe — Start-Process alone
        # will silently fail or throw on some systems for snap-in files.
        $mmcPath = Join-Path $env:SystemRoot 'System32\mmc.exe'
        $mscPath = Join-Path $env:SystemRoot "System32\$target"
        Start-Process -FilePath $mmcPath -ArgumentList "`"$mscPath`"" -ErrorAction Stop
    }
    catch {
        $msg = if ($_.Exception) { $_.Exception.Message } else { $_.ToString() }
        Show-WpfDialog -Heading "Failed to open $target" `
                       -Message $msg `
                       -Type    'Error'
    }
}

function Invoke-OpenRegedit {
    <#
    .SYNOPSIS
        Opens Regedit, optionally pre-navigating to a specific registry key.

    .PARAMETER KeyPath
        The full registry key path to navigate to (e.g. HKEY_LOCAL_MACHINE\Software\...).
        If omitted, Regedit opens at its last used location.
    #>
    param(
        [string] $KeyPath = ''
    )

    try {
        if ($KeyPath -ne '') {
            # Regedit's LastKey value must be prefixed with 'Computer\'
            $lastKey     = "Computer\$KeyPath"
            $regeditHive = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Applets\Regedit'

            # Create the key if it doesn't exist, then set LastKey
            if (-not (Test-Path $regeditHive)) {
                New-Item -Path $regeditHive -Force | Out-Null
            }
            Set-ItemProperty -Path $regeditHive -Name 'LastKey' -Value $lastKey -Force
        }
        Start-Process 'regedit.exe' -ErrorAction Stop
    }
    catch {
        Show-WpfDialog -Heading 'Failed to open Regedit' `
                       -Message $_.Exception.Message `
                       -Type    'Error'
    }
}

function Invoke-OpenGodMode {
    <#
    .SYNOPSIS
        Opens the Windows 'God Mode' folder, which provides a single view
        of all Control Panel settings and administrative tools.
    #>
    try {
        Start-Process 'explorer.exe' 'shell:::{ED7BA470-8E54-465E-825C-99712043E01C}' -ErrorAction Stop
    }
    catch {
        Show-WpfDialog -Heading "Failed to open 'God Mode' Folder" `
                       -Message $_.Exception.Message `
                       -Type    'Error'
    }
}

function Invoke-Cleanup {
    <#
    .SYNOPSIS
        Removes all scripts and modules that EDH downloaded from the web.
        Shows a per-item progress bar during removal.
        Items that ship inside the bin\ folder are intentionally left untouched.

    .PARAMETER Silent
        When specified, skips the confirmation dialog and progress window.
        Used for automatic cleanup on window close.
    #>
    param([switch]$Silent)

    # ── Catalogue of everything EDH may have installed ──────────────────
    $scriptsBase = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell\Scripts'

    # Types:
    #   'File'     — raw file dropped into the Scripts folder; removed with Remove-Item
    #   'PSScript' — installed via Install-Script (PSGallery); removed with Uninstall-Script
    #   'Module'   — installed via Install-Module (PSGallery); removed with Uninstall-Module
    #   'BinFile'  — file downloaded into bin/; removed with Remove-Item
    $allItems = @(
        [ordered]@{ Name = 'DSRegTool.ps1';                        Type = 'File';     Path       = (Join-Path $scriptsBase 'DSRegTool.ps1') }
        [ordered]@{ Name = 'Test-IntuneConnectivity.ps1';          Type = 'File';     Path       = (Join-Path $scriptsBase 'Test-IntuneConnectivity.ps1') }
        [ordered]@{ Name = 'DeliveryOptimizationTroubleshooter';   Type = 'PSScript'; ScriptName = 'DeliveryOptimizationTroubleshooter' }
        [ordered]@{ Name = 'IntuneDebug (PS module)';              Type = 'Module';   ModuleName = 'IntuneDebug' }
    )

    # Add custom tools from config.json that have files in bin/
    $cfgPath = Join-Path $Script:RootPath 'config.json'
    if (Test-Path -LiteralPath $cfgPath) {
        $cfgData = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
        if ($cfgData.tools.custom) {
            foreach ($ct in $cfgData.tools.custom) {
                if ($ct.sourceType -eq 'PSGallery' -and $ct.scriptName -and $ct.scriptName -ne '') {
                    $allItems += [ordered]@{
                        Name       = "$($ct.name) (custom)"
                        Type       = 'PSScript'
                        ScriptName = $ct.scriptName
                    }
                }
                elseif ($ct.file -and $ct.file -ne '' -and $ct.sourceType -ne 'PSGallery') {
                    $binTarget = Join-Path $Script:BinPath $ct.file
                    $allItems += [ordered]@{
                        Name    = "$($ct.name) (custom)"
                        Type    = 'BinFile'
                        Path    = $binTarget
                        BinRoot = $Script:BinPath
                    }
                }
            }
        }
    }

    # ── Work out which items are actually present ─────────────────────────────
    $present = @($allItems | Where-Object {
        if ($_.Type -in @('File','BinFile')) {
            Test-Path -LiteralPath $_.Path
        } elseif ($_.Type -eq 'PSScript') {
            $null -ne (Get-InstalledScript -Name $_.ScriptName -ErrorAction SilentlyContinue)
        } else {
            $null -ne (Get-Module -ListAvailable -Name $_.ModuleName -ErrorAction SilentlyContinue)
        }
    })

    if ($present.Count -eq 0) {
        if (-not $Silent) {
            Show-WpfDialog -Heading 'Nothing to remove' `
                           -Message 'No downloaded scripts or modules were found on this device.' `
                           -Type    'Information'
        }
        return
    }

    # ── Silent mode: skip confirmation but show progress ─────────────────────
    if ($Silent) {
        $stages = @($present | ForEach-Object {
            $label = switch ($_.Type) {
                'File'     { "Deleting file: $($_.Name)" }
                'BinFile'  { "Deleting file: $($_.Name)" }
                'PSScript' { "Uninstalling script: $($_.Name)" }
                'Module'   { "Uninstalling module: $($_.Name)" }
            }
            @{ Label = $label; Weight = 100 }
        })

        Show-WpfProgress `
            -Title          'EDH — Removing Tools' `
            -SuccessMessage 'All tools removed.' `
            -AutoCloseDelay 2000 `
            -Stages         $stages `
            -Variables      @{ presentItems = $present } `
            -ScriptBlock    {
                $outcome = @{ Success = $false; Error = '' }
                $errs    = [System.Collections.Generic.List[string]]::new()

                for ($i = 0; $i -lt $presentItems.Count; $i++) {
                    $sharedState.StageIndex = $i
                    $item = $presentItems[$i]
                    try {
                        switch ($item.Type) {
                            'File'     { if (Test-Path -LiteralPath $item.Path) { Remove-Item -LiteralPath $item.Path -Force -ErrorAction Stop } }
                            'BinFile'  {
                                if (Test-Path -LiteralPath $item.Path) { Remove-Item -LiteralPath $item.Path -Force -ErrorAction Stop }
                                $parentDir = Split-Path $item.Path -Parent
                                if ($parentDir -ne $item.BinRoot -and (Test-Path -LiteralPath $parentDir) -and
                                    (Get-ChildItem -LiteralPath $parentDir -Force | Measure-Object).Count -eq 0) {
                                    Remove-Item -LiteralPath $parentDir -Force -ErrorAction Stop
                                }
                            }
                            'PSScript' { Uninstall-Script -Name $item.ScriptName -Force -ErrorAction Stop }
                            'Module'   { Uninstall-Module -Name $item.ModuleName -AllVersions -Force -ErrorAction Stop }
                        }
                    } catch {
                        $errs.Add("$($item.Name): $($_.Exception.Message)")
                    }
                }

                if ($errs.Count -eq 0) { $outcome.Success = $true }
                else { $outcome.Error = "Some items could not be removed:`n`n" + ($errs -join "`n") }
                return $outcome
            }

        # Update config.json: remove custom-tool entries whose files were deleted
        if (Test-Path -LiteralPath $cfgPath) {
            try {
                $cfgData = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
                if ($cfgData.tools.custom -and $cfgData.tools.custom.Count -gt 0) {
                    $remaining = @($cfgData.tools.custom | Where-Object {
                        if ($_.sourceType -eq 'PSGallery' -and $_.scriptName -and $_.scriptName -ne '') {
                            $null -ne (Get-InstalledScript -Name $_.scriptName -ErrorAction SilentlyContinue)
                        }
                        elseif ($_.file -and $_.file -ne '') {
                            Test-Path -LiteralPath (Join-Path $Script:BinPath $_.file)
                        }
                        else { $true }
                    })
                    $cfgData.tools.custom = $remaining
                    $json = $cfgData | ConvertTo-Json -Depth 10
                    [System.IO.File]::WriteAllText($cfgPath, $json, [System.Text.UTF8Encoding]::new($false))
                }
            } catch {
                Write-Warning "[EDH] Cleanup config update failed: $_"
            }
        }
        return
    }

    # ── Confirmation prompt ───────────────────────────────────────────────────
    $listText = ($present | ForEach-Object { "  • $($_.Name)" }) -join "`n"

    $confirmed = Show-WpfConfirm `
        -Title   'EDH — Cleanup' `
        -Heading 'Remove downloaded scripts and modules?' `
        -Message ("The following items downloaded from the web will be permanently removed:`n`n" +
                  $listText + "`n`n" +
                  "Do you want to continue?") `
        -Type    'Warning'

    if (-not $confirmed) { return }

    # ── Build one progress stage per item (equal weight) ─────────────────────
    $stages = @($present | ForEach-Object {
        $label = switch ($_.Type) {
            'File'     { "Deleting file: $($_.Name)" }
            'BinFile'  { "Deleting file: $($_.Name)" }
            'PSScript' { "Uninstalling Gallery script: $($_.Name)" }
            'Module'   { "Uninstalling module: $($_.Name)" }
        }
        @{ Label = $label; Weight = 100 }
    })

    # ── Run removal with progress bar ─────────────────────────────────────────
    Show-WpfProgress `
        -Title          'EDH — Cleanup' `
        -SuccessMessage 'Cleanup complete.' `
        -AutoCloseDelay 2000 `
        -Stages         $stages `
        -Variables      @{ presentItems = $present } `
        -ScriptBlock    {
            $outcome = @{ Success = $false; Error = '' }
            $errs    = [System.Collections.Generic.List[string]]::new()

            for ($i = 0; $i -lt $presentItems.Count; $i++) {
                $sharedState.StageIndex = $i
                $item = $presentItems[$i]
                try {
                    switch ($item.Type) {
                        'File'     { if (Test-Path -LiteralPath $item.Path) { Remove-Item -LiteralPath $item.Path -Force -ErrorAction Stop } }
                        'BinFile'  {
                            if (Test-Path -LiteralPath $item.Path) {
                                Remove-Item -LiteralPath $item.Path -Force -ErrorAction Stop
                            }
                            # Remove the parent subfolder if it's now empty
                            $parentDir = Split-Path $item.Path -Parent
                            if ($parentDir -ne $item.BinRoot -and (Test-Path -LiteralPath $parentDir) -and (Get-ChildItem -LiteralPath $parentDir -Force | Measure-Object).Count -eq 0) {
                                Remove-Item -LiteralPath $parentDir -Force -ErrorAction Stop
                            }
                        }
                        'PSScript' { Uninstall-Script -Name $item.ScriptName -Force -ErrorAction Stop }
                        'Module'   { Uninstall-Module -Name $item.ModuleName -AllVersions -Force -ErrorAction Stop }
                    }
                }
                catch {
                    $errs.Add("$($item.Name): $($_.Exception.Message)")
                }
            }

            if ($errs.Count -eq 0) {
                $outcome.Success = $true
            } else {
                $outcome.Error = "Some items could not be removed:`n`n" + ($errs -join "`n")
            }
            return $outcome
        }

    # ── Update config.json: remove custom-tool entries whose files were deleted ─
    if (Test-Path -LiteralPath $cfgPath) {
        $cfgData = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
        if ($cfgData.tools.custom -and $cfgData.tools.custom.Count -gt 0) {
            $remaining = @($cfgData.tools.custom | Where-Object {
                if ($_.sourceType -eq 'PSGallery' -and $_.scriptName -and $_.scriptName -ne '') {
                    $null -ne (Get-InstalledScript -Name $_.scriptName -ErrorAction SilentlyContinue)
                }
                elseif ($_.file -and $_.file -ne '') {
                    Test-Path -LiteralPath (Join-Path $Script:BinPath $_.file)
                }
                else { $true }
            })
            $cfgData.tools.custom = $remaining
            $json = $cfgData | ConvertTo-Json -Depth 10
            [System.IO.File]::WriteAllText($cfgPath, $json, [System.Text.UTF8Encoding]::new($false))
            $Script:CustomTools = $remaining
        }
    }
}

# Event Viewer standalone WPF has been removed.
# EDH Event Viewer tab uses $Script:EventLogSources loaded from config.json
# via lib\Logs.ps1.

function Invoke-DeliveryOptimizationTroubleshooter {
    <#
    .SYNOPSIS
        Ensures the DeliveryOptimizationTroubleshooter script is installed via
        Install-Script (showing a progress bar), then runs it with live output.
    #>

    # ── Step 1: install via PSGallery if not already present (with progress bar) ─
    $scriptName = 'DeliveryOptimizationTroubleshooter'
    $findScript = {
        param([string]$Name)
        $candidates = @(
            (Join-Path ([Environment]::GetFolderPath('MyDocuments')) "WindowsPowerShell\Scripts\$Name.ps1")
            (Join-Path ([Environment]::GetFolderPath('MyDocuments')) "PowerShell\Scripts\$Name.ps1")
            (Join-Path $env:USERPROFILE "Documents\WindowsPowerShell\Scripts\$Name.ps1")
            (Join-Path $env:USERPROFILE "Documents\PowerShell\Scripts\$Name.ps1")
        ) | Select-Object -Unique
        return ($candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1)
    }

    $scriptPath = & $findScript $scriptName

    if (-not $scriptPath) {
        $confirmed = Show-WpfConfirm `
            -Title   'Script Required' `
            -Heading "'$scriptName' is not installed" `
            -Message "'$scriptName' is required.`n`nWould you like to install it now from the PowerShell Gallery?" `
            -Type    'Warning'

        if (-not $confirmed) { return }

        Show-WpfProgress `
            -Title          "Installing Script" `
            -SuccessMessage "'$scriptName' installed successfully." `
            -AutoCloseDelay 2000 `
            -Variables      @{ doScriptName = $scriptName } `
            -Stages         @(
                @{ Label = "Installing '$scriptName' from PowerShell Gallery..."; Weight = 100 }
            ) `
            -ScriptBlock {
                $result = @{ Success = $false; Error = '' }
                try {
                    $sharedState.StageIndex = 0
                    Install-Script -Name $doScriptName -Force -Scope CurrentUser `
                                   -Confirm:$false -ErrorAction Stop
                    $result.Success = $true
                }
                catch { $result.Error = $_.Exception.Message }
                return $result
            }

        # Resolve path after install
        $scriptPath = & $findScript $scriptName
        if (-not $scriptPath) {
            try {
                $info = Get-InstalledScript -Name $scriptName -ErrorAction Stop
                $candidate = Join-Path $info.InstalledLocation "$scriptName.ps1"
                if (Test-Path -LiteralPath $candidate) { $scriptPath = $candidate }
            } catch { }
        }

        if (-not $scriptPath) {
            Show-WpfDialog -Heading 'Installation Failed' `
                           -Message "'$scriptName' could not be installed. Please check your internet connection." `
                           -Type    'Error'
            return
        }
    }

    # ── Step 2: run with live output ─────────────────────────────────────────────
    Show-WpfScriptRunner `
        -Title      'Delivery Optimization Troubleshooter' `
        -Variables  @{ scriptPath = $scriptPath } `
        -ScriptBlock {
            Write-Host 'Starting Delivery Optimization Troubleshooter...'
            Write-Host ''
            try {
                if (-not ('EDH.StreamDrainer' -as [type])) {
                    Add-Type -Language CSharp @'
using System.Collections.Concurrent;
using System.IO;
using System.Threading;
namespace EDH {
    public static class StreamDrainer {
        public static Thread Start(StreamReader reader, ConcurrentQueue<string> queue) {
            var t = new Thread(() => {
                try {
                    string line;
                    while ((line = reader.ReadLine()) != null)
                        queue.Enqueue(line);
                } catch { }
            });
            t.IsBackground = true;
            t.Start();
            return t;
        }
    }
}
'@
                }

                $ansiPattern = [regex]'\x1B\[[0-9;]*[mGKHF]'

                $psi                        = [System.Diagnostics.ProcessStartInfo]::new()
                $psi.FileName               = 'pwsh.exe'
                $safePath                   = $scriptPath -replace "'", "''"
                $psi.Arguments              = "-NoProfile -ExecutionPolicy Bypass -NonInteractive -Command `"`$OutputEncoding=[System.Text.UTF8Encoding]::new(`$false); `$Host.UI.RawUI.BufferSize=New-Object Management.Automation.Host.Size(220,9999); & '$safePath'`""
                $psi.UseShellExecute        = $false
                $psi.RedirectStandardOutput = $true
                $psi.RedirectStandardError  = $true
                $psi.CreateNoWindow         = $true
                $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
                $psi.StandardErrorEncoding  = [System.Text.UTF8Encoding]::new($false)

                $proc = [System.Diagnostics.Process]::new()
                $proc.StartInfo = $psi
                $proc.Start() | Out-Null

                $errQueue  = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
                $errThread = [EDH.StreamDrainer]::Start($proc.StandardError, $errQueue)

                $stdoutReader = $proc.StandardOutput
                $line = $stdoutReader.ReadLine()
                while ($null -ne $line) {
                    $errLine = $null
                    while ($errQueue.TryDequeue([ref]$errLine)) {
                        $outputQueue.Enqueue('ERROR: ' + $ansiPattern.Replace($errLine, ''))
                    }
                    $outputQueue.Enqueue($ansiPattern.Replace($line, ''))
                    $line = $stdoutReader.ReadLine()
                }

                $proc.WaitForExit()
                $errThread.Join(2000) | Out-Null

                $errLine = $null
                while ($errQueue.TryDequeue([ref]$errLine)) {
                    $outputQueue.Enqueue('ERROR: ' + $ansiPattern.Replace($errLine, ''))
                }
            }
            catch {
                Write-Error "Troubleshooter failed: $_"
            }
            Write-Host ''
            Write-Host 'Done.'
        }
}

function Invoke-DSRegTool {
    <#
    .SYNOPSIS
        Downloads DSRegTool.ps1 from the Azure-Samples GitHub repo (if not present,
        shows a progress bar), then shows the option picker and runs in a live window.
    #>

    $scriptsDir = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell\Scripts'
    $scriptDest = Join-Path $scriptsDir 'DSRegTool.ps1'

    # ── Step 1: download with progress bar (if needed) ───────────────────────────
    if (-not (Test-Path -LiteralPath $scriptDest)) {
        $confirmed = Show-WpfConfirm `
            -Title   'DSRegTool Required' `
            -Heading 'DSRegTool.ps1 is not installed' `
            -Message "DSRegTool.ps1 from Azure-Samples is required.`n`nWould you like to download it now from GitHub?" `
            -Type    'Warning'

        if (-not $confirmed) { return }

        Show-WpfProgress `
            -Title          'Downloading DSRegTool' `
            -SuccessMessage 'DSRegTool.ps1 downloaded successfully.' `
            -AutoCloseDelay 2000 `
            -Variables      @{ destPath = $scriptDest; destDir = $scriptsDir } `
            -Stages         @(
                @{ Label = 'Downloading DSRegTool zip from GitHub...'; Weight = 60 }
                @{ Label = 'Extracting and verifying DSRegTool.ps1...'; Weight = 40 }
            ) `
            -ScriptBlock {
                $result = @{ Success = $false; Error = '' }
                try {
                    $sharedState.StageIndex = 0
                    $zipUrl = 'https://github.com/Azure-Samples/DSRegTool/archive/refs/heads/main.zip'
                    $tmpZip = Join-Path $env:TEMP 'DSRegTool-main.zip'
                    $tmpDir = Join-Path $env:TEMP 'DSRegTool-extract'

                    Invoke-SecureDownload -Uri $zipUrl -OutFile $tmpZip -MinBytes 10240 -ErrorAction Stop

                    $sharedState.StageIndex = 1
                    if (Test-Path $tmpDir) { Remove-Item $tmpDir -Recurse -Force }
                    Expand-Archive -LiteralPath $tmpZip -DestinationPath $tmpDir -Force -ErrorAction Stop

                    $extracted = Get-ChildItem -Path $tmpDir -Filter 'DSRegTool.ps1' -Recurse -ErrorAction Stop |
                                     Select-Object -First 1
                    if (-not $extracted) { throw 'DSRegTool.ps1 not found inside the downloaded zip.' }

                    $knownHash  = $Script:TrustedHashes['DSRegTool']
                    $actualHash = (Get-FileHash -LiteralPath $extracted.FullName -Algorithm SHA256).Hash
                    if ($actualHash -ne $knownHash) {
                        throw ("SHA-256 hash mismatch on DSRegTool.ps1.`n" +
                               "Expected : $knownHash`nActual : $actualHash`n" +
                               "Review the source at: https://github.com/Azure-Samples/DSRegTool")
                    }

                    if (-not (Test-Path -LiteralPath $destDir)) {
                        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
                    }
                    Copy-Item -LiteralPath $extracted.FullName -Destination $destPath -Force -ErrorAction Stop
                    Remove-Item $tmpZip -Force -ErrorAction SilentlyContinue
                    Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue

                    $result.Success = $true
                }
                catch { $result.Error = $_.Exception.Message }
                return $result
            }

        if (-not (Test-Path -LiteralPath $scriptDest)) {
            Show-WpfDialog -Heading 'Download Failed' `
                           -Message 'DSRegTool.ps1 could not be downloaded. Please check your internet connection.' `
                           -Type    'Error'
            return
        }
    }

    # ── Step 2: option picker ────────────────────────────────────────────────────
    $options = @(
        [pscustomobject]@{ Num = '1'; Label = '(1) Troubleshoot Microsoft Entra Register (Workplace Join)' }
        [pscustomobject]@{ Num = '2'; Label = '(2) Troubleshoot Microsoft Entra Join device' }
        [pscustomobject]@{ Num = '3'; Label = '(3) Troubleshoot Microsoft Entra Hybrid Join' }
        [pscustomobject]@{ Num = '4'; Label = '(4) Verify Service Connection Point (SCP)' }
        [pscustomobject]@{ Num = '5'; Label = '(5) Verify health status of the device' }
        [pscustomobject]@{ Num = '6'; Label = '(6) Verify Primary Refresh Token (PRT)' }
        [pscustomobject]@{ Num = '7'; Label = '(7) Collect diagnostic logs' }
    )

    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

    $pickerXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Device Registration Troubleshooter"
        Width="560" Height="420" MinWidth="420" MinHeight="320"
        WindowStartupLocation="CenterScreen" WindowStyle="None"
        ResizeMode="NoResize" Background="#F3F3F3">
    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <Border Grid.Row="0" Background="#0067C0" Padding="12,10" Name="TitleBar">
            <TextBlock Text="Device Registration Troubleshooter" Foreground="White"
                       FontSize="13" FontWeight="SemiBold"/>
        </Border>
        <Border Grid.Row="1" Padding="16,12,16,4">
            <TextBlock Text="Select a troubleshooting option:"
                       FontSize="12" Foreground="#333" TextWrapping="Wrap"/>
        </Border>
        <Border Grid.Row="2" Padding="16,4,16,8">
            <ListBox Name="OptionList" FontSize="12" BorderBrush="#CCCCCC"
                     BorderThickness="1" Background="White" Padding="2">
                <ListBox.ItemContainerStyle>
                    <Style TargetType="ListBoxItem">
                        <Setter Property="Padding" Value="8,6"/>
                        <Setter Property="Cursor" Value="Hand"/>
                    </Style>
                </ListBox.ItemContainerStyle>
            </ListBox>
        </Border>
        <Border Grid.Row="3" Background="#E8E8E8" BorderBrush="#D0D0D0"
                BorderThickness="0,1,0,0" Padding="12,8">
            <DockPanel>
                <Button Name="CancelButton" Content="Cancel" Width="80"
                        Padding="10,4" DockPanel.Dock="Right" HorizontalAlignment="Right"/>
                <Button Name="RunButton" Content="Run" Width="80"
                        Padding="10,4" DockPanel.Dock="Right" HorizontalAlignment="Right"
                        Margin="0,0,8,0" IsEnabled="False"
                        Background="#0067C0" Foreground="White"/>
            </DockPanel>
        </Border>
    </Grid>
</Window>
'@

    $showPicker = {
        param([ref]$resultRef)
        $pr = [System.Xml.XmlNodeReader]::new([xml] $pickerXaml)
        $pw = [Windows.Markup.XamlReader]::Load($pr)
        Register-WpfRenderFix $pw
        $lb = $pw.FindName('OptionList')
        $rb = $pw.FindName('RunButton')
        $cb = $pw.FindName('CancelButton')

        # ── Theme-aware title bar + accent button ──
        $bc = [System.Windows.Media.BrushConverter]::new()
        $thTitle  = if ($Script:Theme -eq 'topnav') { '#1B2A4A' } else { '#0067C0' }
        $thAccent = if ($Script:Theme -eq 'topnav') { '#2E78D2' } else { '#0067C0' }
        $pw.FindName('TitleBar').Background = $bc.ConvertFromString($thTitle)
        $rb.Background = $bc.ConvertFromString($thAccent)

        $pw.FindName('TitleBar').Add_MouseLeftButtonDown({ $pw.DragMove() })
        foreach ($opt in $options) { $lb.Items.Add($opt.Label) | Out-Null }
        $lb.Add_SelectionChanged({ $rb.IsEnabled = ($lb.SelectedIndex -ge 0) })
        $lb.Add_MouseDoubleClick({
            if ($lb.SelectedIndex -ge 0) {
                $rb.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Button]::ClickEvent))
            }
        })
        $rb.Add_Click({ $resultRef.Value = $options[$lb.SelectedIndex].Num; $pw.Close() })
        $cb.Add_Click({ $pw.Close() })
        $pw.ShowDialog() | Out-Null
    }

    $selectedNum = $null
    & $showPicker ([ref]$selectedNum)
    if (-not $selectedNum) { return }

    # ── Step 3: run with live output (execution only — script is already on disk) ─
    $dsregRunBlock = {
        Write-Host '=== Running Device Registration Troubleshooter ==='
        Write-Host "Option selected: $dsregOption"
        Write-Host ''
        try {
            if (-not ('EDH.StreamDrainer' -as [type])) {
                Add-Type -Language CSharp @'
using System.Collections.Concurrent;
using System.IO;
using System.Threading;
namespace EDH {
    public static class StreamDrainer {
        public static Thread Start(StreamReader reader, ConcurrentQueue<string> queue) {
            var t = new Thread(() => {
                try {
                    string line;
                    while ((line = reader.ReadLine()) != null)
                        queue.Enqueue(line);
                } catch { }
            });
            t.IsBackground = true;
            t.Start();
            return t;
        }
    }
}
'@
            }

            $ansiPattern                 = [regex]'\x1B\[[0-9;]*[mGKHF]'
            $psi                         = [System.Diagnostics.ProcessStartInfo]::new()
            $psi.FileName                = 'pwsh.exe'
            $safePath                    = $dsregScriptPath -replace "'", "''"
            $psi.Arguments               = "-NoProfile -ExecutionPolicy Bypass -Command `"`$OutputEncoding=[System.Text.UTF8Encoding]::new(`$false); `$Host.UI.RawUI.BufferSize=New-Object Management.Automation.Host.Size(220,9999); & '$safePath'`""
            $psi.UseShellExecute         = $false
            $psi.RedirectStandardOutput  = $true
            $psi.RedirectStandardError   = $true
            $psi.RedirectStandardInput   = $true
            $psi.CreateNoWindow          = $true
            $psi.StandardOutputEncoding  = [System.Text.UTF8Encoding]::new($false)
            $psi.StandardErrorEncoding   = [System.Text.UTF8Encoding]::new($false)

            $proc = [System.Diagnostics.Process]::new()
            $proc.StartInfo = $psi
            $proc.Start() | Out-Null

            $stdinWriter = $proc.StandardInput
            $stdinWriter.WriteLine($dsregOption)
            if ($dsregOption -eq '7') {
                $stdinWriter.WriteLine('')
                $stdinWriter.WriteLine('')
                $stdinWriter.WriteLine('N')
            }
            $stdinWriter.Close()

            $errQueue  = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
            $errThread = [EDH.StreamDrainer]::Start($proc.StandardError, $errQueue)

            $stdoutReader = $proc.StandardOutput
            $line = $stdoutReader.ReadLine()
            while ($null -ne $line) {
                $errLine = $null
                while ($errQueue.TryDequeue([ref]$errLine)) {
                    $outputQueue.Enqueue('ERROR: ' + $ansiPattern.Replace($errLine, ''))
                }
                $outputQueue.Enqueue($ansiPattern.Replace($line, ''))
                $line = $stdoutReader.ReadLine()
            }

            $proc.WaitForExit()
            $errThread.Join(2000) | Out-Null

            $errLine = $null
            while ($errQueue.TryDequeue([ref]$errLine)) {
                $outputQueue.Enqueue('ERROR: ' + $ansiPattern.Replace($errLine, ''))
            }
        }
        catch {
            Write-Error "DSRegTool failed: $_"
        }
        Write-Host ''
        Write-Host 'Done.'
    }

    # Loop: re-show picker when user clicks Back
    if (-not (Test-TrustedHash -FilePath $scriptDest -ToolName 'DSRegTool')) { return }
    do {
        $script:dsregGoBack = $false

        Show-WpfScriptRunner `
            -Title       'Device Registration Troubleshooter' `
            -ScriptBlock $dsregRunBlock `
            -Variables   @{ dsregScriptPath = $scriptDest; dsregOption = $selectedNum } `
            -BackAction  { $script:dsregGoBack = $true }

        if ($script:dsregGoBack) {
            $selectedNum = $null
            & $showPicker ([ref]$selectedNum)
            if (-not $selectedNum) { break }
        }
    } while ($script:dsregGoBack)
}

function Invoke-IntuneConnectivityTest {
    <#
    .SYNOPSIS
        Downloads Test-IntuneConnectivity.ps1 from GitHub (if not present, shows a
        progress bar), then runs it with live output in the WPF console.
    #>

    $scriptsDir = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell\Scripts'
    $scriptDest = Join-Path $scriptsDir 'Test-IntuneConnectivity.ps1'

    # ── Step 1: download with progress bar (if needed) ───────────────────────────
    if (-not (Test-Path -LiteralPath $scriptDest)) {
        $confirmed = Show-WpfConfirm `
            -Title   'Script Required' `
            -Heading 'Test-IntuneConnectivity.ps1 is not installed' `
            -Message "Test-IntuneConnectivity.ps1 is required.`n`nWould you like to download it now from GitHub?" `
            -Type    'Warning'

        if (-not $confirmed) { return }

        Show-WpfProgress `
            -Title          'Downloading Script' `
            -SuccessMessage 'Test-IntuneConnectivity.ps1 downloaded successfully.' `
            -AutoCloseDelay 2000 `
            -Variables      @{ destPath = $scriptDest; destDir = $scriptsDir } `
            -Stages         @(
                @{ Label = 'Downloading Test-IntuneConnectivity.ps1 from GitHub...'; Weight = 100 }
            ) `
            -ScriptBlock {
                $result = @{ Success = $false; Error = '' }
                try {
                    $sharedState.StageIndex = 0
                    $rawUrl = 'https://raw.githubusercontent.com/jbasuroy369/Intune-Script-Samples/refs/heads/main/Test-IntuneConnectivity.ps1'

                    if (-not (Test-Path -LiteralPath $destDir)) {
                        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
                    }

                    $knownHash = $Script:TrustedHashes['IntuneConnectivity']
                    Invoke-SecureDownload -Uri $rawUrl -OutFile $destPath `
                                         -MinBytes       5120 `
                                         -ExpectedSha256 $knownHash `
                                         -ErrorAction    Stop
                    $result.Success = $true
                }
                catch { $result.Error = $_.Exception.Message }
                return $result
            }

        if (-not (Test-Path -LiteralPath $scriptDest)) {
            Show-WpfDialog -Heading 'Download Failed' `
                           -Message 'Test-IntuneConnectivity.ps1 could not be downloaded. Please check your internet connection.' `
                           -Type    'Error'
            return
        }
    }

    # ── Step 2: run with live output ─────────────────────────────────────────────
    $intuneRunBlock = {
        Write-Host 'Starting Intune Connectivity Test...'
        Write-Host ''
        try {
            if (-not ('EDH.StreamDrainer' -as [type])) {
                Add-Type -Language CSharp @'
using System.Collections.Concurrent;
using System.IO;
using System.Threading;
namespace EDH {
    public static class StreamDrainer {
        public static Thread Start(StreamReader reader, ConcurrentQueue<string> queue) {
            var t = new Thread(() => {
                try {
                    string line;
                    while ((line = reader.ReadLine()) != null)
                        queue.Enqueue(line);
                } catch { }
            });
            t.IsBackground = true;
            t.Start();
            return t;
        }
    }
}
'@
            }

            $ansiPattern = [regex]'\x1B\[[0-9;]*[mGKHF]'

            $psi                        = [System.Diagnostics.ProcessStartInfo]::new()
            $psi.FileName               = 'pwsh.exe'
            $safePath                   = $scriptPath -replace "'", "''"
            $psi.Arguments              = "-NoProfile -ExecutionPolicy Bypass -NonInteractive -Command `"`$OutputEncoding=[System.Text.UTF8Encoding]::new(`$false); `$Host.UI.RawUI.BufferSize=New-Object Management.Automation.Host.Size(220,9999); & '$safePath'`""
            $psi.UseShellExecute        = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError  = $true
            $psi.CreateNoWindow         = $true
            $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
            $psi.StandardErrorEncoding  = [System.Text.UTF8Encoding]::new($false)

            $proc = [System.Diagnostics.Process]::new()
            $proc.StartInfo = $psi
            $proc.Start() | Out-Null

            $errQueue  = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
            $errThread = [EDH.StreamDrainer]::Start($proc.StandardError, $errQueue)

            $stdoutReader = $proc.StandardOutput
            $line = $stdoutReader.ReadLine()
            while ($null -ne $line) {
                $errLine = $null
                while ($errQueue.TryDequeue([ref]$errLine)) {
                    $outputQueue.Enqueue('ERROR: ' + $ansiPattern.Replace($errLine, ''))
                }
                $outputQueue.Enqueue($ansiPattern.Replace($line, ''))
                $line = $stdoutReader.ReadLine()
            }

            $proc.WaitForExit()
            $errThread.Join(2000) | Out-Null

            $errLine = $null
            while ($errQueue.TryDequeue([ref]$errLine)) {
                $outputQueue.Enqueue('ERROR: ' + $ansiPattern.Replace($errLine, ''))
            }
        }
        catch {
            Write-Error "Intune Connectivity Test failed: $_"
        }
        Write-Host ''
        Write-Host 'Done.'
    }

    if (-not (Test-TrustedHash -FilePath $scriptDest -ToolName 'IntuneConnectivity')) { return }
    Show-WpfScriptRunner `
        -Title       'Intune Connectivity Test' `
        -Variables   @{ scriptPath = $scriptDest } `
        -ScriptBlock $intuneRunBlock
}

# ─────────────────────────────────────────────────────────────────────────────
# Settings Dialog — config.json editor
# ─────────────────────────────────────────────────────────────────────────────

function Show-SettingsDialog {
    <#
    .SYNOPSIS
        Opens a WPF dialog to manage config.json settings.
        • Tools & Scripts tab — manage built-in hashes and add custom tools
          (PSGallery scripts / GitHub releases).
        • Event Log Sources tab — manage EDH Event Viewer log channels.
        Changes are auto-saved to config.json.
    #>

    $cfgPath = Join-Path $Script:RootPath 'config.json'
    if (-not (Test-Path -LiteralPath $cfgPath)) {
        Show-WpfDialog -Heading 'Config not found' `
                       -Message "config.json was not found at:`n$cfgPath" -Type 'Error'
        return
    }

    $cfgRaw = Get-Content -LiteralPath $cfgPath -Raw
    try {
        $cfg = $cfgRaw | ConvertFrom-Json
    } catch {
        Show-WpfDialog -Heading 'Configuration Error' -Message "config.json could not be parsed:`n$($_.Exception.Message)" -Type 'Error'
        return
    }

    $safeTitle = 'EDH — Settings'
    $settingsTitleBg  = switch ($Script:Theme) { 'topnav' { '#1B2A4A' } 'card' { '#FAFAFA' } default { '#0067C0' } }
    $settingsTitleFg  = if ($Script:Theme -eq 'card') { '#1A1A1A' } else { 'White' }
    $settingsCloseFg  = if ($Script:Theme -eq 'card') { '#888' } else { 'White' }
    $settingsWindowBg = switch ($Script:Theme) { 'topnav' { '#EBEEF3' } 'card' { 'White' } default { '#F3F3F3' } }
    $settingsFooterBg = switch ($Script:Theme) { 'topnav' { '#D8DDE6' } 'card' { '#FAFAFA' } default { '#E8E8E8' } }
    $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$safeTitle"
        Width="880" Height="640"
        WindowStartupLocation="CenterScreen"
        ResizeMode="NoResize"
        WindowStyle="None"
        AllowsTransparency="True" Background="Transparent">
    <Border Background="$settingsWindowBg" CornerRadius="8" Margin="8"
            BorderBrush="#D0D0D0" BorderThickness="1">
        <Border.Effect>
            <DropShadowEffect BlurRadius="16" ShadowDepth="3" Opacity="0.18" Color="#000"/>
        </Border.Effect>
    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Title bar -->
        <Border Grid.Row="0" Background="$settingsTitleBg" CornerRadius="8,8,0,0" Padding="12,8" Name="TitleBar">
            <DockPanel>
                <TextBlock Text="$safeTitle" Foreground="$settingsTitleFg" FontSize="13"
                           FontWeight="SemiBold" VerticalAlignment="Center"/>
                <Button Name="CloseWinBtn" Content="&#x2715;" DockPanel.Dock="Right"
                        FontSize="14" Padding="8,2" Background="Transparent"
                        Foreground="$settingsCloseFg" BorderThickness="0" Cursor="Hand"
                        HorizontalAlignment="Right"/>
            </DockPanel>
        </Border>

        <!-- Tab control -->
        <TabControl Grid.Row="1" Margin="12,8,12,4" Name="SettingsTabs">

            <!-- General (Appearance + Options) -->
            <TabItem Header="General">
                <Grid Margin="8">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>

                    <TextBlock Grid.Row="0" TextWrapping="Wrap" Foreground="#555" FontSize="11.5"
                               Margin="0,0,0,8"
                               Text="Choose a visual theme for the EDH window. Changes take effect after restart."/>

                    <StackPanel Grid.Row="1" Orientation="Horizontal" Margin="0,4,0,0">
                        <TextBlock Text="Theme:" FontSize="13" VerticalAlignment="Center"
                                   Margin="0,0,8,0"/>
                        <ComboBox Name="ThemeCombo" Width="220" FontSize="13"
                                  VerticalAlignment="Center">
                            <ComboBoxItem Content="Fluent" Tag="fluent"/>
                            <ComboBoxItem Content="Fluent Card" Tag="card"/>
                            <ComboBoxItem Content="Top Nav" Tag="topnav"/>
                        </ComboBox>
                    </StackPanel>

                    <TextBlock Grid.Row="2" TextWrapping="Wrap" Foreground="#888" FontSize="11"
                               Margin="0,16,0,0"
                               Text="&#x2022; Fluent &#x2014; Blue title bar with rounded tab navigation.&#x0A;&#x2022; Fluent Card &#x2014; Rounded card window with light title bar, drop shadow, and soft tabs.&#x0A;&#x2022; Top Nav &#x2014; Dark navy header with horizontal pill-style navigation."/>

                    <Border Grid.Row="3" BorderBrush="#D0D0D0" BorderThickness="0,1,0,0" Margin="0,16,0,0" Padding="0,12,0,0">
                        <StackPanel>
                            <CheckBox Name="AutoUpdateCheck" Content="Check for tool updates on startup" FontSize="13" Margin="0,0,0,6"/>
                            <TextBlock TextWrapping="Wrap" Foreground="#888" FontSize="11"
                                       Text="When enabled, EDH checks for newer versions of your custom tools during loading. No files are downloaded automatically."/>
                            <CheckBox Name="CleanupOnCloseCheck" Content="Remove custom tools and scripts when EDH closes" FontSize="13" Margin="0,14,0,6"/>
                            <TextBlock TextWrapping="Wrap" Foreground="#888" FontSize="11"
                                       Text="When enabled, all downloaded custom tools and scripts are automatically removed when the EDH window is closed."/>
                        </StackPanel>
                    </Border>
                </Grid>
            </TabItem>

            <!-- Tools and Scripts -->
            <TabItem Header="Tools &amp; Scripts">
                <Grid Margin="8">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <TextBlock Grid.Row="0" TextWrapping="Wrap" Foreground="#555" FontSize="11.5"
                               Margin="0,0,0,8"
                               Text="Manage downloadable scripts and tools. Built-in entries show hash verification for security. Use Add to register new tools from PSGallery or GitHub."/>

                    <ListView Grid.Row="1" Name="ToolList"
                              BorderBrush="#CCC" BorderThickness="1"
                              SelectionMode="Single">
                        <ListView.View>
                            <GridView>
                                <GridViewColumn Header="Name"        Width="140" DisplayMemberBinding="{Binding Name}"/>
                                <GridViewColumn Header="Description" Width="210" DisplayMemberBinding="{Binding Description}"/>
                                <GridViewColumn Header="Source"      Width="100" DisplayMemberBinding="{Binding SourceType}"/>
                                <GridViewColumn Header="Category"    Width="80"  DisplayMemberBinding="{Binding Category}"/>
                                <GridViewColumn Header="Hash"        Width="160" DisplayMemberBinding="{Binding HashShort}"/>
                                <GridViewColumn Header="Type"        Width="70"  DisplayMemberBinding="{Binding EntryType}"/>
                            </GridView>
                        </ListView.View>
                    </ListView>

                    <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="0,8,0,0">
                        <Button Name="ToolAddBtn"    Content="Add"    Padding="14,4" Margin="0,0,6,0"/>
                        <Button Name="ToolEditBtn"   Content="Edit"   Padding="14,4" Margin="0,0,6,0"/>
                        <Button Name="ToolRemoveBtn" Content="Remove" Padding="14,4"/>
                    </StackPanel>
                </Grid>
            </TabItem>

            <!-- Monitored Services -->
            <TabItem Header="Monitored Services">
                <Grid Margin="8">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <TextBlock Grid.Row="0" TextWrapping="Wrap" Foreground="#555" FontSize="11.5"
                               Margin="0,0,0,8"
                               Text="Windows services monitored in the Toolbox. The recommended startup type is compared against the actual value to highlight misconfigurations."/>

                    <ListView Grid.Row="1" Name="SvcList"
                              BorderBrush="#CCC" BorderThickness="1"
                              SelectionMode="Single">
                        <ListView.View>
                            <GridView>
                                <GridViewColumn Header="Display Name"   Width="210" DisplayMemberBinding="{Binding DisplayName}"/>
                                <GridViewColumn Header="Service Name"   Width="200" DisplayMemberBinding="{Binding ServiceName}"/>
                                <GridViewColumn Header="Recommended"    Width="160" DisplayMemberBinding="{Binding Recommended}"/>
                            </GridView>
                        </ListView.View>
                    </ListView>

                    <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="0,8,0,0">
                        <Button Name="SvcAddBtn"    Content="Add"    Padding="14,4" Margin="0,0,6,0"/>
                        <Button Name="SvcEditBtn"   Content="Edit"   Padding="14,4" Margin="0,0,6,0"/>
                        <Button Name="SvcRemoveBtn" Content="Remove" Padding="14,4"/>
                    </StackPanel>

                    <Border Grid.Row="3" Background="#FFF8E5" BorderBrush="#F0C060"
                            BorderThickness="1" CornerRadius="3" Margin="0,8,0,0" Padding="8,5">
                        <TextBlock TextWrapping="Wrap" FontSize="11" Foreground="#7A4F00">
                            ⚠ The default entries reflect standard Windows service configurations. Modifying these will change how EDH reports service health — services that don't match the recommended startup type will be flagged as unhealthy. Only change these if you know the expected configuration for your environment.
                        </TextBlock>
                    </Border>
                </Grid>
            </TabItem>

            <!-- Event Log Sources -->
            <TabItem Header="Event Log Sources">
                <Grid Margin="8">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <TextBlock Grid.Row="0" TextWrapping="Wrap" Foreground="#555" FontSize="11.5"
                               Margin="0,0,0,8"
                               Text="Event log sources grouped by category. These appear in the EDH Event Viewer tab."/>

                    <TreeView Grid.Row="1" Name="EvtTree"
                              BorderBrush="#CCC" BorderThickness="1"/>

                    <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="0,8,0,0">
                        <Button Name="EvtAddGroupBtn"    Content="Add Group"     Padding="14,4" Margin="0,0,6,0"/>
                        <Button Name="EvtAddSubGroupBtn" Content="Add Sub-Group" Padding="14,4" Margin="0,0,6,0"/>
                        <Button Name="EvtAddEntryBtn"    Content="Add Entry"     Padding="14,4" Margin="0,0,6,0"/>
                        <Button Name="EvtEditBtn"        Content="Edit"          Padding="14,4" Margin="0,0,6,0"/>
                        <Button Name="EvtRemoveBtn"      Content="Remove"        Padding="14,4"/>
                    </StackPanel>
                </Grid>
            </TabItem>
        </TabControl>

        <!-- Footer -->
        <Border Grid.Row="2" Background="$settingsFooterBg" CornerRadius="0,0,8,8" BorderBrush="#D0D0D0"
                BorderThickness="0,1,0,0" Padding="12,10">
            <DockPanel>
                <Button Name="OkBtn"     Content="OK"     Width="90" Padding="10,4"
                        DockPanel.Dock="Right" HorizontalAlignment="Right"/>
                <TextBlock Name="StatusText" Text="" FontSize="11" Foreground="#555"
                           VerticalAlignment="Center"/>
            </DockPanel>
        </Border>
    </Grid>
    </Border>
</Window>
"@

    try {
        $reader = [System.Xml.XmlNodeReader]::new([xml] $xaml)
        $settingsWin = [Windows.Markup.XamlReader]::Load($reader)
        Register-WpfRenderFix $settingsWin
    } catch {
        Show-WpfDialog -Heading 'Settings failed to load' -Message $_.Exception.Message -Type 'Error'
        return
    }

    $settingsWin.FindName('TitleBar').Add_MouseLeftButtonDown({ $settingsWin.DragMove() })
    $settingsWin.FindName('CloseWinBtn').Add_Click({ $settingsWin.Close() })

    $toolList   = $settingsWin.FindName('ToolList')
    $evtTree    = $settingsWin.FindName('EvtTree')
    $statusText = $settingsWin.FindName('StatusText')

    # ── In-memory data stores ────────────────────────────────────────────────
    # Built-in entries (from trustedHashes — read-only for removal)
    $script:_settingsBuiltIn = [System.Collections.Generic.List[hashtable]]::new()
    # Custom entries (from customTools — full CRUD)
    $script:_settingsCustom  = [System.Collections.Generic.List[hashtable]]::new()
    $script:_settingsEvtSrc  = [ordered]@{}
    $script:_settingsDirty   = $false

    # ── Theme ComboBox ───────────────────────────────────────────────────────
    $themeCombo = $settingsWin.FindName('ThemeCombo')
    $currentTheme = if ($Script:Theme) { $Script:Theme } else { 'fluent' }
    for ($i = 0; $i -lt $themeCombo.Items.Count; $i++) {
        if ($themeCombo.Items[$i].Tag -eq $currentTheme) {
            $themeCombo.SelectedIndex = $i
            break
        }
    }

    # ── Auto-update check toggle ─────────────────────────────────────────────
    $autoUpdateChk = $settingsWin.FindName('AutoUpdateCheck')
    $autoUpdateChk.IsChecked = if ($cfg.settings.autoCheckUpdates) { $true } else { $false }

    # ── Cleanup on close toggle ──────────────────────────────────────────────
    $cleanupOnCloseChk = $settingsWin.FindName('CleanupOnCloseCheck')
    $cleanupOnCloseChk.IsChecked = if ($cfg.settings.cleanupOnClose) { $true } else { $false }

    # ── Populate Tools & Scripts list ────────────────────────────────────────
    $populateToolList = {
        $toolList.Items.Clear()
        foreach ($entry in $script:_settingsBuiltIn) {
            $hashShort = if ($entry.Hash.Length -gt 16) { $entry.Hash.Substring(0,16) + '...' } else { $entry.Hash }
            $descDisplay = if ($entry.Description -and $entry.Description -ne '') { $entry.Description } else { $entry.File }
            $item = [PSCustomObject]@{
                Name        = $entry.Name
                Description = $descDisplay
                SourceType  = 'GitHub'
                Category    = if ($entry.File -match '\.exe') { 'Tools' } else { 'Scripts' }
                HashShort   = $hashShort
                EntryType   = 'Built-in'
                _IsBuiltIn  = $true
            }
            $toolList.Items.Add($item) | Out-Null
        }
        foreach ($entry in $script:_settingsCustom) {
            $hashShort = if ($entry.Hash -and $entry.Hash.Length -gt 16) { $entry.Hash.Substring(0,16) + '...' } else { $entry.Hash }
            $item = [PSCustomObject]@{
                Name        = $entry.Name
                Description = $entry.Description
                SourceType  = $entry.SourceType
                Category    = $entry.Category
                HashShort   = if ($hashShort) { $hashShort } else { '—' }
                EntryType   = 'Custom'
                _IsBuiltIn  = $false
            }
            $toolList.Items.Add($item) | Out-Null
        }
    }

    # Load built-in entries from tools.builtIn
    foreach ($prop in $cfg.tools.builtIn.PSObject.Properties) {
        if ($prop.Name -like '_*') { continue }
        $script:_settingsBuiltIn.Add(@{
            Name        = $prop.Name
            Hash        = $prop.Value.hash
            Source      = $prop.Value.source
            File        = $prop.Value.file
            Verified    = $prop.Value.verified
            Description = if ($prop.Value.description) { $prop.Value.description } else { '' }
            Note        = if ($prop.Value.note) { $prop.Value.note } else { '' }
        })
    }

    # Load custom entries from tools.custom
    if ($cfg.tools.custom) {
        foreach ($ct in $cfg.tools.custom) {
            $script:_settingsCustom.Add(@{
                Name              = $ct.name
                Description       = $ct.description
                SourceType        = if ($ct.sourceType -eq 'GitHub') { 'GitHubRelease' } else { $ct.sourceType }
                ScriptName        = if ($ct.scriptName) { $ct.scriptName } else { '' }
                RepoUrl           = if ($ct.repoUrl) { $ct.repoUrl } else { '' }
                FileUrl           = if ($ct.fileUrl) { $ct.fileUrl } else { '' }
                Hash              = if ($ct.hash) { $ct.hash } else { '' }
                HashConfirmed     = if ($null -ne $ct.hashConfirmed) { [bool]$ct.hashConfirmed } else { $false }
                Category          = $ct.category
                File              = if ($ct.file) { $ct.file } else { '' }
                RunMode           = if ($ct.runMode) { $ct.runMode } else { 'Wrapper' }
                InstalledVersion  = if ($ct.installedVersion) { $ct.installedVersion } else { '' }
                InstalledCommitSha = if ($ct.installedCommitSha) { $ct.installedCommitSha } else { '' }
            })
        }
    }
    & $populateToolList

    # ── Add Tool dialog ──────────────────────────────────────────────────────
    $showAddToolDialog = {
        param([hashtable]$Existing)
        $isEdit = ($null -ne $Existing)
        $dlgTitle = if ($isEdit) { 'Edit Tool' } else { 'Add Tool / Script' }
        $safeDlgTitle = [System.Security.SecurityElement]::Escape($dlgTitle)
        $addXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="$safeDlgTitle" Width="520" SizeToContent="Height"
        WindowStartupLocation="CenterOwner"
        ResizeMode="NoResize" WindowStyle="None"
        AllowsTransparency="True" Background="Transparent">
    <Border Background="$settingsWindowBg" CornerRadius="8" Margin="8"
            BorderBrush="#D0D0D0" BorderThickness="1">
        <Border.Effect>
            <DropShadowEffect BlurRadius="16" ShadowDepth="3" Opacity="0.18" Color="#000"/>
        </Border.Effect>
    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
        </Grid.RowDefinitions>

        <!-- Title bar -->
        <Border Grid.Row="0" Background="$settingsTitleBg" CornerRadius="8,8,0,0" Padding="12,8" Name="DlgTitleBar">
            <DockPanel>
                <TextBlock Text="$safeDlgTitle" Foreground="$settingsTitleFg" FontSize="13"
                           FontWeight="SemiBold" VerticalAlignment="Center"/>
                <TextBlock Name="DlgCloseX" Text="&#x2715;" DockPanel.Dock="Right"
                           FontSize="14" Foreground="$settingsCloseFg" Cursor="Hand"
                           VerticalAlignment="Center" HorizontalAlignment="Right"/>
            </DockPanel>
        </Border>

        <Grid Grid.Row="1" Margin="16">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <Grid.ColumnDefinitions>
            <ColumnDefinition Width="90"/>
            <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>

        <TextBlock Grid.Row="0" Grid.Column="0" Text="Name" VerticalAlignment="Center" Margin="0,0,0,8"/>
        <TextBox   Grid.Row="0" Grid.Column="1" Name="AdName" Margin="0,0,0,8" Padding="4,3"/>

        <TextBlock Grid.Row="1" Grid.Column="0" Text="Description" VerticalAlignment="Center" Margin="0,0,0,8"/>
        <TextBox   Grid.Row="1" Grid.Column="1" Name="AdDesc" Margin="0,0,0,8" Padding="4,3"
                   TextWrapping="Wrap" AcceptsReturn="False" Height="40"/>

        <TextBlock Grid.Row="2" Grid.Column="0" Text="Source" VerticalAlignment="Center" Margin="0,0,0,8"/>
        <ComboBox  Grid.Row="2" Grid.Column="1" Name="AdSource" Margin="0,0,0,8" Padding="4,3">
            <ComboBoxItem Content="PSGallery" IsSelected="True"/>
            <ComboBoxItem Content="GitHub Release"/>
            <ComboBoxItem Content="GitHub File"/>
        </ComboBox>

        <!-- PSGallery fields -->
        <TextBlock Grid.Row="3" Grid.Column="0" Name="AdScriptLbl" Text="Script Name" VerticalAlignment="Center" Margin="0,0,0,8"/>
        <TextBox   Grid.Row="3" Grid.Column="1" Name="AdScriptName" Margin="0,0,0,8" Padding="4,3"/>

        <!-- GitHub Release fields -->
        <TextBlock Grid.Row="4" Grid.Column="0" Name="AdRepoLbl" Text="Repo URL" VerticalAlignment="Center" Margin="0,0,0,8" Visibility="Collapsed"/>
        <TextBox   Grid.Row="4" Grid.Column="1" Name="AdRepoUrl" Margin="0,0,0,8" Padding="4,3" Visibility="Collapsed"
                   FontFamily="Consolas" FontSize="11"/>

        <!-- GitHub File fields -->
        <TextBlock Grid.Row="5" Grid.Column="0" Name="AdFileUrlLbl" Text="File URL" VerticalAlignment="Center" Margin="0,0,0,8" Visibility="Collapsed"/>
        <TextBox   Grid.Row="5" Grid.Column="1" Name="AdFileUrl" Margin="0,0,0,8" Padding="4,3" Visibility="Collapsed"
                   FontFamily="Consolas" FontSize="11"/>

        <!-- Run Mode -->
        <TextBlock Grid.Row="7" Grid.Column="0" Name="AdRunModeLbl" Text="Run Mode" VerticalAlignment="Center" Margin="0,0,0,8"/>
        <ComboBox  Grid.Row="7" Grid.Column="1" Name="AdRunMode" Margin="0,0,0,8" Padding="4,3">
            <ComboBoxItem Content="Wrapper (live output)" IsSelected="True"/>
            <ComboBoxItem Content="Separate Process"/>
        </ComboBox>

        <!-- Info text -->
        <TextBlock Grid.Row="8" Grid.ColumnSpan="2" Name="AdInfo" TextWrapping="Wrap"
                   FontSize="10.5" Foreground="#888" Margin="0,0,0,8"
                   Text="PSGallery: The script will be installed via Install-Script. No hash required."/>

        <StackPanel Grid.Row="9" Grid.ColumnSpan="2" Orientation="Horizontal"
                    HorizontalAlignment="Right" Margin="0,6,0,0">
            <Button Name="AdOk"     Content="OK"     Width="80" Padding="6,4" Margin="0,0,6,0" IsDefault="True"/>
            <Button Name="AdCancel" Content="Cancel" Width="80" Padding="6,4" IsCancel="True"/>
        </StackPanel>
    </Grid>
    </Grid>
    </Border>
</Window>
"@
        $adr = [System.Xml.XmlNodeReader]::new([xml] $addXaml)
        $adw = [Windows.Markup.XamlReader]::Load($adr)
        Register-WpfRenderFix $adw
        $adw.Owner = $settingsWin
        $adw.FindName('DlgTitleBar').Add_MouseLeftButtonDown({ $adw.DragMove() })
        $adw.FindName('DlgCloseX').Add_MouseLeftButtonDown({ $adw.Close() })

        $adSource     = $adw.FindName('AdSource')
        $adScriptLbl  = $adw.FindName('AdScriptLbl')
        $adScriptName = $adw.FindName('AdScriptName')
        $adRepoLbl    = $adw.FindName('AdRepoLbl')
        $adRepoUrl    = $adw.FindName('AdRepoUrl')
        $adFileUrlLbl = $adw.FindName('AdFileUrlLbl')
        $adFileUrl    = $adw.FindName('AdFileUrl')
        $adRunModeLbl = $adw.FindName('AdRunModeLbl')
        $adRunMode    = $adw.FindName('AdRunMode')
        $adInfo       = $adw.FindName('AdInfo')

        # Toggle fields based on source selection
        $adSource.Add_SelectionChanged({
            $sel = $adSource.SelectedIndex
            # Hide all conditional fields first
            $adScriptLbl.Visibility  = 'Collapsed'; $adScriptName.Visibility = 'Collapsed'
            $adRepoLbl.Visibility    = 'Collapsed'; $adRepoUrl.Visibility    = 'Collapsed'
            $adFileUrlLbl.Visibility = 'Collapsed'; $adFileUrl.Visibility    = 'Collapsed'

            if ($sel -eq 0) {
                # PSGallery
                $adScriptLbl.Visibility  = 'Visible'
                $adScriptName.Visibility = 'Visible'
                $adInfo.Text = 'PSGallery: The script will be installed via Install-Script. No hash required.'
            }
            elseif ($sel -eq 1) {
                # GitHub Release
                $adRepoLbl.Visibility = 'Visible'; $adRepoUrl.Visibility = 'Visible'
                $adInfo.Text = "GitHub Release: Downloads the latest release asset. If the release has multiple files, you'll choose which one. Hash is computed automatically after download."
            }
            else {
                # GitHub File
                $adFileUrlLbl.Visibility = 'Visible'; $adFileUrl.Visibility = 'Visible'
                $adInfo.Text = "GitHub File: Downloads a specific file directly from a repository. Paste the raw URL or the normal GitHub file URL. Hash is computed automatically after download."
            }
        })

        # Pre-populate for edit
        if ($isEdit) {
            $adw.FindName('AdName').Text = $Existing.Name
            $adw.FindName('AdName').IsReadOnly = $true
            $adw.FindName('AdName').Background = [System.Windows.Media.Brushes]::WhiteSmoke
            $adw.FindName('AdDesc').Text = $Existing.Description
            if ($Existing.SourceType -eq 'GitHubRelease') {
                $adSource.SelectedIndex = 1
                $adRepoUrl.Text = $Existing.RepoUrl
            } elseif ($Existing.SourceType -eq 'GitHubFile') {
                $adSource.SelectedIndex = 2
                $adFileUrl.Text = $Existing.FileUrl
            } else {
                $adSource.SelectedIndex = 0
                $adScriptName.Text = $Existing.ScriptName
            }
            if ($Existing.RunMode -eq 'SeparateProcess') {
                $adRunMode.SelectedIndex = 1
            } else {
                $adRunMode.SelectedIndex = 0
            }
        }

        $script:_addResult = $null
        $adw.FindName('AdOk').Add_Click({
            $name = $adw.FindName('AdName').Text.Trim()
            $desc = $adw.FindName('AdDesc').Text.Trim()
            if ($name -eq '') {
                Show-WpfDialog -Heading 'Validation' -Message 'Name is required.' -Type 'Warning'
                return
            }

            $srcIdx = $adSource.SelectedIndex

            if ($srcIdx -eq 0) {
                # PSGallery
                $sn = $adScriptName.Text.Trim()
                if ($sn -eq '') {
                    Show-WpfDialog -Heading 'Validation' -Message 'Script Name is required for PSGallery source.' -Type 'Warning'
                    return
                }
                $script:_addResult = @{
                    Name        = $name
                    Description = $desc
                    SourceType  = 'PSGallery'
                    ScriptName  = $sn
                    RepoUrl     = ''
                    FileUrl     = ''
                    Hash        = ''
                    Category    = 'Scripts'
                    File        = ''
                    RunMode     = if ($adRunMode.SelectedIndex -eq 1) { 'SeparateProcess' } else { 'Wrapper' }
                }
            }
            elseif ($srcIdx -eq 1) {
                # GitHub Release
                $repo = $adRepoUrl.Text.Trim()
                if ($repo -eq '' -or $repo -notmatch '^https://github\.com/[^/]+/[^/]+') {
                    Show-WpfDialog -Heading 'Validation' -Message 'A valid GitHub repo URL is required (https://github.com/owner/repo).' -Type 'Warning'
                    return
                }
                $script:_addResult = @{
                    Name        = $name
                    Description = $desc
                    SourceType  = 'GitHubRelease'
                    ScriptName  = ''
                    RepoUrl     = $repo
                    FileUrl     = ''
                    Hash        = ''
                    Category    = ''
                    File        = ''
                    RunMode     = if ($adRunMode.SelectedIndex -eq 1) { 'SeparateProcess' } else { 'Wrapper' }
                }
            }
            else {
                # GitHub File
                $furl = $adFileUrl.Text.Trim()
                if ($furl -eq '' -or $furl -notmatch '^https://(github\.com|raw\.githubusercontent\.com)/') {
                    Show-WpfDialog -Heading 'Validation' -Message "A valid GitHub file URL is required.`n`nExamples:`nhttps://raw.githubusercontent.com/owner/repo/main/script.ps1`nhttps://github.com/owner/repo/blob/main/script.ps1" -Type 'Warning'
                    return
                }
                $script:_addResult = @{
                    Name        = $name
                    Description = $desc
                    SourceType  = 'GitHubFile'
                    ScriptName  = ''
                    RepoUrl     = ''
                    FileUrl     = $furl
                    Hash        = ''
                    Category    = ''
                    File        = ''
                    RunMode     = if ($adRunMode.SelectedIndex -eq 1) { 'SeparateProcess' } else { 'Wrapper' }
                }
            }
            $adw.Close()
        })
        $adw.FindName('AdCancel').Add_Click({ $adw.Close() })
        $adw.ShowDialog() | Out-Null
        return $script:_addResult
    }

    # ── Download & install helper ────────────────────────────────────────────
    # ── Asset picker dialog (for GitHub Release with multiple assets) ──
    $showAssetPicker = {
        param([array]$Assets)
        $pickerXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="Choose Release Asset" Width="460" SizeToContent="Height"
        WindowStartupLocation="CenterOwner"
        ResizeMode="NoResize" WindowStyle="None" Background="#F3F3F3">
    <Grid Margin="16">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <TextBlock Grid.Row="0" Text="This release has multiple files. Choose which one to download:"
                   TextWrapping="Wrap" Margin="0,0,0,10"/>
        <ListBox Grid.Row="1" Name="AssetList" Height="180" Margin="0,0,0,10"
                 FontFamily="Consolas" FontSize="12"/>
        <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right">
            <Button Name="PickOk"     Content="Download" Width="90" Padding="6,4" Margin="0,0,6,0" IsDefault="True"/>
            <Button Name="PickCancel" Content="Cancel"   Width="80" Padding="6,4" IsCancel="True"/>
        </StackPanel>
    </Grid>
</Window>
"@
        $pkr = [System.Xml.XmlNodeReader]::new([xml] $pickerXaml)
        $pkw = [Windows.Markup.XamlReader]::Load($pkr)
        Register-WpfRenderFix $pkw
        $pkw.Owner = $settingsWin
        $assetList = $pkw.FindName('AssetList')

        foreach ($a in $Assets) {
            $sizeMB = [math]::Round($a.size / 1MB, 1)
            $assetList.Items.Add("$($a.name)  ($sizeMB MB)") | Out-Null
        }
        $assetList.SelectedIndex = 0

        $script:_pickedAssetIdx = -1
        $pkw.FindName('PickOk').Add_Click({
            $script:_pickedAssetIdx = $assetList.SelectedIndex
            $pkw.Close()
        })
        $pkw.FindName('PickCancel').Add_Click({ $pkw.Close() })
        $pkw.ShowDialog() | Out-Null
        return $script:_pickedAssetIdx
    }

    $downloadTool = {
        param([hashtable]$Entry)
        $binDir = Join-Path $Script:RootPath 'bin'
        if (-not (Test-Path $binDir)) { New-Item -ItemType Directory -Path $binDir -Force | Out-Null }

        if ($Entry.SourceType -eq 'PSGallery') {
            # ── PSGallery: Install via Install-Script ──
            try {
                $scriptName = $Entry.ScriptName
                Install-Script -Name $scriptName -Force -Scope CurrentUser -Confirm:$false -ErrorAction Stop
                $Entry.Category = 'Scripts'
                $Entry.File = "$scriptName.ps1"
                # Track installed version
                try {
                    $installedInfo = Get-InstalledScript -Name $scriptName -ErrorAction SilentlyContinue
                    $Entry.InstalledVersion = if ($installedInfo) { $installedInfo.Version.ToString() } else { '' }
                } catch { $Entry.InstalledVersion = '' }
                return @{ Success = $true; Message = "Installed '$scriptName' from PSGallery." }
            } catch {
                return @{ Success = $false; Message = "Failed to install from PSGallery: $($_.Exception.Message)" }
            }
        }
        elseif ($Entry.SourceType -eq 'GitHubFile') {
            # ── GitHub File: direct download from a specific URL ──
            try {
                $rawUrl = $Entry.FileUrl
                # Convert github.com/blob/ URL to raw.githubusercontent.com if needed
                if ($rawUrl -match '^https://github\.com/([^/]+)/([^/]+)/blob/(.+)$') {
                    $rawUrl = "https://raw.githubusercontent.com/$($Matches[1])/$($Matches[2])/refs/heads/$($Matches[3])"
                }

                $fileName = [System.IO.Path]::GetFileName(($rawUrl -split '\?' | Select-Object -First 1))
                $ext      = [System.IO.Path]::GetExtension($fileName).ToLower()

                # Scripts go into bin/Scripts/, executables go directly into bin/
                if ($ext -eq '.ps1') {
                    $scriptsDir = Join-Path $binDir 'Scripts'
                    if (-not (Test-Path $scriptsDir)) { New-Item -ItemType Directory -Path $scriptsDir -Force | Out-Null }
                    $destPath = Join-Path $scriptsDir $fileName
                } else {
                    $destPath = Join-Path $binDir $fileName
                }

                [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
                $wc = [System.Net.WebClient]::new()
                $wc.Headers.Add('User-Agent', 'EDH/1.0')
                $wc.DownloadFile($rawUrl, $destPath)

                $category = if ($ext -eq '.ps1') { 'Scripts' }
                            elseif ($ext -in '.exe','.msi') { 'Tools' }
                            else { 'Tools' }

                $actualHash = (Get-FileHash -LiteralPath $destPath -Algorithm SHA256).Hash

                if ($Entry.Hash -ne '' -and $Entry.Hash -ne $actualHash) {
                    Remove-Item -LiteralPath $destPath -Force -ErrorAction SilentlyContinue
                    return @{
                        Success = $false
                        Message = "SHA-256 hash mismatch!`n`nExpected: $($Entry.Hash)`nActual  : $actualHash`n`nThe downloaded file has been deleted."
                    }
                }

                Unblock-File -LiteralPath $destPath -ErrorAction SilentlyContinue

                $Entry.Hash     = $actualHash
                $Entry.Category = $category
                $Entry.File     = if ($ext -eq '.ps1') { "Scripts/$fileName" } else { $fileName }

                # Track git blob SHA for update checking
                try {
                    $fileUrl = $Entry.FileUrl
                    if ($fileUrl -match '^https://github\.com/([^/]+)/([^/]+)/blob/([^/]+)/(.+)$') {
                        $apiUrl = "https://api.github.com/repos/$($Matches[1])/$($Matches[2])/contents/$($Matches[4])?ref=$($Matches[3])"
                        $headers = @{ 'User-Agent' = 'EDH/1.0'; 'Accept' = 'application/vnd.github+json' }
                        $contentsResp = Invoke-RestMethod -Uri $apiUrl -Headers $headers -ErrorAction SilentlyContinue
                        if ($contentsResp.sha) { $Entry.InstalledCommitSha = $contentsResp.sha }
                    }
                    elseif ($fileUrl -match '^https://raw\.githubusercontent\.com/([^/]+)/([^/]+)/(refs/heads/)?([^/]+)/(.+)$') {
                        $apiUrl = "https://api.github.com/repos/$($Matches[1])/$($Matches[2])/contents/$($Matches[5])?ref=$($Matches[4])"
                        $headers = @{ 'User-Agent' = 'EDH/1.0'; 'Accept' = 'application/vnd.github+json' }
                        $contentsResp = Invoke-RestMethod -Uri $apiUrl -Headers $headers -ErrorAction SilentlyContinue
                        if ($contentsResp.sha) { $Entry.InstalledCommitSha = $contentsResp.sha }
                    }
                } catch {}

                return @{
                    Success = $true
                    Message = "Downloaded '$fileName' from GitHub.`nSHA-256: $actualHash"
                }
            } catch {
                return @{ Success = $false; Message = "GitHub file download failed: $($_.Exception.Message)" }
            }
        }
        else {
            # ── GitHub Release: fetch latest release via API ──
            try {
                $repoUrl = $Entry.RepoUrl -replace '/$', ''
                $apiPath = $repoUrl -replace '^https://github\.com/', ''
                $apiUrl  = "https://api.github.com/repos/$apiPath/releases/latest"

                [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
                $headers = @{ 'User-Agent' = 'EDH/1.0'; 'Accept' = 'application/vnd.github+json' }
                $release = Invoke-RestMethod -Uri $apiUrl -Headers $headers -ErrorAction Stop

                if (-not $release.assets -or $release.assets.Count -eq 0) {
                    return @{ Success = $false; Message = "No release assets found for '$apiPath'. The repository may not have downloadable release files. Try 'GitHub File' source instead." }
                }

                # If multiple assets, show picker; otherwise auto-select
                $asset = $null
                if ($release.assets.Count -eq 1) {
                    $asset = $release.assets[0]
                } else {
                    $pickedIdx = & $showAssetPicker $release.assets
                    if ($pickedIdx -lt 0) {
                        return @{ Success = $false; Message = 'Download cancelled — no asset selected.' }
                    }
                    $asset = $release.assets[$pickedIdx]
                }

                $fileName = $asset.name
                $ext = [System.IO.Path]::GetExtension($fileName).ToLower()

                if ($ext -eq '.zip') {
                    # ── ZIP: download to temp, extract entire contents to bin/{ToolName}/ ──
                    $tmpZip = Join-Path $env:TEMP "WH_$($Entry.Name)-latest.zip"
                    $tmpDir = Join-Path $env:TEMP "WH_$($Entry.Name)-extract"

                    $wc = [System.Net.WebClient]::new()
                    $wc.Headers.Add('User-Agent', 'EDH/1.0')
                    $wc.DownloadFile($asset.browser_download_url, $tmpZip)

                    # Extract to temp first
                    if (Test-Path $tmpDir) { Remove-Item $tmpDir -Recurse -Force }
                    Expand-Archive -LiteralPath $tmpZip -DestinationPath $tmpDir -Force -ErrorAction Stop

                    # Find the main file (.exe preferred, then .ps1)
                    $mainFile = Get-ChildItem -Path $tmpDir -Recurse -ErrorAction SilentlyContinue |
                                    Where-Object { $_.Extension -in '.exe','.ps1' } |
                                    Sort-Object { if ($_.Extension -eq '.exe') { 0 } else { 1 } } |
                                    Select-Object -First 1

                    if (-not $mainFile) {
                        Remove-Item $tmpZip -Force -ErrorAction SilentlyContinue
                        Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
                        return @{ Success = $false; Message = "No .exe or .ps1 file found inside the zip. Cannot determine the main file to launch." }
                    }

                    # Determine category from the main file
                    $category = if ($mainFile.Extension -eq '.ps1') { 'Scripts' } else { 'Tools' }

                    # Hash verification on the main file
                    $actualHash = (Get-FileHash -LiteralPath $mainFile.FullName -Algorithm SHA256).Hash
                    if ($Entry.Hash -ne '' -and $Entry.Hash -ne $actualHash) {
                        Remove-Item $tmpZip -Force -ErrorAction SilentlyContinue
                        Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
                        return @{
                            Success = $false
                            Message = "SHA-256 hash mismatch on '$($mainFile.Name)'!`n`nExpected: $($Entry.Hash)`nActual  : $actualHash`n`nAll files have been deleted."
                        }
                    }

                    # Copy all extracted files into bin/{ToolName}/
                    $toolDir = Join-Path $binDir $Entry.Name
                    if (Test-Path $toolDir) { Remove-Item $toolDir -Recurse -Force }
                    New-Item -ItemType Directory -Path $toolDir -Force | Out-Null

                    # Find the root of the extracted content (skip single wrapper folder)
                    $extractedItems = Get-ChildItem -Path $tmpDir
                    $sourceDir = if ($extractedItems.Count -eq 1 -and $extractedItems[0].PSIsContainer) {
                        $extractedItems[0].FullName
                    } else {
                        $tmpDir
                    }
                    Get-ChildItem -Path $sourceDir | Copy-Item -Destination $toolDir -Recurse -Force

                    # Unblock all files
                    Get-ChildItem -Path $toolDir -Recurse -File | ForEach-Object {
                        Unblock-File -LiteralPath $_.FullName -ErrorAction SilentlyContinue
                    }

                    # Store the relative path: ToolName/MainFile.exe
                    $Entry.Hash     = $actualHash
                    $Entry.Category = $category
                    $Entry.File     = "$($Entry.Name)/$($mainFile.Name)"

                    # Cleanup temp
                    Remove-Item $tmpZip -Force -ErrorAction SilentlyContinue
                    Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue

                    $ver = if ($release.tag_name) { $release.tag_name } else { 'latest' }
                    $Entry.InstalledVersion = $ver
                    $fileCount = (Get-ChildItem -Path $toolDir -Recurse -File).Count
                    return @{
                        Success = $true
                        Message = "Extracted $fileCount file(s) to bin/$($Entry.Name)/ ($ver).`nMain file: $($mainFile.Name)`nSHA-256: $actualHash"
                    }
                }
                else {
                    # ── Direct file (.exe, .ps1, etc.) — download straight to bin/ ──
                    # Scripts go into bin/Scripts/, executables go directly into bin/
                    if ($ext -eq '.ps1') {
                        $scriptsDir = Join-Path $binDir 'Scripts'
                        if (-not (Test-Path $scriptsDir)) { New-Item -ItemType Directory -Path $scriptsDir -Force | Out-Null }
                        $destPath = Join-Path $scriptsDir $fileName
                    } else {
                        $destPath = Join-Path $binDir $fileName
                    }

                    $wc = [System.Net.WebClient]::new()
                    $wc.Headers.Add('User-Agent', 'EDH/1.0')
                    $wc.DownloadFile($asset.browser_download_url, $destPath)

                    $category = if ($ext -eq '.ps1') { 'Scripts' }
                                elseif ($ext -in '.exe','.msi') { 'Tools' }
                                else { 'Tools' }

                    $actualHash = (Get-FileHash -LiteralPath $destPath -Algorithm SHA256).Hash

                    if ($Entry.Hash -ne '' -and $Entry.Hash -ne $actualHash) {
                        Remove-Item -LiteralPath $destPath -Force -ErrorAction SilentlyContinue
                        return @{
                            Success = $false
                            Message = "SHA-256 hash mismatch!`n`nExpected: $($Entry.Hash)`nActual  : $actualHash`n`nThe downloaded file has been deleted."
                        }
                    }

                    Unblock-File -LiteralPath $destPath -ErrorAction SilentlyContinue

                    $Entry.Hash     = $actualHash
                    $Entry.Category = $category
                    $Entry.File     = if ($ext -eq '.ps1') { "Scripts/$fileName" } else { $fileName }

                    $ver = if ($release.tag_name) { $release.tag_name } else { 'latest' }
                    $Entry.InstalledVersion = $ver
                    return @{
                        Success = $true
                        Message = "Downloaded '$fileName' ($ver).`nSHA-256: $actualHash"
                    }
                }
            } catch {
                return @{ Success = $false; Message = "GitHub download failed: $($_.Exception.Message)" }
            }
        }
    }

    # ── Tool buttons ─────────────────────────────────────────────────────────
    $settingsWin.FindName('ToolAddBtn').Add_Click({
        $result = & $showAddToolDialog $null
        if (-not $result) { return }

        # Check for duplicate name
        $existsB = $script:_settingsBuiltIn | Where-Object { $_.Name -eq $result.Name }
        $existsC = $script:_settingsCustom  | Where-Object { $_.Name -eq $result.Name }
        if ($existsB -or $existsC) {
            Show-WpfDialog -Heading 'Duplicate Entry' -Message "An entry named '$($result.Name)' already exists." -Type 'Warning'
            return
        }

        # Check for duplicate source (same URL or script name)
        $dupSource = $null
        if ($result.SourceType -eq 'PSGallery' -and $result.ScriptName -ne '') {
            $dupSource = $script:_settingsCustom | Where-Object { $_.SourceType -eq 'PSGallery' -and $_.ScriptName -eq $result.ScriptName } | Select-Object -First 1
        } elseif ($result.SourceType -eq 'GitHubFile' -and $result.FileUrl -ne '') {
            $dupSource = $script:_settingsCustom | Where-Object { $_.FileUrl -eq $result.FileUrl } | Select-Object -First 1
        } elseif ($result.SourceType -eq 'GitHubRelease' -and $result.RepoUrl -ne '') {
            $dupSource = $script:_settingsCustom | Where-Object { $_.RepoUrl -eq $result.RepoUrl } | Select-Object -First 1
        }
        if ($dupSource) {
            Show-WpfDialog -Heading 'Duplicate Source' -Message "A tool with the same source already exists: '$($dupSource.Name)'." -Type 'Warning'
            return
        }

        # Trigger download
        $statusText.Text = "Downloading '$($result.Name)'..."
        $statusText.Foreground = [System.Windows.Media.Brushes]::DarkBlue
        [System.Windows.Forms.Application]::DoEvents()

        $dlResult = & $downloadTool $result

        if ($dlResult.Success) {
            # For non-PSGallery tools, set hash as unconfirmed and show the hash review notice
            if ($result.SourceType -ne 'PSGallery') {
                $result.HashConfirmed = $false
                Show-WpfDialog -Heading 'Hash Verification Required' -Message "Download successful!`n`n$($dlResult.Message)`n`nIMPORTANT: Before you can run this tool, you must verify that the hash above matches the one published by the tool's author (check their GitHub page or website).`n`nThe tool will ask you to confirm the hash on first launch." -Type 'Information'
            } else {
                $result.HashConfirmed = $true
            }

            $script:_settingsCustom.Add($result)
            $script:_settingsDirty = $true
            & $populateToolList
            $statusText.Text = $dlResult.Message
            $statusText.Foreground = [System.Windows.Media.Brushes]::DarkGreen
        } else {
            Show-WpfDialog -Heading 'Download Failed' -Message $dlResult.Message -Type 'Error'
            $statusText.Text = "Failed to add '$($result.Name)'."
            $statusText.Foreground = [System.Windows.Media.Brushes]::DarkRed
        }
    })

    $settingsWin.FindName('ToolEditBtn').Add_Click({
        $sel = $toolList.SelectedItem
        if (-not $sel) { return }
        if ($sel._IsBuiltIn) {
            # ── Hash-only editor for built-in entries ────────────────────────
            $biEntry = $script:_settingsBuiltIn | Where-Object { $_.Name -eq $sel.Name } | Select-Object -First 1
            if (-not $biEntry) { return }
            $biDlgXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="Edit Built-in Hash" Width="520" SizeToContent="Height"
        WindowStartupLocation="CenterOwner"
        ResizeMode="NoResize" WindowStyle="None"
        AllowsTransparency="True" Background="Transparent">
    <Border Background="$settingsWindowBg" CornerRadius="8" Margin="8"
            BorderBrush="#D0D0D0" BorderThickness="1">
        <Border.Effect>
            <DropShadowEffect BlurRadius="16" ShadowDepth="3" Opacity="0.18" Color="#000"/>
        </Border.Effect>
    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
        </Grid.RowDefinitions>
        <Border Grid.Row="0" Background="$settingsTitleBg" CornerRadius="8,8,0,0" Padding="12,8" Name="BiTitleBar">
            <DockPanel>
                <TextBlock Text="Edit Built-in Hash" Foreground="$settingsTitleFg" FontSize="13"
                           FontWeight="SemiBold" VerticalAlignment="Center"/>
                <TextBlock Name="BiCloseX" Text="&#x2715;" DockPanel.Dock="Right"
                           FontSize="14" Foreground="$settingsCloseFg" Cursor="Hand"
                           VerticalAlignment="Center" HorizontalAlignment="Right"/>
            </DockPanel>
        </Border>
        <StackPanel Grid.Row="1" Margin="16">
            <TextBlock Text="Name" FontWeight="SemiBold" Margin="0,0,0,4"/>
            <TextBox Text="$([System.Security.SecurityElement]::Escape($biEntry.Name))" IsReadOnly="True"
                     Background="#F0F0F0" Padding="4,3" Margin="0,0,0,10"/>
            <TextBlock Text="Source" FontWeight="SemiBold" Margin="0,0,0,4"/>
            <TextBox Text="$([System.Security.SecurityElement]::Escape($biEntry.Source))" IsReadOnly="True"
                     Background="#F0F0F0" Padding="4,3" Margin="0,0,0,10"/>
            <TextBlock Text="Description" FontWeight="SemiBold" Margin="0,0,0,4"/>
            <TextBox Name="BiDesc" IsReadOnly="True" Background="#F0F0F0" Padding="4,3" Margin="0,0,0,10"/>
            <TextBlock Text="File" FontWeight="SemiBold" Margin="0,0,0,4"/>
            <TextBox Text="$([System.Security.SecurityElement]::Escape($biEntry.File))" IsReadOnly="True"
                     Background="#F0F0F0" Padding="4,3" Margin="0,0,0,10"/>
            <TextBlock Text="SHA-256 Hash" FontWeight="SemiBold" Margin="0,0,0,4"/>
            <TextBox Name="BiHash" Padding="4,3" Margin="0,0,0,16" FontFamily="Consolas" FontSize="11"/>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                <Button Name="BiOk" Content="OK" Width="80" Margin="0,0,8,0" Padding="4,5"
                        Background="$settingsTitleBg" Foreground="$settingsTitleFg" FontWeight="SemiBold"
                        BorderThickness="0" Cursor="Hand"/>
                <Button Name="BiCancel" Content="Cancel" Width="80" Padding="4,5" Cursor="Hand"/>
            </StackPanel>
        </StackPanel>
    </Grid>
    </Border>
</Window>
"@
            $biDlg = [System.Windows.Markup.XamlReader]::Parse($biDlgXaml)
            $biDlg.Owner = $settingsWin
            $biDlg.FindName('BiTitleBar').Add_MouseLeftButtonDown({ $biDlg.DragMove() })
            $biDlg.FindName('BiCloseX').Add_MouseLeftButtonUp({ $biDlg.DialogResult = $false; $biDlg.Close() })
            $biDlg.FindName('BiCancel').Add_Click({ $biDlg.DialogResult = $false; $biDlg.Close() })
            $biHashBox = $biDlg.FindName('BiHash')
            $biHashBox.Text = $biEntry.Hash
            $biDlg.FindName('BiDesc').Text = if ($biEntry.Description) { $biEntry.Description } else { '' }
            $biDlg.FindName('BiOk').Add_Click({
                $newHash = $biHashBox.Text.Trim()
                if ($newHash -eq '') {
                    Show-WpfDialog -Heading 'Validation' -Message 'Hash cannot be empty.' -Type 'Warning'
                    return
                }
                $biDlg.DialogResult = $true
                $biDlg.Close()
            })
            if ($biDlg.ShowDialog()) {
                $biEntry.Hash = $biHashBox.Text.Trim()
                $script:_settingsDirty = $true
                & $populateToolList
                $statusText.Text = "Updated hash for '$($biEntry.Name)'."
            }
            return
        }
        $existing = $script:_settingsCustom | Where-Object { $_.Name -eq $sel.Name } | Select-Object -First 1
        if (-not $existing) { return }
        $result = & $showAddToolDialog $existing
        if ($result) {
            $existing.Description = $result.Description
            $existing.SourceType  = $result.SourceType
            $existing.ScriptName  = $result.ScriptName
            $existing.RepoUrl     = $result.RepoUrl
            $existing.FileUrl     = $result.FileUrl
            $existing.Hash        = $result.Hash
            $existing.RunMode     = $result.RunMode
            $script:_settingsDirty = $true
            & $populateToolList
            $statusText.Text = "Updated '$($result.Name)'."
        }
    })

    $settingsWin.FindName('ToolRemoveBtn').Add_Click({
        $sel = $toolList.SelectedItem
        if (-not $sel) { return }
        if ($sel._IsBuiltIn) {
            Show-WpfDialog -Heading 'Built-in Entry' -Message 'Built-in entries cannot be removed.' -Type 'Information'
            return
        }
        $toRemove = $script:_settingsCustom | Where-Object { $_.Name -eq $sel.Name } | Select-Object -First 1
        if (-not $toRemove) { return }

        # Determine whether a file exists in bin/ so we can offer to delete it
        $binFile = $null
        if ($toRemove.File -and $toRemove.File -ne '') {
            $candidate = Join-Path $Script:BinPath $toRemove.File
            if (Test-Path -LiteralPath $candidate) { $binFile = $candidate }
        }

        $msgBody = if ($toRemove.SourceType -eq 'PSGallery' -and $toRemove.ScriptName -ne '') {
            "Remove '$($sel.Name)' from custom tools?`n`nThe installed script '$($toRemove.ScriptName)' will also be uninstalled."
        } elseif ($binFile) {
            "Remove '$($sel.Name)' from custom tools?`n`nThe downloaded file in bin/ will also be deleted:`n  $($toRemove.File)"
        } else {
            "Remove '$($sel.Name)' from custom tools?"
        }

        $confirm = Show-WpfConfirm -Heading 'Confirm Removal' -Message $msgBody -Type 'Warning'
        if ($confirm) {
            $script:_settingsCustom.Remove($toRemove) | Out-Null

            # Uninstall PSGallery script if applicable
            if ($toRemove.SourceType -eq 'PSGallery' -and $toRemove.ScriptName -ne '') {
                try {
                    $installed = Get-InstalledScript -Name $toRemove.ScriptName -ErrorAction SilentlyContinue
                    if ($installed) {
                        Uninstall-Script -Name $toRemove.ScriptName -Force -ErrorAction Stop
                    }
                }
                catch { Show-WpfDialog -Heading 'Warning' -Message "Could not uninstall script '$($toRemove.ScriptName)':`n$($_.Exception.Message)" -Type 'Warning' }
            }

            # Delete bin/ file if applicable
            if ($binFile) {
                try {
                    $parentDir = Split-Path $binFile -Parent
                    if ($parentDir -ne $Script:BinPath) {
                        # File is in a subfolder — delete the file first
                        Remove-Item -LiteralPath $binFile -Force -ErrorAction Stop
                        # Remove the subfolder if it's now empty
                        if ((Get-ChildItem -LiteralPath $parentDir -Force | Measure-Object).Count -eq 0) {
                            Remove-Item -LiteralPath $parentDir -Force -ErrorAction Stop
                        }
                    } else {
                        Remove-Item -LiteralPath $binFile -Force -ErrorAction Stop
                    }
                }
                catch { Show-WpfDialog -Heading 'Warning' -Message "Could not delete '$($toRemove.File)':`n$($_.Exception.Message)" -Type 'Warning' }
            }
            $script:_settingsDirty = $true
            & $populateToolList
            $statusText.Text = "Removed '$($sel.Name)'."
        }
    })

    # ── Monitored Services ─────────────────────────────────────────────────
    $svcList = $settingsWin.FindName('SvcList')
    $script:_settingsServices = [System.Collections.Generic.List[hashtable]]::new()

    # Load from config
    if ($cfg.monitoredServices) {
        foreach ($ms in $cfg.monitoredServices) {
            $script:_settingsServices.Add(@{
                DisplayName = $ms.displayName
                ServiceName = $ms.serviceName
                Recommended = if ($ms.recommended) { $ms.recommended } else { 'Automatic' }
            })
        }
    }

    $populateSvcList = {
        $svcList.Items.Clear()
        foreach ($entry in $script:_settingsServices) {
            $item = [PSCustomObject]@{
                DisplayName = $entry.DisplayName
                ServiceName = $entry.ServiceName
                Recommended = $entry.Recommended
            }
            $svcList.Items.Add($item) | Out-Null
        }
    }
    & $populateSvcList

    # Add / Edit service dialog
    $showSvcDialog = {
        param([hashtable]$Existing)
        $isEdit = ($null -ne $Existing)
        $dlgTitle = if ($isEdit) { 'Edit Service' } else { 'Add Service' }
        $safeDlgTitle = [System.Security.SecurityElement]::Escape($dlgTitle)
        $svcDlgXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="$safeDlgTitle" Width="460" SizeToContent="Height"
        WindowStartupLocation="CenterOwner"
        ResizeMode="NoResize" WindowStyle="None"
        AllowsTransparency="True" Background="Transparent">
    <Border Background="$settingsWindowBg" CornerRadius="8" Margin="8"
            BorderBrush="#D0D0D0" BorderThickness="1">
        <Border.Effect>
            <DropShadowEffect BlurRadius="16" ShadowDepth="3" Opacity="0.18" Color="#000"/>
        </Border.Effect>
    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
        </Grid.RowDefinitions>

        <Border Grid.Row="0" Background="$settingsTitleBg" CornerRadius="8,8,0,0" Padding="12,8" Name="SvcDlgTitleBar">
            <DockPanel>
                <TextBlock Text="$safeDlgTitle" Foreground="$settingsTitleFg" FontSize="13"
                           FontWeight="SemiBold" VerticalAlignment="Center"/>
                <TextBlock Name="SvcDlgCloseX" Text="&#x2715;" DockPanel.Dock="Right"
                           FontSize="14" Foreground="$settingsCloseFg" Cursor="Hand"
                           VerticalAlignment="Center" HorizontalAlignment="Right"/>
            </DockPanel>
        </Border>

        <Grid Grid.Row="1" Margin="16">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <Grid.ColumnDefinitions>
            <ColumnDefinition Width="110"/>
            <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>

        <TextBlock Grid.Row="0" Grid.Column="0" Text="Display Name" VerticalAlignment="Center" Margin="0,0,0,8"/>
        <TextBox   Grid.Row="0" Grid.Column="1" Name="SvcDisplayName" Margin="0,0,0,8" Padding="4,3"/>

        <TextBlock Grid.Row="1" Grid.Column="0" Text="Service Name" VerticalAlignment="Center" Margin="0,0,0,8"/>
        <TextBox   Grid.Row="1" Grid.Column="1" Name="SvcServiceName" Margin="0,0,0,8" Padding="4,3"
                   FontFamily="Consolas" FontSize="11"/>

        <TextBlock Grid.Row="2" Grid.Column="0" Text="Recommended" VerticalAlignment="Center" Margin="0,0,0,8"/>
        <ComboBox  Grid.Row="2" Grid.Column="1" Name="SvcRecommended" Margin="0,0,0,8" Padding="4,3">
            <ComboBoxItem Content="Automatic" IsSelected="True"/>
            <ComboBoxItem Content="Manual"/>
            <ComboBoxItem Content="Disabled"/>
        </ComboBox>

        <TextBlock Grid.Row="3" Grid.ColumnSpan="2" TextWrapping="Wrap"
                   FontSize="10.5" Foreground="#888" Margin="0,0,0,8"
                   Text="Service Name is the internal Windows service name (e.g. IntuneManagementExtension). Display Name is the friendly label shown in EDH."/>

        <StackPanel Grid.Row="4" Grid.ColumnSpan="2" Orientation="Horizontal"
                    HorizontalAlignment="Right" Margin="0,6,0,0">
            <Button Name="SvcDlgOk"     Content="OK"     Width="80" Padding="6,4" Margin="0,0,6,0" IsDefault="True"/>
            <Button Name="SvcDlgCancel" Content="Cancel" Width="80" Padding="6,4" IsCancel="True"/>
        </StackPanel>
        </Grid>
    </Grid>
    </Border>
</Window>
"@
        $sdr = [System.Xml.XmlNodeReader]::new([xml] $svcDlgXaml)
        $sdw = [Windows.Markup.XamlReader]::Load($sdr)
        Register-WpfRenderFix $sdw
        $sdw.Owner = $settingsWin
        $sdw.FindName('SvcDlgTitleBar').Add_MouseLeftButtonDown({ $sdw.DragMove() })
        $sdw.FindName('SvcDlgCloseX').Add_MouseLeftButtonDown({ $sdw.Close() })

        if ($isEdit) {
            $sdw.FindName('SvcDisplayName').Text = $Existing.DisplayName
            $sdw.FindName('SvcServiceName').Text = $Existing.ServiceName
            $recCombo = $sdw.FindName('SvcRecommended')
            for ($i = 0; $i -lt $recCombo.Items.Count; $i++) {
                if ($recCombo.Items[$i].Content -eq $Existing.Recommended) {
                    $recCombo.SelectedIndex = $i; break
                }
            }
        }

        $script:_svcDlgResult = $null
        $sdw.FindName('SvcDlgOk').Add_Click({
            $dn = $sdw.FindName('SvcDisplayName').Text.Trim()
            $sn = $sdw.FindName('SvcServiceName').Text.Trim()
            if (-not $dn -or -not $sn) {
                Show-WpfDialog -Heading 'Validation' -Message 'Display Name and Service Name are required.' -Type 'Warning'
                return
            }
            $script:_svcDlgResult = @{
                DisplayName = $dn
                ServiceName = $sn
                Recommended = $sdw.FindName('SvcRecommended').SelectedItem.Content
            }
            $sdw.Close()
        })
        $sdw.FindName('SvcDlgCancel').Add_Click({ $sdw.Close() })

        $sdw.ShowDialog() | Out-Null
        return $script:_svcDlgResult
    }

    # Add button
    $settingsWin.FindName('SvcAddBtn').Add_Click({
        $result = & $showSvcDialog $null
        if ($result) {
            $script:_settingsServices.Add($result)
            $script:_settingsDirty = $true
            & $populateSvcList
            $statusText.Text = "Added service '$($result.DisplayName)'."
        }
    })

    # Edit button
    $settingsWin.FindName('SvcEditBtn').Add_Click({
        $sel = $svcList.SelectedItem
        if (-not $sel) {
            Show-WpfDialog -Heading 'Edit' -Message 'Select a service to edit.' -Type 'Information'
            return
        }
        $idx = $svcList.SelectedIndex
        $existing = $script:_settingsServices[$idx]
        $result = & $showSvcDialog $existing
        if ($result) {
            $script:_settingsServices[$idx] = $result
            $script:_settingsDirty = $true
            & $populateSvcList
            $statusText.Text = "Updated service '$($result.DisplayName)'."
        }
    })

    # Remove button
    $settingsWin.FindName('SvcRemoveBtn').Add_Click({
        $sel = $svcList.SelectedItem
        if (-not $sel) {
            Show-WpfDialog -Heading 'Remove' -Message 'Select a service to remove.' -Type 'Information'
            return
        }
        $idx = $svcList.SelectedIndex
        $name = $script:_settingsServices[$idx].DisplayName
        $confirm = Show-WpfConfirm -Heading 'Confirm Removal' -Message "Remove '$name' from monitored services?" -Type 'Warning'
        if ($confirm) {
            $script:_settingsServices.RemoveAt($idx)
            $script:_settingsDirty = $true
            & $populateSvcList
            $statusText.Text = "Removed '$name'."
        }
    })

    # ── Event Log Sources (unchanged) ────────────────────────────────────────
    $populateEvtTree = {
        $evtTree.Items.Clear()
        foreach ($groupName in $script:_settingsEvtSrc.Keys) {
            $groupNode        = [System.Windows.Controls.TreeViewItem]::new()
            $groupNode.Header = $groupName
            $groupNode.Tag    = 'group'
            $groupNode.IsExpanded = $true
            $groupNode.FontWeight = [System.Windows.FontWeights]::SemiBold

            $groupData = $script:_settingsEvtSrc[$groupName]
            foreach ($entryName in $groupData.Keys) {
                $val = $groupData[$entryName]
                if ($val -is [System.Collections.IDictionary]) {
                    $subNode        = [System.Windows.Controls.TreeViewItem]::new()
                    $subNode.Header = $entryName
                    $subNode.Tag    = 'subgroup'
                    $subNode.FontWeight = [System.Windows.FontWeights]::Normal
                    foreach ($chName in $val.Keys) {
                        $chNode        = [System.Windows.Controls.TreeViewItem]::new()
                        $chNode.Header = "$chName  —  $($val[$chName])"
                        $chNode.Tag    = 'entry'
                        $chNode.FontWeight = [System.Windows.FontWeights]::Normal
                        $subNode.Items.Add($chNode) | Out-Null
                    }
                    $groupNode.Items.Add($subNode) | Out-Null
                } else {
                    $entryNode        = [System.Windows.Controls.TreeViewItem]::new()
                    $entryNode.Header = "$entryName  —  $val"
                    $entryNode.Tag    = 'entry'
                    $entryNode.FontWeight = [System.Windows.FontWeights]::Normal
                    $groupNode.Items.Add($entryNode) | Out-Null
                }
            }
            $evtTree.Items.Add($groupNode) | Out-Null
        }
    }

    if ($cfg.eventLogSources) {
        $script:_settingsEvtSrc = ConvertTo-OrderedHashtable $cfg.eventLogSources
    }
    & $populateEvtTree

    # ── Event Log Source editor ──────────────────────────────────────────────
    $showEvtEditor = {
        param([string]$Label, [string]$Channel, [string]$WindowTitle, [switch]$HideChannel)
        if (-not $WindowTitle) { $WindowTitle = 'Event Log Entry' }
        $safeEvtTitle = [System.Security.SecurityElement]::Escape($WindowTitle)
        $channelVis = if ($HideChannel) { 'Collapsed' } else { 'Visible' }
        $evXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="$safeEvtTitle" Width="480" SizeToContent="Height"
        WindowStartupLocation="CenterOwner"
        ResizeMode="NoResize" WindowStyle="None"
        AllowsTransparency="True" Background="Transparent">
    <Border Background="$settingsWindowBg" CornerRadius="8" Margin="8"
            BorderBrush="#D0D0D0" BorderThickness="1">
        <Border.Effect>
            <DropShadowEffect BlurRadius="16" ShadowDepth="3" Opacity="0.18" Color="#000"/>
        </Border.Effect>
    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
        </Grid.RowDefinitions>

        <!-- Title bar -->
        <Border Grid.Row="0" Background="$settingsTitleBg" CornerRadius="8,8,0,0" Padding="12,8" Name="DlgTitleBar">
            <DockPanel>
                <TextBlock Text="$safeEvtTitle" Foreground="$settingsTitleFg" FontSize="13"
                           FontWeight="SemiBold" VerticalAlignment="Center"/>
                <TextBlock Name="DlgCloseX" Text="&#x2715;" DockPanel.Dock="Right"
                           FontSize="14" Foreground="$settingsCloseFg" Cursor="Hand"
                           VerticalAlignment="Center" HorizontalAlignment="Right"/>
            </DockPanel>
        </Border>

        <Grid Grid.Row="1" Margin="16">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <Grid.ColumnDefinitions>
            <ColumnDefinition Width="80"/>
            <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>

        <TextBlock Grid.Row="0" Grid.Column="0" Text="Label" VerticalAlignment="Center" Margin="0,0,0,6"/>
        <TextBox   Grid.Row="0" Grid.Column="1" Name="EvLabel" Margin="0,0,0,6" Padding="4,3"/>

        <TextBlock Grid.Row="1" Grid.Column="0" Text="Channel" VerticalAlignment="Center" Margin="0,0,0,6" Visibility="$channelVis"/>
        <ComboBox  Grid.Row="1" Grid.Column="1" Name="EvChannel" Margin="0,0,0,6" Padding="4,3"
                   IsEditable="True" IsTextSearchEnabled="True"
                   FontFamily="Consolas" FontSize="11" MaxDropDownHeight="300" Visibility="$channelVis"/>

        <StackPanel Grid.Row="2" Grid.ColumnSpan="2" Orientation="Horizontal"
                    HorizontalAlignment="Right" Margin="0,10,0,0">
            <Button Name="EvOk"     Content="OK"     Width="80" Padding="6,4" Margin="0,0,6,0" IsDefault="True"/>
            <Button Name="EvCancel" Content="Cancel" Width="80" Padding="6,4" IsCancel="True"/>
        </StackPanel>
    </Grid>
    </Grid>
    </Border>
</Window>
"@
        $evr = [System.Xml.XmlNodeReader]::new([xml] $evXaml)
        $evw = [Windows.Markup.XamlReader]::Load($evr)
        Register-WpfRenderFix $evw
        $evw.Owner = $settingsWin
        $evw.FindName('DlgTitleBar').Add_MouseLeftButtonDown({ $evw.DragMove() })
        $evw.FindName('DlgCloseX').Add_MouseLeftButtonDown({ $evw.Close() })
        $evw.FindName('EvLabel').Text = $Label

        # ── Populate Channel ComboBox with system event logs ─────────────────
        $evChannel = $evw.FindName('EvChannel')
        $allLogs = @()
        try {
            $allLogs = @(Get-WinEvent -ListLog * -ErrorAction SilentlyContinue |
                         Sort-Object LogName | ForEach-Object { $_.LogName })
        } catch {}
        $script:_evAllLogs = $allLogs
        foreach ($log in $allLogs) { $evChannel.Items.Add($log) | Out-Null }
        $evChannel.Text = $Channel

        # ── Live filter: re-populate dropdown as user types ──────────────────
        $script:_evFilterSuppressEvent = $false
        $evChannel.AddHandler(
            [System.Windows.Controls.Primitives.TextBoxBase]::TextChangedEvent,
            [System.Windows.RoutedEventHandler]{
                if ($script:_evFilterSuppressEvent) { return }
                $typed = $evChannel.Text
                if ($typed.Length -lt 2) {
                    if (-not $evChannel.IsDropDownOpen) { return }
                    $script:_evFilterSuppressEvent = $true
                    $evChannel.Items.Clear()
                    foreach ($log in $script:_evAllLogs) { $evChannel.Items.Add($log) | Out-Null }
                    $evChannel.Text = $typed
                    $script:_evFilterSuppressEvent = $false
                    return
                }
                $filtered = @($script:_evAllLogs | Where-Object { $_ -like "*$typed*" })
                $script:_evFilterSuppressEvent = $true
                $evChannel.Items.Clear()
                foreach ($f in $filtered) { $evChannel.Items.Add($f) | Out-Null }
                $evChannel.Text = $typed
                $editBox = $evChannel.Template.FindName('PART_EditableTextBox', $evChannel)
                if ($editBox) { $editBox.SelectionStart = $typed.Length; $editBox.SelectionLength = 0 }
                $evChannel.IsDropDownOpen = $filtered.Count -gt 0
                $script:_evFilterSuppressEvent = $false
            }
        )

        $script:_evResult = $null
        $evw.FindName('EvOk').Add_Click({
            $l = $evw.FindName('EvLabel').Text.Trim()
            $c = $evw.FindName('EvChannel').Text.Trim()
            if ($l -eq '') {
                Show-WpfDialog -Heading 'Validation' -Message 'Label is required.' -Type 'Warning'
                return
            }
            $script:_evResult = @{ Label = $l; Channel = $c }
            $evw.Close()
        })
        $evw.FindName('EvCancel').Add_Click({ $evw.Close() })
        $evw.ShowDialog() | Out-Null
        return $script:_evResult
    }

    # ── Event Log Source buttons ─────────────────────────────────────────────
    $settingsWin.FindName('EvtAddGroupBtn').Add_Click({
        $result = & $showEvtEditor '' '' 'Add Group' -HideChannel
        if ($result -and $result.Label -ne '') {
            if ($script:_settingsEvtSrc.Contains($result.Label)) {
                Show-WpfDialog -Heading 'Duplicate Group' -Message "Group '$($result.Label)' already exists." -Type 'Warning'
                return
            }
            $script:_settingsEvtSrc[$result.Label] = [ordered]@{}
            $script:_settingsDirty = $true
            & $populateEvtTree
            $statusText.Text = "Added group '$($result.Label)'."
        }
    })

    $settingsWin.FindName('EvtAddSubGroupBtn').Add_Click({
        $sel = $evtTree.SelectedItem
        if (-not $sel -or $sel.Tag -ne 'group') {
            Show-WpfDialog -Heading 'No Group Selected' -Message 'Select a top-level group to add a sub-group to.' -Type 'Information'
            return
        }
        $result = & $showEvtEditor '' '' 'Add Sub-Group' -HideChannel
        if ($result -and $result.Label -ne '') {
            $groupName = $sel.Header
            $group = $script:_settingsEvtSrc[$groupName]
            if ($group.Contains($result.Label)) {
                Show-WpfDialog -Heading 'Duplicate Sub-Group' -Message "'$($result.Label)' already exists in '$groupName'." -Type 'Warning'
                return
            }
            $group[$result.Label] = [ordered]@{}
            $script:_settingsDirty = $true
            & $populateEvtTree
            $statusText.Text = "Added sub-group '$($result.Label)' under '$groupName'."
        }
    })

    $settingsWin.FindName('EvtAddEntryBtn').Add_Click({
        $sel = $evtTree.SelectedItem
        if (-not $sel -or $sel.Tag -eq 'entry') {
            Show-WpfDialog -Heading 'No Group Selected' -Message 'Select a group or sub-group to add an entry to.' -Type 'Information'
            return
        }
        $result = & $showEvtEditor '' '' 'Add Entry'
        if ($result -and $result.Label -ne '') {
            $groupName = if ($sel.Tag -eq 'subgroup') { $sel.Parent.Header } else { $sel.Header }
            $group = $script:_settingsEvtSrc[$groupName]
            if ($sel.Tag -eq 'subgroup') {
                $subName = $sel.Header
                if ($group[$subName] -isnot [System.Collections.IDictionary]) {
                    $group[$subName] = [ordered]@{}
                }
                $group[$subName][$result.Label] = $result.Channel
            } else {
                $group[$result.Label] = $result.Channel
            }
            $script:_settingsDirty = $true
            & $populateEvtTree
            $statusText.Text = "Added '$($result.Label)'."
        }
    })

    $settingsWin.FindName('EvtEditBtn').Add_Click({
        $sel = $evtTree.SelectedItem
        if (-not $sel) { return }
        if ($sel.Tag -eq 'group') {
            $oldName = $sel.Header
            $result = & $showEvtEditor $oldName '' 'Edit Group Name' -HideChannel
            if ($result -and $result.Label -ne $oldName) {
                $data = $script:_settingsEvtSrc[$oldName]
                $script:_settingsEvtSrc.Remove($oldName)
                $script:_settingsEvtSrc[$result.Label] = $data
                $script:_settingsDirty = $true
                & $populateEvtTree
                $statusText.Text = "Renamed group to '$($result.Label)'."
            }
        }
        elseif ($sel.Tag -eq 'entry') {
            $headerText = $sel.Header -replace '  —  ', '|'
            $parts   = $headerText -split '\|', 2
            $oldLabel   = $parts[0].Trim()
            $oldChannel = if ($parts.Count -gt 1) { $parts[1].Trim() } else { '' }
            $result = & $showEvtEditor $oldLabel $oldChannel 'Edit Entry'
            if ($result) {
                $parentNode = $sel.Parent
                if ($parentNode.Tag -eq 'subgroup') {
                    $groupName = $parentNode.Parent.Header
                    $subName   = $parentNode.Header
                    $script:_settingsEvtSrc[$groupName][$subName].Remove($oldLabel)
                    $script:_settingsEvtSrc[$groupName][$subName][$result.Label] = $result.Channel
                } else {
                    $groupName = $parentNode.Header
                    $script:_settingsEvtSrc[$groupName].Remove($oldLabel)
                    $script:_settingsEvtSrc[$groupName][$result.Label] = $result.Channel
                }
                $script:_settingsDirty = $true
                & $populateEvtTree
                $statusText.Text = "Updated '$($result.Label)'."
            }
        }
    })

    $settingsWin.FindName('EvtRemoveBtn').Add_Click({
        $sel = $evtTree.SelectedItem
        if (-not $sel) { return }
        $label = if ($sel.Tag -eq 'entry') {
            ($sel.Header -replace '  —  .*$', '').Trim()
        } else { $sel.Header }
        $removeMsg = if ($sel.Tag -eq 'group' -or $sel.Tag -eq 'subgroup') {
            "Remove '$label'?`n`nThis will also remove all child items below it."
        } else {
            "Remove '$label'?"
        }
        $confirm = Show-WpfConfirm -Heading 'Confirm Removal' -Message $removeMsg -Type 'Warning'
        if (-not $confirm) { return }

        if ($sel.Tag -eq 'group') {
            $script:_settingsEvtSrc.Remove($sel.Header)
        }
        elseif ($sel.Tag -eq 'subgroup') {
            $groupName = $sel.Parent.Header
            $script:_settingsEvtSrc[$groupName].Remove($sel.Header)
        }
        elseif ($sel.Tag -eq 'entry') {
            $parentNode = $sel.Parent
            $oldLabel = ($sel.Header -replace '  —  .*$', '').Trim()
            if ($parentNode.Tag -eq 'subgroup') {
                $groupName = $parentNode.Parent.Header
                $script:_settingsEvtSrc[$groupName][$parentNode.Header].Remove($oldLabel)
            } else {
                $script:_settingsEvtSrc[$parentNode.Header].Remove($oldLabel)
            }
        }
        $script:_settingsDirty = $true
        & $populateEvtTree
        $statusText.Text = "Removed '$label'."
    })

    # ── OK (save & close) ────────────────────────────────────────────────────
    $settingsWin.FindName('OkBtn').Add_Click({
        $newCfg = [ordered]@{}

        # settings (app preferences)
        $selectedTheme = if ($themeCombo.SelectedItem) { $themeCombo.SelectedItem.Tag } else { 'fluent' }
        $newCfg['settings'] = [ordered]@{
            theme            = $selectedTheme
            autoCheckUpdates = [bool]$autoUpdateChk.IsChecked
            cleanupOnClose   = [bool]$cleanupOnCloseChk.IsChecked
        }

        # tools.builtIn — preserve built-in entries as-is
        $hashSection = [ordered]@{
            '_comment'     = $cfg.tools.builtIn._comment
            '_howToUpdate' = @($cfg.tools.builtIn._howToUpdate)
        }
        foreach ($entry in $script:_settingsBuiltIn) {
            $hashObj = [ordered]@{
                hash     = $entry.Hash
                source   = $entry.Source
                file     = $entry.File
                verified = $entry.Verified
            }
            if ($entry.Description -and $entry.Description -ne '') {
                $hashObj['description'] = $entry.Description
            }
            if ($entry.Note -and $entry.Note -ne '') {
                $hashObj['note'] = $entry.Note
            }
            $hashSection[$entry.Name] = $hashObj
        }

        # tools.custom
        $ctArray = @()
        foreach ($entry in $script:_settingsCustom) {
            $ctObj = [ordered]@{
                name        = $entry.Name
                description = $entry.Description
                sourceType  = $entry.SourceType
                category    = $entry.Category
                file        = $entry.File
            }
            if ($entry.SourceType -eq 'PSGallery') {
                $ctObj['scriptName'] = $entry.ScriptName
            } elseif ($entry.SourceType -eq 'GitHubFile') {
                $ctObj['fileUrl']       = $entry.FileUrl
                $ctObj['hash']          = $entry.Hash
                $ctObj['hashConfirmed'] = [bool]$entry.HashConfirmed
            } else {
                $ctObj['repoUrl']       = $entry.RepoUrl
                $ctObj['hash']          = $entry.Hash
                $ctObj['hashConfirmed'] = [bool]$entry.HashConfirmed
            }
            if ($entry.RunMode -and $entry.RunMode -ne 'Wrapper') {
                $ctObj['runMode'] = $entry.RunMode
            }
            if ($entry.InstalledVersion -and $entry.InstalledVersion -ne '') {
                $ctObj['installedVersion'] = $entry.InstalledVersion
            }
            if ($entry.InstalledCommitSha -and $entry.InstalledCommitSha -ne '') {
                $ctObj['installedCommitSha'] = $entry.InstalledCommitSha
            }
            $ctArray += $ctObj
        }
        $newCfg['tools'] = [ordered]@{
            builtIn = $hashSection
            custom  = $ctArray
        }

        # monitoredServices
        $svcArray = @()
        foreach ($entry in $script:_settingsServices) {
            $svcArray += [ordered]@{
                displayName = $entry.DisplayName
                serviceName = $entry.ServiceName
                recommended = $entry.Recommended
            }
        }
        $newCfg['monitoredServices'] = $svcArray

        # eventLogSources
        $newCfg['eventLogSources'] = $script:_settingsEvtSrc

        # Write JSON
        $json = $newCfg | ConvertTo-Json -Depth 10
        [System.IO.File]::WriteAllText($cfgPath, $json, [System.Text.UTF8Encoding]::new($false))

        # Reload runtime hashes
        $Script:TrustedHashes = @{}
        foreach ($entry in $script:_settingsBuiltIn) {
            $Script:TrustedHashes[$entry.Name] = $entry.Hash
        }
        # Reload runtime custom tools
        $Script:CustomTools = $script:_settingsCustom | ForEach-Object { $_.Clone() }
        # Reload event log sources
        $Script:EventLogSources = ConvertTo-OrderedHashtable (($json | ConvertFrom-Json).eventLogSources)

        $script:_settingsDirty = $false
        $settingsWin.Close()

        # Notify if theme changed (requires restart to take effect)
        if ($selectedTheme -ne $Script:Theme) {
            Show-WpfDialog -Heading 'Theme changed' `
                           -Message "Theme set to '$selectedTheme'. Please restart EDH for the change to take effect." `
                           -Type 'Information'
        }
    })

    $settingsWin.ShowDialog() | Out-Null
}

