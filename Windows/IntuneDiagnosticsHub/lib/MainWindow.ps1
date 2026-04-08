<#
.SYNOPSIS
    Show-EndpointDiagnosticCenter — WPF endpoint diagnostic hub.
.DESCRIPTION
    Displays every .log file defined in $Script:LogSources in a left-nav
    panel with group headings.  Clicking a file loads its content into a
    read-only editor with search, line-count, and tail-mode toggle.
    Matches the EDH look & feel (blue left-nav, summary strip,
    dark title bar, footer action bar).
#>

function Show-EndpointDiagnosticCenter {
    <#
    .SYNOPSIS
        Opens the Endpoint Diagnostics Hub WPF window.
    #>

    # ── Enumerate all log files from the catalogue ─────────────────────────────
    # Files are grouped by logical base name (same rules as Core.ps1 LogFileItems):
    #   Pattern 1: BaseName-YYYYMMDD-HHMMSS.log  → base = BaseName
    #   Pattern 2: BaseName-YYYYMMDD.NNN.log      → base = BaseName
    #   Pattern 3: BaseName.log.NNN               → base = BaseName
    # Order per group: base file first, then all rotations newest → oldest.
    $allFiles = [System.Collections.Generic.List[PSCustomObject]]::new()

    # Derive the logical base name from a FileInfo (shared with Core.ps1 approach)
    # Handles rotation suffixes:
    #   Pattern 1: BaseName-YYYYMMDD-HHMMSS.log        (e.g. IME, EPM)
    #   Pattern 2: BaseName-YYYYMMDD.NNN.log            (e.g. EpmServiceJobs)
    #   Pattern 3: BaseName.log.NNN                     (numeric extension)
    #   Pattern 4: BaseName-YYYYMMDD.log                (date-only, e.g. EpmService)
    #   Pattern 5: BaseName-YYYY-MM-DD-HHMMSS.log       (ISO date, e.g. IntuneInventoryHarvesterLog)
    #   Pattern 6: BaseName-YYYY-MM-DD.log              (ISO date-only)
    $getBase = {
        param([System.IO.FileInfo]$f)
        $stem = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
        # Pattern 3: numeric extension (.001, .002 …)
        if ($f.Extension -match '^\.\d+$') {
            return [System.IO.Path]::GetFileNameWithoutExtension($stem)
        }
        # Patterns 1 & 2 & 4: compact date YYYYMMDD with optional -HHMMSS or .NNN suffix
        if ($stem -match '^(.+)-\d{8}(-\d{6}|\.\d+)?$') { return $Matches[1] }
        # Patterns 5 & 6: ISO date YYYY-MM-DD with optional -HHMMSS suffix
        if ($stem -match '^(.+)-\d{4}-\d{2}-\d{2}(-\d{6})?$') { return $Matches[1] }
        return $stem
    }

    foreach ($source in $Script:LogSources) {

        $addFilesFromFolder = {
            param($groupLabel, $subGroupLabel, $folderPath)
            if (-not (Test-Path -LiteralPath $folderPath)) { return }

            $rawFiles = @(Get-ChildItem -LiteralPath $folderPath -Filter '*.log' -File `
                              -ErrorAction SilentlyContinue | Sort-Object Name)

            if ($rawFiles.Count -eq 0) { return }

            # ── Group files by base name ───────────────────────────────────────
            $groups = [ordered]@{}
            foreach ($f in $rawFiles) {
                $base    = & $getBase $f
                $ownStem = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
                if (-not $groups.Contains($base)) {
                    $groups[$base] = @{
                        Base      = $null
                        Rotations = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
                    }
                }
                if ($ownStem -eq $base) { $groups[$base].Base = $f }
                else                    { $groups[$base].Rotations.Add($f) }
            }

            # ── Emit: base first, then rotations newest → oldest ──────────────
            foreach ($key in $groups.Keys) {
                $g = $groups[$key]

                if ($g.Base) {
                    # Has a canonical base file — emit it as the group representative
                    $allFiles.Add([PSCustomObject]@{
                        Group      = $groupLabel
                        SubGroup   = $subGroupLabel
                        Label      = $g.Base.Name
                        Path       = $g.Base.FullName
                        Modified   = $g.Base.LastWriteTime.ToString('yyyy-MM-dd HH:mm')
                        IsRotation = $false
                    })

                    # All rotations, newest → oldest, indented beneath the base
                    $sorted = $g.Rotations | Sort-Object LastWriteTime -Descending
                    foreach ($r in $sorted) {
                        $allFiles.Add([PSCustomObject]@{
                            Group      = $groupLabel
                            SubGroup   = $subGroupLabel
                            Label      = $r.Name
                            Path       = $r.FullName
                            Modified   = $r.LastWriteTime.ToString('yyyy-MM-dd HH:mm')
                            IsRotation = $true
                        })
                    }
                } else {
                    # No canonical base — newest rotation is the group representative (not indented),
                    # older ones are indented beneath it
                    $sorted = $g.Rotations | Sort-Object LastWriteTime -Descending
                    $first  = $true
                    foreach ($r in $sorted) {
                        $allFiles.Add([PSCustomObject]@{
                            Group      = $groupLabel
                            SubGroup   = $subGroupLabel
                            Label      = $r.Name
                            Path       = $r.FullName
                            Modified   = $r.LastWriteTime.ToString('yyyy-MM-dd HH:mm')
                            IsRotation = (-not $first)   # first = representative, rest = indented
                        })
                        $first = $false
                    }
                }
            }
        }

        if ($source.ContainsKey('Paths')) {
            foreach ($folder in $source.Paths) {
                & $addFilesFromFolder $source.Label $folder.Label $folder.Path
            }
        } else {
            & $addFilesFromFolder $source.Label '' $source.Path
        }
    }

    # ── Build the left-nav items XAML dynamically ──────────────────────────────
    # Structure:
    #   Group header  (disabled, styled as section title)
    #   └─ SubGroup header  (optional, only if multiple sub-folders exist)
    #       └─ File item
    $navXaml = [System.Text.StringBuilder]::new()
    $currentGroup    = $null
    $currentSubGroup = $null

    # Helper to XML-escape a string
    $xe = { param($s) [System.Security.SecurityElement]::Escape($s) }

    foreach ($f in $allFiles) {
        # Group header
        if ($f.Group -ne $currentGroup) {
            $currentGroup    = $f.Group
            $currentSubGroup = $null
            $esc = & $xe $f.Group
            $null = $navXaml.AppendLine("                <ListBoxItem Content=""$esc"" Tag=""__group__"" IsEnabled=""False"" Style=""{StaticResource NavGroup}""/>")
        }
        # Sub-group header
        if ($f.SubGroup -ne '' -and $f.SubGroup -ne $currentSubGroup) {
            $currentSubGroup = $f.SubGroup
            $esc = & $xe $f.SubGroup
            $null = $navXaml.AppendLine("                <ListBoxItem Content=""$esc"" Tag=""__subgroup__"" IsEnabled=""False"" Style=""{StaticResource NavSubGroup}""/>")
        }
        # File item — rotation files use NavItemRotation (extra indent + dimmer colour)
        $esc   = & $xe $f.Label
        $path  = & $xe $f.Path
        $style = if ($f.IsRotation) { 'NavItemRotation' } else { 'NavItem' }
        $null  = $navXaml.AppendLine("                <ListBoxItem Content=""$esc"" Tag=""$path"" Style=""{StaticResource $style}""/>")
    }

    # If the catalogue is empty (no folders found) add a placeholder
    if ($allFiles.Count -eq 0) {
        $null = $navXaml.AppendLine('                <ListBoxItem Content="(No log folders found)" IsEnabled="False"/>')
    }

    # ── Build event log nav items XAML from $Script:EventLogSources (grouped) ──
    $evtNavXaml = [System.Text.StringBuilder]::new()
    # Also build a flat lookup:  display-label → log-channel-name
    $Script:EventLogSourcesFlat = [ordered]@{}
    foreach ($group in $Script:EventLogSources.Keys) {
        $escGrp = [System.Security.SecurityElement]::Escape($group)
        $null = $evtNavXaml.AppendLine("                    <ListBoxItem Content=""$escGrp"" Tag=""__group__"" IsEnabled=""False"" Style=""{StaticResource NavGroup}""/>")
        foreach ($key in $Script:EventLogSources[$group].Keys) {
            $value = $Script:EventLogSources[$group][$key]
            if ($value -is [System.Collections.IDictionary]) {
                # Sub-group: provider with multiple channels
                $escKey = [System.Security.SecurityElement]::Escape($key)
                $null = $evtNavXaml.AppendLine("                    <ListBoxItem Content=""$escKey"" Tag=""__subgroup__"" IsEnabled=""False"" Style=""{StaticResource NavSubGroup}""/>")
                foreach ($channelLabel in $value.Keys) {
                    $escLabel = [System.Security.SecurityElement]::Escape($channelLabel)
                    $logName  = [System.Security.SecurityElement]::Escape($value[$channelLabel])
                    $null = $evtNavXaml.AppendLine("                    <ListBoxItem Content=""$escLabel"" Tag=""$logName"" Style=""{StaticResource NavItemRotation}""/>")
                    $Script:EventLogSourcesFlat["$key - $channelLabel"] = $value[$channelLabel]
                }
            } else {
                # Direct item
                $escKey  = [System.Security.SecurityElement]::Escape($key)
                $logName = [System.Security.SecurityElement]::Escape($value)
                $null = $evtNavXaml.AppendLine("                    <ListBoxItem Content=""$escKey"" Tag=""$logName"" Style=""{StaticResource NavItem}""/>")
                $Script:EventLogSourcesFlat[$key] = $value
            }
        }
    }

    # ── XAML ───────────────────────────────────────────────────────────────────
    $xamlStr = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Endpoint Diagnostics Hub"
        Width="1650" Height="942"
        ResizeMode="CanMinimize"
        WindowStartupLocation="CenterScreen"
        WindowStyle="None"
        Background="#F3F3F3">
    <Window.Resources>

        <!-- ── Group heading (top-level, non-selectable) ── -->
        <Style x:Key="NavGroup" TargetType="ListBoxItem">
            <Setter Property="Background"        Value="#071E3F"/>
            <Setter Property="Foreground"        Value="#7AADDF"/>
            <Setter Property="FontSize"          Value="10"/>
            <Setter Property="FontWeight"        Value="Bold"/>
            <Setter Property="Padding"           Value="12,10,12,8"/>
            <Setter Property="Cursor"            Value="Arrow"/>
            <Setter Property="IsHitTestVisible"  Value="False"/>
            <Setter Property="HorizontalContentAlignment" Value="Left"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ListBoxItem">
                        <Border Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}"
                                BorderBrush="#0A2E5E" BorderThickness="0,0,0,1">
                            <TextBlock Text="{TemplateBinding Content}"
                                       Foreground="{TemplateBinding Foreground}"
                                       FontSize="{TemplateBinding FontSize}"
                                       FontWeight="{TemplateBinding FontWeight}"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- ── Sub-group heading (optional second level) ── -->
        <Style x:Key="NavSubGroup" TargetType="ListBoxItem">
            <Setter Property="Background"        Value="#0F3A6B"/>
            <Setter Property="Foreground"        Value="White"/>
            <Setter Property="FontSize"          Value="10"/>
            <Setter Property="FontWeight"        Value="SemiBold"/>
            <Setter Property="Padding"           Value="20,7,12,6"/>
            <Setter Property="Cursor"            Value="Arrow"/>
            <Setter Property="IsHitTestVisible"  Value="False"/>
            <Setter Property="HorizontalContentAlignment" Value="Left"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ListBoxItem">
                        <Border Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}"
                                BorderBrush="#3A8ECF" BorderThickness="3,0,0,0">
                            <TextBlock Text="{TemplateBinding Content}"
                                       Foreground="{TemplateBinding Foreground}"
                                       FontSize="{TemplateBinding FontSize}"
                                       FontWeight="{TemplateBinding FontWeight}"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- ── Selectable file item ── -->
        <Style x:Key="NavItem" TargetType="ListBoxItem">
            <Setter Property="Foreground"  Value="#D6E8FF"/>
            <Setter Property="Background"  Value="Transparent"/>
            <Setter Property="Padding"     Value="26,8,12,8"/>
            <Setter Property="FontSize"    Value="12"/>
            <Setter Property="Cursor"      Value="Hand"/>
            <Setter Property="BorderThickness" Value="0,0,0,1"/>
            <Setter Property="BorderBrush" Value="#1E4A8A"/>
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

        <!-- ── Rotation file item (indented, dimmer) ── -->
        <Style x:Key="NavItemRotation" TargetType="ListBoxItem">
            <Setter Property="Foreground"  Value="#8AAECE"/>
            <Setter Property="Background"  Value="Transparent"/>
            <Setter Property="Padding"     Value="38,6,12,6"/>
            <Setter Property="FontSize"    Value="11"/>
            <Setter Property="Cursor"      Value="Hand"/>
            <Setter Property="BorderThickness" Value="0,0,0,1"/>
            <Setter Property="BorderBrush" Value="#1A3F76"/>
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

        <!-- ── CMTrace row severity colours (Raw Log tab) ── -->
        <Style x:Key="LogRow" TargetType="ListViewItem">
            <Setter Property="Padding" Value="2,1"/>
            <Style.Triggers>
                <DataTrigger Binding="{Binding TypeLabel}" Value="Error">
                    <Setter Property="Foreground" Value="#C42B1C"/>
                    <Setter Property="Background" Value="#FDF3F2"/>
                    <Setter Property="FontWeight" Value="SemiBold"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding TypeLabel}" Value="Warning">
                    <Setter Property="Foreground" Value="#7A4800"/>
                    <Setter Property="Background" Value="#FFF8EE"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding TypeLabel}" Value="Verbose">
                    <Setter Property="Foreground" Value="#666666"/>
                </DataTrigger>
            </Style.Triggers>
        </Style>

        <!-- ── Search-match highlight ── -->
        <Style x:Key="SearchHit" TargetType="ListViewItem">
            <Setter Property="Background" Value="#FFF3B0"/>
        </Style>

        <!-- ── IME Timeline row styles ── -->
        <Style x:Key="TimelineRow" TargetType="ListViewItem">
            <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
            <Setter Property="Padding"                    Value="0"/>
            <Setter Property="Margin"                     Value="0"/>
            <Setter Property="BorderThickness"            Value="0,0,0,1"/>
            <Setter Property="BorderBrush"                Value="#E8E8E8"/>
            <Style.Triggers>
                <DataTrigger Binding="{Binding StatusColor}" Value="Green">
                    <Setter Property="Background" Value="#F0FBF0"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding StatusColor}" Value="Red">
                    <Setter Property="Background" Value="#FDF3F2"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding StatusColor}" Value="Orange">
                    <Setter Property="Background" Value="#FFFBF0"/>
                </DataTrigger>
                <DataTrigger Binding="{Binding StatusColor}" Value="Blue">
                    <Setter Property="Background" Value="#EEF5FF"/>
                </DataTrigger>
                <Trigger Property="IsSelected" Value="True">
                    <Setter Property="Background" Value="#CCE4F7"/>
                    <Setter Property="BorderBrush" Value="#0067C0"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <!-- ── IME status badge ── -->
        <Style x:Key="StatusBadge" TargetType="Border">
            <Setter Property="CornerRadius"      Value="3"/>
            <Setter Property="Padding"           Value="6,2"/>
            <Setter Property="VerticalAlignment" Value="Center"/>
        </Style>

        <!-- ── Apply filter button ── -->
        <Style x:Key="ApplyButton" TargetType="Button">
            <Setter Property="Background"      Value="#0067C0"/>
            <Setter Property="Foreground"       Value="White"/>
            <Setter Property="BorderThickness"  Value="0"/>
            <Setter Property="FontSize"         Value="13"/>
            <Setter Property="Cursor"           Value="Hand"/>
            <Setter Property="Padding"          Value="14,6"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Background="{TemplateBinding Background}"
                                Padding="{TemplateBinding Padding}"
                                CornerRadius="0">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- ── Clear filter button ── -->
        <Style x:Key="ClearButton" TargetType="Button">
            <Setter Property="Background"      Value="#0067C0"/>
            <Setter Property="Foreground"       Value="White"/>
            <Setter Property="BorderThickness"  Value="0"/>
            <Setter Property="FontSize"         Value="13"/>
            <Setter Property="Cursor"           Value="Hand"/>
            <Setter Property="Padding"          Value="14,6"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Background="{TemplateBinding Background}"
                                Padding="{TemplateBinding Padding}"
                                CornerRadius="0">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- ── Tool button with darker disabled state ── -->
        <Style x:Key="ToolButton" TargetType="Button">
            <Setter Property="Background"      Value="#0067C0"/>
            <Setter Property="Foreground"       Value="White"/>
            <Setter Property="BorderThickness"  Value="0"/>
            <Setter Property="FontSize"         Value="13"/>
            <Setter Property="Cursor"           Value="Hand"/>
            <Setter Property="Padding"          Value="14,6"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Background="{TemplateBinding Background}"
                                Padding="{TemplateBinding Padding}"
                                CornerRadius="0">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsEnabled" Value="False">
                    <Setter Property="Background" Value="#A0A0A0"/>
                    <Setter Property="Foreground" Value="#E0E0E0"/>
                </Trigger>
            </Style.Triggers>
        </Style>

    </Window.Resources>

    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- ── Title bar ── -->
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
                <!-- Title (fills remaining space, used for drag) -->
                <TextBlock Name="WindowTitle"
                           Text="Endpoint Diagnostics Hub"
                           Foreground="White" FontSize="14" FontWeight="SemiBold"
                           VerticalAlignment="Center"/>
            </DockPanel>
        </Border>

        <!-- ── Body: full-width TabControl ── -->
        <Grid Grid.Row="1">
                <TabControl Name="MainTabs" BorderThickness="0" Padding="0"
                            Background="Transparent">
                    <TabControl.Resources>
                        <Style TargetType="TabItem">
                            <Setter Property="FontSize"     Value="13"/>
                            <Setter Property="FontFamily"   Value="Segoe UI"/>
                            <Setter Property="Padding"      Value="18,6"/>
                            <Setter Property="Background"   Value="#E0E8F4"/>
                            <Setter Property="Foreground"   Value="#1A3A6A"/>
                            <Setter Property="BorderThickness" Value="0"/>
                            <Setter Property="Template">
                                <Setter.Value>
                                    <ControlTemplate TargetType="TabItem">
                                        <Border Name="TabBd" Background="{TemplateBinding Background}"
                                                Padding="{TemplateBinding Padding}"
                                                BorderThickness="1,1,1,0"
                                                BorderBrush="#C8D8EC"
                                                CornerRadius="4,4,0,0"
                                                Margin="0,2,2,0">
                                            <ContentPresenter ContentSource="Header"
                                                              VerticalAlignment="Center"/>
                                        </Border>
                                        <ControlTemplate.Triggers>
                                            <Trigger Property="IsSelected" Value="True">
                                                <Setter TargetName="TabBd" Property="Background" Value="#0067C0"/>
                                                <Setter TargetName="TabBd" Property="TextElement.Foreground" Value="White"/>
                                                <Setter Property="FontWeight" Value="SemiBold"/>
                                            </Trigger>
                                            <MultiTrigger>
                                                <MultiTrigger.Conditions>
                                                    <Condition Property="IsMouseOver" Value="True"/>
                                                    <Condition Property="IsSelected"  Value="False"/>
                                                </MultiTrigger.Conditions>
                                                <Setter TargetName="TabBd" Property="Background" Value="#C0D8F0"/>
                                            </MultiTrigger>
                                        </ControlTemplate.Triggers>
                                    </ControlTemplate>
                                </Setter.Value>
                            </Setter>
                        </Style>
                    </TabControl.Resources>

                    <!-- ══════════════ TAB 0: Overview ══════════════ -->
                    <TabItem Header="🖥  Overview" Name="TabOverview">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>

                            <!-- Device summary strip -->
                            <Border Grid.Row="0" Background="White" BorderBrush="#D0D0D0"
                                    BorderThickness="1" CornerRadius="4" Margin="12,10,12,0" Padding="12,10">
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="*"/>
                                    </Grid.ColumnDefinitions>
                                    <StackPanel Grid.Column="0" Margin="0,0,8,0" HorizontalAlignment="Center">
                                        <TextBlock Text="🖥  Hostname" FontSize="11" Foreground="#666" HorizontalAlignment="Center"/>
                                        <TextBlock Name="OvSumHostname" FontSize="13" FontWeight="SemiBold" Text="Loading..." TextWrapping="Wrap" HorizontalAlignment="Center"/>
                                    </StackPanel>
                                    <StackPanel Grid.Column="1" Margin="0,0,8,0" HorizontalAlignment="Center">
                                        <TextBlock Text="💻  Model" FontSize="11" Foreground="#666" HorizontalAlignment="Center"/>
                                        <TextBlock Name="OvSumModel" FontSize="13" FontWeight="SemiBold" Text="Loading..." TextWrapping="Wrap" HorizontalAlignment="Center"/>
                                    </StackPanel>
                                    <StackPanel Grid.Column="2" Margin="0,0,8,0" HorizontalAlignment="Center">
                                        <TextBlock Text="⚙  OS Build" FontSize="11" Foreground="#666" HorizontalAlignment="Center"/>
                                        <TextBlock Name="OvSumBuild" FontSize="13" FontWeight="SemiBold" Text="Loading..." TextWrapping="Wrap" HorizontalAlignment="Center"/>
                                    </StackPanel>
                                    <StackPanel Grid.Column="3" HorizontalAlignment="Center">
                                        <TextBlock Text="🧮  RAM" FontSize="11" Foreground="#666" HorizontalAlignment="Center"/>
                                        <TextBlock Name="OvSumRAM" FontSize="13" FontWeight="SemiBold" Text="Loading..." TextWrapping="Wrap" HorizontalAlignment="Center"/>
                                    </StackPanel>
                                </Grid>
                            </Border>

                            <!-- Scrollable content with all sections -->
                            <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto"
                                          HorizontalScrollBarVisibility="Disabled" Margin="12,8,12,4">
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="*"/>
                                    </Grid.ColumnDefinitions>
                                    <Grid.RowDefinitions>
                                        <RowDefinition Height="Auto"/>
                                        <RowDefinition Height="Auto"/>
                                    </Grid.RowDefinitions>

                                    <!-- Identity section (top-left) -->
                                    <Border Grid.Row="0" Grid.Column="0" Background="White"
                                            BorderBrush="#D0D0D0" BorderThickness="1" CornerRadius="4"
                                            Margin="0,0,6,8" Padding="14,10">
                                        <StackPanel>
                                            <TextBlock Text="Identity &amp; Enrollment" FontSize="14"
                                                       FontWeight="SemiBold" Foreground="#0067C0" Margin="0,0,0,8"/>
                                            <StackPanel Name="OvPanelIdentity"/>
                                        </StackPanel>
                                    </Border>

                                    <!-- Hardware &amp; Storage section (top-right) -->
                                    <Border Grid.Row="0" Grid.Column="1" Background="White"
                                            BorderBrush="#D0D0D0" BorderThickness="1" CornerRadius="4"
                                            Margin="6,0,0,8" Padding="14,10">
                                        <StackPanel>
                                            <TextBlock Text="Hardware &amp; Storage" FontSize="14"
                                                       FontWeight="SemiBold" Foreground="#0067C0" Margin="0,0,0,8"/>
                                            <StackPanel Name="OvPanelHW"/>
                                        </StackPanel>
                                    </Border>

                                    <!-- OS section (bottom-left) -->
                                    <Border Grid.Row="1" Grid.Column="0" Background="White"
                                            BorderBrush="#D0D0D0" BorderThickness="1" CornerRadius="4"
                                            Margin="0,0,6,8" Padding="14,10">
                                        <StackPanel>
                                            <TextBlock Text="Operating System" FontSize="14"
                                                       FontWeight="SemiBold" Foreground="#0067C0" Margin="0,0,0,8"/>
                                            <StackPanel Name="OvPanelOS"/>
                                        </StackPanel>
                                    </Border>

                                    <!-- Network section (bottom-right) -->
                                    <Border Grid.Row="1" Grid.Column="1" Background="White"
                                            BorderBrush="#D0D0D0" BorderThickness="1" CornerRadius="4"
                                            Margin="6,0,0,8" Padding="14,10">
                                        <StackPanel>
                                            <TextBlock Text="Network" FontSize="14"
                                                       FontWeight="SemiBold" Foreground="#0067C0" Margin="0,0,0,8"/>
                                            <StackPanel Name="OvPanelNetwork"/>
                                        </StackPanel>
                                    </Border>
                                </Grid>
                            </ScrollViewer>

                            <!-- Loading overlay -->
                            <Border Name="OvLoadingOverlay" Grid.RowSpan="2"
                                    Background="#80FFFFFF" Visibility="Visible">
                                <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
                                    <Canvas Name="OvSpinnerCanvas" Width="50" Height="50"
                                            HorizontalAlignment="Center" Margin="0,0,0,12"/>
                                    <TextBlock Text="Gathering system information..."
                                               FontSize="14" Foreground="#333"
                                               HorizontalAlignment="Center"/>
                                </StackPanel>
                            </Border>
                        </Grid>
                    </TabItem>

                    <!-- ══════════════ TAB 1: Toolbox ══════════════ -->
                    <TabItem Header="🧰  Toolbox" Name="TabToolbox">
                        <ScrollViewer VerticalScrollBarVisibility="Auto"
                                      HorizontalScrollBarVisibility="Disabled" Margin="12,8,12,4">
                            <StackPanel>
                                <!-- Update notification banner (hidden until updates are found) -->
                                <Border Name="TbxUpdateBanner" Background="#FFF8E1" BorderBrush="#FFD54F"
                                        BorderThickness="1" CornerRadius="4" Padding="12,8"
                                        Margin="0,0,0,8" Visibility="Collapsed">
                                    <DockPanel>
                                        <Button Name="TbxUpdateDismiss" Content="✕" DockPanel.Dock="Right"
                                                Background="Transparent" BorderThickness="0" FontSize="12"
                                                Foreground="#999" Cursor="Hand" VerticalAlignment="Top"
                                                Padding="4,0"/>
                                        <StackPanel>
                                            <TextBlock Name="TbxUpdateTitle" FontSize="12" FontWeight="SemiBold"
                                                       Foreground="#F57F17" Margin="0,0,0,4"/>
                                            <TextBlock Name="TbxUpdateDetails" FontSize="11" Foreground="#666"
                                                       TextWrapping="Wrap" Margin="0,0,0,6"/>
                                            <Button Name="TbxUpdateNow" Content="Update Now"
                                                    Background="#F57F17" Foreground="White" FontWeight="SemiBold"
                                                    FontSize="11" Padding="12,4" BorderThickness="0"
                                                    Cursor="Hand" HorizontalAlignment="Left"/>
                                        </StackPanel>
                                    </DockPanel>
                                </Border>

                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="*"/>
                                </Grid.ColumnDefinitions>
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                </Grid.RowDefinitions>

                                <!-- Maintenance (row 0, full width — flat horizontal) -->
                                <Border Grid.Row="0" Grid.Column="0" Grid.ColumnSpan="2" Background="White"
                                        BorderBrush="#D0D0D0" BorderThickness="1" CornerRadius="4"
                                        Margin="0,0,0,8" Padding="14,8">
                                    <StackPanel Name="TbxMaintenancePanel" Orientation="Horizontal"
                                                HorizontalAlignment="Right"/>
                                </Border>

                                <!-- Windows Services (rows 1-2, left — spans 2 rows) -->
                                <Border Grid.Row="1" Grid.RowSpan="2" Grid.Column="0" Background="White"
                                        BorderBrush="#D0D0D0" BorderThickness="1" CornerRadius="4"
                                        Margin="0,0,6,8" Padding="14,10">
                                    <StackPanel>
                                        <TextBlock Text="Windows Services" FontSize="14"
                                                   FontWeight="SemiBold" Foreground="#0067C0" Margin="0,0,0,4"/>
                                        <TextBlock Text="Monitor and restart key services."
                                                   FontSize="11" Foreground="#888" Margin="0,0,0,10" TextWrapping="Wrap"/>
                                        <ScrollViewer VerticalScrollBarVisibility="Auto" MaxHeight="440">
                                            <StackPanel Name="TbxServicesPanel"/>
                                        </ScrollViewer>
                                        <Border Background="#FFF8E1" CornerRadius="3" Padding="8,6" Margin="0,10,0,0">
                                            <TextBlock FontSize="10.5" Foreground="#795548" TextWrapping="Wrap">
                                                <Run Text="&#x26A0; Not all services need to be in the running state. Windows may start some on demand, they just need to be set to either "/><Run Text="Manual" FontWeight="Bold"/><Run Text=" or "/><Run Text="Automatic" FontWeight="Bold"/><Run Text=" startup type. Do not modify your system just because a service shows as stopped."/>
                                            </TextBlock>
                                        </Border>
                                    </StackPanel>
                                </Border>

                                <!-- MMC Snap-ins (row 1, right) -->
                                <Border Grid.Row="1" Grid.Column="1" Background="White"
                                        BorderBrush="#D0D0D0" BorderThickness="1" CornerRadius="4"
                                        Margin="6,0,0,8" Padding="14,10">
                                    <StackPanel>
                                        <TextBlock Text="MMC Snap-ins" FontSize="14"
                                                   FontWeight="SemiBold" Foreground="#0067C0" Margin="0,0,0,4"/>
                                        <TextBlock Text="Launch common management consoles."
                                                   FontSize="11" Foreground="#888" Margin="0,0,0,10" TextWrapping="Wrap"/>
                                        <StackPanel Name="TbxMmcPanel"/>
                                    </StackPanel>
                                </Border>

                                <!-- Registry (row 2, right) -->
                                <Border Grid.Row="2" Grid.Column="1" Background="White"
                                        BorderBrush="#D0D0D0" BorderThickness="1" CornerRadius="4"
                                        Margin="6,0,0,8" Padding="14,10">
                                    <StackPanel>
                                        <TextBlock Text="Registry" FontSize="14"
                                                   FontWeight="SemiBold" Foreground="#0067C0" Margin="0,0,0,4"/>
                                        <TextBlock Text="Open Registry Editor at common Intune keys."
                                                   FontSize="11" Foreground="#888" Margin="0,0,0,10" TextWrapping="Wrap"/>
                                        <StackPanel Name="TbxRegistryPanel"/>
                                    </StackPanel>
                                </Border>

                                <!-- Scripts (row 3, left) -->
                                <Border Grid.Row="3" Grid.Column="0" Background="White"
                                        BorderBrush="#D0D0D0" BorderThickness="1" CornerRadius="4"
                                        Margin="0,0,6,8" Padding="14,10">
                                    <StackPanel>
                                        <TextBlock Text="Scripts" FontSize="14"
                                                   FontWeight="SemiBold" Foreground="#0067C0" Margin="0,0,0,4"/>
                                        <TextBlock Text="Run diagnostic and troubleshooting scripts."
                                                   FontSize="11" Foreground="#888" Margin="0,0,0,10" TextWrapping="Wrap"/>
                                        <StackPanel Name="TbxScriptsPanel"/>
                                    </StackPanel>
                                </Border>

                                <!-- Tools (row 3, right) -->
                                <Border Grid.Row="3" Grid.Column="1" Background="White"
                                        BorderBrush="#D0D0D0" BorderThickness="1" CornerRadius="4"
                                        Margin="6,0,0,8" Padding="14,10">
                                    <StackPanel>
                                        <TextBlock Text="Tools" FontSize="14"
                                                   FontWeight="SemiBold" Foreground="#0067C0" Margin="0,0,0,4"/>
                                        <TextBlock Text="External utilities and viewers."
                                                   FontSize="11" Foreground="#888" Margin="0,0,0,10" TextWrapping="Wrap"/>
                                        <StackPanel Name="TbxToolsPanel"/>
                                    </StackPanel>
                                </Border>
                            </Grid>
                            </StackPanel>
                        </ScrollViewer>
                    </TabItem>

                    <!-- ══════════════ TAB 2: Log Files ══════════════ -->
                    <TabItem Header="📄  Log Files" Name="TabRawLog">
                        <!-- Two-column layout: left nav + log content -->
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="300"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>

                            <!-- LEFT NAV PANEL -->
                            <Grid Grid.Column="0" Background="#0E3D7A">
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="*"/>
                                </Grid.RowDefinitions>
                                <Border Grid.Row="0" Background="#0A2E5E" Padding="12,10">
                                    <TextBlock Text="LOG FILES" Foreground="#7AADDF"
                                               FontSize="10" FontWeight="Bold"/>
                                </Border>
                                <ListBox Name="FileNav" Grid.Row="1"
                                         Background="Transparent" BorderThickness="0"
                                         ScrollViewer.HorizontalScrollBarVisibility="Disabled">
$($navXaml.ToString())
                                </ListBox>
                            </Grid>

                            <!-- RIGHT: log content -->
                            <Grid Grid.Column="1">
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="*"/>
                                    <RowDefinition Height="Auto"/>
                                </Grid.RowDefinitions>

                                <!-- Summary strip -->
                                <Border Grid.Row="0" Background="White" BorderBrush="#D0D0D0"
                                        BorderThickness="1" CornerRadius="4" Margin="12,10,12,0" Padding="12,10">
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="2*"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="*"/>
                                        </Grid.ColumnDefinitions>
                                        <StackPanel Grid.Column="0" Margin="0,0,10,0">
                                            <TextBlock Text="📄  File"            FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="SumFile"            FontSize="12" FontWeight="SemiBold"
                                                       Foreground="#222" TextWrapping="Wrap" Text="—"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="1" Margin="0,0,10,0">
                                            <TextBlock Text="📏  Lines"           FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="SumLines"           FontSize="13" FontWeight="SemiBold" Foreground="#222" Text="—"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="2" Margin="0,0,10,0">
                                            <TextBlock Text="💾  Size"            FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="SumSize"            FontSize="13" FontWeight="SemiBold" Foreground="#222" Text="—"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="3" Margin="0,0,10,0">
                                            <TextBlock Text="📅  Last Modified"   FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="SumModified"        FontSize="13" FontWeight="SemiBold" Foreground="#222" Text="—"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="4">
                                            <TextBlock Text="🔍  Search Hits"     FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="SumHits"            FontSize="13" FontWeight="SemiBold" Foreground="#222" Text="—"/>
                                        </StackPanel>
                                    </Grid>
                                </Border>

                                <!-- Toolbar -->
                                <Border Grid.Row="1" Background="White" BorderBrush="#E0E0E0" BorderThickness="0,0,0,1"
                                        Margin="12,8,12,0" Padding="12,6">
                                    <WrapPanel>
                                        <Button Name="LogOpenToolBtn" Content="📄  Open with CMTrace"
                                                Margin="0,0,10,0" Width="170" Style="{StaticResource ToolButton}"
                                                IsEnabled="False"/>
                                        <Button Name="ReloadBtn" Content="↺  Reload"
                                                Padding="14,6" Margin="0,0,16,0"
                                                Background="#0067C0" Foreground="White" BorderThickness="0"
                                                FontSize="13" Cursor="Hand"/>
                                        <TextBlock Text="Level:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                   FontSize="13" Foreground="#333"/>
                                        <ComboBox Name="LogFilterLevel" Width="120" Margin="0,0,16,0"
                                                  VerticalAlignment="Center" FontSize="13" SelectedIndex="0">
                                            <ComboBoxItem Content="All"/>
                                            <ComboBoxItem Content="Error"/>
                                            <ComboBoxItem Content="Warning"/>
                                            <ComboBoxItem Content="Info"/>
                                            <ComboBoxItem Content="Verbose"/>
                                        </ComboBox>
                                        <TextBlock Text="From:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                   FontSize="13" Foreground="#333"/>
                                        <DatePicker Name="LogFilterFrom" Width="130" Margin="0,0,12,0"
                                                    VerticalAlignment="Center" FontSize="13"/>
                                        <TextBlock Text="To:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                   FontSize="13" Foreground="#333"/>
                                        <DatePicker Name="LogFilterTo" Width="130" Margin="0,0,16,0"
                                                    VerticalAlignment="Center" FontSize="13"/>
                                        <TextBlock Text="Search:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                   FontSize="13" Foreground="#333"/>
                                        <TextBox Name="SearchBox" Width="180" Margin="0,0,12,0"
                                                 VerticalContentAlignment="Center" Padding="4,2" FontSize="13"/>
                                        <CheckBox Name="TailMode" Content="Tail (last 500)" VerticalAlignment="Center"
                                                  Margin="0,0,12,0" FontSize="13"/>
                                        <Button Name="LogApplyFilter" Content="Apply" Margin="0,0,6,0"
                                                Style="{StaticResource ApplyButton}"/>
                                        <Button Name="LogClearFilter" Content="Clear"
                                                Style="{StaticResource ClearButton}"/>
                                    </WrapPanel>
                                </Border>

                                <!-- Log content -->
                                <ListView Name="LineList" Grid.Row="2" Margin="12,0,12,0"
                                          VirtualizingPanel.IsVirtualizing="True"
                                          VirtualizingPanel.VirtualizationMode="Standard"
                                          BorderBrush="#CCC" BorderThickness="1"
                                          FontFamily="Segoe UI" FontSize="12"
                                          ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                                          Background="White"
                                          SelectionMode="Single">
                                    <ListView.View>
                                        <GridView>
                                            <GridViewColumn Header="Time"      Width="155"  DisplayMemberBinding="{Binding Time}"/>
                                            <GridViewColumn Header="Type"      Width="100">
                                                <GridViewColumn.CellTemplate>
                                                    <DataTemplate>
                                                        <Border Background="{Binding StatusBg}" CornerRadius="3"
                                                                Padding="6,2" HorizontalAlignment="Left" VerticalAlignment="Center">
                                                            <TextBlock Text="{Binding TypeLabel}" Foreground="{Binding StatusFg}"
                                                                       FontWeight="SemiBold" FontSize="12"/>
                                                        </Border>
                                                    </DataTemplate>
                                                </GridViewColumn.CellTemplate>
                                            </GridViewColumn>
                                            <GridViewColumn Header="Message"   Width="900">
                                                <GridViewColumn.CellTemplate>
                                                    <DataTemplate>
                                                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                                            <TextBlock Text="{Binding Message}" VerticalAlignment="Center"/>
                                                            <Border Background="#E0E7FF" CornerRadius="8"
                                                                    Padding="6,1" Margin="8,0,0,0"
                                                                    VerticalAlignment="Center"
                                                                    Visibility="{Binding RepeatBadgeVis}">
                                                                <TextBlock Text="{Binding RepeatBadge}" FontSize="10"
                                                                           Foreground="#3B5998" FontWeight="SemiBold"/>
                                                            </Border>
                                                        </StackPanel>
                                                    </DataTemplate>
                                                </GridViewColumn.CellTemplate>
                                            </GridViewColumn>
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
                                                                        Padding="10,8">
                                                                    <StackPanel>
                                                                        <Grid>
                                                                            <Grid.ColumnDefinitions>
                                                                                <ColumnDefinition Width="Auto"/>
                                                                                <ColumnDefinition Width="*"/>
                                                                            </Grid.ColumnDefinitions>
                                                                            <Grid.RowDefinitions>
                                                                                <RowDefinition/>
                                                                                <RowDefinition/>
                                                                                <RowDefinition/>
                                                                                <RowDefinition/>
                                                                                <RowDefinition/>
                                                                            </Grid.RowDefinitions>
                                                                            <TextBlock Grid.Row="0" Grid.Column="0" Text="Time:"      FontWeight="SemiBold" FontSize="11" Foreground="#555" Margin="0,0,10,2"/>
                                                                            <TextBlock Grid.Row="0" Grid.Column="1" Text="{Binding Time}"      FontSize="11" Foreground="#1A1A2E" Margin="0,0,0,2"/>
                                                                            <TextBlock Grid.Row="1" Grid.Column="0" Text="Type:"      FontWeight="SemiBold" FontSize="11" Foreground="#555" Margin="0,0,10,2"/>
                                                                            <TextBlock Grid.Row="1" Grid.Column="1" Text="{Binding TypeLabel}" FontSize="11" Foreground="#1A1A2E" Margin="0,0,0,2"/>
                                                                            <TextBlock Grid.Row="2" Grid.Column="0" Text="Component:" FontWeight="SemiBold" FontSize="11" Foreground="#555" Margin="0,0,10,2"/>
                                                                            <TextBlock Grid.Row="2" Grid.Column="1" Text="{Binding Component}" FontSize="11" Foreground="#1A1A2E" Margin="0,0,0,2"/>
                                                                            <TextBlock Grid.Row="3" Grid.Column="0" Text="Thread:"    FontWeight="SemiBold" FontSize="11" Foreground="#555" Margin="0,0,10,2"/>
                                                                            <TextBlock Grid.Row="3" Grid.Column="1" Text="{Binding Thread}"    FontSize="11" Foreground="#1A1A2E" Margin="0,0,0,2"/>
                                                                            <TextBlock Grid.Row="4" Grid.Column="0" Text="Line:"      FontWeight="SemiBold" FontSize="11" Foreground="#555" Margin="0,0,10,2"/>
                                                                            <TextBlock Grid.Row="4" Grid.Column="1" Text="{Binding LineNo}"    FontSize="11" Foreground="#1A1A2E" Margin="0,0,0,2"/>
                                                                        </Grid>
                                                                        <TextBlock Text="Message:" FontWeight="SemiBold" FontSize="11" Foreground="#555" Margin="0,6,0,2"/>
                                                                        <TextBlock Text="{Binding FullMessage}" FontFamily="Consolas"
                                                                                   FontSize="11" Foreground="#1A1A2E"
                                                                                   TextWrapping="Wrap"/>
                                                                        <Border Visibility="{Binding RepeatSectionVis}"
                                                                                Margin="0,8,0,0" BorderBrush="#D0D8E8"
                                                                                BorderThickness="0,1,0,0" Padding="0,6,0,0">
                                                                            <StackPanel>
                                                                                <TextBlock Text="Repeated Occurrences" FontFamily="Segoe UI"
                                                                                           FontSize="11" FontWeight="SemiBold"
                                                                                           Foreground="#3B5998" Margin="0,0,0,4"/>
                                                                                <TextBlock Text="{Binding RepeatTimestamps}" FontFamily="Consolas"
                                                                                           FontSize="10" Foreground="#555"
                                                                                           TextWrapping="Wrap"/>
                                                                            </StackPanel>
                                                                        </Border>
                                                                    </StackPanel>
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
                                        </Style>
                                    </ListView.ItemContainerStyle>
                                </ListView>

                                <!-- Status bar -->
                                <Border Grid.Row="3" Background="#E0E0E0" BorderBrush="#D0D0D0"
                                        BorderThickness="0,1,0,0" Margin="12,0,12,0" Padding="8,4">
                                    <TextBlock Name="StatusBar" Text="Select a log file from the left panel."
                                               FontSize="11" Foreground="#555"/>
                                </Border>

                                <!-- Loading overlay -->
                                <Border Name="LoadingOverlay" Grid.Row="2" Grid.RowSpan="2"
                                        Background="#80FFFFFF" Visibility="Collapsed" Panel.ZIndex="99">
                                    <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
                                        <Canvas Name="LogSpinnerCanvas" Width="50" Height="50"
                                                HorizontalAlignment="Center" Margin="0,0,0,12"/>
                                        <TextBlock Text="Loading..." FontSize="14" Foreground="#333"
                                                   HorizontalAlignment="Center"/>
                                    </StackPanel>
                                </Border>
                            </Grid>
                        </Grid>
                    </TabItem>

                    <!-- ══════════════ TAB 2: Event Viewer ══════════════ -->
                    <TabItem Header="📋  Event Viewer" Name="TabEvt">
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="300"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>

                            <!-- LEFT NAV: Event log sources -->
                            <Grid Grid.Column="0" Background="#0E3D7A">
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="*"/>
                                </Grid.RowDefinitions>
                                <Border Grid.Row="0" Background="#0A2E5E" Padding="12,10">
                                    <TextBlock Text="LOG SOURCES" Foreground="#7AADDF"
                                               FontSize="10" FontWeight="Bold"/>
                                </Border>
                                <ListBox Name="EvtLogNav" Grid.Row="1"
                                         Background="Transparent" BorderThickness="0"
                                         Foreground="White" FontSize="13"
                                         ScrollViewer.HorizontalScrollBarVisibility="Disabled">
$($evtNavXaml.ToString())
                                </ListBox>
                            </Grid>

                            <!-- RIGHT: event content -->
                            <Grid Grid.Column="1">
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="*"/>
                                    <RowDefinition Height="Auto"/>
                                </Grid.RowDefinitions>

                                <!-- Summary strip -->
                                <Border Grid.Row="0" Background="White" BorderBrush="#D0D0D0"
                                        BorderThickness="1" CornerRadius="4" Margin="12,10,12,0" Padding="12,10">
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="2*"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="*"/>
                                        </Grid.ColumnDefinitions>
                                        <StackPanel Grid.Column="0" Margin="0,0,10,0">
                                            <TextBlock Text="📋  Log Source"       FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="EvtSumSource"        FontSize="12" FontWeight="SemiBold"
                                                       Foreground="#222" TextWrapping="Wrap" Text="—"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="1" Margin="0,0,10,0">
                                            <TextBlock Text="📊  Total Events"     FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="EvtSumTotal"         FontSize="13" FontWeight="SemiBold" Foreground="#222" Text="—"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="2" Margin="0,0,10,0">
                                            <TextBlock Text="❌  Errors / Critical" FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="EvtSumErrors"        FontSize="13" FontWeight="SemiBold" Foreground="#222" Text="—"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="3" Margin="0,0,10,0">
                                            <TextBlock Text="⚠  Warnings"         FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="EvtSumWarnings"      FontSize="13" FontWeight="SemiBold" Foreground="#222" Text="—"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="4">
                                            <TextBlock Text="📅  Newest Event"     FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="EvtSumNewest"        FontSize="13" FontWeight="SemiBold" Foreground="#222" Text="—"/>
                                        </StackPanel>
                                    </Grid>
                                </Border>

                                <!-- Filter bar -->
                                <Border Grid.Row="1" Background="White" BorderBrush="#E0E0E0" BorderThickness="0,0,0,1"
                                        Margin="12,8,12,0" Padding="12,6">
                                    <WrapPanel>
                                        <Button Name="EvtOpenToolBtn" Content="📋  Event Viewer"
                                                Margin="0,0,10,0" Width="170" Style="{StaticResource ToolButton}"/>
                                        <Button Name="EvtReloadBtn" Content="↺  Reload"
                                                Padding="14,6" Margin="0,0,16,0"
                                                Background="#0067C0" Foreground="White" BorderThickness="0"
                                                FontSize="13" Cursor="Hand"/>
                                        <TextBlock Text="Level:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                   FontSize="13" Foreground="#333"/>
                                        <ComboBox Name="EvtFilterLevel" Width="120" Margin="0,0,16,0"
                                                  VerticalAlignment="Center" FontSize="13" SelectedIndex="0">
                                            <ComboBoxItem Content="All"/>
                                            <ComboBoxItem Content="Critical"/>
                                            <ComboBoxItem Content="Error"/>
                                            <ComboBoxItem Content="Warning"/>
                                            <ComboBoxItem Content="Information"/>
                                            <ComboBoxItem Content="Verbose"/>
                                        </ComboBox>
                                        <TextBlock Text="Event ID:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                   FontSize="13" Foreground="#333"/>
                                        <TextBox Name="EvtFilterEventId" Width="70" Margin="0,0,16,0"
                                                 VerticalContentAlignment="Center" Padding="4,2" FontSize="13"/>
                                        <TextBlock Text="From:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                   FontSize="13" Foreground="#333"/>
                                        <DatePicker Name="EvtFilterFrom" Width="130" Margin="0,0,12,0"
                                                    VerticalAlignment="Center" FontSize="13"/>
                                        <TextBlock Text="To:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                   FontSize="13" Foreground="#333"/>
                                        <DatePicker Name="EvtFilterTo" Width="130" Margin="0,0,16,0"
                                                    VerticalAlignment="Center" FontSize="13"/>
                                        <TextBlock Text="Search:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                   FontSize="13" Foreground="#333"/>
                                        <TextBox Name="EvtFilterSearch" Width="160" Margin="0,0,12,0"
                                                 VerticalContentAlignment="Center" Padding="4,2" FontSize="13"/>
                                        <Button Name="EvtApplyFilter" Content="Apply" Margin="0,0,6,0"
                                                Style="{StaticResource ApplyButton}"/>
                                        <Button Name="EvtClearFilter" Content="Clear"
                                                Style="{StaticResource ClearButton}"/>
                                    </WrapPanel>
                                </Border>

                                <!-- Event list with inline expand -->
                                <ListView Name="EvtEventList" Grid.Row="2" Margin="12,0,12,0"
                                          BorderBrush="#CCC" BorderThickness="1"
                                          FontFamily="Segoe UI" FontSize="12"
                                          VirtualizingPanel.IsVirtualizing="True"
                                          VirtualizingPanel.VirtualizationMode="Standard"
                                          ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                                          Background="White"
                                          SelectionMode="Single">
                                    <ListView.View>
                                        <GridView>
                                            <GridViewColumn Header="Time"     Width="155" DisplayMemberBinding="{Binding TimeCreated}"/>
                                            <GridViewColumn Header="Level"    Width="110">
                                                <GridViewColumn.CellTemplate>
                                                    <DataTemplate>
                                                        <Border Background="{Binding StatusBg}" CornerRadius="3"
                                                                Padding="6,2" HorizontalAlignment="Left" VerticalAlignment="Center">
                                                            <TextBlock Text="{Binding Level}" Foreground="{Binding StatusFg}"
                                                                       FontWeight="SemiBold" FontSize="12"/>
                                                        </Border>
                                                    </DataTemplate>
                                                </GridViewColumn.CellTemplate>
                                            </GridViewColumn>
                                            <GridViewColumn Header="Event ID" Width="75"  DisplayMemberBinding="{Binding Id}"/>
                                            <GridViewColumn Header="Message"  Width="760">
                                                <GridViewColumn.CellTemplate>
                                                    <DataTemplate>
                                                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                                            <TextBlock Text="{Binding ShortMessage}" VerticalAlignment="Center"/>
                                                            <Border Background="#E0E7FF" CornerRadius="8"
                                                                    Padding="6,1" Margin="8,0,0,0"
                                                                    VerticalAlignment="Center"
                                                                    Visibility="{Binding RepeatBadgeVis}">
                                                                <TextBlock Text="{Binding RepeatBadge}" FontSize="10"
                                                                           Foreground="#3B5998" FontWeight="SemiBold"/>
                                                            </Border>
                                                        </StackPanel>
                                                    </DataTemplate>
                                                </GridViewColumn.CellTemplate>
                                            </GridViewColumn>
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
                                                                    <StackPanel>
                                                                        <TextBlock Text="{Binding ToolTip}" FontFamily="Consolas"
                                                                                   FontSize="11" Foreground="#1A1A2E"
                                                                                   TextWrapping="Wrap"/>
                                                                        <Border Visibility="{Binding RepeatSectionVis}"
                                                                                Margin="0,8,0,0" BorderBrush="#D0D8E8"
                                                                                BorderThickness="0,1,0,0" Padding="0,6,0,0">
                                                                            <StackPanel>
                                                                                <TextBlock Text="Repeated Occurrences" FontFamily="Segoe UI"
                                                                                           FontSize="11" FontWeight="SemiBold"
                                                                                           Foreground="#3B5998" Margin="0,0,0,4"/>
                                                                                <TextBlock Text="{Binding RepeatTimestamps}" FontFamily="Consolas"
                                                                                           FontSize="10" Foreground="#555"
                                                                                           TextWrapping="Wrap"/>
                                                                            </StackPanel>
                                                                        </Border>
                                                                    </StackPanel>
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
                                        </Style>
                                    </ListView.ItemContainerStyle>
                                </ListView>

                                <!-- Status bar -->
                                <Border Grid.Row="3" Background="#E0E0E0" BorderBrush="#D0D0D0"
                                        BorderThickness="0,1,0,0" Margin="12,0,12,0" Padding="8,4">
                                    <TextBlock Name="EvtStatusBar" Text="Select an event log from the left panel."
                                               FontSize="11" Foreground="#555"/>
                                </Border>

                                <!-- Loading overlay -->
                                <Border Name="EvtLoadingOverlay" Grid.Row="2" Grid.RowSpan="2"
                                        Background="#80FFFFFF" Visibility="Collapsed" Panel.ZIndex="99">
                                    <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
                                        <Canvas Name="EvtSpinnerCanvas" Width="50" Height="50"
                                                HorizontalAlignment="Center" Margin="0,0,0,12"/>
                                        <TextBlock Text="Loading events..." FontSize="14" Foreground="#333"
                                                   HorizontalAlignment="Center"/>
                                    </StackPanel>
                                </Border>
                            </Grid>
                        </Grid>
                    </TabItem>

                    <!-- ══════════════ TAB 3: Windows Updates ══════════════ -->
                    <TabItem Header="🔄  Windows Updates" Name="TabWU">
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="300"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>

                            <!-- ── WU Left navigation panel ────────────────────── -->
                            <Grid Grid.Column="0" Background="#0E3D7A">
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="*"/>
                                </Grid.RowDefinitions>
                                <Border Grid.Row="0" Background="#0A2E5E" Padding="12,10">
                                    <TextBlock Text="SECTIONS" Foreground="#7AADDF"
                                               FontSize="10" FontWeight="Bold"/>
                                </Border>
                                <ListBox Name="WuNav" Grid.Row="1" Background="Transparent" BorderThickness="0"
                                         Foreground="White" FontSize="13"
                                         ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                                    <ListBoxItem Content="Windows Update"  Tag="__group__"  IsEnabled="False" Style="{StaticResource NavGroup}"/>
                                    <ListBoxItem Content="Client Logs"       Tag="wuLogs"       Style="{StaticResource NavItem}"/>
                                    <ListBoxItem Content="Feature Update Readiness" Tag="wuReadiness"  Style="{StaticResource NavItem}"/>
                                    <ListBoxItem Content="Policies"                 Tag="wuPolicies"   Style="{StaticResource NavItem}"/>
                                    <ListBoxItem Content="Delivery Optimization" Tag="__group__" IsEnabled="False" Style="{StaticResource NavGroup}"/>
                                    <ListBoxItem Content="Client Logs"        Tag="doErrors"    Style="{StaticResource NavItem}"/>
                                    <ListBoxItem Content="Statistics"    Tag="doStats"     Style="{StaticResource NavItem}"/>
                                    <ListBoxItem Content="Policies"      Tag="doPolicies"  Style="{StaticResource NavItem}"/>
                                </ListBox>
                            </Grid>

                            <!-- ── WU Right content area ───────────────────────── -->
                            <Grid Grid.Column="1">
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="*"/>
                                </Grid.RowDefinitions>

                                <!-- WU Summary strip (always visible) -->
                                <Border Grid.Row="0" Background="White" BorderBrush="#D0D0D0"
                                        BorderThickness="1" CornerRadius="4" Margin="12,10,12,0" Padding="12,10">
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="*"/>
                                        </Grid.ColumnDefinitions>
                                        <StackPanel Grid.Column="0" Margin="0,0,10,0">
                                            <TextBlock Text="💚  Health"       FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="WuSumService"    FontSize="13" FontWeight="SemiBold" Foreground="#222" Text="—" Cursor="Hand"
                                                       TextDecorations="Underline"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="1" Margin="0,0,10,0">
                                            <TextBlock Text="🔍  Last Scan"    FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="WuSumScan"       FontSize="13" FontWeight="SemiBold" Foreground="#222" Text="—"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="2" Margin="0,0,10,0">
                                            <TextBlock Text="⬇  Last Download" FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="WuSumDownload"   FontSize="13" FontWeight="SemiBold" Foreground="#222" Text="—"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="3" Margin="0,0,10,0">
                                            <TextBlock Text="📦  Last Install"  FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="WuSumInstall"    FontSize="13" FontWeight="SemiBold" Foreground="#222" Text="—"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="4" Margin="0,0,10,0">
                                            <TextBlock Text="⏳  Pending Updates" FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="WuSumPending"    FontSize="13" FontWeight="SemiBold" Foreground="#222" Text="—" Cursor="Hand"
                                                       TextDecorations="Underline"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="5">
                                            <TextBlock Text="📊  Total Events" FontSize="11" Foreground="#666"/>
                                            <TextBlock Name="WuSumTotal"      FontSize="13" FontWeight="SemiBold" Foreground="#222" Text="—"/>
                                        </StackPanel>
                                    </Grid>
                                </Border>

                                <!-- Page container (all pages stacked, visibility-swapped) -->
                                <Grid Grid.Row="1" Margin="0,8,0,0">

                                <!-- PAGE 0: Update Logs -->
                                <Grid Name="WuPageLogs" Visibility="Visible">
                                    <Grid.RowDefinitions>
                                        <RowDefinition Height="Auto"/>
                                        <RowDefinition Height="*"/>
                                        <RowDefinition Height="Auto"/>
                                    </Grid.RowDefinitions>
                                    <!-- Filter bar -->
                                    <Border Grid.Row="0" Background="White" BorderBrush="#E0E0E0" BorderThickness="0,0,0,1"
                                            Margin="12,0,12,0" Padding="12,6">
                                        <WrapPanel>
                                            <Button Name="WuReloadBtn" Content="↺  Reload"
                                                    Padding="14,6" Margin="0,0,16,0"
                                                    Background="#0067C0" Foreground="White" BorderThickness="0"
                                                    FontSize="13" Cursor="Hand"/>
                                            <TextBlock Text="Type:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                       FontSize="13" Foreground="#333"/>
                                            <ComboBox Name="WuFilterType" Width="140" Margin="0,0,16,0"
                                                      VerticalAlignment="Center" FontSize="13" SelectedIndex="0">
                                                <ComboBoxItem Content="All"/>
                                                <ComboBoxItem Content="Installed"/>
                                                <ComboBoxItem Content="Install Failed"/>
                                                <ComboBoxItem Content="Reboot Required"/>
                                                <ComboBoxItem Content="Downloaded"/>
                                                <ComboBoxItem Content="Scan Completed"/>
                                            </ComboBox>
                                            <TextBlock Text="Source:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                       FontSize="13" Foreground="#333"/>
                                            <ComboBox Name="WuFilterSource" Width="110" Margin="0,0,16,0"
                                                      VerticalAlignment="Center" FontSize="13" SelectedIndex="0">
                                                <ComboBoxItem Content="All"/>
                                                <ComboBoxItem Content="Setup"/>
                                                <ComboBoxItem Content="WU Client"/>
                                            </ComboBox>
                                            <TextBlock Text="From:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                       FontSize="13" Foreground="#333"/>
                                            <DatePicker Name="WuFilterFrom" Width="130" Margin="0,0,12,0"
                                                        VerticalAlignment="Center" FontSize="13"/>
                                            <TextBlock Text="To:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                       FontSize="13" Foreground="#333"/>
                                            <DatePicker Name="WuFilterTo" Width="130" Margin="0,0,16,0"
                                                        VerticalAlignment="Center" FontSize="13"/>
                                            <TextBlock Text="Search:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                       FontSize="13" Foreground="#333"/>
                                            <TextBox Name="WuFilterSearch" Width="180" Margin="0,0,12,0"
                                                     VerticalContentAlignment="Center" Padding="4,2" FontSize="13"/>
                                            <Button Name="WuApplyFilter" Content="Apply" Margin="0,0,6,0"
                                                    Style="{StaticResource ApplyButton}"/>
                                            <Button Name="WuClearFilter" Content="Clear"
                                                    Style="{StaticResource ClearButton}"/>
                                        </WrapPanel>
                                    </Border>
                                    <!-- History list -->
                                    <ListView Name="WuHistoryList" Grid.Row="1" Margin="12,0,12,0"
                                              BorderBrush="#CCC" BorderThickness="1"
                                              FontFamily="Segoe UI" FontSize="12"
                                              VirtualizingPanel.IsVirtualizing="True"
                                              VirtualizingPanel.VirtualizationMode="Standard"
                                              ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                                              Background="White" SelectionMode="Single">
                                        <ListView.View>
                                            <GridView>
                                                <GridViewColumn Header="Time"   Width="155" DisplayMemberBinding="{Binding Time}"/>
                                                <GridViewColumn Header="Type"   Width="130">
                                                    <GridViewColumn.CellTemplate>
                                                        <DataTemplate>
                                                            <Border Background="{Binding StatusBg}" CornerRadius="3"
                                                                    Padding="6,2" HorizontalAlignment="Left" VerticalAlignment="Center">
                                                                <TextBlock Text="{Binding Type}" Foreground="{Binding StatusFg}"
                                                                           FontWeight="SemiBold" FontSize="12"/>
                                                            </Border>
                                                        </DataTemplate>
                                                    </GridViewColumn.CellTemplate>
                                                </GridViewColumn>
                                                <GridViewColumn Header="KB"     Width="80"  DisplayMemberBinding="{Binding KB}"/>
                                                <GridViewColumn Header="Update" Width="640">
                                                    <GridViewColumn.CellTemplate>
                                                        <DataTemplate>
                                                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                                                <TextBlock Text="{Binding Title}" VerticalAlignment="Center"/>
                                                                <Border Background="#E0E7FF" CornerRadius="8"
                                                                        Padding="6,1" Margin="8,0,0,0"
                                                                        VerticalAlignment="Center"
                                                                        Visibility="{Binding RepeatBadgeVis}">
                                                                    <TextBlock Text="{Binding RepeatBadge}" FontSize="10"
                                                                               Foreground="#3B5998" FontWeight="SemiBold"/>
                                                                </Border>
                                                            </StackPanel>
                                                        </DataTemplate>
                                                    </GridViewColumn.CellTemplate>
                                                </GridViewColumn>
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
                                                                        <StackPanel>
                                                                            <TextBlock Text="{Binding ToolTip}" FontFamily="Consolas"
                                                                                       FontSize="11" Foreground="#1A1A2E"
                                                                                       TextWrapping="Wrap"/>
                                                                            <Border Visibility="{Binding RepeatSectionVis}"
                                                                                    Margin="0,8,0,0" BorderBrush="#D0D8E8"
                                                                                    BorderThickness="0,1,0,0" Padding="0,6,0,0">
                                                                                <StackPanel>
                                                                                    <TextBlock Text="Repeated Occurrences" FontFamily="Segoe UI"
                                                                                               FontSize="11" FontWeight="SemiBold"
                                                                                               Foreground="#3B5998" Margin="0,0,0,4"/>
                                                                                    <TextBlock Text="{Binding RepeatTimestamps}" FontFamily="Consolas"
                                                                                               FontSize="10" Foreground="#555"
                                                                                               TextWrapping="Wrap"/>
                                                                                </StackPanel>
                                                                            </Border>
                                                                        </StackPanel>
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
                                            </Style>
                                        </ListView.ItemContainerStyle>
                                    </ListView>
                                    <!-- Status bar -->
                                    <Border Grid.Row="2" Background="#E0E0E0" BorderBrush="#D0D0D0"
                                            BorderThickness="0,1,0,0" Margin="12,0,12,0" Padding="8,4">
                                        <TextBlock Name="WuStatusBar" Text="Loading Windows Update data…"
                                                   FontSize="11" Foreground="#555"/>
                                    </Border>
                                </Grid>

                                <!-- PAGE 1: Feature Update Readiness -->
                                <Grid Name="WuPageReadiness" Visibility="Collapsed">
                                    <Grid.RowDefinitions>
                                        <RowDefinition Height="Auto"/>
                                        <RowDefinition Height="*"/>
                                        <RowDefinition Height="Auto"/>
                                    </Grid.RowDefinitions>
                                    <!-- Toolbar -->
                                    <Border Grid.Row="0" Background="White" BorderBrush="#E0E0E0" BorderThickness="0,0,0,1"
                                            Margin="12,0,12,0" Padding="12,6">
                                        <WrapPanel>
                                            <Button Name="WuRunAppraiserBtn" Content="▶  Run Appraiser"
                                                    Padding="14,6" Margin="0,0,10,0"
                                                    Background="#0067C0" Foreground="White" BorderThickness="0"
                                                    FontSize="13" Cursor="Hand" ToolTip="Start the Microsoft Compatibility Appraiser scheduled task to re-evaluate feature update readiness"/>
                                            <Button Name="WuRefreshReadinessBtn" Content="↺  Refresh"
                                                    Padding="14,6" Margin="0,0,10,0"
                                                    Background="#0067C0" Foreground="White" BorderThickness="0"
                                                    FontSize="13" Cursor="Hand" ToolTip="Re-read current readiness data from the registry"/>
                                            <Button Name="WuOpenEventViewerBtn" Content="&#x2630;  Open in Regedit"
                                                    Padding="14,6" Margin="0,0,10,0"
                                                    Background="#0067C0" Foreground="White" BorderThickness="0"
                                                    FontSize="13" Cursor="Hand" ToolTip="Open the Appraiser readiness registry key in Regedit"/>
                                            <Button Name="WuSafeguardHoldsBtn" Content="↗  Safeguard Holds"
                                                    Padding="14,6" Margin="0,0,10,0"
                                                    Background="#0067C0" Foreground="White" BorderThickness="0"
                                                    FontSize="13" Cursor="Hand" ToolTip="Open Microsoft's official Windows release health page listing known safeguard holds"/>
                                            <TextBlock Name="WuReadinessStatus" VerticalAlignment="Center"
                                                       FontSize="11" Foreground="#555" Margin="6,0,0,0"/>
                                        </WrapPanel>
                                    </Border>
                                    <ListView Name="WuReadinessList" Grid.Row="1" Margin="12,0,12,0"
                                              BorderBrush="#CCC" BorderThickness="1"
                                              FontFamily="Segoe UI" FontSize="12"
                                              ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                                              Background="White">
                                        <ListView.View>
                                            <GridView>
                                                <GridViewColumn Header="Channel"        Width="110" DisplayMemberBinding="{Binding Channel}"/>
                                                <GridViewColumn Header="Target"         Width="80"  DisplayMemberBinding="{Binding TargetVersion}"/>
                                                <GridViewColumn Header="Build"          Width="80"  DisplayMemberBinding="{Binding TargetBuild}"/>
                                                <GridViewColumn Header="Status"         Width="120" DisplayMemberBinding="{Binding Status}"/>
                                                <GridViewColumn Header="Safeguard ID"   Width="90"  DisplayMemberBinding="{Binding SafeguardId}"/>
                                                <GridViewColumn Header="Block Reason"   Width="180" DisplayMemberBinding="{Binding BlockReason}"/>
                                                <GridViewColumn Header="Failed Prereqs" Width="180" DisplayMemberBinding="{Binding FailedPrereqs}"/>
                                                <GridViewColumn Header="Assessed"       Width="130" DisplayMemberBinding="{Binding Assessed}"/>
                                                <GridViewColumn Header="Data Expiry"    Width="100" DisplayMemberBinding="{Binding DataExpiry}"/>
                                            </GridView>
                                        </ListView.View>
                                        <ListView.ItemContainerStyle>
                                            <Style TargetType="ListViewItem">
                                                <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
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
                                        </ListView.ItemContainerStyle>
                                    </ListView>
                                    <Border Grid.Row="2" Background="#FFF8E5" BorderBrush="#F0C060"
                                            BorderThickness="1" CornerRadius="3" Margin="12,6,12,6" Padding="8,5">
                                        <TextBlock TextWrapping="Wrap" FontSize="11" Foreground="#7A4F00">
                                            Safeguard Holds are set by Microsoft when a known driver/app incompatibility is detected.
                                            The device will not receive the feature update until the hold is lifted — this is by design.
                                        </TextBlock>
                                    </Border>
                                </Grid>

                                <!-- PAGE 2: WU Policy Configurations -->
                                <Grid Name="WuPagePolicies" Visibility="Collapsed">
                                    <Grid.RowDefinitions>
                                        <RowDefinition Height="*"/>
                                        <RowDefinition Height="Auto"/>
                                    </Grid.RowDefinitions>
                                    <ListView Name="WuPolicyList" Grid.Row="0" Margin="12,0,12,0"
                                              BorderBrush="#CCC" BorderThickness="1"
                                              FontFamily="Segoe UI" FontSize="12"
                                              ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                                              Background="White">
                                        <ListView.View>
                                            <GridView>
                                                <GridViewColumn Header="Policy" Width="280" DisplayMemberBinding="{Binding Policy}"/>
                                                <GridViewColumn Header="Value"  Width="320" DisplayMemberBinding="{Binding Value}"/>
                                                <GridViewColumn Header="Source" Width="140" DisplayMemberBinding="{Binding Source}"/>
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

                                <!-- PAGE 3: DO Error Log (Client Logs) -->
                                <Grid Name="WuPageDOErrors" Visibility="Collapsed">
                                    <Grid.RowDefinitions>
                                        <RowDefinition Height="Auto"/>
                                        <RowDefinition Height="*"/>
                                        <RowDefinition Height="Auto"/>
                                    </Grid.RowDefinitions>
                                    <!-- Filter bar -->
                                    <Border Grid.Row="0" Background="White" BorderBrush="#E0E0E0" BorderThickness="0,0,0,1"
                                            Margin="12,4,12,0" Padding="10,5">
                                        <WrapPanel>
                                            <TextBlock Text="Level:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                       FontSize="12" Foreground="#333"/>
                                            <ComboBox Name="WuDOFilterLevel" Width="110" Margin="0,0,14,0"
                                                      VerticalAlignment="Center" FontSize="12" SelectedIndex="0">
                                                <ComboBoxItem Content="All"/>
                                                <ComboBoxItem Content="Error"/>
                                                <ComboBoxItem Content="Warning"/>
                                                <ComboBoxItem Content="Info"/>
                                            </ComboBox>
                                            <TextBlock Text="Search:" VerticalAlignment="Center" Margin="0,0,6,0"
                                                       FontSize="12" Foreground="#333"/>
                                            <TextBox Name="WuDOFilterSearch" Width="180" Margin="0,0,14,0"
                                                     VerticalContentAlignment="Center" Padding="4,2" FontSize="12"/>
                                            <Button Name="WuDOApplyFilter" Content="Apply" Margin="0,0,6,0"
                                                    Style="{StaticResource ApplyButton}"/>
                                            <Button Name="WuDOClearFilter" Content="Clear"
                                                    Style="{StaticResource ClearButton}"/>
                                        </WrapPanel>
                                    </Border>
                                    <ListView Name="WuDOErrorList" Grid.Row="1" Margin="12,0,12,0"
                                              BorderBrush="#CCC" BorderThickness="1"
                                              FontFamily="Segoe UI" FontSize="12"
                                              VirtualizingPanel.IsVirtualizing="True"
                                              VirtualizingPanel.VirtualizationMode="Standard"
                                              ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                                              Background="White"
                                              SelectionMode="Single">
                                        <ListView.View>
                                            <GridView>
                                                <GridViewColumn Header="Time"     Width="145" DisplayMemberBinding="{Binding Time}"/>
                                                <GridViewColumn Header="Level"    Width="80">
                                                    <GridViewColumn.CellTemplate>
                                                        <DataTemplate>
                                                            <Border Background="{Binding StatusBg}" CornerRadius="3"
                                                                    Padding="6,2" HorizontalAlignment="Left" VerticalAlignment="Center">
                                                                <TextBlock Text="{Binding Level}" Foreground="{Binding StatusFg}"
                                                                           FontWeight="SemiBold" FontSize="11"/>
                                                            </Border>
                                                        </DataTemplate>
                                                    </GridViewColumn.CellTemplate>
                                                </GridViewColumn>
                                                <GridViewColumn Header="Message"    Width="700">
                                                    <GridViewColumn.CellTemplate>
                                                        <DataTemplate>
                                                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                                                <TextBlock Text="{Binding ShortMessage}" VerticalAlignment="Center"/>
                                                                <Border Background="#E0E7FF" CornerRadius="8"
                                                                        Padding="6,1" Margin="8,0,0,0"
                                                                        VerticalAlignment="Center"
                                                                        Visibility="{Binding RepeatBadgeVis}">
                                                                    <TextBlock Text="{Binding RepeatBadge}" FontSize="10"
                                                                               Foreground="#3B5998" FontWeight="SemiBold"/>
                                                                </Border>
                                                            </StackPanel>
                                                        </DataTemplate>
                                                    </GridViewColumn.CellTemplate>
                                                </GridViewColumn>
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
                                                                        <StackPanel>
                                                                            <TextBlock Text="{Binding ToolTip}" FontFamily="Consolas"
                                                                                       FontSize="11" Foreground="#1A1A2E"
                                                                                       TextWrapping="Wrap"/>
                                                                            <Border Visibility="{Binding RepeatSectionVis}"
                                                                                    Margin="0,8,0,0" BorderBrush="#D0D8E8"
                                                                                    BorderThickness="0,1,0,0" Padding="0,6,0,0">
                                                                                <StackPanel>
                                                                                    <TextBlock Text="Repeated Occurrences" FontFamily="Segoe UI"
                                                                                               FontSize="11" FontWeight="SemiBold"
                                                                                               Foreground="#3B5998" Margin="0,0,0,4"/>
                                                                                    <TextBlock Text="{Binding RepeatTimestamps}" FontFamily="Consolas"
                                                                                               FontSize="10" Foreground="#555"
                                                                                               TextWrapping="Wrap"/>
                                                                                </StackPanel>
                                                                            </Border>
                                                                        </StackPanel>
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
                                            </Style>
                                        </ListView.ItemContainerStyle>
                                    </ListView>
                                    <Border Grid.Row="2" Background="#E0E0E0" BorderBrush="#D0D0D0"
                                            BorderThickness="0,1,0,0" Margin="12,0,12,0" Padding="8,4">
                                        <TextBlock Name="WuDOErrorStatus" Text="Loading DO logs (all levels)… Requires admin."
                                                   FontSize="11" Foreground="#555"/>
                                    </Border>
                                </Grid>

                                <!-- PAGE 4: DO Statistics -->
                                <Grid Name="WuPageDOStats" Visibility="Collapsed">
                                    <ScrollViewer VerticalScrollBarVisibility="Auto">
                                        <StackPanel Margin="14,12,14,12">
                                            <TextBlock Text="Current Status" FontSize="13" FontWeight="SemiBold" Margin="0,0,0,6"/>
                                            <StackPanel Name="WuDOStatsPanel" Margin="0,0,0,14"/>
                                            <TextBlock Text="This Month" FontSize="13" FontWeight="SemiBold" Margin="0,0,0,6"/>
                                            <StackPanel Name="WuDOMonthPanel" Margin="0,0,0,14"/>
                                            <TextBlock Text="Peering Efficiency (Log Analysis)" FontSize="13" FontWeight="SemiBold" Margin="0,0,0,6"/>
                                            <StackPanel Name="WuDOAnalysisPanel" Margin="0,0,0,8"/>
                                            <Border Height="1" Background="#E0E0E0" Margin="0,8,0,10"/>
                                            <Button Name="WuDOOpenSettingsBtn" Cursor="Hand"
                                                    HorizontalAlignment="Left" Padding="12,6"
                                                    Background="#F5F5F5" BorderBrush="#CCCCCC" BorderThickness="1">
                                                <StackPanel Orientation="Horizontal">
                                                    <TextBlock Text="&#x2197;" FontSize="13" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                                    <TextBlock Text="Open Delivery Optimization Settings" FontSize="12" VerticalAlignment="Center"/>
                                                </StackPanel>
                                            </Button>
                                        </StackPanel>
                                    </ScrollViewer>
                                </Grid>

                                <!-- PAGE 5: DO Policies (Configuration + Policies merged) -->
                                <Grid Name="WuPageDOPolicies" Visibility="Collapsed">
                                    <Grid.RowDefinitions>
                                        <RowDefinition Height="Auto"/>
                                        <RowDefinition Height="*"/>
                                    </Grid.RowDefinitions>
                                    <StackPanel Grid.Row="0" Margin="12,10,12,4">
                                        <TextBlock Text="Configuration &amp; Policies" FontSize="13" FontWeight="SemiBold" Foreground="#333"/>
                                        <TextBlock TextWrapping="Wrap" FontSize="11" Foreground="#555" Margin="0,2,0,4">
                                            Active runtime values from Get-DOConfig and policies configured via MDM/Intune or Group Policy.
                                        </TextBlock>
                                    </StackPanel>
                                    <ListView Grid.Row="1" Name="WuDOPoliciesList" Margin="12,0,12,0"
                                              BorderBrush="#CCC" BorderThickness="1"
                                              FontFamily="Segoe UI" FontSize="12"
                                              ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                                              VirtualizingPanel.IsVirtualizing="True"
                                              VirtualizingPanel.VirtualizationMode="Recycling">
                                        <ListView.View>
                                            <GridView>
                                                <GridViewColumn Header="Policy" Width="250" DisplayMemberBinding="{Binding Policy}"/>
                                                <GridViewColumn Header="Value"  Width="260" DisplayMemberBinding="{Binding Value}"/>
                                                <GridViewColumn Header="Source" Width="140" DisplayMemberBinding="{Binding Source}"/>
                                            </GridView>
                                        </ListView.View>
                                    </ListView>
                                </Grid>

                                </Grid><!-- end page container -->

                                <!-- WU Loading overlay -->
                                <Border Name="WuLoadingOverlay" Grid.Row="0" Grid.RowSpan="2"
                                        Background="#80FFFFFF" Visibility="Collapsed" Panel.ZIndex="99">
                                    <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
                                        <Canvas Name="WuSpinnerCanvas" Width="50" Height="50"
                                                HorizontalAlignment="Center" Margin="0,0,0,12"/>
                                        <TextBlock Name="WuLoadingLabel" Text="Loading Windows Update data..." FontSize="14" Foreground="#333"
                                                   HorizontalAlignment="Center"/>
                                    </StackPanel>
                                </Border>
                            </Grid>
                        </Grid>
                    </TabItem>

                    <!-- ══════════════ TAB 4: IME Timeline ══════════════ -->
                    <TabItem Header="📊  IME Timeline" Name="TabIME">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>

                            <!-- IME Summary strip -->
                            <Border Grid.Row="0" Background="#0A2E5E" Padding="16,8">
                                <StackPanel Orientation="Horizontal">
                                    <StackPanel Orientation="Horizontal" Margin="0,0,32,0">
                                        <TextBlock Text="📋 " Foreground="#AAC8E8" FontSize="16"
                                                   FontFamily="Segoe UI Emoji" VerticalAlignment="Center"/>
                                        <TextBlock Name="ImeTotalEvents" Text="—"
                                                   Foreground="White" FontSize="20" FontWeight="Bold"
                                                   FontFamily="Segoe UI" VerticalAlignment="Center"/>
                                        <TextBlock Text=" Events" Foreground="#AAC8E8" FontSize="13"
                                                   FontFamily="Segoe UI" VerticalAlignment="Bottom" Margin="0,0,0,2"/>
                                    </StackPanel>
                                    <StackPanel Orientation="Horizontal" Margin="0,0,32,0">
                                        <TextBlock Text="✅ " Foreground="#4CAF82" FontSize="16"
                                                   FontFamily="Segoe UI Emoji" VerticalAlignment="Center"/>
                                        <TextBlock Name="ImeSuccessCount" Text="—"
                                                   Foreground="#4CAF82" FontSize="20" FontWeight="Bold"
                                                   FontFamily="Segoe UI" VerticalAlignment="Center"/>
                                        <TextBlock Text=" Success" Foreground="#AAC8E8" FontSize="13"
                                                   FontFamily="Segoe UI" VerticalAlignment="Bottom" Margin="0,0,0,2"/>
                                    </StackPanel>
                                    <StackPanel Orientation="Horizontal" Margin="0,0,32,0">
                                        <TextBlock Text="❌ " Foreground="#FF6B6B" FontSize="16"
                                                   FontFamily="Segoe UI Emoji" VerticalAlignment="Center"/>
                                        <TextBlock Name="ImeFailedCount" Text="—"
                                                   Foreground="#FF6B6B" FontSize="20" FontWeight="Bold"
                                                   FontFamily="Segoe UI" VerticalAlignment="Center"/>
                                        <TextBlock Text=" Failed" Foreground="#AAC8E8" FontSize="13"
                                                   FontFamily="Segoe UI" VerticalAlignment="Bottom" Margin="0,0,0,2"/>
                                    </StackPanel>
                                    <StackPanel Orientation="Horizontal">
                                        <TextBlock Text="📅 " Foreground="#AAC8E8" FontSize="14"
                                                   FontFamily="Segoe UI Emoji" VerticalAlignment="Center"/>
                                        <TextBlock Name="ImeLogRange" Text="—"
                                                   Foreground="White" FontSize="13"
                                                   FontFamily="Segoe UI" VerticalAlignment="Center"/>
                                    </StackPanel>
                                </StackPanel>
                            </Border>

                            <!-- IME Toolbar -->
                            <Border Grid.Row="1" Background="White" BorderBrush="#E0E0E0" BorderThickness="0,0,0,1"
                                    Padding="12,6">
                                <WrapPanel>
                                    <Button Name="ImeReloadBtn" Content="↺  Reload"
                                            Padding="14,6" Margin="0,0,16,0"
                                            Background="#0067C0" Foreground="White" BorderThickness="0"
                                            FontSize="13" Cursor="Hand"/>
                                    <TextBlock Text="Type:" VerticalAlignment="Center" Margin="0,0,6,0"
                                               FontSize="13" Foreground="#333"/>
                                    <ComboBox Name="ImeTypeFilter" Width="170" Margin="0,0,16,0"
                                              VerticalAlignment="Center" FontSize="13" SelectedIndex="0">
                                        <ComboBoxItem Content="All Types"/>
                                        <ComboBoxItem Content="Win32App"/>
                                        <ComboBoxItem Content="WinGetApp"/>
                                        <ComboBoxItem Content="PowerShell Script"/>
                                        <ComboBoxItem Content="Remediation"/>
                                        <ComboBoxItem Content="Agent"/>
                                    </ComboBox>
                                    <TextBlock Text="Status:" VerticalAlignment="Center" Margin="0,0,6,0"
                                               FontSize="13" Foreground="#333"/>
                                    <ComboBox Name="ImeStatusFilter" Width="150"
                                              VerticalAlignment="Center" FontSize="13" SelectedIndex="0">
                                        <ComboBoxItem Content="All Statuses"/>
                                        <ComboBoxItem Content="Success"/>
                                        <ComboBoxItem Content="Failed"/>
                                        <ComboBoxItem Content="Not Detected"/>
                                        <ComboBoxItem Content="Detected"/>
                                        <ComboBoxItem Content="Start"/>
                                        <ComboBoxItem Content="Info"/>
                                    </ComboBox>
                                    <TextBlock Text="From:" VerticalAlignment="Center" Margin="0,0,6,0"
                                               FontSize="13" Foreground="#333"/>
                                    <DatePicker Name="ImeFromDate" Width="130" Margin="0,0,12,0"
                                                VerticalAlignment="Center" FontSize="13"/>
                                    <TextBlock Text="To:" VerticalAlignment="Center" Margin="0,0,6,0"
                                               FontSize="13" Foreground="#333"/>
                                    <DatePicker Name="ImeToDate" Width="130" Margin="0,0,16,0"
                                                VerticalAlignment="Center" FontSize="13"/>
                                    <TextBlock Text="Search:" VerticalAlignment="Center" Margin="0,0,6,0"
                                               FontSize="13" Foreground="#333"/>
                                    <TextBox Name="ImeSearchBox" Width="180" Margin="0,0,12,0"
                                             VerticalContentAlignment="Center" Padding="4,2" FontSize="13"/>
                                    <Button Name="ImeApplyFilter" Content="Apply" Margin="0,0,6,0"
                                            Style="{StaticResource ApplyButton}"/>
                                    <Button Name="ImeClearFilter" Content="Clear"
                                            Style="{StaticResource ClearButton}"/>
                                </WrapPanel>
                            </Border>

                            <!-- IME Timeline ListView — GridView headers/resize + inline expand via ControlTemplate -->
                            <ListView Name="ImeTimeline" Grid.Row="2"
                                      VirtualizingPanel.IsVirtualizing="True"
                                      VirtualizingPanel.VirtualizationMode="Standard"
                                      ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                                      BorderBrush="#CCC" BorderThickness="1"
                                      Margin="12,0,12,0"
                                      Background="White"
                                      SelectionMode="Single">
                                <ListView.View>
                                    <GridView>
                                        <GridViewColumn Header="Time"   Width="155" DisplayMemberBinding="{Binding Date}"/>
                                        <GridViewColumn Header="Status" Width="110">
                                            <GridViewColumn.CellTemplate>
                                                <DataTemplate>
                                                    <Border Background="{Binding StatusBg}" CornerRadius="3"
                                                            Padding="6,2" HorizontalAlignment="Left" VerticalAlignment="Center">
                                                        <TextBlock Text="{Binding Status}" Foreground="{Binding StatusFg}"
                                                                   FontWeight="SemiBold" FontSize="12"/>
                                                    </Border>
                                                </DataTemplate>
                                            </GridViewColumn.CellTemplate>
                                        </GridViewColumn>
                                        <GridViewColumn Header="Type"   Width="155" DisplayMemberBinding="{Binding Type}"/>
                                        <GridViewColumn Header="Intent" Width="130" DisplayMemberBinding="{Binding Intent}"/>
                                        <GridViewColumn Header="Detail" Width="560" DisplayMemberBinding="{Binding Detail}"/>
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
                                                            <!-- Standard GridView cells row -->
                                                            <GridViewRowPresenter
                                                                Columns="{Binding Path=View.Columns, RelativeSource={RelativeSource AncestorType=ListView}}"
                                                                Content="{TemplateBinding Content}"
                                                                Margin="0,3,0,3"/>
                                                            <!-- Inline expandable details — toggled by IsSelected trigger -->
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
                                    </Style>
                                </ListView.ItemContainerStyle>
                            </ListView>

                            <!-- IME Loading overlay -->
                            <Border Name="ImeLoadingOverlay" Grid.Row="0" Grid.RowSpan="3"
                                    Background="#80FFFFFF" Visibility="Collapsed" Panel.ZIndex="99">
                                <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
                                    <Canvas Name="ImeSpinnerCanvas" Width="50" Height="50"
                                            HorizontalAlignment="Center" Margin="0,0,0,12"/>
                                    <TextBlock Text="Parsing IME logs..." FontSize="14" Foreground="#333"
                                               HorizontalAlignment="Center"/>
                                </StackPanel>
                            </Border>
                        </Grid>
                    </TabItem>

                    <!-- ══════════════ TAB 5: EPM Timeline ══════════════ -->
                    <TabItem Header="🛡  EPM Timeline" Name="TabEPM">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>

                            <!-- EPM Summary strip -->
                            <Border Grid.Row="0" Background="#0A2E5E" Padding="16,8">
                                <StackPanel Orientation="Horizontal">
                                    <StackPanel Orientation="Horizontal" Margin="0,0,32,0">
                                        <TextBlock Text="📋 " Foreground="#AAC8E8" FontSize="16"
                                                   FontFamily="Segoe UI Emoji" VerticalAlignment="Center"/>
                                        <TextBlock Name="EpmTotalEvents" Text="—"
                                                   Foreground="White" FontSize="20" FontWeight="Bold"
                                                   FontFamily="Segoe UI" VerticalAlignment="Center"/>
                                        <TextBlock Text=" Events" Foreground="#AAC8E8" FontSize="13"
                                                   FontFamily="Segoe UI" VerticalAlignment="Bottom" Margin="0,0,0,2"/>
                                    </StackPanel>
                                    <StackPanel Orientation="Horizontal" Margin="0,0,32,0">
                                        <TextBlock Text="✅ " Foreground="#4CAF82" FontSize="16"
                                                   FontFamily="Segoe UI Emoji" VerticalAlignment="Center"/>
                                        <TextBlock Name="EpmApprovedCount" Text="—"
                                                   Foreground="#4CAF82" FontSize="20" FontWeight="Bold"
                                                   FontFamily="Segoe UI" VerticalAlignment="Center"/>
                                        <TextBlock Text=" Approved" Foreground="#AAC8E8" FontSize="13"
                                                   FontFamily="Segoe UI" VerticalAlignment="Bottom" Margin="0,0,0,2"/>
                                    </StackPanel>
                                    <StackPanel Orientation="Horizontal" Margin="0,0,32,0">
                                        <TextBlock Text="❌ " Foreground="#FF6B6B" FontSize="16"
                                                   FontFamily="Segoe UI Emoji" VerticalAlignment="Center"/>
                                        <TextBlock Name="EpmDeniedCount" Text="—"
                                                   Foreground="#FF6B6B" FontSize="20" FontWeight="Bold"
                                                   FontFamily="Segoe UI" VerticalAlignment="Center"/>
                                        <TextBlock Text=" Denied" Foreground="#AAC8E8" FontSize="13"
                                                   FontFamily="Segoe UI" VerticalAlignment="Bottom" Margin="0,0,0,2"/>
                                    </StackPanel>
                                    <StackPanel Orientation="Horizontal">
                                        <TextBlock Text="📅 " Foreground="#AAC8E8" FontSize="14"
                                                   FontFamily="Segoe UI Emoji" VerticalAlignment="Center"/>
                                        <TextBlock Name="EpmLogRange" Text="—"
                                                   Foreground="White" FontSize="13"
                                                   FontFamily="Segoe UI" VerticalAlignment="Center"/>
                                    </StackPanel>
                                </StackPanel>
                            </Border>

                            <!-- EPM Toolbar -->
                            <Border Grid.Row="1" Background="White" BorderBrush="#E0E0E0" BorderThickness="0,0,0,1"
                                    Padding="12,6">
                                <WrapPanel>
                                    <Button Name="EpmReloadBtn" Content="↺  Reload"
                                            Padding="14,6" Margin="0,0,16,0"
                                            Background="#0067C0" Foreground="White" BorderThickness="0"
                                            FontSize="13" Cursor="Hand"/>
                                    <TextBlock Text="Type:" VerticalAlignment="Center" Margin="0,0,6,0"
                                               FontSize="13" Foreground="#333"/>
                                    <ComboBox Name="EpmTypeFilter" Width="150" Margin="0,0,16,0"
                                              VerticalAlignment="Center" FontSize="13" SelectedIndex="0">
                                        <ComboBoxItem Content="All Types"/>
                                        <ComboBoxItem Content="Elevation"/>
                                        <ComboBoxItem Content="Consent UI"/>
                                        <ComboBoxItem Content="Policy Sync"/>
                                        <ComboBoxItem Content="Service"/>
                                    </ComboBox>
                                    <TextBlock Text="Status:" VerticalAlignment="Center" Margin="0,0,6,0"
                                               FontSize="13" Foreground="#333"/>
                                    <ComboBox Name="EpmStatusFilter" Width="170"
                                              VerticalAlignment="Center" FontSize="13" SelectedIndex="0">
                                        <ComboBoxItem Content="All Statuses"/>
                                        <ComboBoxItem Content="Approved"/>
                                        <ComboBoxItem Content="Auto-Approved"/>
                                        <ComboBoxItem Content="Denied"/>
                                        <ComboBoxItem Content="Support Approval"/>
                                        <ComboBoxItem Content="Failed"/>
                                        <ComboBoxItem Content="Warning"/>
                                        <ComboBoxItem Content="Info"/>
                                    </ComboBox>
                                    <TextBlock Text="From:" VerticalAlignment="Center" Margin="0,0,6,0"
                                               FontSize="13" Foreground="#333"/>
                                    <DatePicker Name="EpmFromDate" Width="130" Margin="0,0,12,0"
                                                VerticalAlignment="Center" FontSize="13"/>
                                    <TextBlock Text="To:" VerticalAlignment="Center" Margin="0,0,6,0"
                                               FontSize="13" Foreground="#333"/>
                                    <DatePicker Name="EpmToDate" Width="130" Margin="0,0,16,0"
                                                VerticalAlignment="Center" FontSize="13"/>
                                    <TextBlock Text="Search:" VerticalAlignment="Center" Margin="0,0,6,0"
                                               FontSize="13" Foreground="#333"/>
                                    <TextBox Name="EpmSearchBox" Width="180" Margin="0,0,12,0"
                                             VerticalContentAlignment="Center" Padding="4,2" FontSize="13"/>
                                    <Button Name="EpmApplyFilter" Content="Apply" Margin="0,0,6,0"
                                            Style="{StaticResource ApplyButton}"/>
                                    <Button Name="EpmClearFilter" Content="Clear"
                                            Style="{StaticResource ClearButton}"/>
                                </WrapPanel>
                            </Border>

                            <!-- EPM Timeline ListView — GridView headers/resize + inline expand via ControlTemplate -->
                            <ListView Name="EpmTimeline" Grid.Row="2"
                                      VirtualizingPanel.IsVirtualizing="True"
                                      VirtualizingPanel.VirtualizationMode="Standard"
                                      ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                                      BorderBrush="#CCC" BorderThickness="1"
                                      Margin="12,0,12,0"
                                      Background="White"
                                      SelectionMode="Single">
                                <ListView.View>
                                    <GridView>
                                        <GridViewColumn Header="Time"   Width="155" DisplayMemberBinding="{Binding Date}"/>
                                        <GridViewColumn Header="Status" Width="130">
                                            <GridViewColumn.CellTemplate>
                                                <DataTemplate>
                                                    <Border Background="{Binding StatusBg}" CornerRadius="3"
                                                            Padding="6,2" HorizontalAlignment="Left" VerticalAlignment="Center">
                                                        <TextBlock Text="{Binding Status}" Foreground="{Binding StatusFg}"
                                                                   FontWeight="SemiBold" FontSize="12"/>
                                                    </Border>
                                                </DataTemplate>
                                            </GridViewColumn.CellTemplate>
                                        </GridViewColumn>
                                        <GridViewColumn Header="Type"   Width="120" DisplayMemberBinding="{Binding Type}"/>
                                        <GridViewColumn Header="User"   Width="160" DisplayMemberBinding="{Binding Intent}"/>
                                        <GridViewColumn Header="Detail" Width="560" DisplayMemberBinding="{Binding Detail}"/>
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
                                                            <!-- Standard GridView cells row -->
                                                            <GridViewRowPresenter
                                                                Columns="{Binding Path=View.Columns, RelativeSource={RelativeSource AncestorType=ListView}}"
                                                                Content="{TemplateBinding Content}"
                                                                Margin="0,3,0,3"/>
                                                            <!-- Inline expandable Check Sequence (toggled by IsSelected trigger) -->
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
                                    </Style>
                                </ListView.ItemContainerStyle>
                            </ListView>

                            <!-- EPM Loading overlay -->
                            <Border Name="EpmLoadingOverlay" Grid.Row="0" Grid.RowSpan="3"
                                    Background="#80FFFFFF" Visibility="Collapsed" Panel.ZIndex="99">
                                <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
                                    <Canvas Name="EpmSpinnerCanvas" Width="50" Height="50"
                                            HorizontalAlignment="Center" Margin="0,0,0,12"/>
                                    <TextBlock Text="Parsing EPM logs..." FontSize="14" Foreground="#333"
                                               HorizontalAlignment="Center"/>
                                </StackPanel>
                            </Border>

                            <!-- EPM Not Installed overlay -->
                            <Border Name="EpmNotInstalledOverlay" Grid.Row="0" Grid.RowSpan="3"
                                    Background="White" Visibility="Collapsed" Panel.ZIndex="98">
                                <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center" MaxWidth="500">
                                    <TextBlock Text="🛡" FontSize="48" HorizontalAlignment="Center"
                                               FontFamily="Segoe UI Emoji" Margin="0,0,0,16"/>
                                    <TextBlock Text="EPM is not installed on this device"
                                               FontSize="18" FontWeight="SemiBold" Foreground="#1A1A1A"
                                               HorizontalAlignment="Center" Margin="0,0,0,10"/>
                                    <TextBlock TextWrapping="Wrap" FontSize="13" Foreground="#555"
                                               TextAlignment="Center" Margin="0,0,0,16"
                                               Text="Endpoint Privilege Management (EPM) requires the Microsoft EPM Agent, which is automatically deployed when an EPM elevation settings policy is assigned to the device via Intune."/>
                                    <Border Background="#FFF8E5" BorderBrush="#F0C060"
                                            BorderThickness="1" CornerRadius="4" Padding="12,8">
                                        <TextBlock TextWrapping="Wrap" FontSize="11.5" Foreground="#7A4F00"
                                                   TextAlignment="Center"
                                                   Text="If you believe EPM should be installed, verify that the device has received the elevation settings policy in the Intune admin center and that the Microsoft EPM Agent Service (MEMEPMSvc) is registered."/>
                                    </Border>
                                </StackPanel>
                            </Border>
                        </Grid>
                    </TabItem>

                    <!-- ═══════════════════════════════════════════
                         About
                         ═══════════════════════════════════════════ -->
                    <TabItem Header="ℹ  About" Name="TabAbout">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>

                            <!-- About Header Banner -->
                            <Border Grid.Row="0" Background="#0A2E5E" Padding="24,20">
                                <StackPanel HorizontalAlignment="Center">
                                    <Image Name="AboutLogo" Width="48" Height="48"
                                           HorizontalAlignment="Center" Margin="0,0,0,8"
                                           RenderOptions.BitmapScalingMode="HighQuality"/>
                                    <TextBlock Text="Endpoint Diagnostics Hub"
                                               Foreground="White" FontSize="24" FontWeight="Bold"
                                               FontFamily="Segoe UI" HorizontalAlignment="Center"/>
                                    <TextBlock Name="AboutVersion" Text="Version —"
                                               Foreground="#AAC8E8" FontSize="14"
                                               FontFamily="Segoe UI" HorizontalAlignment="Center"
                                               Margin="0,4,0,0"/>
                                </StackPanel>
                            </Border>

                            <!-- About Content -->
                            <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto"
                                          Background="#F3F3F3" Padding="0,0,0,12">
                                <StackPanel Margin="40,16,40,16" MaxWidth="720"
                                            HorizontalAlignment="Center">

                                    <!-- Description Card -->
                                    <Border Background="White" BorderBrush="#D0D0D0"
                                            BorderThickness="1" CornerRadius="4"
                                            Padding="20,16" Margin="0,0,0,12">
                                        <StackPanel>
                                            <TextBlock Text="About" FontSize="15" FontWeight="SemiBold"
                                                       Foreground="#1A3A6A" Margin="0,0,0,8"/>
                                            <TextBlock TextWrapping="Wrap" FontSize="13" Foreground="#333"
                                                       LineHeight="20"
                                                       Text="Endpoint Diagnostics Hub (EDH) is a PowerShell-based diagnostic and troubleshooting tool designed for IT professionals managing Windows devices with Microsoft Intune. It provides real-time system information, log analysis, event viewers, IME and EPM timeline visualization, and integrated access to essential Intune diagnostic tools — all from a single interface."/>
                                        </StackPanel>
                                    </Border>

                                    <!-- Author & Repository Card -->
                                    <Border Background="White" BorderBrush="#D0D0D0"
                                            BorderThickness="1" CornerRadius="4"
                                            Padding="20,16" Margin="0,0,0,12">
                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>

                                            <StackPanel Grid.Column="0" Margin="0,0,16,0">
                                                <TextBlock Text="Built by" FontSize="11" Foreground="#666"/>
                                                <TextBlock Name="AboutAuthor" Text="Ricardo Gomes"
                                                           FontSize="14" FontWeight="SemiBold"
                                                           Foreground="#1A3A6A" Margin="0,2,0,0"/>
                                            </StackPanel>

                                            <StackPanel Grid.Column="1">
                                                <TextBlock Text="Repository" FontSize="11" Foreground="#666"/>
                                                <StackPanel Orientation="Horizontal" Margin="0,2,0,0">
                                                    <Image Name="AboutGitHubIcon" Width="16" Height="16"
                                                           VerticalAlignment="Center" Margin="0,0,6,0"
                                                           RenderOptions.BitmapScalingMode="HighQuality"/>
                                                    <TextBlock Name="AboutRepoLink" Cursor="Hand"
                                                               VerticalAlignment="Center">
                                                        <Hyperlink Name="AboutRepoHyperlink"
                                                                   Foreground="#0067C0" FontSize="13">
                                                            github.com/RicardoGFGomes/Intune
                                                        </Hyperlink>
                                                    </TextBlock>
                                                </StackPanel>
                                            </StackPanel>
                                        </Grid>
                                    </Border>

                                    <!-- Environment Card -->
                                    <Border Background="White" BorderBrush="#D0D0D0"
                                            BorderThickness="1" CornerRadius="4"
                                            Padding="20,16" Margin="0,0,0,12">
                                        <StackPanel>
                                            <TextBlock Text="Environment" FontSize="15" FontWeight="SemiBold"
                                                       Foreground="#1A3A6A" Margin="0,0,0,10"/>
                                            <Grid>
                                                <Grid.ColumnDefinitions>
                                                    <ColumnDefinition Width="*"/>
                                                    <ColumnDefinition Width="*"/>
                                                    <ColumnDefinition Width="*"/>
                                                </Grid.ColumnDefinitions>

                                                <StackPanel Grid.Column="0" Margin="0,0,8,0">
                                                    <TextBlock Text="PowerShell" FontSize="11" Foreground="#666"/>
                                                    <TextBlock Name="AboutPSVersion" Text="—"
                                                               FontSize="13" FontWeight="SemiBold"
                                                               Foreground="#333" Margin="0,2,0,0"/>
                                                </StackPanel>

                                                <StackPanel Grid.Column="1" Margin="0,0,8,0">
                                                    <TextBlock Text=".NET Runtime" FontSize="11" Foreground="#666"/>
                                                    <TextBlock Name="AboutDotNetVersion" Text="—"
                                                               FontSize="13" FontWeight="SemiBold"
                                                               Foreground="#333" Margin="0,2,0,0"/>
                                                </StackPanel>

                                                <StackPanel Grid.Column="2">
                                                    <TextBlock Text="Theme" FontSize="11" Foreground="#666"/>
                                                    <TextBlock Name="AboutTheme" Text="—"
                                                               FontSize="13" FontWeight="SemiBold"
                                                               Foreground="#333" Margin="0,2,0,0"/>
                                                </StackPanel>
                                            </Grid>
                                        </StackPanel>
                                    </Border>

                                    <!-- Disclaimer Card -->
                                    <Border Background="#F5F8FC" BorderBrush="#C8D8EC"
                                            BorderThickness="1" CornerRadius="4"
                                            Padding="20,14">
                                        <TextBlock TextWrapping="Wrap" FontSize="12" Foreground="#555"
                                                   FontStyle="Italic" TextAlignment="Center"
                                                   Text="This tool is provided as-is with no warranty. It is not an official Microsoft product. Always validate diagnostic results against official documentation."/>
                                    </Border>

                                </StackPanel>
                            </ScrollViewer>
                        </Grid>
                    </TabItem>

                </TabControl>
        </Grid>

        <!-- ── Footer action bar ── -->
        <Border Grid.Row="2" Background="#E8E8E8" BorderBrush="#D0D0D0"
                BorderThickness="0,1,0,0" Padding="12,8">
            <DockPanel LastChildFill="False">
                <Button Name="OpenFolderBtn"  Content="Open Folder"       Padding="14,4"
                        DockPanel.Dock="Left" IsEnabled="False"/>
                <Button Name="CopyLineBtn"    Content="Copy Line"         Padding="14,4"
                        DockPanel.Dock="Left" Margin="8,0,0,0" IsEnabled="False"/>
            </DockPanel>
        </Border>
    </Grid>
</Window>
"@

    # ── Theme colour transformations ──────────────────────────────────────────
    # The XAML above uses "fluent" theme colours by default.
    # Normalize line endings to LF so multi-line Replace() calls match reliably.
    $xamlStr = $xamlStr.Replace("`r`n", "`n")

    # When Card is active, wrap in rounded shadow border + light title bar.
    # When TopNav is active, swap colours and tab structure before parsing.
    if ($Script:Theme -eq 'card') {
        # ── Window: transparent + AllowsTransparency, widen to compensate for card margin ──
        $xamlStr = $xamlStr.Replace('Width="1650"', 'Width="1670"')
        $xamlStr = $xamlStr.Replace(
            'WindowStyle="None"' + [char]10 + '        Background="#F3F3F3"',
            'WindowStyle="None"' + [char]10 + '        AllowsTransparency="True" Background="Transparent"')

        # ── Wrap the Grid in a rounded card Border ──
        $xamlStr = $xamlStr.Replace(
            '    <Grid>' + [char]10 + '        <Grid.RowDefinitions>',
            '    <Border Background="White" CornerRadius="12" Margin="10"' + [char]10 +
            '            BorderBrush="#E0E0E0" BorderThickness="1">' + [char]10 +
            '        <Border.Effect>' + [char]10 +
            '            <DropShadowEffect BlurRadius="20" ShadowDepth="4" Opacity="0.18" Color="#000"/>' + [char]10 +
            '        </Border.Effect>' + [char]10 +
            '    <Grid>' + [char]10 + '        <Grid.RowDefinitions>')
        $xamlStr = $xamlStr.Replace(
            '    </Grid>' + [char]10 + '</Window>',
            '    </Grid>' + [char]10 + '    </Border>' + [char]10 + '</Window>')

        # ── Title bar: light #FAFAFA with icon badge, top rounded corners ──
        $titleBarOld = 'Background="#0067C0" Padding="12,0" Name="TitleBar"'
        $titleBarNew = 'CornerRadius="12,12,0,0" Background="#FAFAFA" BorderBrush="#EBEBEB" BorderThickness="0,0,0,1" Padding="18,0" Name="TitleBar"'
        $xamlStr = $xamlStr.Replace($titleBarOld, $titleBarNew)

        # Title text: dark instead of white
        $xamlStr = $xamlStr.Replace(
            'Name="WindowTitle"' + [char]10 + '                           Text="Endpoint Diagnostics Hub"' + [char]10 + '                           Foreground="White"',
            'Name="WindowTitle"' + [char]10 + '                           Text="Endpoint Diagnostics Hub"' + [char]10 + '                           Foreground="#1A1A1A"')

        # Minimize button: dark text, subtle hover
        $xamlStr = $xamlStr.Replace(
            'Name="MinimizeBtn" Content="&#x2212;" ToolTip="Minimize"' + [char]10 +
            '                            Width="46" Height="38" FontSize="16"' + [char]10 +
            '                            Background="Transparent" Foreground="White"',
            'Name="MinimizeBtn" Content="&#x2212;" ToolTip="Minimize"' + [char]10 +
            '                            Width="46" Height="38" FontSize="16"' + [char]10 +
            '                            Background="Transparent" Foreground="#888"')
        $xamlStr = $xamlStr.Replace('#1A7DD4', '#E8E8E8')   # min btn hover → light gray
        $xamlStr = $xamlStr.Replace('#0050A0', '#D0D0D0')   # min btn pressed → med gray

        # Close button: dark text, red hover (keep red)
        $xamlStr = $xamlStr.Replace(
            'Name="CloseWinBtn" Content="&#x2715;" ToolTip="Close"' + [char]10 +
            '                            Width="46" Height="38" FontSize="14"' + [char]10 +
            '                            Background="Transparent" Foreground="White"',
            'Name="CloseWinBtn" Content="&#x2715;" ToolTip="Close"' + [char]10 +
            '                            Width="46" Height="38" FontSize="14"' + [char]10 +
            '                            Background="Transparent" Foreground="#888"')

        # ── Tab control: rounded top corners, lighter tab style ──
        $cardTabs = @'
                <TabControl Name="MainTabs" BorderThickness="0" Padding="0"
                            Background="Transparent">
                    <TabControl.Resources>
                        <Style TargetType="TabItem">
                            <Setter Property="FontSize"     Value="13"/>
                            <Setter Property="FontFamily"   Value="Segoe UI"/>
                            <Setter Property="Padding"      Value="16,7"/>
                            <Setter Property="BorderThickness" Value="0"/>
                            <Setter Property="Template">
                                <Setter.Value>
                                    <ControlTemplate TargetType="TabItem">
                                        <Border Name="TabBd" Background="#F0F4F8"
                                                CornerRadius="8,8,0,0"
                                                Margin="0,2,4,0"
                                                Padding="{TemplateBinding Padding}">
                                            <ContentPresenter ContentSource="Header"
                                                              VerticalAlignment="Center"/>
                                        </Border>
                                        <ControlTemplate.Triggers>
                                            <Trigger Property="IsSelected" Value="True">
                                                <Setter TargetName="TabBd" Property="Background" Value="#0067C0"/>
                                                <Setter TargetName="TabBd" Property="TextElement.Foreground" Value="White"/>
                                                <Setter Property="FontWeight" Value="SemiBold"/>
                                            </Trigger>
                                            <MultiTrigger>
                                                <MultiTrigger.Conditions>
                                                    <Condition Property="IsMouseOver" Value="True"/>
                                                    <Condition Property="IsSelected"  Value="False"/>
                                                </MultiTrigger.Conditions>
                                                <Setter TargetName="TabBd" Property="Background" Value="#DDE8F4"/>
                                            </MultiTrigger>
                                        </ControlTemplate.Triggers>
                                    </ControlTemplate>
                                </Setter.Value>
                            </Setter>
                        </Style>
                    </TabControl.Resources>
'@
        $xamlStr = [regex]::Replace($xamlStr,
            '(?s)<TabControl Name="MainTabs"[^>]*>.*?</TabControl\.Resources>',
            $cardTabs)

        # ── Footer: light with rounded bottom corners ──
        $xamlStr = $xamlStr.Replace(
            'Grid.Row="2" Background="#E8E8E8" BorderBrush="#D0D0D0"' + [char]10 +
            '                BorderThickness="0,1,0,0" Padding="12,8"',
            'Grid.Row="2" CornerRadius="0,0,12,12" Background="#FAFAFA" BorderBrush="#EBEBEB"' + [char]10 +
            '                BorderThickness="0,1,0,0" Padding="18,10"')
    }
    elseif ($Script:Theme -eq 'topnav') {
        # ── Title bar: dark navy ──
        $xamlStr = $xamlStr.Replace(
            'Background="#0067C0" Padding="12,0" Name="TitleBar"',
            'Background="#1B2A4A" Padding="12,0" Name="TitleBar"')
        $xamlStr = $xamlStr.Replace('#1A7DD4', '#2A4A70')   # min btn hover
        $xamlStr = $xamlStr.Replace('#0050A0', '#15223A')   # min btn pressed

        # ── Tab control: pill nav strip on dark background ──
        $topNavTabs = @'
                <TabControl Name="MainTabs" BorderThickness="0" Padding="0"
                            Background="Transparent">
                    <TabControl.Template>
                        <ControlTemplate TargetType="TabControl">
                            <Grid>
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="*"/>
                                </Grid.RowDefinitions>
                                <Border Background="#243B67" Padding="8,2">
                                    <TabPanel IsItemsHost="True"/>
                                </Border>
                                <ContentPresenter Grid.Row="1" ContentSource="SelectedContent"/>
                            </Grid>
                        </ControlTemplate>
                    </TabControl.Template>
                    <TabControl.Resources>
                        <Style TargetType="TabItem">
                            <Setter Property="FontSize"     Value="13"/>
                            <Setter Property="FontFamily"   Value="Segoe UI"/>
                            <Setter Property="Padding"      Value="16,5"/>
                            <Setter Property="Background"   Value="Transparent"/>
                            <Setter Property="BorderThickness" Value="0"/>
                            <Setter Property="Template">
                                <Setter.Value>
                                    <ControlTemplate TargetType="TabItem">
                                        <Border Name="TabBd" Background="{TemplateBinding Background}"
                                                Padding="{TemplateBinding Padding}"
                                                CornerRadius="12"
                                                Margin="2,4,2,4"
                                                TextElement.Foreground="#D0E0F5">
                                            <ContentPresenter ContentSource="Header"
                                                              VerticalAlignment="Center"/>
                                        </Border>
                                        <ControlTemplate.Triggers>
                                            <Trigger Property="IsSelected" Value="True">
                                                <Setter TargetName="TabBd" Property="Background" Value="#3A6DB5"/>
                                                <Setter TargetName="TabBd" Property="TextElement.Foreground" Value="White"/>
                                                <Setter Property="FontWeight" Value="SemiBold"/>
                                            </Trigger>
                                            <MultiTrigger>
                                                <MultiTrigger.Conditions>
                                                    <Condition Property="IsMouseOver" Value="True"/>
                                                    <Condition Property="IsSelected"  Value="False"/>
                                                </MultiTrigger.Conditions>
                                                <Setter TargetName="TabBd" Property="Background" Value="#2E5080"/>
                                            </MultiTrigger>
                                        </ControlTemplate.Triggers>
                                    </ControlTemplate>
                                </Setter.Value>
                            </Setter>
                        </Style>
                    </TabControl.Resources>
'@
        $xamlStr = [regex]::Replace($xamlStr,
            '(?s)<TabControl Name="MainTabs"[^>]*>.*?</TabControl\.Resources>',
            $topNavTabs)

        # ── Accent colour: all remaining #0067C0 → #2E78D2 ──
        $xamlStr = $xamlStr.Replace('#0067C0', '#2E78D2')

        # ── Window background ──
        $xamlStr = $xamlStr.Replace('#F3F3F3', '#EBEEF3')
        $xamlStr = $xamlStr.Replace('#E8E8E8', '#D8DDE6')     # footer bg

        # ── Nav panel colours ──
        $xamlStr = $xamlStr.Replace('#0E3D7A', '#1B2A4A')     # nav panel bg
        $xamlStr = $xamlStr.Replace('#0A2E5E', '#15203A')     # nav header bg + summary strips
        $xamlStr = $xamlStr.Replace('#071E3F', '#111D35')     # nav group bg
        $xamlStr = $xamlStr.Replace('#0F3A6B', '#1E3050')     # nav sub-group bg
        $xamlStr = $xamlStr.Replace('#7AADDF', '#B0CCE8')     # nav header/group fg
        $xamlStr = $xamlStr.Replace('#A8C8F0', '#B0CCE8')     # WU nav header fg
        $xamlStr = $xamlStr.Replace('#3A8ECF', '#5A90C8')     # sub-group accent border
        $xamlStr = $xamlStr.Replace('#D6E8FF', '#E2EEFF')     # nav item fg
        $xamlStr = $xamlStr.Replace('#8AAECE', '#B0C8E0')     # nav rotation fg
        $xamlStr = $xamlStr.Replace('#1A5CA0', '#2A4A70')     # nav item hover
        $xamlStr = $xamlStr.Replace('#0F4A8A', '#253D65')     # nav item selected
        $xamlStr = $xamlStr.Replace('#1E4A8A', '#253D65')     # nav item border
        $xamlStr = $xamlStr.Replace('#1A3F76', '#1E3050')     # nav rotation border
        $xamlStr = $xamlStr.Replace('#AAC8E8', '#C0DCF0')     # summary label fg
    }

    try {
        [xml]$xaml = $xamlStr
        $reader = [System.Xml.XmlNodeReader]::new($xaml)
        $window = [Windows.Markup.XamlReader]::Load($reader)
        Register-WpfRenderFix $window
    }
    catch {
        Show-WpfDialog -Heading 'Endpoint Diagnostics Hub failed to load' `
                       -Message $_.Exception.Message -Type 'Error'
        return
    }

    # ── Named controls ─────────────────────────────────────────────────────────
    $Script:_ulv_win         = $window
    $titleBar     = $window.FindName('TitleBar')
    $windowTitle  = $window.FindName('WindowTitle')
    $minimizeBtn  = $window.FindName('MinimizeBtn')
    $closeWinBtn  = $window.FindName('CloseWinBtn')
    $fileNav      = $window.FindName('FileNav')
    $Script:_ulv_sumFile     = $window.FindName('SumFile')
    $Script:_ulv_sumLines    = $window.FindName('SumLines')
    $Script:_ulv_sumSize     = $window.FindName('SumSize')
    $Script:_ulv_sumModified = $window.FindName('SumModified')
    $Script:_ulv_sumHits     = $window.FindName('SumHits')
    $Script:_ulv_lineList    = $window.FindName('LineList')
    $Script:_ulv_statusBar   = $window.FindName('StatusBar')
    $Script:_ulv_winTitle    = $windowTitle
    $sumFile      = $Script:_ulv_sumFile
    $sumLines     = $Script:_ulv_sumLines
    $sumSize      = $Script:_ulv_sumSize
    $sumModified  = $Script:_ulv_sumModified
    $sumHits      = $Script:_ulv_sumHits
    $lineList     = $Script:_ulv_lineList
    $statusBar    = $Script:_ulv_statusBar
    $searchBox    = $window.FindName('SearchBox')
    $tailMode     = $window.FindName('TailMode')
    $reloadBtn    = $window.FindName('ReloadBtn')
    $logOpenToolBtn = $window.FindName('LogOpenToolBtn')
    $logFilterLevel = $window.FindName('LogFilterLevel')
    $logFilterFrom  = $window.FindName('LogFilterFrom')
    $logFilterTo    = $window.FindName('LogFilterTo')
    $logApplyFilter = $window.FindName('LogApplyFilter')
    $logClearFilter = $window.FindName('LogClearFilter')
    $copyLineBtn    = $window.FindName('CopyLineBtn')
    $openFolderBtn  = $window.FindName('OpenFolderBtn')
    $Script:_ulv_loadingOverlay = $window.FindName('LoadingOverlay')
    $loadingOverlay = $Script:_ulv_loadingOverlay
    $mainTabs       = $window.FindName('MainTabs')

    # Check once whether CMTrace.exe is available
    $Script:_ulv_hasCmTrace = (Test-Path -LiteralPath (Join-Path $Script:BinPath 'CMTrace.exe'))

    # IME Timeline controls
    $imeTimeline      = $window.FindName('ImeTimeline')
    $imeTypeFilter    = $window.FindName('ImeTypeFilter')
    $imeStatusFilter  = $window.FindName('ImeStatusFilter')
    $imeReloadBtn     = $window.FindName('ImeReloadBtn')
    $imeLoadingOverlay= $window.FindName('ImeLoadingOverlay')
    $imeSpinnerCanvas = $window.FindName('ImeSpinnerCanvas')
    $imeTotalEvents   = $window.FindName('ImeTotalEvents')
    $imeSuccessCount  = $window.FindName('ImeSuccessCount')
    $imeFailedCount   = $window.FindName('ImeFailedCount')
    $imeLogRange      = $window.FindName('ImeLogRange')
    $imeSearchBox     = $window.FindName('ImeSearchBox')
    $imeFromDate      = $window.FindName('ImeFromDate')
    $imeToDate        = $window.FindName('ImeToDate')
    $imeApplyFilter   = $window.FindName('ImeApplyFilter')
    $imeClearFilter   = $window.FindName('ImeClearFilter')

    # Event Viewer tab controls
    $evtLogNav         = $window.FindName('EvtLogNav')
    $evtEventList      = $window.FindName('EvtEventList')
    $evtFilterLevel    = $window.FindName('EvtFilterLevel')
    $evtFilterEventId  = $window.FindName('EvtFilterEventId')
    $evtFilterSearch   = $window.FindName('EvtFilterSearch')
    $evtFilterFrom     = $window.FindName('EvtFilterFrom')
    $evtFilterTo       = $window.FindName('EvtFilterTo')
    $evtApplyFilter    = $window.FindName('EvtApplyFilter')
    $evtClearFilter    = $window.FindName('EvtClearFilter')
    $evtOpenToolBtn    = $window.FindName('EvtOpenToolBtn')
    $evtReloadBtn      = $window.FindName('EvtReloadBtn')
    $evtStatusBar      = $window.FindName('EvtStatusBar')
    $evtSumSource      = $window.FindName('EvtSumSource')
    $evtSumTotal       = $window.FindName('EvtSumTotal')
    $evtSumErrors      = $window.FindName('EvtSumErrors')
    $evtSumWarnings    = $window.FindName('EvtSumWarnings')
    $evtSumNewest      = $window.FindName('EvtSumNewest')
    $evtLoadingOverlay = $window.FindName('EvtLoadingOverlay')
    $evtSpinnerCanvas  = $window.FindName('EvtSpinnerCanvas')

    # ── Rebuild event log nav from current $Script:EventLogSources ───────────
    $script:_rebuildEvtLogNav = {
        $evtLogNav.Items.Clear()
        $Script:EventLogSourcesFlat = [ordered]@{}
        foreach ($group in $Script:EventLogSources.Keys) {
            $grpItem = [System.Windows.Controls.ListBoxItem]::new()
            $grpItem.Content   = $group
            $grpItem.Tag       = '__group__'
            $grpItem.IsEnabled = $false
            $grpItem.Style     = $window.FindResource('NavGroup')
            $evtLogNav.Items.Add($grpItem) | Out-Null
            foreach ($key in $Script:EventLogSources[$group].Keys) {
                $value = $Script:EventLogSources[$group][$key]
                if ($value -is [System.Collections.IDictionary]) {
                    $subItem = [System.Windows.Controls.ListBoxItem]::new()
                    $subItem.Content   = $key
                    $subItem.Tag       = '__subgroup__'
                    $subItem.IsEnabled = $false
                    $subItem.Style     = $window.FindResource('NavSubGroup')
                    $evtLogNav.Items.Add($subItem) | Out-Null
                    foreach ($channelLabel in $value.Keys) {
                        $chItem = [System.Windows.Controls.ListBoxItem]::new()
                        $chItem.Content = $channelLabel
                        $chItem.Tag     = $value[$channelLabel]
                        $chItem.Style   = $window.FindResource('NavItemRotation')
                        $evtLogNav.Items.Add($chItem) | Out-Null
                        $Script:EventLogSourcesFlat["$key - $channelLabel"] = $value[$channelLabel]
                    }
                } else {
                    $navItem = [System.Windows.Controls.ListBoxItem]::new()
                    $navItem.Content = $key
                    $navItem.Tag     = $value
                    $navItem.Style   = $window.FindResource('NavItem')
                    $evtLogNav.Items.Add($navItem) | Out-Null
                    $Script:EventLogSourcesFlat[$key] = $value
                }
            }
        }
    }

    # Windows Updates tab controls
    $wuNav             = $window.FindName('WuNav')
    $wuHistoryList     = $window.FindName('WuHistoryList')
    $wuFilterType      = $window.FindName('WuFilterType')
    $wuFilterSource    = $window.FindName('WuFilterSource')
    $wuFilterSearch    = $window.FindName('WuFilterSearch')
    $wuFilterFrom      = $window.FindName('WuFilterFrom')
    $wuFilterTo        = $window.FindName('WuFilterTo')
    $wuApplyFilter     = $window.FindName('WuApplyFilter')
    $wuClearFilter     = $window.FindName('WuClearFilter')
    $wuReloadBtn       = $window.FindName('WuReloadBtn')
    $wuStatusBar       = $window.FindName('WuStatusBar')
    $wuSumService      = $window.FindName('WuSumService')
    $wuSumScan         = $window.FindName('WuSumScan')
    $wuSumDownload     = $window.FindName('WuSumDownload')
    $wuSumInstall      = $window.FindName('WuSumInstall')
    $wuSumPending      = $window.FindName('WuSumPending')
    $wuSumTotal        = $window.FindName('WuSumTotal')
    $wuLoadingOverlay  = $window.FindName('WuLoadingOverlay')
    $wuLoadingLabel    = $window.FindName('WuLoadingLabel')
    $wuSpinnerCanvas   = $window.FindName('WuSpinnerCanvas')
    # WU sub-pages
    $wuPageLogs        = $window.FindName('WuPageLogs')
    $wuPageReadiness   = $window.FindName('WuPageReadiness')
    $wuPagePolicies    = $window.FindName('WuPagePolicies')
    $wuPageDOErrors    = $window.FindName('WuPageDOErrors')
    $wuPageDOStats     = $window.FindName('WuPageDOStats')
    $wuPageDOPolicies  = $window.FindName('WuPageDOPolicies')
    $wuReadinessList       = $window.FindName('WuReadinessList')
    $wuRunAppraiserBtn     = $window.FindName('WuRunAppraiserBtn')
    $wuRefreshReadinessBtn = $window.FindName('WuRefreshReadinessBtn')
    $wuOpenEventViewerBtn  = $window.FindName('WuOpenEventViewerBtn')
    $wuReadinessStatus     = $window.FindName('WuReadinessStatus')
    $wuPolicyList      = $window.FindName('WuPolicyList')
    # DO controls
    $wuDOStatsPanel    = $window.FindName('WuDOStatsPanel')
    $wuDOMonthPanel    = $window.FindName('WuDOMonthPanel')
    $wuDOAnalysisPanel = $window.FindName('WuDOAnalysisPanel')
    $wuDOErrorList     = $window.FindName('WuDOErrorList')
    $wuDOErrorStatus   = $window.FindName('WuDOErrorStatus')
    $wuDOFilterLevel   = $window.FindName('WuDOFilterLevel')
    $wuDOFilterSearch   = $window.FindName('WuDOFilterSearch')
    $wuDOApplyFilter   = $window.FindName('WuDOApplyFilter')
    $wuDOClearFilter   = $window.FindName('WuDOClearFilter')
    $wuDOPoliciesList  = $window.FindName('WuDOPoliciesList')

    # EPM Timeline controls
    $epmTimeline       = $window.FindName('EpmTimeline')
    $epmTypeFilter     = $window.FindName('EpmTypeFilter')
    $epmStatusFilter   = $window.FindName('EpmStatusFilter')
    $epmReloadBtn      = $window.FindName('EpmReloadBtn')
    $epmLoadingOverlay      = $window.FindName('EpmLoadingOverlay')
    $epmNotInstalledOverlay = $window.FindName('EpmNotInstalledOverlay')
    $epmSpinnerCanvas  = $window.FindName('EpmSpinnerCanvas')
    $epmTotalEvents    = $window.FindName('EpmTotalEvents')
    $epmApprovedCount  = $window.FindName('EpmApprovedCount')
    $epmDeniedCount    = $window.FindName('EpmDeniedCount')
    $epmLogRange       = $window.FindName('EpmLogRange')
    $epmSearchBox      = $window.FindName('EpmSearchBox')
    $epmFromDate       = $window.FindName('EpmFromDate')
    $epmToDate         = $window.FindName('EpmToDate')
    $epmApplyFilter    = $window.FindName('EpmApplyFilter')
    $epmClearFilter    = $window.FindName('EpmClearFilter')

    # About tab controls
    $aboutVersion       = $window.FindName('AboutVersion')
    $aboutAuthor        = $window.FindName('AboutAuthor')
    $aboutLogo          = $window.FindName('AboutLogo')
    $aboutGitHubIcon    = $window.FindName('AboutGitHubIcon')
    $aboutRepoHyperlink = $window.FindName('AboutRepoHyperlink')
    $aboutPSVersion     = $window.FindName('AboutPSVersion')
    $aboutDotNetVersion = $window.FindName('AboutDotNetVersion')
    $aboutTheme         = $window.FindName('AboutTheme')

    # Overview tab controls
    $ovSumHostname     = $window.FindName('OvSumHostname')
    $ovSumModel        = $window.FindName('OvSumModel')
    $ovSumBuild        = $window.FindName('OvSumBuild')
    $ovSumRAM          = $window.FindName('OvSumRAM')
    $ovPanelIdentity   = $window.FindName('OvPanelIdentity')
    $ovPanelOS         = $window.FindName('OvPanelOS')
    $ovPanelHW         = $window.FindName('OvPanelHW')
    $ovPanelNetwork    = $window.FindName('OvPanelNetwork')
    $ovLoadingOverlay  = $window.FindName('OvLoadingOverlay')
    $ovSpinnerCanvas   = $window.FindName('OvSpinnerCanvas')
    $logSpinnerCanvas  = $window.FindName('LogSpinnerCanvas')

    # ── Auto-fill last column on each ListView to use remaining width ────────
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
    & $registerFillColumn $lineList        2   # Message column
    & $registerFillColumn $evtEventList    3   # Message column
    & $registerFillColumn $wuHistoryList   3   # Update column
    & $registerFillColumn $wuReadinessList 5   # Block Reason column
    & $registerFillColumn $wuPolicyList    1   # Value column
    & $registerFillColumn $wuDOErrorList    2   # Message column
    & $registerFillColumn $wuDOPoliciesList 1  # Value column
    & $registerFillColumn $imeTimeline     4   # Detail column
    & $registerFillColumn $epmTimeline     4   # Detail column

    $Script:_ulv_currentPath  = $null
    $Script:_ulv_matchIndices = @()   # indices in $lineList.Items of current search hits
    $Script:_ulv_matchPos     = -1    # pointer into _ulv_matchIndices

    # ── Log Files: spinner helpers ─────────────────────────────────────────────
    $startLogSpinner = {
        param($canvas)
        $canvas.Children.Clear()
        $dots = [System.Collections.Generic.List[System.Windows.Shapes.Ellipse]]::new()
        for ($d = 0; $d -lt 5; $d++) {
            $el = [System.Windows.Shapes.Ellipse]::new()
            $el.Width = 10; $el.Height = 10
            $el.Fill = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#0067C0')
            $el.Opacity = 0.25
            [System.Windows.Controls.Canvas]::SetLeft($el, $d * 12)
            [System.Windows.Controls.Canvas]::SetTop($el, 20)
            $canvas.Children.Add($el) | Out-Null; $dots.Add($el)
        }
        $Script:_log_tab_dots = $dots; $Script:_log_tab_idx = 0
        $Script:_log_tab_timer = New-Object System.Windows.Threading.DispatcherTimer
        $Script:_log_tab_timer.Interval = [TimeSpan]::FromMilliseconds(120)
        $Script:_log_tab_timer.Add_Tick({
            for ($d = 0; $d -lt $Script:_log_tab_dots.Count; $d++) {
                $Script:_log_tab_dots[$d].Opacity = if ($d -eq $Script:_log_tab_idx) { 1.0 } else { 0.25 }
            }
            $Script:_log_tab_idx = ($Script:_log_tab_idx + 1) % $Script:_log_tab_dots.Count
        })
        $Script:_log_tab_timer.Start()
    }
    $stopLogSpinner = { if ($Script:_log_tab_timer) { $Script:_log_tab_timer.Stop() } }

    # ── Load file into the line list ───────────────────────────────────────────
    $loadFile = {
        param([string]$path)
        if (-not $path -or $path -in @('__group__', '__subgroup__')) { return }
        if (-not (Test-Path -LiteralPath $path)) {
            $Script:_ulv_statusBar.Text = "File not found: $path"
            return
        }

        $Script:_ulv_currentPath  = $path
        $Script:_ulv_matchIndices = @()
        $Script:_ulv_matchPos     = -1
        $Script:_ulv_sumHits.Text = '—'

        # ── Populate file metadata immediately (no async needed for these) ──
        $fiSync   = [System.IO.FileInfo]::new($path)
        $sizeSync = if ($fiSync.Length -ge 1MB)    { "$([Math]::Round($fiSync.Length/1MB,1)) MB" }
                    elseif ($fiSync.Length -ge 1KB) { "$([Math]::Round($fiSync.Length/1KB,0)) KB" }
                    else                            { "$($fiSync.Length) B" }
        $Script:_ulv_win.FindName('SumFile').Text     = $fiSync.Name
        $Script:_ulv_win.FindName('SumSize').Text     = $sizeSync
        $Script:_ulv_win.FindName('SumModified').Text = $fiSync.LastWriteTime.ToString('yyyy-MM-dd HH:mm')
        $Script:_ulv_win.FindName('SumLines').Text    = '…'
        $Script:_ulv_win.FindName('WindowTitle').Text = "Endpoint Diagnostics Hub  |  $($fiSync.Name)"

        $Script:_ulv_statusBar.Text = 'Loading...'
        $Script:_ulv_lineList.Items.Clear()
        $copyLineBtn.IsEnabled    = $false
        $logOpenToolBtn.IsEnabled = $false
        $openFolderBtn.IsEnabled  = $false
        $Script:_ulv_loadingOverlay.Visibility = 'Visible'
        & $startLogSpinner -canvas $logSpinnerCanvas

        # ── Parse script — runs inside its own Runspace (has a full PS engine) ─
        $parseScript = {
            param($p, $tailMode)

            $fi      = [System.IO.FileInfo]::new($p)
            $sizeTxt = if ($fi.Length -ge 1MB)   { "$([Math]::Round($fi.Length/1MB,1)) MB" }
                       elseif ($fi.Length -ge 1KB){ "$([Math]::Round($fi.Length/1KB,0)) KB" }
                       else                       { "$($fi.Length) B" }

            $fs      = [System.IO.FileStream]::new($p,
                           [System.IO.FileMode]::Open,
                           [System.IO.FileAccess]::Read,
                           [System.IO.FileShare]::ReadWrite)
            $sr      = [System.IO.StreamReader]::new($fs, [System.Text.Encoding]::UTF8, $true)
            $rawText = $sr.ReadToEnd()
            $sr.Dispose(); $fs.Dispose()

            $isCmTrace   = $rawText -match '<!\[LOG\[' -and $rawText -match 'LOG\]!>'
            $isHarvester = -not $isCmTrace -and ($rawText -match '^\d{1,2}/\d{1,2}/\d{4} \d{1,2}:\d{2}:\d{2} [AP]M \[')
            $isAdaptor   = -not $isCmTrace -and -not $isHarvester -and ($rawText -match '^\[[A-Z][a-z]{2} [A-Z][a-z]{2} \s?\d{1,2} \d{2}:\d{2}:\d{2} \d{4}\]\[')
            $isEpmSvc    = -not $isCmTrace -and -not $isHarvester -and -not $isAdaptor -and ($rawText -match '(?m)^Log \w+: \d+ : \d{4}-\d{2}-\d{2} \d{1,2}:\d{2}:\d{2} [AP]M \| thread\[')

            $entries = [System.Collections.Generic.List[PSCustomObject]]::new()

            if ($isCmTrace) {
                $cmRx        = [regex]::new('<!\[LOG\[(?<msg>[\s\S]*?)LOG\]!><(?<attrs>[^>]*)>')
                $rxTime      = [regex]::new('time="([^"]*)"')
                $rxDate      = [regex]::new('date="([^"]*)"')
                $rxComponent = [regex]::new('component="([^"]*)"')
                $rxType      = [regex]::new('type="([^"]*)"')
                $rxThread    = [regex]::new('thread="([^"]*)"')
                $typeMap     = @{ '0'='Verbose'; '1'='Info'; '2'='Warning'; '3'='Error' }
                $entryNo     = 1
                foreach ($m in $cmRx.Matches($rawText)) {
                    $attrs    = $m.Groups['attrs'].Value
                    $timePart = $rxTime.Match($attrs).Groups[1].Value
                    $datePart = $rxDate.Match($attrs).Groups[1].Value
                    $displayDT = ''
                    try {
                        $dtParsed = [datetime]::ParseExact(
                            "$datePart $($timePart.Substring(0,[Math]::Min(12,$timePart.Length)))",
                            @('M-d-yyyy HH:mm:ss.ff','MM-dd-yyyy HH:mm:ss.ff',
                              'M-d-yyyy HH:mm:ss.fff','MM-dd-yyyy HH:mm:ss.fff',
                              'M-d-yyyy HH:mm:ss.fffffff','MM-dd-yyyy HH:mm:ss.fffffff'),
                            [System.Globalization.CultureInfo]::InvariantCulture,
                            [System.Globalization.DateTimeStyles]::None)
                        $displayDT = $dtParsed.ToString('yyyy-MM-dd HH:mm:ss')
                    } catch {
                        $displayDT = "$datePart $($timePart.Split('+')[0].Substring(0,[Math]::Min(12,$timePart.Length)))"
                    }
                    $typeRaw   = $rxType.Match($attrs).Groups[1].Value
                    $typeLabel = if ($typeMap.ContainsKey($typeRaw)) { $typeMap[$typeRaw] } else { $typeRaw }
                    $sBg = '#F3F3F3'; $sFg = '#555555'
                    switch ($typeLabel) {
                        'Error'   { $sBg = '#FDECEA'; $sFg = '#C62828' }
                        'Warning' { $sBg = '#FFF9C4'; $sFg = '#F57F17' }
                        'Info'    { $sBg = '#E6F4EA'; $sFg = '#1E7E34' }
                        'Verbose' { $sBg = '#E3F2FD'; $sFg = '#1565C0' }
                    }
                    $msg       = ($m.Groups['msg'].Value -replace '\r?\n',' ' -replace '\s{2,}',' ').Trim()
                    $entries.Add([PSCustomObject]@{
                        LineNo    = $entryNo
                        Time      = $displayDT
                        TypeLabel = $typeLabel
                        StatusBg  = $sBg
                        StatusFg  = $sFg
                        Component = $rxComponent.Match($attrs).Groups[1].Value
                        Thread    = $rxThread.Match($attrs).Groups[1].Value
                        Message   = $msg
                        Text      = $msg
                        FullMessage = $msg
                    }) | Out-Null
                    $entryNo++
                }
            } else {
                $harvRx  = [regex]::new('^(?<dt>\d{1,2}/\d{1,2}/\d{4} \d{1,2}:\d{2}:\d{2} [AP]M) \[(?<lvl>[^\]]+)\] (?<msg>.*)$')
                $adaptRx = [regex]::new('^\[(?<dt>[A-Z][a-z]{2} [A-Z][a-z]{2} \s?\d{1,2} \d{2}:\d{2}:\d{2} \d{4})\]\[(?<tid>\d+)\] - (?<msg>.*)$')
                $epmRx   = [regex]::new('^Log (?<lvl>\w+): \d+ : (?<dt>\d{4}-\d{2}-\d{2} \d{1,2}:\d{2}:\d{2} [AP]M) \| thread\[(?<tid>\d+)\] \| (?<msg>.+)$')
                $lineNo      = 1
                $inPerfBlock = $false
                $perfBlockTime = ''
                $perfBlockType = 'Info'
                foreach ($ln in ($rawText -split '\r?\n')) {
                    if ($ln.Trim() -eq '') { $lineNo++; continue }
                    $time = ''; $typeLabel = ''; $comp = ''; $thread = ''; $msg = $ln
                    if ($isHarvester) {
                        $m = $harvRx.Match($ln)
                        if ($m.Success) {
                            try { $dt = [datetime]::Parse($m.Groups['dt'].Value, [System.Globalization.CultureInfo]::InvariantCulture); $time = $dt.ToString('yyyy-MM-dd HH:mm:ss') } catch { $time = $m.Groups['dt'].Value }
                            $typeLabel = switch ($m.Groups['lvl'].Value) { 'Information'{'Info'} 'Warning'{'Warning'} 'Error'{'Error'} 'Verbose'{'Verbose'} default{$m.Groups['lvl'].Value} }
                            $msg = $m.Groups['msg'].Value.Trim()
                            # Track Performance Metrics block — store timestamp for sub-sections
                            if ($msg -match '=== Performance Metrics ===') {
                                $inPerfBlock = $true
                                $perfBlockTime = $time
                                $perfBlockType = $typeLabel
                            } else {
                                $inPerfBlock = $false
                            }
                        } elseif ($inPerfBlock -and $ln -match '^\s*\[(?<section>[^\]]+)\]\s*$') {
                            # Performance Metrics section header — e.g. [Database], [Harvester], [Upload]
                            $typeLabel = $perfBlockType
                            $msg  = "Performance Metrics - [$($Matches['section'])]"
                            $time = $perfBlockTime
                            # Falls through to create an entry below
                        } elseif ($inPerfBlock) {
                            # Performance Metrics detail line — append to previous section entry
                            if ($entries.Count -gt 0) {
                                $prev = $entries[$entries.Count - 1]
                                $detailText = $ln.Trim()
                                if (-not $prev.FullMessage -or $prev.FullMessage -eq $prev.Message) {
                                    $prev.FullMessage = $prev.Message + "`n" + $detailText
                                } else {
                                    $prev.FullMessage = $prev.FullMessage + "`n" + $detailText
                                }
                                $prev.Text = $prev.FullMessage
                            }
                            $lineNo++; continue
                        }
                    } elseif ($isAdaptor) {
                        $m = $adaptRx.Match($ln)
                        if ($m.Success) {
                            $dtRaw = ($m.Groups['dt'].Value -replace '\s+',' ').Trim()
                            try { $dt = [datetime]::ParseExact($dtRaw, @('ddd MMM d HH:mm:ss yyyy','ddd MMM dd HH:mm:ss yyyy'), [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None); $time = $dt.ToString('yyyy-MM-dd HH:mm:ss') } catch { $time = $m.Groups['dt'].Value }
                            $thread = $m.Groups['tid'].Value
                            $msg    = $m.Groups['msg'].Value.Trim()
                        } else {
                            # Non-timestamped line (e.g. Output=...) — append to previous entry
                            if ($entries.Count -gt 0) {
                                $prev = $entries[$entries.Count - 1]
                                if (-not $prev.FullMessage) { $prev.FullMessage = $prev.Message }
                                $prev.FullMessage = $prev.FullMessage + "`n" + $ln.TrimEnd()
                                $prev.Text = $prev.FullMessage
                                # Upgrade previous entry to Error if continuation has error indicators
                                if ($prev.TypeLabel -ne 'Error' -and (
                                    $ln -match '(?i)\b(error|fail(ed|ure)?|exception)\b' -or
                                    $ln -match '(?i)HRESULT 0x[89a-fA-F]' -or
                                    $ln -match '"Status"\s*:\s*[45]\d{2}' -or
                                    $ln -match '"HResult"\s*:\s*"0x[89a-fA-F]' -or
                                    $ln -match '(?i)\bnot applicable\b' -or
                                    $ln -match '(?i)\bSkipping\b')) {
                                    $prev.TypeLabel = 'Error'
                                    $prev.StatusBg  = '#FDECEA'
                                    $prev.StatusFg  = '#C62828'
                                }
                            }
                            $lineNo++; continue
                        }
                    } elseif ($isEpmSvc) {
                        $m = $epmRx.Match($ln)
                        if ($m.Success) {
                            try { $dt = [datetime]::ParseExact($m.Groups['dt'].Value, @('yyyy-MM-dd h:mm:ss tt','yyyy-MM-dd hh:mm:ss tt'), [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None); $time = $dt.ToString('yyyy-MM-dd HH:mm:ss') } catch { $time = $m.Groups['dt'].Value }
                            $typeLabel = switch ($m.Groups['lvl'].Value) { 'Information'{'Info'} 'Warning'{'Warning'} 'Error'{'Error'} 'Verbose'{'Verbose'} default{$m.Groups['lvl'].Value} }
                            $thread = $m.Groups['tid'].Value
                            $msg    = $m.Groups['msg'].Value.Trim()
                        } else {
                            # Continuation line (e.g. stack trace) — append to previous entry
                            if ($entries.Count -gt 0) {
                                $prev = $entries[$entries.Count - 1]
                                if (-not $prev.FullMessage) {
                                    $prev.FullMessage = $prev.Message
                                }
                                $prev.FullMessage = $prev.FullMessage + "`n" + $ln.TrimEnd()
                                $prev.Text = $prev.FullMessage
                            }
                            $lineNo++; continue
                        }
                    }

                    # Fallback severity inference for any format when type is still empty
                    if ($typeLabel -eq '') {
                        if ($msg -match '(?i)\b(error|fail(ed|ure)?|exception)\b' -or
                            $msg -match '(?i)HRESULT 0x[89a-fA-F]' -or
                            $msg -match 'MI_Result 0x[1-9a-fA-F]' -or
                            $msg -match '"Status"\s*:\s*[45]\d{2}' -or
                            $msg -match '"HResult"\s*:\s*"0x[89a-fA-F]' -or
                            $msg -match '(?i)\bnot applicable\b' -or
                            $msg -match '(?i)\bSkipping\b') {
                            $typeLabel = 'Error'
                        } elseif ($msg -match '(?i)\b(warn|warning)\b') {
                            $typeLabel = 'Warning'
                        } else {
                            $typeLabel = 'Info'
                        }
                    }

                    $sBg = '#F3F3F3'; $sFg = '#555555'
                    switch ($typeLabel) {
                        'Error'   { $sBg = '#FDECEA'; $sFg = '#C62828' }
                        'Warning' { $sBg = '#FFF9C4'; $sFg = '#F57F17' }
                        'Info'    { $sBg = '#E6F4EA'; $sFg = '#1E7E34' }
                        'Verbose' { $sBg = '#E3F2FD'; $sFg = '#1565C0' }
                    }

                    # Build FullMessage — pretty-print embedded JSON if present
                    $fullMsg = $msg
                    if ($msg -match '(?<pre>^[^{]*?)(?<json>\{.+\})\s*$') {
                        try {
                            $pretty = $Matches['json'] | ConvertFrom-Json | ConvertTo-Json -Depth 20
                            $fullMsg = $Matches['pre'].TrimEnd() + "`n" + $pretty
                        } catch { }
                    }

                    # Truncate Message column for readability
                    $displayMsg = if ($msg.Length -gt 150) { $msg.Substring(0, 150) + ' ...' } else { $msg }

                    $entries.Add([PSCustomObject]@{
                        LineNo    = $lineNo; Time = $time; TypeLabel = $typeLabel
                        StatusBg  = $sBg; StatusFg = $sFg
                        Component = $comp;  Thread = $thread; Message = $displayMsg; Text = $msg
                        FullMessage = $fullMsg
                    }) | Out-Null
                    $lineNo++
                }
            }

            # Return everything the UI thread needs
            [PSCustomObject]@{
                Entries      = $entries
                FileName     = $fi.Name
                SizeTxt      = $sizeTxt
                LastModified = $fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm')
                IsCmTrace    = $isCmTrace
                IsHarvester  = $isHarvester
                IsAdaptor    = $isAdaptor
                IsEpmSvc     = $isEpmSvc
                TailMode     = $tailMode
            }
        }

        # Create a fresh runspace so the script has a full PS engine
        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $rs.ApartmentState = 'STA'
        $rs.ThreadOptions  = 'ReuseThread'
        $rs.Open()

        $ps = [System.Management.Automation.PowerShell]::Create()
        $ps.Runspace = $rs
        $null = $ps.AddScript($parseScript).AddArgument($path).AddArgument([bool]$tailMode.IsChecked)

        # Store in Script: scope — the only scope guaranteed visible inside
        # a DispatcherTimer Tick handler (Add-Member on $sender is .NET-only,
        # closure capture is unreliable across nested scriptblocks).
        $Script:_ulv_ps          = $ps
        $Script:_ulv_rs          = $rs
        $Script:_ulv_asyncResult = $ps.BeginInvoke()

        # UI controls needed inside the tick — also stored in Script: for reliability
        $Script:_ulv_ui_lineList       = $lineList
        $Script:_ulv_ui_sumFile        = $sumFile
        $Script:_ulv_ui_sumLines       = $sumLines
        $Script:_ulv_ui_sumSize        = $sumSize
        $Script:_ulv_ui_sumModified    = $sumModified
        $Script:_ulv_ui_sumHits        = $sumHits
        $Script:_ulv_ui_statusBar      = $statusBar
        $Script:_ulv_ui_windowTitle    = $windowTitle
        $Script:_ulv_ui_loadingOverlay = $Script:_ulv_loadingOverlay
        $Script:_ulv_ui_copyLineBtn    = $copyLineBtn
        $Script:_ulv_ui_toolBtn        = $logOpenToolBtn
        $Script:_ulv_ui_folderBtn      = $openFolderBtn
        $Script:_ulv_ui_searchBox      = $searchBox

        # ── Poll on a DispatcherTimer — UI thread stays free to animate ────────
        $timer = [System.Windows.Threading.DispatcherTimer]::new()
        $Script:_ulv_timer = $timer
        $timer.Interval = [timespan]::FromMilliseconds(100)

        $timer.Add_Tick({
            if (-not $Script:_ulv_asyncResult.IsCompleted) { return }
            $Script:_ulv_timer.Stop()

            try {
                $results = $Script:_ulv_ps.EndInvoke($Script:_ulv_asyncResult)
                if ($Script:_ulv_ps.HadErrors) { throw $Script:_ulv_ps.Streams.Error[0].Exception }

                $r            = $results[0]
                $entries      = $r.Entries
                $totalEntries = $entries.Count

                $displayEntries = if ($r.TailMode -and $totalEntries -gt 500) {
                    $entries[($totalEntries - 500)..($totalEntries - 1)]
                } else { $entries }

                # Store all parsed entries for filtering
                $Script:_log_tab_allEntries = $displayEntries
                $Script:_log_tab_loaded     = $true

                $shownEntries = $displayEntries.Count
                $formatLabel  = if ($r.IsCmTrace) { 'CMTrace' } elseif ($r.IsHarvester) { 'Harvester' } elseif ($r.IsAdaptor) { 'Adaptor' } elseif ($r.IsEpmSvc) { 'EPM Service' } else { 'Plain text' }
                $entryWord    = if ($r.IsCmTrace -or $r.IsHarvester -or $r.IsAdaptor -or $r.IsEpmSvc) { 'entr' } else { 'line' }

                $Script:_ulv_ui_sumLines.Text    = if ($r.TailMode -and $shownEntries -lt $totalEntries) {
                    "$shownEntries shown / $totalEntries ${entryWord}ies"
                } else {
                    "$totalEntries ${entryWord}$(if ($totalEntries -ne 1) { 'ies' } else { 'y' })"
                }
                $Script:_ulv_win.FindName('SumFile').Text     = $r.FileName
                $Script:_ulv_win.FindName('SumSize').Text     = $r.SizeTxt
                $Script:_ulv_win.FindName('SumModified').Text = $r.LastModified
                $Script:_ulv_win.FindName('WindowTitle').Text = "Endpoint Diagnostics Hub  |  $($r.FileName)"
                $Script:_ulv_ui_statusBar.Text   = "$shownEntries ${entryWord}$(if ($shownEntries -ne 1) { 'ies' } else { 'y' }) loaded  [$formatLabel]."
                $Script:_ulv_ui_copyLineBtn.IsEnabled = $true
                $Script:_ulv_ui_toolBtn.IsEnabled     = $Script:_ulv_hasCmTrace
                $Script:_ulv_ui_folderBtn.IsEnabled   = $true

                # Apply filters (populates the ListView)
                & $applyLogFilters

                if ($Script:_ulv_ui_lineList.Items.Count -gt 0) {
                    $lastItem = $Script:_ulv_ui_lineList.Items[$Script:_ulv_ui_lineList.Items.Count - 1]
                    $Script:_ulv_ui_lineList.SelectedItem = $lastItem
                    $Script:_ulv_ui_lineList.ScrollIntoView($lastItem)
                }
            }
            catch {
                $Script:_ulv_ui_statusBar.Text = "Error reading file: $($_.Exception.Message)"
            }
            finally {
                $Script:_ulv_ui_loadingOverlay.Visibility = 'Collapsed'
                & $stopLogSpinner
                $Script:_ulv_ps.Dispose()
                $Script:_ulv_rs.Dispose()
                $Script:_ulv_ps          = $null
                $Script:_ulv_rs          = $null
                $Script:_ulv_asyncResult = $null
            }
        })

        $timer.Start()
    }

    # ── Log Viewer: filter helper ─────────────────────────────────────────────
    $Script:_log_tab_allEntries = @()
    $Script:_log_tab_loaded     = $false

    $applyLogFilters = {
        if (-not $Script:_log_tab_loaded) { return }
        $Script:_ulv_lineList.Items.Clear()
        $selLevel = ($logFilterLevel.SelectedItem).Content
        $kw       = $searchBox.Text.Trim()
        $fromDate = $logFilterFrom.SelectedDate
        $toDate   = $logFilterTo.SelectedDate
        $filtered = $Script:_log_tab_allEntries
        if ($selLevel -ne 'All') {
            $filtered = @($filtered | Where-Object { $_.TypeLabel -eq $selLevel })
        }
        if ($fromDate) {
            $fromDt = [datetime]$fromDate
            $filtered = @($filtered | Where-Object {
                if ($_.Time -and $_.Time -ne '') {
                    try { [datetime]::Parse($_.Time) -ge $fromDt } catch { $true }
                } else { $true }
            })
        }
        if ($toDate) {
            $toDt = ([datetime]$toDate).Date.AddDays(1)
            $filtered = @($filtered | Where-Object {
                if ($_.Time -and $_.Time -ne '') {
                    try { [datetime]::Parse($_.Time) -lt $toDt } catch { $true }
                } else { $true }
            })
        }
        if ($kw -ne '') {
            $filtered = @($filtered | Where-Object { $_.Message -like "*$kw*" -or $_.Component -like "*$kw*" })
        }
        # Group consecutive identical entries
        $totalBeforeGroup = @($filtered).Count
        $grouped = [System.Collections.Generic.List[PSCustomObject]]::new()
        foreach ($entry in $filtered) {
            $key = "$($entry.TypeLabel)|$($entry.Component)|$($entry.Message)"
            $prev = if ($grouped.Count -gt 0) { $grouped[$grouped.Count - 1] } else { $null }
            if ($prev -and $prev._groupKey -eq $key) {
                $prev._repeatTimes.Add($entry.Time)
            } else {
                $clone = $entry.PSObject.Copy()
                $clone | Add-Member -NotePropertyName _groupKey    -NotePropertyValue $key -Force
                $clone | Add-Member -NotePropertyName _repeatTimes -NotePropertyValue ([System.Collections.Generic.List[string]]::new()) -Force
                $grouped.Add($clone)
            }
        }
        foreach ($row in $grouped) {
            $repeatCount = $row._repeatTimes.Count
            $row | Add-Member -NotePropertyName RepeatBadge      -NotePropertyValue "x$($repeatCount + 1)" -Force
            $row | Add-Member -NotePropertyName RepeatBadgeVis   -NotePropertyValue $(if ($repeatCount -gt 0) { 'Visible' } else { 'Collapsed' }) -Force
            $row | Add-Member -NotePropertyName RepeatSectionVis -NotePropertyValue $(if ($repeatCount -gt 0) { 'Visible' } else { 'Collapsed' }) -Force
            if ($repeatCount -gt 0) {
                $allTimes = @($row.Time) + @($row._repeatTimes)
                $row | Add-Member -NotePropertyName RepeatTimestamps -NotePropertyValue ($allTimes -join '  |  ') -Force
            } else {
                $row | Add-Member -NotePropertyName RepeatTimestamps -NotePropertyValue '' -Force
            }
            $Script:_ulv_lineList.Items.Add($row) | Out-Null
        }
        $count = $Script:_ulv_lineList.Items.Count
        $collapsed = $totalBeforeGroup - $count
        $sumHits.Text = "$count"
        $statusText = "$count item(s) shown."
        if ($collapsed -gt 0) { $statusText += " ($collapsed repeated item(s) grouped)" }
        $Script:_ulv_statusBar.Text = $statusText
    }

    # ── TAB 1: Toolbox — populate launcher tiles ────────────────────────────────
    $tbxRegistryPanel    = $window.FindName('TbxRegistryPanel')
    $tbxMmcPanel         = $window.FindName('TbxMmcPanel')
    $tbxScriptsPanel     = $window.FindName('TbxScriptsPanel')
    $tbxToolsPanel       = $window.FindName('TbxToolsPanel')
    $tbxMaintenancePanel = $window.FindName('TbxMaintenancePanel')
    $tbxServicesPanel    = $window.FindName('TbxServicesPanel')

    # ── Windows Services section ────────────────────────────────────────────────
    # Builds one service row per definition: Name | Status | Startup Type | Restart
    $svcBc = [System.Windows.Media.BrushConverter]::new()

    # Load monitored services from config.json (fall back to defaults if missing)
    $svcCfgPath = Join-Path $Script:RootPath 'config.json'
    $svcDefs = @()
    if (Test-Path -LiteralPath $svcCfgPath) {
        $svcCfgData = Get-Content -LiteralPath $svcCfgPath -Raw | ConvertFrom-Json
        if ($svcCfgData.monitoredServices) {
            $svcDefs = @($svcCfgData.monitoredServices | ForEach-Object {
                @{ DisplayName = $_.displayName; ServiceName = $_.serviceName; Recommended = $_.recommended }
            })
        }
    }
    if ($svcDefs.Count -eq 0) {
        $svcDefs = @(
            @{ DisplayName = 'Intune Management Extension'; ServiceName = 'IntuneManagementExtension'; Recommended = 'Automatic' }
        )
    }

    # Helper — returns detailed startup type (e.g. "Automatic (Delayed Start)", "Manual (Trigger Start)")
    $script:_getDetailedStartType = {
        param([string]$ServiceName)
        $svc = Get-Service -Name $ServiceName -ErrorAction Stop
        $base = $svc.StartType.ToString()
        $regPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$ServiceName"
        $suffix = @()
        if ($base -eq 'Automatic') {
            try {
                $delayed = (Get-ItemProperty -Path $regPath -Name 'DelayedAutostart' -ErrorAction SilentlyContinue).DelayedAutostart
                if ($delayed -eq 1) { $suffix += 'Delayed Start' }
            } catch {}
        }
        try {
            if (Test-Path "$regPath\TriggerInfo") { $suffix += 'Trigger Start' }
        } catch {}
        if ($suffix.Count -gt 0) { return "$base ($($suffix -join ', '))" }
        return $base
    }

    # Refresh helper — reads ServiceName from row.Tag, updates UI elements by name
    $script:_refreshServiceRow = {
        param([System.Windows.Controls.Border]$Row)
        $svcName     = $Row.Tag.ServiceName
        $recommended = $Row.Tag.Recommended
        $grid        = $Row.Child
        $nameSp      = $grid.Children[0]  # StackPanel in column 0
        $statusBadge = $grid.Children[1]  # Border in column 1
        $statusText  = $statusBadge.Child  # TextBlock inside Border
        $startupText = $grid.Children[2]  # TextBlock in column 2
        $restartBtn  = $grid.Children[3]  # Button in column 3
        $bc          = [System.Windows.Media.BrushConverter]::new()

        # Find the warning icon in the name StackPanel (child after infoIcon)
        $warnIcon = $null
        foreach ($child in $nameSp.Children) {
            if ($child -is [System.Windows.Controls.Border] -and $child.ToolTip -eq 'Startup type does not match recommendation') {
                $warnIcon = $child
                break
            }
        }

        try {
            $svc = Get-Service -Name $svcName -ErrorAction Stop
            $statusText.Text = $svc.Status.ToString()
            if ($svc.Status -eq 'Running') {
                $statusBadge.Background = $bc.ConvertFromString('#E8F5E9')
                $statusText.Foreground  = $bc.ConvertFromString('#2E7D32')
            } elseif ($svc.Status -eq 'Stopped') {
                $statusBadge.Background = $bc.ConvertFromString('#FFEBEE')
                $statusText.Foreground  = $bc.ConvertFromString('#C62828')
            } else {
                $statusBadge.Background = $bc.ConvertFromString('#FFF8E1')
                $statusText.Foreground  = $bc.ConvertFromString('#F57F17')
            }
            $detailedType          = (& $script:_getDetailedStartType $svcName)
            $startupText.Text      = $detailedType
            $restartBtn.IsEnabled  = $true
            $restartBtn.Background = $bc.ConvertFromString('#0067C0')

            # Toggle warning icon based on recommendation match
            if ($warnIcon -and $recommended) {
                $match = $detailedType.StartsWith($recommended, [System.StringComparison]::OrdinalIgnoreCase)
                $warnIcon.Visibility = if ($match) {
                    [System.Windows.Visibility]::Collapsed
                } else {
                    [System.Windows.Visibility]::Visible
                }
            }
        } catch {
            $statusText.Text        = 'Not Installed'
            $statusBadge.Background = $bc.ConvertFromString('#F5F5F5')
            $statusText.Foreground  = $bc.ConvertFromString('#999')
            $startupText.Text       = '—'
            $restartBtn.IsEnabled   = $false
            $restartBtn.Background  = $bc.ConvertFromString('#CCCCCC')
        }
    }

    # Re-read config.json recommendations and refresh all service warning icons
    $script:_refreshServiceWarnings = {
        $cfgPath = Join-Path $Script:RootPath 'config.json'
        $recMap  = @{}
        if (Test-Path -LiteralPath $cfgPath) {
            $cfg = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
            if ($cfg.monitoredServices) {
                foreach ($ms in $cfg.monitoredServices) {
                    $recMap[$ms.serviceName] = $ms.recommended
                }
            }
        }
        foreach ($row in $tbxServicesPanel.Children) {
            if ($row -is [System.Windows.Controls.Border] -and $row.Tag) {
                $svcName = $row.Tag.ServiceName
                if ($recMap.ContainsKey($svcName)) {
                    $row.Tag.Recommended = $recMap[$svcName]
                }
                & $script:_refreshServiceRow $row
            }
        }
    }

    foreach ($svcDef in $svcDefs) {
        $row = [System.Windows.Controls.Border]::new()
        $row.Background      = $svcBc.ConvertFromString('#F7F9FC')
        $row.BorderBrush     = $svcBc.ConvertFromString('#E0E4EA')
        $row.BorderThickness = [System.Windows.Thickness]::new(1)
        $row.CornerRadius    = [System.Windows.CornerRadius]::new(3)
        $row.Padding         = [System.Windows.Thickness]::new(12, 6, 12, 6)
        $row.Margin          = [System.Windows.Thickness]::new(0, 0, 0, 4)
        $row.Tag             = $svcDef   # Store ServiceName + DisplayName

        $grid = [System.Windows.Controls.Grid]::new()
        $c1 = [System.Windows.Controls.ColumnDefinition]::new(); $c1.Width = [System.Windows.GridLength]::new(2, [System.Windows.GridUnitType]::Star)
        $c2 = [System.Windows.Controls.ColumnDefinition]::new(); $c2.Width = [System.Windows.GridLength]::Auto
        $c3 = [System.Windows.Controls.ColumnDefinition]::new(); $c3.Width = [System.Windows.GridLength]::Auto
        $c4 = [System.Windows.Controls.ColumnDefinition]::new(); $c4.Width = [System.Windows.GridLength]::Auto
        $grid.ColumnDefinitions.Add($c1); $grid.ColumnDefinitions.Add($c2)
        $grid.ColumnDefinitions.Add($c3); $grid.ColumnDefinitions.Add($c4)

        # Name + ⓘ info icon (column 0)
        $nameSp = [System.Windows.Controls.StackPanel]::new()
        $nameSp.Orientation     = [System.Windows.Controls.Orientation]::Horizontal
        $nameSp.VerticalAlignment = [System.Windows.VerticalAlignment]::Center

        $nameText = [System.Windows.Controls.TextBlock]::new()
        $nameText.Text       = $svcDef.DisplayName
        $nameText.FontSize   = 12
        $nameText.FontWeight = [System.Windows.FontWeights]::SemiBold
        $nameText.Foreground = $svcBc.ConvertFromString('#1A1A2E')
        [void]$nameSp.Children.Add($nameText)

        # ⓘ info icon — toggles an inline Popup on click
        $infoIcon = [System.Windows.Controls.Border]::new()
        $infoIcon.Width        = 16
        $infoIcon.Height       = 16
        $infoIcon.CornerRadius = [System.Windows.CornerRadius]::new(8)
        $infoIcon.Background   = $svcBc.ConvertFromString('#0067C0')
        $infoIcon.Margin       = [System.Windows.Thickness]::new(6, 0, 0, 0)
        $infoIcon.Cursor       = [System.Windows.Input.Cursors]::Hand
        $infoIcon.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $infoIcon.ToolTip      = 'Service details'
        $infoLetter = [System.Windows.Controls.TextBlock]::new()
        $infoLetter.Text                = 'i'
        $infoLetter.FontSize            = 10
        $infoLetter.FontWeight          = [System.Windows.FontWeights]::Bold
        $infoLetter.FontStyle           = [System.Windows.FontStyles]::Italic
        $infoLetter.Foreground          = [System.Windows.Media.Brushes]::White
        $infoLetter.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $infoLetter.VerticalAlignment   = [System.Windows.VerticalAlignment]::Center
        $infoIcon.Child = $infoLetter
        [void]$nameSp.Children.Add($infoIcon)

        # ⚠ warning icon — shown when startup type doesn't match recommendation
        $warnIcon = [System.Windows.Controls.Border]::new()
        $warnIcon.Width             = 16
        $warnIcon.Height            = 16
        $warnIcon.CornerRadius      = [System.Windows.CornerRadius]::new(8)
        $warnIcon.Background        = $svcBc.ConvertFromString('#E65100')
        $warnIcon.Margin            = [System.Windows.Thickness]::new(4, 0, 0, 0)
        $warnIcon.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $warnIcon.Visibility        = [System.Windows.Visibility]::Collapsed
        $warnIcon.ToolTip           = 'Startup type does not match recommendation'
        $warnLetter = [System.Windows.Controls.TextBlock]::new()
        $warnLetter.Text                = [string][char]0x21
        $warnLetter.FontSize            = 10
        $warnLetter.FontWeight          = [System.Windows.FontWeights]::Bold
        $warnLetter.Foreground          = [System.Windows.Media.Brushes]::White
        $warnLetter.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $warnLetter.VerticalAlignment   = [System.Windows.VerticalAlignment]::Center
        $warnIcon.Child = $warnLetter
        [void]$nameSp.Children.Add($warnIcon)

        # WPF Popup for service details (anchored to the ⓘ icon)
        $svcPopup = [System.Windows.Controls.Primitives.Popup]::new()
        $svcPopup.PlacementTarget = $infoIcon
        $svcPopup.Placement       = [System.Windows.Controls.Primitives.PlacementMode]::Bottom
        $svcPopup.StaysOpen       = $false
        $svcPopup.AllowsTransparency = $true
        $svcPopup.HorizontalOffset   = -10

        $popupBorder = [System.Windows.Controls.Border]::new()
        $popupBorder.Background      = [System.Windows.Media.Brushes]::White
        $popupBorder.BorderBrush     = $svcBc.ConvertFromString('#D0D0D0')
        $popupBorder.BorderThickness = [System.Windows.Thickness]::new(1)
        $popupBorder.CornerRadius    = [System.Windows.CornerRadius]::new(6)
        $popupBorder.Padding         = [System.Windows.Thickness]::new(0)
        $popupBorder.MinWidth        = 380
        $popupBorder.MaxWidth        = 480

        $effect = [System.Windows.Media.Effects.DropShadowEffect]::new()
        $effect.BlurRadius   = 12
        $effect.ShadowDepth  = 3
        $effect.Opacity      = 0.2
        $popupBorder.Effect  = $effect

        # Popup content panel (populated on open)
        $popupContent = [System.Windows.Controls.StackPanel]::new()

        # Popup header
        $popupHeader = [System.Windows.Controls.Border]::new()
        $popupHeader.Background  = $svcBc.ConvertFromString('#0A2E5E')
        $popupHeader.Padding     = [System.Windows.Thickness]::new(12, 8, 12, 8)
        $popupHeader.CornerRadius = [System.Windows.CornerRadius]::new(6, 6, 0, 0)
        $popupHeaderTb = [System.Windows.Controls.TextBlock]::new()
        $popupHeaderTb.Text       = $svcDef.DisplayName
        $popupHeaderTb.Foreground = [System.Windows.Media.Brushes]::White
        $popupHeaderTb.FontSize   = 12
        $popupHeaderTb.FontWeight = [System.Windows.FontWeights]::SemiBold
        $popupHeader.Child = $popupHeaderTb
        [void]$popupContent.Children.Add($popupHeader)

        # Popup body (placeholder — filled on open)
        $popupBody = [System.Windows.Controls.StackPanel]::new()
        $popupBody.Margin = [System.Windows.Thickness]::new(12, 8, 12, 10)
        [void]$popupContent.Children.Add($popupBody)

        $popupBorder.Child  = $popupContent
        $svcPopup.Child     = $popupBorder

        # Store popup + body on the info icon Tag for the click handler
        $infoIcon.Tag = @{ Popup = $svcPopup; Body = $popupBody; SvcDef = $svcDef }

        $infoIcon.Add_MouseLeftButtonUp({
            $tag     = $this.Tag
            $pop     = $tag.Popup
            $body    = $tag.Body
            $svcName = $tag.SvcDef.ServiceName
            $bc      = [System.Windows.Media.BrushConverter]::new()

            # Clear previous content
            $body.Children.Clear()

            $addRow = {
                param([string]$Label, [string]$Value, [System.Windows.Controls.StackPanel]$Panel)
                $rp = [System.Windows.Controls.DockPanel]::new()
                $rp.Margin = [System.Windows.Thickness]::new(0, 3, 0, 3)

                $lbl = [System.Windows.Controls.TextBlock]::new()
                $lbl.Text       = $Label
                $lbl.FontSize   = 11
                $lbl.FontWeight = [System.Windows.FontWeights]::SemiBold
                $lbl.Foreground = $bc.ConvertFromString('#555')
                $lbl.Width      = 110
                [System.Windows.Controls.DockPanel]::SetDock($lbl, [System.Windows.Controls.Dock]::Left)

                $val = [System.Windows.Controls.TextBlock]::new()
                $val.Text         = $Value
                $val.FontSize     = 11
                $val.Foreground   = $bc.ConvertFromString('#1A1A2E')
                $val.TextWrapping = [System.Windows.TextWrapping]::Wrap

                [void]$rp.Children.Add($lbl)
                [void]$rp.Children.Add($val)
                [void]$Panel.Children.Add($rp)

                # Separator
                $sep = [System.Windows.Controls.Border]::new()
                $sep.BorderBrush     = $bc.ConvertFromString('#F0F0F0')
                $sep.BorderThickness = [System.Windows.Thickness]::new(0, 0, 0, 1)
                $sep.Margin          = [System.Windows.Thickness]::new(0, 0, 0, 0)
                [void]$Panel.Children.Add($sep)
            }

            try {
                $svc = Get-Service -Name $svcName -ErrorAction Stop
                & $addRow 'Status'       $svc.Status.ToString()           $body
                $detailedType = (& $script:_getDetailedStartType $svcName)
                & $addRow 'Start Type'   $detailedType                     $body

                # Recommended startup type from Microsoft
                $recommended = $tag.SvcDef.Recommended
                if ($recommended) {
                    $match = $detailedType.StartsWith($recommended, [System.StringComparison]::OrdinalIgnoreCase)
                    & $addRow 'Recommended' $recommended $body
                    # Color the recommendation row
                    $recPanel = $body.Children[$body.Children.Count - 2]  # the DockPanel before separator
                    $recVal   = $recPanel.Children[1]
                    if ($match) {
                        $recVal.Foreground = $bc.ConvertFromString('#2E7D32')
                        $recVal.Text       = "$recommended  " + [char]0x2714  # ✔
                    } else {
                        $recVal.Foreground = $bc.ConvertFromString('#E65100')
                        $recVal.Text       = "$recommended  " + [char]0x26A0  # ⚠
                    }
                }
                & $addRow 'Can Stop'     $svc.CanStop.ToString()          $body

                try {
                    $wmi = Get-CimInstance -ClassName Win32_Service -Filter "Name='$svcName'" -ErrorAction Stop
                    if ($wmi.PathName)    { & $addRow 'Executable'  $wmi.PathName    $body }
                    if ($wmi.StartName)   { & $addRow 'Log On As'   $wmi.StartName   $body }
                    if ($wmi.Description) { & $addRow 'Description' $wmi.Description $body }
                    if ($wmi.ProcessId -and $wmi.ProcessId -ne 0) {
                        & $addRow 'Process ID' $wmi.ProcessId.ToString() $body
                        try {
                            $proc = Get-Process -Id $wmi.ProcessId -ErrorAction Stop
                            if ($proc.StartTime) {
                                $uptime = (Get-Date) - $proc.StartTime
                                $parts  = @()
                                if ($uptime.Days -gt 0)    { $parts += "$($uptime.Days)d" }
                                if ($uptime.Hours -gt 0)   { $parts += "$($uptime.Hours)h" }
                                if ($uptime.Minutes -gt 0) { $parts += "$($uptime.Minutes)m" }
                                $parts += "$($uptime.Seconds)s"
                                $since = $proc.StartTime.ToString('yyyy-MM-dd HH:mm:ss')
                                & $addRow 'Running Since' "$since  ($($parts -join ' '))" $body
                            }
                        } catch {}
                    }
                } catch {}

                $deps = $svc.DependentServices
                if ($deps -and $deps.Count -gt 0) {
                    $depNames = ($deps | ForEach-Object { "$($_.DisplayName) ($($_.Status))" }) -join ', '
                    & $addRow 'Dependents' $depNames $body
                }
                $reqs = $svc.ServicesDependedOn
                if ($reqs -and $reqs.Count -gt 0) {
                    $reqNames = ($reqs | ForEach-Object { "$($_.DisplayName) ($($_.Status))" }) -join ', '
                    & $addRow 'Depends On' $reqNames $body
                }
            } catch {
                & $addRow 'Error' "Service not found: $svcName" $body
            }

            $pop.IsOpen = $true
        })

        [void]$nameSp.Children.Add($svcPopup)
        [System.Windows.Controls.Grid]::SetColumn($nameSp, 0)
        $grid.Children.Add($nameSp) | Out-Null

        # Status badge (column 1)
        $statusBadge = [System.Windows.Controls.Border]::new()
        $statusBadge.CornerRadius      = [System.Windows.CornerRadius]::new(3)
        $statusBadge.Padding           = [System.Windows.Thickness]::new(8, 2, 8, 2)
        $statusBadge.Margin            = [System.Windows.Thickness]::new(10, 0, 10, 0)
        $statusBadge.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $statusText = [System.Windows.Controls.TextBlock]::new()
        $statusText.FontSize   = 10.5
        $statusText.FontWeight = [System.Windows.FontWeights]::SemiBold
        $statusBadge.Child     = $statusText
        [System.Windows.Controls.Grid]::SetColumn($statusBadge, 1)
        $grid.Children.Add($statusBadge) | Out-Null

        # Startup type (column 2)
        $startupText = [System.Windows.Controls.TextBlock]::new()
        $startupText.FontSize          = 10.5
        $startupText.Foreground        = $svcBc.ConvertFromString('#888')
        $startupText.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $startupText.Margin            = [System.Windows.Thickness]::new(0, 0, 10, 0)
        [System.Windows.Controls.Grid]::SetColumn($startupText, 2)
        $grid.Children.Add($startupText) | Out-Null

        # Restart button (column 3) — Style 3: flat icon, no border
        $restartBtn = [System.Windows.Controls.Button]::new()
        $iconTb = [System.Windows.Controls.TextBlock]::new()
        $iconTb.Text     = [string][char]0x21BB  # ↻
        $iconTb.FontSize = 28
        $restartBtn.Content         = $iconTb
        $restartBtn.Padding         = [System.Windows.Thickness]::new(4, 0, 4, 0)
        $restartBtn.Cursor          = [System.Windows.Input.Cursors]::Hand
        $restartBtn.Foreground      = $svcBc.ConvertFromString('#0067C0')
        $restartBtn.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $restartBtn.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $restartBtn.HorizontalContentAlignment = [System.Windows.HorizontalAlignment]::Center
        $restartBtn.VerticalContentAlignment   = [System.Windows.VerticalAlignment]::Center
        $restartBtn.ToolTip         = 'Restart service'
        # Strip default chrome so the button is truly transparent
        $flatXaml = @"
<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                 TargetType="Button">
    <Border Background="Transparent" Padding="{TemplateBinding Padding}">
        <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
</ControlTemplate>
"@
        $restartBtn.Template = [System.Windows.Markup.XamlReader]::Parse($flatXaml)
        [System.Windows.Controls.Grid]::SetColumn($restartBtn, 3)
        $grid.Children.Add($restartBtn) | Out-Null

        $row.Child = $grid

        # Initial status
        & $script:_refreshServiceRow $row

        # Restart click — read context from the row's Tag, no closures needed
        $restartBtn.Tag = $row
        $restartBtn.Add_Click({
            $clickedRow  = $this.Tag
            $svcInfo     = $clickedRow.Tag
            Show-WpfProgress `
                -Title          "Restart $($svcInfo.DisplayName)" `
                -SuccessMessage "$($svcInfo.DisplayName) restarted successfully." `
                -Variables      @{ serviceName = $svcInfo.ServiceName } `
                -Stages         @(
                    @{ Label = 'Stopping service...'; Weight = 50 },
                    @{ Label = 'Starting service...'; Weight = 50 }
                ) `
                -ScriptBlock {
                    $result = @{ Success = $false; Error = '' }
                    try {
                        $sharedState.StageIndex = 0
                        Stop-Service -Name $serviceName -Force -ErrorAction Stop
                        $sharedState.StageIndex = 1
                        Start-Service -Name $serviceName -ErrorAction Stop
                        $result.Success = $true
                    } catch {
                        $result.Error = "Make sure you are running as Administrator.`n`n$($_.Exception.Message)"
                    }
                    return $result
                }
            & $script:_refreshServiceRow $clickedRow
        })

        $tbxServicesPanel.Children.Add($row) | Out-Null
    }



    $tbxBc = [System.Windows.Media.BrushConverter]::new()
    $makeTile = {
        param([string]$Label, [string]$Desc, [scriptblock]$Action)
        $border = [System.Windows.Controls.Border]::new()
        $border.Background      = $tbxBc.ConvertFromString('#F7F9FC')
        $border.BorderBrush     = $tbxBc.ConvertFromString('#E0E4EA')
        $border.BorderThickness = [System.Windows.Thickness]::new(1)
        $border.CornerRadius    = [System.Windows.CornerRadius]::new(3)
        $border.Padding         = [System.Windows.Thickness]::new(12, 8, 12, 8)
        $border.Margin          = [System.Windows.Thickness]::new(0, 0, 0, 4)
        $border.Cursor          = [System.Windows.Input.Cursors]::Hand

        $sp = [System.Windows.Controls.StackPanel]::new()
        $sp.Orientation = [System.Windows.Controls.Orientation]::Horizontal

        $arrow = [System.Windows.Controls.TextBlock]::new()
        $arrow.Text              = [char]0x25B6   # ▶
        $arrow.FontSize          = 9
        $arrow.Foreground        = $tbxBc.ConvertFromString('#0067C0')
        $arrow.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $arrow.Margin            = [System.Windows.Thickness]::new(0, 0, 8, 0)
        [void]$sp.Children.Add($arrow)

        $textSp = [System.Windows.Controls.StackPanel]::new()
        $lbl = [System.Windows.Controls.TextBlock]::new()
        $lbl.Text       = $Label
        $lbl.FontSize   = 12
        $lbl.FontWeight = [System.Windows.FontWeights]::SemiBold
        $lbl.Foreground = $tbxBc.ConvertFromString('#1A1A2E')
        [void]$textSp.Children.Add($lbl)

        if ($Desc -ne '') {
            $sub = [System.Windows.Controls.TextBlock]::new()
            $sub.Text         = $Desc
            $sub.FontSize     = 10.5
            $sub.Foreground   = $tbxBc.ConvertFromString('#888')
            $sub.TextWrapping = [System.Windows.TextWrapping]::Wrap
            [void]$textSp.Children.Add($sub)
        }
        [void]$sp.Children.Add($textSp)
        $border.Child = $sp

        # Hover effect
        $capBg = $border.Background
        $hoverBg = $tbxBc.ConvertFromString('#E8EEF6')
        $border.Add_MouseEnter({ $this.Background = $hoverBg }.GetNewClosure())
        $border.Add_MouseLeave({ $this.Background = $capBg }.GetNewClosure())

        # Click
        $capAction = $Action
        $border.Add_MouseLeftButtonUp({ try { & $capAction } catch { Show-WpfDialog -Heading 'Error' -Message $_.Exception.Message -Type 'Error' } }.GetNewClosure())
        return $border
    }

    # ── Grid layout helper ──────────────────────────────────────────────────────
    # Arranges tiles in a 3-column grid.  The last (possibly incomplete) row
    # stretches its items to fill the full width:
    #   3 items → each 1/3    |  2 items → each 1/2    |  1 item → full width
    # Internally uses a 6-column Grid (LCM of 1,2,3) with column-spanning.
    $layoutTilesAsGrid = {
        param([System.Windows.Controls.Panel]$Panel, [array]$Tiles)
        $Panel.Children.Clear()
        if ($Tiles.Count -eq 0) { return }

        $maxCols  = 3
        $gridCols = 6
        $totalRows = [math]::Ceiling($Tiles.Count / $maxCols)

        $grid = [System.Windows.Controls.Grid]::new()
        for ($r = 0; $r -lt $totalRows; $r++) {
            $rd = [System.Windows.Controls.RowDefinition]::new()
            $rd.Height = [System.Windows.GridLength]::Auto
            $grid.RowDefinitions.Add($rd)
        }
        for ($c = 0; $c -lt $gridCols; $c++) {
            $cd = [System.Windows.Controls.ColumnDefinition]::new()
            $cd.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
            $grid.ColumnDefinitions.Add($cd)
        }

        for ($i = 0; $i -lt $Tiles.Count; $i++) {
            $tile = $Tiles[$i]
            $row      = [math]::Floor($i / $maxCols)
            $posInRow = $i % $maxCols
            $isLastRow   = ($row -eq ($totalRows - 1))
            $itemsInRow  = if ($isLastRow) { $Tiles.Count - ($row * $maxCols) } else { $maxCols }
            $spanSize    = [int]($gridCols / $itemsInRow)
            $colStart    = $posInRow * $spanSize

            $tile.Margin = [System.Windows.Thickness]::new(2, 2, 2, 2)
            [System.Windows.Controls.Grid]::SetRow($tile, $row)
            [System.Windows.Controls.Grid]::SetColumn($tile, $colStart)
            [System.Windows.Controls.Grid]::SetColumnSpan($tile, $spanSize)
            [void]$grid.Children.Add($tile)
        }
        [void]$Panel.Children.Add($grid)
    }

    # Registry tiles
    & $layoutTilesAsGrid $tbxRegistryPanel @(
        (& $makeTile 'Open Regedit'             'Launch Registry Editor'                          { Invoke-OpenRegedit }),
        (& $makeTile 'PolicyManager'            'HKLM\Software\Microsoft\PolicyManager'           { Invoke-OpenRegedit -KeyPath 'HKEY_LOCAL_MACHINE\Software\Microsoft\PolicyManager' }),
        (& $makeTile 'Enrollments'              'HKLM\Software\Microsoft\Enrollments'             { Invoke-OpenRegedit -KeyPath 'HKEY_LOCAL_MACHINE\Software\Microsoft\Enrollments' }),
        (& $makeTile 'EnterpriseDesktopAppMgmt' 'HKLM\Software\Microsoft\EnterpriseDesktopApp...' { Invoke-OpenRegedit -KeyPath 'HKEY_LOCAL_MACHINE\Software\Microsoft\EnterpriseDesktopAppManagement' }),
        (& $makeTile 'Win32Apps'                'HKLM\SOFTWARE\Microsoft\IME\Win32Apps'           { Invoke-OpenRegedit -KeyPath 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\IntuneManagementExtension\Win32Apps' }),
        (& $makeTile 'WU Appraiser'              'Feature Update Readiness Indicators'             { Invoke-OpenRegedit -KeyPath 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\TargetVersionUpgradeExperienceIndicators' })
    )

    # MMC tiles
    & $layoutTilesAsGrid $tbxMmcPanel @(
        (& $makeTile 'Services'                 'services.msc'   { Invoke-OpenMmc -Snap Services }),
        (& $makeTile 'User Certificates'        'certmgr.msc'    { Invoke-OpenMmc -Snap UserCerts }),
        (& $makeTile 'Machine Certificates'     'certlm.msc'     { Invoke-OpenMmc -Snap MachineCerts }),
        (& $makeTile 'Task Scheduler'           'taskschd.msc'   { Invoke-OpenMmc -Snap TaskScheduler }),
        (& $makeTile 'Computer Management'      'compmgmt.msc'   { Invoke-OpenMmc -Snap ComputerManagement }),
        (& $makeTile 'Local Group Policy'       'gpedit.msc'     { Invoke-OpenMmc -Snap LocalGroupPolicy }),
        (& $makeTile 'Resultant Set of Policies' 'rsop.msc'      { Invoke-OpenMmc -Snap Rsop })
    )

    # Maintenance — flat inline buttons
    $maintDefs = @(
        @{ Label = 'Tool Updates'; Tip = 'Check for updates to custom tools';      Action = { Invoke-ToolUpdateFlow } },
        @{ Label = 'Uninstall Tools'; Tip = 'Remove downloaded scripts and tools'; Action = { Invoke-Cleanup; & $script:_rebuildCustomTiles } },
        @{ Label = 'Settings';    Tip = 'Edit config.json (hashes, log sources)';  Action = {
            Show-SettingsDialog
            try { & $script:_rebuildCustomTiles }      catch {}
            try { & $script:_refreshServiceWarnings }  catch {}
            try { & $script:_rebuildEvtLogNav }        catch {}
        } }
    )
    $mbc = [System.Windows.Media.BrushConverter]::new()
    foreach ($md in $maintDefs) {
        $mbtn = [System.Windows.Controls.Button]::new()
        $mbtn.Content    = $md.Label
        $mbtn.FontSize   = 11
        $mbtn.Padding    = [System.Windows.Thickness]::new(12, 4, 12, 4)
        $mbtn.Margin     = [System.Windows.Thickness]::new(0, 0, 6, 0)
        $mbtn.Cursor     = [System.Windows.Input.Cursors]::Hand
        $mbtn.Background = $mbc.ConvertFromString('#F0F4FA')
        $mbtn.Foreground = $mbc.ConvertFromString('#0067C0')
        $mbtn.BorderBrush     = $mbc.ConvertFromString('#C0CEE0')
        $mbtn.BorderThickness = [System.Windows.Thickness]::new(1)
        $mbtn.ToolTip    = $md.Tip
        $mbtn.Tag        = $md.Action
        $mbtn.Add_Click({ & $this.Tag })
        $tbxMaintenancePanel.Children.Add($mbtn) | Out-Null
    }

    # Built-in tile definitions for Scripts and Tools (recreated on each rebuild)
    $script:_builtInScriptDefs = @(
        @{ Label = 'DO Troubleshooter';                  Desc = 'PSGallery script — diagnoses DO issues';          Action = { Invoke-DeliveryOptimizationTroubleshooter } },
        @{ Label = 'Device Registration Troubleshooter'; Desc = 'DSRegTool — Entra join / hybrid diagnostics';     Action = { Invoke-DSRegTool } },
        @{ Label = 'Intune Connectivity Test';           Desc = 'Tests Intune service endpoint connectivity';      Action = { Invoke-IntuneConnectivityTest } },
        @{ Label = 'Policy Report';                      Desc = 'Generate MDM policy report via IntuneDebug';      Action = { Invoke-GeneratePolicyReport } }
    )
    $script:_builtInToolDefs = @(
        @{ Label = 'SyncMLViewer'; Desc = 'View real-time SyncML/OMA-DM traffic'; Action = { Invoke-SyncMLViewer } },
        @{ Label = 'God Mode';     Desc = 'All Control Panel items in one view';  Action = { Invoke-OpenGodMode } }
    )

    # ── Dynamic tiles from custom tools (config.json → customTools) ──────────
    $script:_rebuildCustomTiles = {
        # Build Scripts tiles (built-in + custom)
        $scriptTiles = @()
        foreach ($def in $script:_builtInScriptDefs) {
            $scriptTiles += (& $makeTile $def.Label $def.Desc $def.Action)
        }
        # Build Tools tiles (built-in + custom)
        $toolTiles = @()
        foreach ($def in $script:_builtInToolDefs) {
            $toolTiles += (& $makeTile $def.Label $def.Desc $def.Action)
        }

        $cfgForToolbox = Join-Path $Script:RootPath 'config.json'
        if (Test-Path -LiteralPath $cfgForToolbox) {
            $tbxCfg = Get-Content -LiteralPath $cfgForToolbox -Raw | ConvertFrom-Json
            if ($tbxCfg.tools.custom) {
                foreach ($ct in $tbxCfg.tools.custom) {
                    $ctName     = $ct.name
                    $ctDesc     = $ct.description
                    $ctCategory = $ct.category
                    $ctSource   = $ct.sourceType
                    $ctFile     = $ct.file
                    $ctScript   = if ($ct.scriptName) { $ct.scriptName } else { '' }
                    $ctHash     = if ($ct.hash) { $ct.hash } else { '' }
                    $ctConfirmed = if ($null -ne $ct.hashConfirmed) { [bool]$ct.hashConfirmed } else { $false }
                    $ctRunMode  = if ($ct.runMode) { $ct.runMode } else { 'Wrapper' }

                    # Build the launch action
                    $launchAction = if ($ctSource -eq 'PSGallery') {
                        $capScript  = $ctScript
                        $capRunMode = $ctRunMode
                        {
                            $scriptPath = Invoke-EnsurePsScript $capScript
                            if ($scriptPath) {
                                if ($capRunMode -eq 'SeparateProcess') {
                                    $safePath = $scriptPath -replace "'", "''"
                                    Start-Process -FilePath 'pwsh.exe' `
                                        -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"& '$safePath'`"" `
                                        -WorkingDirectory (Split-Path $scriptPath -Parent)
                                } else {
                                    Invoke-RunPsScript -Title "$capScript" `
                                        -Variables   @{ scriptPath = $scriptPath } `
                                        -ScriptBlock { & $scriptPath }
                                }
                            }
                        }.GetNewClosure()
                    } else {
                        $capFile      = $ctFile
                        $capName      = $ctName
                        $capHash      = $ctHash
                        $capRoot      = $Script:RootPath
                        $capConfirmed = $ctConfirmed
                        $capRunMode   = $ctRunMode
                        {
                            $binDir  = Join-Path $capRoot 'bin'
                            $target  = Join-Path $binDir $capFile
                            if (-not (Test-Path -LiteralPath $target)) {
                                Show-WpfDialog -Heading 'File not found' `
                                    -Message "'$capFile' not found in bin/.`nRe-download it via Settings > Tools & Scripts." -Type 'Warning'
                                return
                            }
                            # Hash verification for GitHub tools
                            if ($capHash -ne '') {
                                $actualHash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
                                if ($actualHash -ne $capHash) {
                                    Show-WpfDialog -Heading 'Hash mismatch' `
                                        -Message "SHA-256 hash of '$capFile' does not match the expected hash.`n`nExpected: $capHash`nActual  : $actualHash`n`nThe file will not be launched. Re-download it via Settings." -Type 'Error'
                                    return
                                }
                            }
                            # Block launch if hash not yet confirmed by user
                            if (-not $capConfirmed) {
                                $cfgPath = Join-Path $capRoot 'config.json'
                                $liveCfg = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
                                $liveEntry = $liveCfg.tools.custom | Where-Object { $_.name -eq $capName } | Select-Object -First 1
                                $isConfirmed = if ($liveEntry -and $null -ne $liveEntry.hashConfirmed) { [bool]$liveEntry.hashConfirmed } else { $false }
                                if (-not $isConfirmed) {
                                    $liveHash = if ($liveEntry.hash) { $liveEntry.hash } else { 'Not computed' }
                                    $answer = Show-WpfConfirm `
                                        -Heading 'Hash verification required' `
                                        -Message "Before running '$capName' for the first time, please verify that the SHA-256 hash below matches the publisher's expected value.`n`nSHA-256:`n$liveHash`n`nYou can check the hash on the tool's official repository or website. Once you confirm, this prompt will not appear again for this tool.`n`nHave you verified this hash is correct?" `
                                        -YesText 'Yes, I verified it' -NoText 'Cancel'
                                    if ($answer -ne 'Yes') { return }
                                    # Mark as confirmed in config.json
                                    $liveEntry.hashConfirmed = $true
                                    $liveCfg | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $cfgPath -Encoding UTF8
                                    # Also update runtime
                                    $rtEntry = $Script:CustomTools | Where-Object { $_.Name -eq $capName } | Select-Object -First 1
                                    if ($rtEntry) { $rtEntry.HashConfirmed = $true }
                                }
                            }
                            $ext = [System.IO.Path]::GetExtension($capFile).ToLower()
                            if ($ext -eq '.ps1') {
                                if ($capRunMode -eq 'SeparateProcess') {
                                    $safePath = $target -replace "'", "''"
                                    Start-Process -FilePath 'pwsh.exe' `
                                        -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"& '$safePath'`"" `
                                        -WorkingDirectory (Split-Path $target -Parent)
                                } else {
                                    Invoke-RunPsScript -Title "$capName" `
                                        -Variables   @{ scriptPath = $target } `
                                        -ScriptBlock { & $scriptPath }
                                }
                            } else {
                                # Launch exe/msi from its own directory so DLLs are found
                                $workDir = Split-Path $target -Parent
                                Start-Process -FilePath $target -WorkingDirectory $workDir
                            }
                        }.GetNewClosure()
                    }

                    $tile = & $makeTile $ctName $ctDesc $launchAction
                    if ($ctCategory -eq 'Scripts') { $scriptTiles += $tile } else { $toolTiles += $tile }
                }
            }
        }

        # Apply grid layout to Scripts and Tools panels
        & $layoutTilesAsGrid $tbxScriptsPanel $scriptTiles
        & $layoutTilesAsGrid $tbxToolsPanel   $toolTiles
    }

    & $script:_rebuildCustomTiles

    # ── Wire up events ─────────────────────────────────────────────────────────
    $titleBar.Add_MouseLeftButtonDown({ $window.DragMove() })
    $closeWinBtn.Add_Click({ $window.Close() })
    $minimizeBtn.Add_Click({ $window.WindowState = 'Minimized' })

    $fileNav.Add_SelectionChanged({
        $item = $fileNav.SelectedItem
        if ($null -eq $item) { return }
        $tag = $item.Tag
        if (-not $tag -or $tag -in @('__group__', '__subgroup__')) { return }
        & $loadFile $tag
    })

    $logApplyFilter.Add_Click({ & $applyLogFilters })
    $logClearFilter.Add_Click({
        $logFilterLevel.SelectedIndex = 0
        $logFilterFrom.SelectedDate = $null
        $logFilterTo.SelectedDate   = $null
        $searchBox.Text = ''
        & $applyLogFilters
    })

    $searchBox.Add_KeyDown({
        param($s, $e)
        if ($e.Key -eq [System.Windows.Input.Key]::Return) { & $applyLogFilters }
    })

    $reloadBtn.Add_Click({
        if ($Script:_ulv_currentPath) { & $loadFile $Script:_ulv_currentPath }
    })

    # Open with CMTrace
    $logOpenToolBtn.Add_Click({
        if ($Script:_ulv_currentPath -and $Script:_ulv_hasCmTrace) {
            $cmTrace = Join-Path $Script:BinPath 'CMTrace.exe'
            try { Start-Process -FilePath $cmTrace -ArgumentList "`"$Script:_ulv_currentPath`"" }
            catch { Show-WpfDialog -Heading 'Could not open CMTrace' -Message $_.Exception.Message -Type 'Error' }
        }
    })

    # Click-to-deselect for log lines (allows collapsing expand panel)
    $lineList.Add_SelectionChanged({ $copyLineBtn.IsEnabled = ($null -ne $lineList.SelectedItem) })
    $lineList.Add_PreviewMouseLeftButtonDown({
        param($s, $e)
        $hit = $lineList.InputHitTest($e.GetPosition($lineList))
        $item = $hit
        while ($item -and $item -isnot [System.Windows.Controls.ListViewItem]) {
            $item = [System.Windows.Media.VisualTreeHelper]::GetParent($item)
        }
        if ($item -and $item.IsSelected) {
            $item.IsSelected = $false
            $e.Handled = $true
        }
    })

    $tailMode.Add_Checked({
        if ($Script:_ulv_currentPath) { & $loadFile $Script:_ulv_currentPath }
    })
    $tailMode.Add_Unchecked({
        if ($Script:_ulv_currentPath) { & $loadFile $Script:_ulv_currentPath }
    })

    $openFolderBtn.Add_Click({
        if ($Script:_ulv_currentPath) {
            try { Start-Process 'explorer.exe' -ArgumentList "/select,`"$Script:_ulv_currentPath`"" }
            catch { Show-WpfDialog -Heading 'Could not open folder' -Message $_.Exception.Message -Type 'Error' }
        }
    })

    $copyLineBtn.Add_Click({
        $tabIdx = $mainTabs.SelectedIndex
        if ($tabIdx -eq 3) {
            # Event Viewer — copy expanded tooltip
            $sel = $evtEventList.SelectedItem
            if ($sel) {
                [System.Windows.Clipboard]::SetText($sel.ToolTip)
                $Script:_ulv_statusBar.Text = 'Event details copied to clipboard.'
            }
        } elseif ($tabIdx -eq 4) {
            # Windows Updates / DO Logs — copy expanded tooltip
            $sel = if ($wuPageDOErrors.Visibility -eq 'Visible') { $wuDOErrorList.SelectedItem } else { $wuHistoryList.SelectedItem }
            if ($sel) {
                [System.Windows.Clipboard]::SetText($sel.ToolTip)
                $Script:_ulv_statusBar.Text = 'Event details copied to clipboard.'
            }
        } elseif ($tabIdx -eq 5) {
            # IME Timeline — copy expanded tooltip
            $sel = $imeTimeline.SelectedItem
            if ($sel) {
                [System.Windows.Clipboard]::SetText($sel.ToolTip)
                $Script:_ulv_statusBar.Text = 'Event details copied to clipboard.'
            }
        } elseif ($tabIdx -eq 6) {
            # EPM Timeline — copy expanded tooltip
            $sel = $epmTimeline.SelectedItem
            if ($sel) {
                [System.Windows.Clipboard]::SetText($sel.ToolTip)
                $Script:_ulv_statusBar.Text = 'Event details copied to clipboard.'
            }
        } elseif ($tabIdx -eq 2) {
            # Logs tab — copy raw log line
            $selected = $lineList.SelectedItem
            if ($selected) {
                $parts = @()
                if ($selected.Time)      { $parts += $selected.Time }
                if ($selected.TypeLabel) { $parts += "[$($selected.TypeLabel)]" }
                if ($selected.Component) { $parts += "($($selected.Component))" }
                $parts += $selected.Message
                [System.Windows.Clipboard]::SetText($parts -join '  ')
                $Script:_ulv_statusBar.Text = 'Entry copied to clipboard.'
            }
        }
    })

    # ── IME Timeline: parse scriptblock ────────────────────────────────────────
    # (runs in a background runspace)
    $imeParseScript = {
        param($LogFolder)

        $timeline = [System.Collections.Generic.List[PSObject]]@()
        $idMap    = @{}

        function Add-Event {
            param($Date, $RawDate, $Status, $Type, $Intent, $Detail, $LogEntry, $ToolTip)
            $colors = switch -Wildcard ($Status) {
                'Success'      { @{ Bg='#E6F4EA'; Fg='#1E7E34'; Color='Green'  } ; break }
                'Fail*'        { @{ Bg='#FDECEA'; Fg='#C62828'; Color='Red'    } ; break }
                'Not Detected' { @{ Bg='#FFF3E0'; Fg='#E65100'; Color='Orange' } ; break }
                'Warning'      { @{ Bg='#FFF9C4'; Fg='#F57F17'; Color='Orange' } ; break }
                'Detected'     { @{ Bg='#E8F5E9'; Fg='#2E7D32'; Color='Green'  } ; break }
                'Start'        { @{ Bg='#E3F2FD'; Fg='#1565C0'; Color='Blue'   } ; break }
                'Info'         { @{ Bg='#F3F3F3'; Fg='#555555'; Color='None'   } ; break }
                default        { @{ Bg='#F5F5F5'; Fg='#444444'; Color='None'   } }
            }
            $timeline.Add([PSCustomObject]@{
                Date        = $Date
                RawDate     = $RawDate
                Status      = $Status
                StatusBg    = $colors.Bg
                StatusFg    = $colors.Fg
                StatusColor = $colors.Color
                Type        = $Type
                Intent      = $Intent
                Detail      = $Detail
                LogEntry    = $LogEntry
                ToolTip     = if ($ToolTip) { $ToolTip } else { $Detail }
            })
        }

        if (-not (Test-Path $LogFolder)) {
            return [PSCustomObject]@{ Error = "Log folder not found: $LogFolder"; Timeline = $null }
        }

        $logFiles = Get-ChildItem -Path $LogFolder -Filter '*.log' -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^(AppWorkload|IntuneManagementExtension|AgentExecutor|HealthScripts|AppActionProcessor)' } |
            Sort-Object {
                switch -Wildcard ($_.Name) {
                    'AppWorkload*'            { 0 }
                    'IntuneManagement*'       { 1 }
                    'AgentExecutor*'          { 2 }
                    'HealthScripts*'          { 3 }
                    'AppActionProcessor*'     { 4 }
                    default                   { 9 }
                }
            }, { if ($_.Name -match '-(\d{8}-\d{6})\.log$') { $Matches[1] } else { 'z' } }

        if (-not $logFiles) {
            return [PSCustomObject]@{ Error = 'No IME log files found.'; Timeline = $null }
        }

        $singleRx   = '^\<\!\[LOG\[(.*)\]LOG\]\!>\<time="(\d{1,2}):(\d{1,2}):(\d{1,2})\.(\d+)"[^>]*date="(\d{1,2})-(\d{1,2})-(\d{4})"[^>]*component="([^"]*)"[^>]*type="(\d)"[^>]*thread="(\d+)"'
        $multiEndRx = '^(.*)\]LOG\]\!>\<time="(\d{1,2}):(\d{1,2}):(\d{1,2})\.(\d+)"[^>]*date="(\d{1,2})-(\d{1,2})-(\d{4})"[^>]*component="([^"]*)"[^>]*type="(\d)"[^>]*thread="(\d+)"'
        $multiStRx  = '^\<\!\[LOG\[(.*)$'

        $logEntryList = [System.Collections.Generic.List[PSObject]]@()

        function ConvertTo-Dt { param($year,$month,$day,$hour,$min,$sec,$msRaw)
            $ms = if ($msRaw.Length -ge 3) { [int]$msRaw.Substring(0,3) } else { [int]$msRaw.PadRight(3,'0') }
            try { [datetime]::new([int]$year,[int]$month,[int]$day,[int]$hour,[int]$min,[int]$sec,$ms) } catch { [datetime]::MinValue }
        }

        foreach ($file in $logFiles) {
            $content = Get-Content -Path $file.FullName -ErrorAction SilentlyContinue
            if (-not $content) { continue }
            $pendingMsg = $null
            foreach ($rawLine in $content) {
                if ($rawLine -match $singleRx) {
                    if ($null -ne $pendingMsg) {
                        $logEntryList.Add([PSCustomObject]@{ Dt=[datetime]::MinValue; Msg=$pendingMsg; Component=''; Thread=''; File=$file.Name })
                        $pendingMsg=$null
                    }
                    $dt = ConvertTo-Dt $Matches[8] $Matches[6] $Matches[7] $Matches[2] $Matches[3] $Matches[4] $Matches[5]
                    $logEntryList.Add([PSCustomObject]@{ Dt=$dt; Msg=$Matches[1].Trim(); Component=$Matches[9]; Thread=$Matches[11]; File=$file.Name })
                } elseif ($rawLine -match $multiStRx) {
                    if ($null -ne $pendingMsg) { $logEntryList.Add([PSCustomObject]@{ Dt=[datetime]::MinValue; Msg=$pendingMsg; Component=''; Thread=''; File=$file.Name }) }
                    $pendingMsg=$Matches[1].Trim()
                } elseif ($rawLine -match $multiEndRx) {
                    $tail=$Matches[1].Trim()
                    $dt=ConvertTo-Dt $Matches[8] $Matches[6] $Matches[7] $Matches[2] $Matches[3] $Matches[4] $Matches[5]
                    $logEntryList.Add([PSCustomObject]@{ Dt=$dt; Msg=if($null -ne $pendingMsg){"$pendingMsg $tail".Trim()}else{$tail}; Component=$Matches[9]; Thread=$Matches[11]; File=$file.Name })
                    $pendingMsg=$null
                } elseif ($null -ne $pendingMsg) { $pendingMsg += ' '+$rawLine.Trim() }
            }
        }

        $logEntryList = $logEntryList | Sort-Object Dt

        # Pass 1: build name map
        foreach ($e in $logEntryList) {
            if ($e.Msg -match '^Get policies = (\[.+\])') {
                try { ($Matches[1] | ConvertFrom-Json -ErrorAction Stop) | ForEach-Object { if ($_.Id -and $_.Name) { $idMap[$_.Id]=$_.Name } } } catch {}
            }
        }

        function Resolve-Id { param($id); if ($idMap.ContainsKey($id)) { $idMap[$id] } else { $id } }
        function Get-IntentName { param($n); switch ([int]$n) { 0{'Not Targeted'} 1{'Available'} 3{'Required'} 4{'Uninstall'} default{"Intent $n"} } }
        function Get-AppStateName { param($n); switch ([int]$n) { 1{'Installed'} 2{'Not Installed'} 3{'Install Failed'} 4{'Uninstall Failed'} 5{'Pending'} default{"State $n"} } }

        # Pass 2: events
        foreach ($e in $logEntryList) {
            $msg=$e.Msg; $dt=$e.Dt
            $dateStr = if ($dt -ne [datetime]::MinValue) { $dt.ToString('yyyy-MM-dd HH:mm:ss') } else { '—' }

            if ($msg -match '^(Microsoft Intune Management Extension (Started|Stopped)|EMS Agent (Started|Stopped))') {
                Add-Event -Date $dateStr -RawDate $dt -Status 'Info' -Type 'Agent' -Intent '' -Detail $msg -LogEntry $e.File -ToolTip "Outcome : Info`nTime    : $dateStr`nSource  : $($e.File)`n`nMessage :`n  $msg"; continue
            }
            if ($msg -match '^\[Win32App\]\[ReportingManager\] Sending status to company portal based on report: (\{.+)$') {
                try {
                    $rpt=$Matches[1]|ConvertFrom-Json -ErrorAction Stop
                    if ($null -ne $rpt.ResultantAppState) {
                        $appName=Resolve-Id $rpt.ApplicationId
                        $appType=if($rpt.DetectedIdentityVersion){'WinGetApp'}else{'Win32App'}
                        $detState=switch([int]$rpt.DetectionState){1{'Detected'} 0{'Not Detected'} default{"Det.$($rpt.DetectionState)"}}
                        $intentStr=Get-IntentName $rpt.Intent
                        $appState=Get-AppStateName $rpt.ResultantAppState
                        $enfStr=switch([int]$rpt.EnforcementState){1000{'Compliant'} 1001{'Pending'} 1003{'Failed'} default{"Enf.$($rpt.EnforcementState)"}}
                        $ver=if($rpt.DetectedIdentityVersion){" v$($rpt.DetectedIdentityVersion)"}else{''}
                        $status=switch($detState){'Detected'{'Detected'}'Not Detected'{'Not Detected'}default{'Info'}}
                        Add-Event -Date $dateStr -RawDate $dt -Status $status -Type $appType -Intent $intentStr `
                            -Detail "$appName$ver  ($appState / $enfStr)" -LogEntry $e.File `
                            -ToolTip "Outcome  : $status`nApp      : $appName$ver`nType     : $appType`nDetection: $detState`nState    : $appState`nEnforce  : $enfStr`nIntent   : $intentStr`nTime     : $dateStr`nSource   : $($e.File)`n`nRaw JSON:`n$($rpt | ConvertTo-Json -Depth 5)"
                    }
                } catch {}
                continue
            }
            if ($msg -match '^\[Win32App\]\[V3Processor\] Processing subgraph with app ids: ([0-9a-f, -]+)$') {
                $Matches[1] -split ',\s*' | ForEach-Object {
                    $aid=$_.Trim(); if (-not $aid) { return }
                    Add-Event -Date $dateStr -RawDate $dt -Status 'Start' -Type 'Win32App' -Intent 'Process' `
                        -Detail "Evaluating: $(Resolve-Id $aid)" -LogEntry $e.File -ToolTip "Outcome : Start`nApp ID  : $aid`nTime    : $dateStr`nSource  : $($e.File)"
                }
                continue
            }
            # ActionProcessor — enforcement decisions
            if ($msg -match '^\[Win32App\]\[ActionProcessor\] Evaluating install enforcement actions for app with id: ([0-9a-f-]{36})') {
                $aid=$Matches[1]; $aname=Resolve-Id $aid
                Add-Event -Date $dateStr -RawDate $dt -Status 'Start' -Type 'Win32App' -Intent 'Enforce' `
                    -Detail "Evaluating enforcement: $aname" -LogEntry $e.File -ToolTip "Outcome : Start`nApp     : $aname`nApp ID  : $aid`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            if ($msg -match '^\[Win32App\]\[ActionProcessor\] App with id: ([0-9a-f-]{36}) to install is in GRS\. The app will not be enforced') {
                $aid=$Matches[1]; $aname=Resolve-Id $aid
                Add-Event -Date $dateStr -RawDate $dt -Status 'Info' -Type 'Win32App' -Intent 'Skipped' `
                    -Detail "$aname — skipped (cached GRS result)" -LogEntry $e.File -ToolTip "Outcome : Info`nApp     : $aname`nApp ID  : $aid`nReason  : In GRS — cached result still valid`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            if ($msg -match '^\[Win32App\]\[ActionProcessor\] App with id: ([0-9a-f-]{36}) to install has previously been selected for enforcement') {
                $aid=$Matches[1]; $aname=Resolve-Id $aid
                Add-Event -Date $dateStr -RawDate $dt -Status 'Info' -Type 'Win32App' -Intent 'Skipped' `
                    -Detail "$aname — skipped (already enforced)" -LogEntry $e.File -ToolTip "Outcome : Info`nApp     : $aname`nApp ID  : $aid`nReason  : Previously selected for enforcement`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            if ($msg -match '^\[Win32App\]\[ActionProcessor\] App to update with id: ([0-9a-f-]{36}) is not detected') {
                $aid=$Matches[1]; $aname=Resolve-Id $aid
                Add-Event -Date $dateStr -RawDate $dt -Status 'Not Detected' -Type 'Win32App' -Intent 'Update' `
                    -Detail "$aname — update target not detected" -LogEntry $e.File -ToolTip "Outcome : Not Detected`nApp     : $aname`nApp ID  : $aid`nReason  : App targeted for update is not installed`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            if ($msg -match '^\[Win32App\]\[ActionProcessor\] No action required for app with id: ([0-9a-f-]{36})') {
                $aid=$Matches[1]; $aname=Resolve-Id $aid
                Add-Event -Date $dateStr -RawDate $dt -Status 'Success' -Type 'Win32App' -Intent 'Compliant' `
                    -Detail "$aname — no action required" -LogEntry $e.File -ToolTip "Outcome : Success`nApp     : $aname`nApp ID  : $aid`nReason  : Detection passed, app is compliant`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            # AppWorkload — applicability checks
            if ($msg -match '^\[Win32App\]\[ApplicabilityActionHandler\] Applicability check for policy with id: ([0-9a-f-]{36}) resulted in action status: (\w+) and applicability state: (\w+)') {
                $aid=$Matches[1]; $actionStatus=$Matches[2]; $appState=$Matches[3]
                $aname=Resolve-Id $aid
                $status=if($appState -eq 'Applicable'){'Success'}elseif($appState -eq 'NotApplicable'){'Not Detected'}else{'Info'}
                Add-Event -Date $dateStr -RawDate $dt -Status $status -Type 'Win32App' -Intent 'Applicability' `
                    -Detail "$aname  →  $appState" -LogEntry $e.File -ToolTip "Outcome : $status`nApp     : $aname`nApp ID  : $aid`nAction  : $actionStatus`nState   : $appState`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            # AppWorkload — detection handler results
            if ($msg -match '^\[Win32App\]\[DetectionActionHandler\] Detection for policy with id: ([0-9a-f-]{36}) resulted in action status: (\w+) and detection state: (\w+)') {
                $aid=$Matches[1]; $actionStatus=$Matches[2]; $detState=$Matches[3]
                $aname=Resolve-Id $aid
                $status=switch($detState){'Detected'{'Detected'}'NotDetected'{'Not Detected'}default{'Info'}}
                Add-Event -Date $dateStr -RawDate $dt -Status $status -Type 'Win32App' -Intent 'Detect' `
                    -Detail "$aname  →  $detState" -LogEntry $e.File -ToolTip "Outcome : $status`nApp     : $aname`nApp ID  : $aid`nAction  : $actionStatus`nDetection: $detState`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            # AppWorkload — content download lifecycle
            if ($msg -match '^\[Win32App\]\[ContentManagerV2\] Processing content download and preparation for app with id: ([0-9a-f-]{36})') {
                $aid=$Matches[1]; $aname=Resolve-Id $aid
                Add-Event -Date $dateStr -RawDate $dt -Status 'Start' -Type 'Win32App' -Intent 'Download' `
                    -Detail "$aname — download starting" -LogEntry $e.File -ToolTip "Outcome : Start`nApp     : $aname`nApp ID  : $aid`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            if ($msg -match '^\[Win32App\]\[ContentManagerV2\] Completed content download and preparation for app with id: ([0-9a-f-]{36}) .+ result status: (\w+)') {
                $aid=$Matches[1]; $result=$Matches[2]; $aname=Resolve-Id $aid
                $status=if($result -eq 'Success'){'Success'}else{'Failed'}
                Add-Event -Date $dateStr -RawDate $dt -Status $status -Type 'Win32App' -Intent 'Download' `
                    -Detail "$aname — download $result" -LogEntry $e.File -ToolTip "Outcome : $status`nApp     : $aname`nApp ID  : $aid`nResult  : $result`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            # AppWorkload — execution handler (install/uninstall)
            if ($msg -match '^\[Win32App\]\[ExecutionActionHandler\] Handler invoked with execution type: (\w+) for policy with id: ([0-9a-f-]{36})') {
                $execType=$Matches[1]; $aid=$Matches[2]; $aname=Resolve-Id $aid
                Add-Event -Date $dateStr -RawDate $dt -Status 'Start' -Type 'Win32App' -Intent $execType `
                    -Detail "$aname — $execType starting" -LogEntry $e.File -ToolTip "Outcome : Start`nApp     : $aname`nApp ID  : $aid`nAction  : $execType`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            if ($msg -match '^\[Win32App\]\[ExecutionActionHandler\] Handler completed with action status: (\w+)') {
                $result=$Matches[1]
                $status=if($result -eq 'Success'){'Success'}else{'Failed'}
                Add-Event -Date $dateStr -RawDate $dt -Status $status -Type 'Win32App' -Intent 'Install' `
                    -Detail "Execution completed — $result" -LogEntry $e.File -ToolTip "Outcome : $status`nResult  : $result`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            # AppWorkload — installer exit code
            if ($msg -match '^\[Win32App\] lpExitCode is defined as (\w+)') {
                $exitDef=$Matches[1]
                $status=if($exitDef -eq 'Success'){'Success'}else{'Failed'}
                Add-Event -Date $dateStr -RawDate $dt -Status $status -Type 'Win32App' -Intent 'ExitCode' `
                    -Detail "Installer exit code: $exitDef" -LogEntry $e.File -ToolTip "Outcome : $status`nExit    : $exitDef`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            # AppWorkload — StatusService final status callback
            if ($msg -match '^\[StatusService\] Sending an update to user .+ for app: ([0-9a-f-]{36})\. Applicability: (\w+), Status: (\w+)') {
                $aid=$Matches[1]; $applic=$Matches[2]; $appStatus=$Matches[3]; $aname=Resolve-Id $aid
                $status=switch($appStatus){'Installed'{'Success'}'NotInstalled'{'Not Detected'}default{if($appStatus -like 'Fail*'){'Failed'}else{'Info'}}}
                Add-Event -Date $dateStr -RawDate $dt -Status $status -Type 'Win32App' -Intent 'Status' `
                    -Detail "$aname  →  $appStatus ($applic)" -LogEntry $e.File -ToolTip "Outcome : $status`nApp     : $aname`nApp ID  : $aid`nStatus  : $appStatus`nApplicability: $applic`nTime    : $dateStr`nSource  : $($e.File)`n`nMessage :`n  $msg"
                continue
            }
            if ($msg -match '^\[Win32App\]\[WinGetApp\]\[WinGetOperation\] Completed (\w+) for app with id: ([0-9a-f-]{36}) and package id: (\S+)\.\s+Result: (.+)$') {
                $op=$Matches[1]; $aid=$Matches[2]; $pkg=$Matches[3]; $res=$Matches[4].Trim()
                $aname=Resolve-Id $aid; if ($aname -eq $aid) { $aname=$pkg }
                $status=switch($res){'Ok'{'Success'}'NotDetected'{'Not Detected'}'NoApplicableUpgrade'{'Info'}default{if($res-like'Error*'-or$res-like'Fail*'){'Failed'}else{'Info'}}}
                $intent=switch($op){'Detection'{'Detect'}'ApplicabilityCheck'{'Applicability'}'Install'{'Install'}default{$op}}
                Add-Event -Date $dateStr -RawDate $dt -Status $status -Type 'WinGetApp' -Intent $intent `
                    -Detail "$aname  →  $res" -LogEntry $e.File -ToolTip "Outcome : $status`nApp     : $aname`nPackage : $pkg`nOp      : $op`nResult  : $res`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            if ($msg -match '^\[PowerShell\] ProviderResult final optional Result = (\d+)$') {
                $code=$Matches[1]; $status=if($code-eq'0'){'Success'}else{'Failed'}
                Add-Event -Date $dateStr -RawDate $dt -Status $status -Type 'PowerShell Script' -Intent 'Execute' `
                    -Detail "PS scripts result code: $code" -LogEntry $e.File -ToolTip "Outcome : $status`nResult  : $code`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            if ($msg -match '^\[PowerShell\] Request PS Scripts for (user logon|device|system)') {
                Add-Event -Date $dateStr -RawDate $dt -Status 'Start' -Type 'PowerShell Script' -Intent 'Request' `
                    -Detail "Requesting PS scripts ($($Matches[1]))" -LogEntry $e.File -ToolTip "Outcome : Start`nTime    : $dateStr`nSource  : $($e.File)`n`nMessage :`n  $msg"
                continue
            }
            if ($msg -match '^\[HS\] Got (\d+) script\(s\) for user ([0-9a-f-]{36}) in session (\d+)$') {
                $cnt=[int]$Matches[1]
                if ($cnt -gt 0) {
                    $uname=if($Matches[2]-eq'00000000-0000-0000-0000-000000000000'){'System'}else{"User session $($Matches[3])"}
                    Add-Event -Date $dateStr -RawDate $dt -Status 'Info' -Type 'Remediation' -Intent 'Checkin' `
                        -Detail "$cnt script policy/-ies received for $uname" -LogEntry $e.File -ToolTip "Outcome : Info`nTime    : $dateStr`nSource  : $($e.File)`n`nMessage :`n  $msg"
                }
                continue
            }
            # HealthScripts — remediation script execution results
            if ($msg -match '^\[HS\] the pre-remdiation detection script compliance result for (.*) is (.+)$') {
                $scriptName=$Matches[1].Trim(); $result=$Matches[2].Trim()
                $status=if($result -match 'not\s*compliant|non.?compliant'){'Failed'}elseif($result -match 'compliant'){'Success'}else{'Info'}
                Add-Event -Date $dateStr -RawDate $dt -Status $status -Type 'Remediation' -Intent 'Detect' `
                    -Detail "$scriptName  →  $result" -LogEntry $e.File -ToolTip "Outcome : $status`nScript  : $scriptName`nResult  : $result`nPhase   : Pre-remediation detection`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            if ($msg -match '^\[HS\] the post-remdiation detection script compliance result for (.*) is (.+)$') {
                $scriptName=$Matches[1].Trim(); $result=$Matches[2].Trim()
                $status=if($result -match 'not\s*compliant|non.?compliant'){'Failed'}elseif($result -match 'compliant'){'Success'}else{'Info'}
                Add-Event -Date $dateStr -RawDate $dt -Status $status -Type 'Remediation' -Intent 'Verify' `
                    -Detail "$scriptName  →  $result (post-remediation)" -LogEntry $e.File -ToolTip "Outcome : $status`nScript  : $scriptName`nResult  : $result`nPhase   : Post-remediation detection`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
            if ($msg -match '^\[HS\] Remediation script for policy (.+) completed with exit code (\d+)') {
                $polId=$Matches[1].Trim(); $exitCode=$Matches[2]
                $status=if($exitCode -eq '0'){'Success'}else{'Failed'}
                Add-Event -Date $dateStr -RawDate $dt -Status $status -Type 'Remediation' -Intent 'Remediate' `
                    -Detail "Remediation script exit code: $exitCode ($(Resolve-Id $polId))" -LogEntry $e.File -ToolTip "Outcome : $status`nPolicy  : $(Resolve-Id $polId)`nExit    : $exitCode`nTime    : $dateStr`nSource  : $($e.File)"
                continue
            }
        }

        return [PSCustomObject]@{ Error=$null; Timeline=($timeline|Sort-Object RawDate) }
    }

    # ── Event Viewer: collection scriptblock (runs in background runspace) ─────
    $evtCollectScript = {
        param($LogName)
        try {
            $rawEvents = Get-WinEvent -LogName $LogName -MaxEvents 500 -ErrorAction Stop
            $items = @()
            foreach ($ev in $rawEvents) {
                $levelName = switch ($ev.Level) {
                    1 { 'Critical' }    2 { 'Error' }
                    3 { 'Warning' }     4 { 'Information' }
                    5 { 'Verbose' }     default { $ev.LevelDisplayName }
                }
                # Status badge colours
                $statusBg = '#F3F3F3'; $statusFg = '#555555'
                switch ($levelName) {
                    'Critical'    { $statusBg = '#FDECEA'; $statusFg = '#C62828' }
                    'Error'       { $statusBg = '#FDECEA'; $statusFg = '#C62828' }
                    'Warning'     { $statusBg = '#FFF9C4'; $statusFg = '#F57F17' }
                    'Information' { $statusBg = '#E6F4EA'; $statusFg = '#1E7E34' }
                    'Verbose'     { $statusBg = '#E3F2FD'; $statusFg = '#1565C0' }
                }
                $shortMsg = ($ev.Message -replace "`r`n|`n", ' ').Trim()
                if ($shortMsg.Length -gt 200) { $shortMsg = $shortMsg.Substring(0, 200) + '...' }
                $items += [PSCustomObject]@{
                    TimeCreated  = $ev.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')
                    Level        = $levelName
                    LevelNum     = $ev.Level
                    StatusBg     = $statusBg
                    StatusFg     = $statusFg
                    Id           = $ev.Id
                    ProviderName = $ev.ProviderName
                    ShortMessage = $shortMsg
                    FullMessage  = $ev.Message
                }
            }
            return [PSCustomObject]@{ Error=$null; Events=$items }
        } catch {
            if ($_.Exception.Message -match 'No events were found') {
                return [PSCustomObject]@{ Error=$null; Events=@() }
            }
            return [PSCustomObject]@{ Error=$_.Exception.Message; Events=@() }
        }
    }

    # ── Event Viewer: spinner helpers ──────────────────────────────────────────
    $startEvtSpinner = {
        param($canvas)
        $canvas.Children.Clear()
        $dots = [System.Collections.Generic.List[System.Windows.Shapes.Ellipse]]::new()
        for ($d = 0; $d -lt 5; $d++) {
            $el = [System.Windows.Shapes.Ellipse]::new()
            $el.Width = 10; $el.Height = 10
            $el.Fill = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#0067C0')
            $el.Opacity = 0.25
            [System.Windows.Controls.Canvas]::SetLeft($el, $d * 12)
            [System.Windows.Controls.Canvas]::SetTop($el, 20)
            $canvas.Children.Add($el) | Out-Null; $dots.Add($el)
        }
        $Script:_evt_tab_dots = $dots; $Script:_evt_tab_idx = 0
        $Script:_evt_tab_timer = New-Object System.Windows.Threading.DispatcherTimer
        $Script:_evt_tab_timer.Interval = [TimeSpan]::FromMilliseconds(120)
        $Script:_evt_tab_timer.Add_Tick({
            for ($d = 0; $d -lt $Script:_evt_tab_dots.Count; $d++) {
                $Script:_evt_tab_dots[$d].Opacity = if ($d -eq $Script:_evt_tab_idx) { 1.0 } else { 0.25 }
            }
            $Script:_evt_tab_idx = ($Script:_evt_tab_idx + 1) % $Script:_evt_tab_dots.Count
        })
        $Script:_evt_tab_timer.Start()
    }
    $stopEvtSpinner = { if ($Script:_evt_tab_timer) { $Script:_evt_tab_timer.Stop() } }

    # ── Event Viewer: all events + filter helper ──────────────────────────────
    $Script:_evt_tab_allEvents = @()
    $Script:_evt_tab_loaded    = $false

    $applyEvtFilters = {
        if (-not $Script:_evt_tab_loaded) { return }
        $evtEventList.Items.Clear()
        $levelMap = @{ 'Critical'=1; 'Error'=2; 'Warning'=3; 'Information'=4; 'Verbose'=5 }
        $selLevel = ($evtFilterLevel.SelectedItem).Content
        $idFilter = $evtFilterEventId.Text.Trim()
        $kw       = $evtFilterSearch.Text.Trim()
        $fromDate = $evtFilterFrom.SelectedDate
        $toDate   = $evtFilterTo.SelectedDate
        $filtered = $Script:_evt_tab_allEvents
        if ($selLevel -ne 'All' -and $levelMap.ContainsKey($selLevel)) {
            $lv = $levelMap[$selLevel]
            $filtered = @($filtered | Where-Object { $_.LevelNum -eq $lv })
        }
        if ($idFilter -ne '') {
            $filtered = @($filtered | Where-Object { $_.Id -eq [int]$idFilter })
        }
        if ($fromDate) {
            $fromDt = [datetime]$fromDate
            $filtered = @($filtered | Where-Object {
                try { [datetime]::Parse($_.TimeCreated) -ge $fromDt } catch { $true }
            })
        }
        if ($toDate) {
            $toDt = ([datetime]$toDate).Date.AddDays(1)
            $filtered = @($filtered | Where-Object {
                try { [datetime]::Parse($_.TimeCreated) -lt $toDt } catch { $true }
            })
        }
        if ($kw -ne '') {
            $filtered = @($filtered | Where-Object { $_.ShortMessage -like "*$kw*" -or $_.ProviderName -like "*$kw*" })
        }

        # Group consecutive identical events
        $grouped = [System.Collections.Generic.List[PSCustomObject]]::new()
        $totalBeforeGroup = $filtered.Count
        foreach ($row in $filtered) {
            $key = "$($row.Level)|$($row.Id)|$($row.ProviderName)|$($row.ShortMessage)"
            $prev = if ($grouped.Count -gt 0) { $grouped[$grouped.Count - 1] } else { $null }
            if ($prev -and $prev._groupKey -eq $key) {
                $prev._repeatTimes.Add($row.TimeCreated)
            } else {
                $clone = $row.PSObject.Copy()
                $clone | Add-Member -NotePropertyName _groupKey    -NotePropertyValue $key -Force
                $clone | Add-Member -NotePropertyName _repeatTimes -NotePropertyValue ([System.Collections.Generic.List[string]]::new()) -Force
                $grouped.Add($clone)
            }
        }

        $errCount = 0; $warnCount = 0
        foreach ($row in $grouped) {
            $repeatCount = $row._repeatTimes.Count
            $row | Add-Member -NotePropertyName RepeatBadge      -NotePropertyValue "x$($repeatCount + 1)" -Force
            $row | Add-Member -NotePropertyName RepeatBadgeVis   -NotePropertyValue $(if ($repeatCount -gt 0) { 'Visible' } else { 'Collapsed' }) -Force
            $row | Add-Member -NotePropertyName RepeatSectionVis -NotePropertyValue $(if ($repeatCount -gt 0) { 'Visible' } else { 'Collapsed' }) -Force
            if ($repeatCount -gt 0) {
                $allTimes = @($row.TimeCreated) + @($row._repeatTimes)
                $row | Add-Member -NotePropertyName RepeatTimestamps -NotePropertyValue ($allTimes -join '  |  ') -Force
            } else {
                $row | Add-Member -NotePropertyName RepeatTimestamps -NotePropertyValue '' -Force
            }
            $tip = "Time     : $($row.TimeCreated)`nLevel    : $($row.Level)`nEvent ID : $($row.Id)`nSource   : $($row.ProviderName)`n`n$($row.FullMessage)"
            $row | Add-Member -NotePropertyName ToolTip -NotePropertyValue $tip -Force
            $evtEventList.Items.Add($row) | Out-Null
            if ($row.LevelNum -le 2) { $errCount++ }
            if ($row.LevelNum -eq 3) { $warnCount++ }
        }
        $count = $evtEventList.Items.Count
        $collapsed = $totalBeforeGroup - $count
        $evtSumTotal.Text    = "$count"
        $evtSumErrors.Text   = "$errCount"
        $evtSumWarnings.Text = "$warnCount"
        $evtSumErrors.Foreground = if ($errCount -gt 0) {
            [System.Windows.Media.BrushConverter]::new().ConvertFromString('#C42B1C')
        } else { [System.Windows.Media.BrushConverter]::new().ConvertFromString('#222') }
        $evtSumNewest.Text = if ($count -gt 0) { $evtEventList.Items[0].TimeCreated } else { 'N/A' }
        $statusText = if ($count -eq 500) {
            "Showing latest 500 events. Use filters to narrow results."
        } else { "$count event(s) shown." }
        if ($collapsed -gt 0) { $statusText += " ($collapsed repeated event(s) grouped)" }
        $evtStatusBar.Text = $statusText
    }

    # ── Event Viewer: async loader ───────────────────────────────────────────
    $startEvtLoadAsync = {
        if ($Script:_ulv_evt_pollTimer) { try { $Script:_ulv_evt_pollTimer.Stop() } catch {} }
        if ($Script:_ulv_evt_ps) { try { $Script:_ulv_evt_ps.Dispose() } catch {} }
        if ($Script:_ulv_evt_rs) { try { $Script:_ulv_evt_rs.Dispose() } catch {} }

        $sel = $evtLogNav.SelectedItem
        if ($null -eq $sel) { return }
        $label   = $sel.Content
        $tag     = $sel.Tag
        if (-not $tag -or $tag -eq '__group__' -or $tag -eq '__subgroup__') { return }
        $logName = $tag

        $evtSumSource.Text = $label
        $evtLoadingOverlay.Visibility = 'Visible'
        & $startEvtSpinner -canvas $evtSpinnerCanvas

        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $rs.Open()
        $ps = [System.Management.Automation.PowerShell]::Create()
        $ps.Runspace = $rs
        $ps.AddScript($evtCollectScript).AddArgument($logName) | Out-Null

        $Script:_ulv_evt_ps          = $ps
        $Script:_ulv_evt_rs          = $rs
        $Script:_ulv_evt_asyncResult = $ps.BeginInvoke()

        $Script:_ulv_evt_pollTimer = New-Object System.Windows.Threading.DispatcherTimer
        $Script:_ulv_evt_pollTimer.Interval = [TimeSpan]::FromMilliseconds(300)
        $Script:_ulv_evt_pollTimer.Add_Tick({
            if (-not $Script:_ulv_evt_asyncResult.IsCompleted) { return }
            $Script:_ulv_evt_pollTimer.Stop()
            & $stopEvtSpinner
            try {
                $result = $Script:_ulv_evt_ps.EndInvoke($Script:_ulv_evt_asyncResult)
                if ($result -and $result.Error) {
                    $evtLoadingOverlay.Visibility = 'Collapsed'
                    $evtStatusBar.Text = "Error: $($result.Error)"
                } elseif ($result) {
                    $Script:_evt_tab_allEvents = $result.Events
                    $Script:_evt_tab_loaded = $true
                    & $applyEvtFilters
                    $evtLoadingOverlay.Visibility = 'Collapsed'
                } else {
                    $evtLoadingOverlay.Visibility = 'Collapsed'
                    $evtStatusBar.Text = 'No events found.'
                }
            } catch {
                $evtLoadingOverlay.Visibility = 'Collapsed'
                $evtStatusBar.Text = 'Error loading events.'
            }
            try { $Script:_ulv_evt_ps.Dispose(); $Script:_ulv_evt_rs.Close(); $Script:_ulv_evt_rs.Dispose() } catch {}
        })
        $Script:_ulv_evt_pollTimer.Start()
    }

    # ── Windows Updates: data collection scriptblock (runs in background runspace) ──
    $wuCollectScript = {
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
            $props     = $ev.Properties
            $pkgName   = if ($props.Count -ge 1) { [string]$props[0].Value } else { '' }
            $errCode   = if ($props.Count -ge 4) { [string]$props[3].Value } else { '' }
            $clientId  = if ($props.Count -ge 5) { [string]$props[4].Value } else { '' }
            $version   = if ($props.Count -ge 2) { [string]$props[1].Value } else { '' }
            $kb        = if ($pkgName -match '(KB\d+)') { $Matches[1] } else { '' }
            if ($errCode -eq '0x0') { $errCode = '' }
            $sBg = '#F3F3F3'; $sFg = '#555555'
            switch ($typeLabel) {
                'Installed'       { $sBg = '#E6F4EA'; $sFg = '#1E7E34' }
                'Install Started' { $sBg = '#E3F2FD'; $sFg = '#1565C0' }
                'Install Failed'  { $sBg = '#FDECEA'; $sFg = '#C62828' }
                'Reboot Required' { $sBg = '#FFF9C4'; $sFg = '#F57F17' }
            }
            $history += [PSCustomObject]@{
                Time       = $ev.TimeCreated.ToString('yyyy-MM-dd HH:mm')
                Source     = 'Setup'
                Type       = $typeLabel
                Title      = $pkgName
                KB         = $kb
                ErrorCode  = $errCode
                Version    = $version
                UpdateGuid = ''
                ClientId   = $clientId
                RawMessage = $ev.Message.Trim()
                EventId    = $ev.Id
                StatusBg   = $sBg
                StatusFg   = $sFg
            }
        }

        # WU Operational log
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
            $props     = $ev.Properties
            $title     = if ($props.Count -ge 1) { [string]$props[0].Value } else { '' }
            $guid      = if ($props.Count -ge 2) { [string]$props[1].Value } else { '' }
            $errCode   = ''
            if ($ev.Id -eq 20 -and $ev.Message -match '(0x[0-9A-Fa-f]+)') { $errCode = $Matches[1] }
            if (-not $title -or $title -match '^\d+$') {
                if ($ev.Message -match 'update "([^"]+)"') { $title = $Matches[1] }
                else { $title = ($ev.Message -split "`n")[0].Trim() }
            }
            $kb = if ($title -match '(KB\d+)') { $Matches[1] } else { '' }
            $sBg = '#F3F3F3'; $sFg = '#555555'
            switch ($typeLabel) {
                'Installed'        { $sBg = '#E6F4EA'; $sFg = '#1E7E34' }
                'Install Started'  { $sBg = '#E3F2FD'; $sFg = '#1565C0' }
                'Install Failed'   { $sBg = '#FDECEA'; $sFg = '#C62828' }
                'Downloaded'       { $sBg = '#E8F5E9'; $sFg = '#2E7D32' }
                'Download Started' { $sBg = '#E3F2FD'; $sFg = '#1565C0' }
                'Scan Completed'   { $sBg = '#F3F3F3'; $sFg = '#555555' }
            }
            $history += [PSCustomObject]@{
                Time       = $ev.TimeCreated.ToString('yyyy-MM-dd HH:mm')
                Source     = 'WU Client'
                Type       = $typeLabel
                Title      = $title
                KB         = $kb
                ErrorCode  = $errCode
                Version    = ''
                UpdateGuid = $guid
                ClientId   = ''
                RawMessage = $ev.Message.Trim()
                EventId    = $ev.Id
                StatusBg   = $sBg
                StatusFg   = $sFg
            }
        }

        # Summary data
        $wuSvc = (Get-Service wuauserv -EA SilentlyContinue).Status
        $sorted = $history | Sort-Object Time -Descending
        $lastScan     = ($sorted | Where-Object { $_.Type -eq 'Scan Completed' } | Select-Object -First 1).Time
        $lastDownload = ($sorted | Where-Object { $_.Type -eq 'Downloaded' }     | Select-Object -First 1).Time
        $lastInstall  = ($sorted | Where-Object { $_.Type -eq 'Installed' }      | Select-Object -First 1).Time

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
        $services = $svcExpected.Keys | Sort-Object | ForEach-Object {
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
        $svcHealthy = ($services | Where-Object { -not $_.Healthy }).Count -eq 0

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

        # ── WUfB policies ─────────────────────────────────────────────────
        $wuMdm  = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Update' -EA SilentlyContinue
        $wuGp   = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'      -EA SilentlyContinue
        $wuGpAu = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'   -EA SilentlyContinue

        $wuRows = [System.Collections.Generic.List[PSCustomObject]]::new()
        $wuConsumedProps = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $addWuRow = {
            param($label, $mdmProp, $gpHive, $gpProp, $fmtScript)
            if ($mdmProp) { [void]$wuConsumedProps.Add($mdmProp) }
            if ($gpProp)  { [void]$wuConsumedProps.Add($gpProp) }
            $mdmV = if ($wuMdm)  { $wuMdm.$mdmProp   } else { $null }
            $gpV  = if ($gpHive) { $gpHive.$gpProp    } else { $null }
            if ($null -ne $mdmV) {
                $wuRows.Add([PSCustomObject]@{ Policy=$label; Value=(& $fmtScript $mdmV); Source='MDM/Intune' })
            } elseif ($null -ne $gpV) {
                $wuRows.Add([PSCustomObject]@{ Policy=$label; Value=(& $fmtScript $gpV);  Source='Group Policy' })
            }
        }

        & $addWuRow 'Quality Update Deferral'        'DeferQualityUpdatesPeriodInDays'       $wuGp  'DeferQualityUpdatesPeriodInDays'       { param($v) "$v day(s)" }
        & $addWuRow 'Feature Update Deferral'        'DeferFeatureUpdatesPeriodInDays'        $wuGp  'DeferFeatureUpdatesPeriodInDays'        { param($v) "$v day(s)" }
        & $addWuRow 'Quality Update Deadline'        'ConfigureDeadlineForQualityUpdates'     $wuGp  'ConfigureDeadlineForQualityUpdates'     { param($v) "$v day(s)" }
        & $addWuRow 'Feature Update Deadline'        'ConfigureDeadlineForFeatureUpdates'     $wuGp  'ConfigureDeadlineForFeatureUpdates'     { param($v) "$v day(s)" }
        & $addWuRow 'Deadline Grace Period'          'ConfigureDeadlineGracePeriod'           $wuGp  'ConfigureDeadlineGracePeriod'           { param($v) "$v day(s)" }
        & $addWuRow 'Deadline Grace Period (Driver)' 'ConfigureDeadlineGracePeriodForFeatureUpdates' $wuGp 'ConfigureDeadlineGracePeriodForFeatureUpdates' { param($v) "$v day(s)" }
        & $addWuRow 'Pause Quality Updates'          'PauseQualityUpdates'                    $wuGp  'PauseQualityUpdates'                    { param($v) if ([int]$v -eq 1) { 'PAUSED' } else { 'Not paused (0)' } }
        & $addWuRow 'Pause Feature Updates'          'PauseFeatureUpdates'                    $wuGp  'PauseFeatureUpdates'                    { param($v) if ([int]$v -eq 1) { 'PAUSED' } else { 'Not paused (0)' } }
        & $addWuRow 'Target Release Version'         'TargetReleaseVersion'                   $wuGp  'TargetReleaseVersion'                   { param($v) if ([int]$v -eq 1) { 'Enabled (1)' } else { "Disabled ($v)" } }
        & $addWuRow 'Target Release Version Info'    'TargetReleaseVersionInfo'               $wuGp  'TargetReleaseVersionInfo'               { param($v) "$v" }
        $auMdm = if ($wuMdm) { $wuMdm.AllowAutoUpdate } else { $null }
        $auGp  = if ($wuGpAu) { $wuGpAu.AUOptions    } else { $null }
        $auFmt = { param($v) switch ([int]$v) { 2{'Notify before download (2)'} 3{'Auto download, notify install (3)'} 4{'Auto download + scheduled install (4)'} 5{'Local admin chooses (5)'} 6{'Auto download + notify — Intune (6)'} default{"Mode $v"} } }
        [void]$wuConsumedProps.Add('AllowAutoUpdate'); [void]$wuConsumedProps.Add('AUOptions')
        if ($null -ne $auMdm) { $wuRows.Add([PSCustomObject]@{ Policy='Auto Update Behavior'; Value=(& $auFmt $auMdm); Source='MDM/Intune'    }) }
        elseif ($null -ne $auGp) { $wuRows.Add([PSCustomObject]@{ Policy='Auto Update Behavior'; Value=(& $auFmt $auGp);  Source='Group Policy' }) }
        & $addWuRow 'WU for Business Channel'        'BranchReadinessLevel'                   $wuGp  'BranchReadinessLevel'                   { param($v) switch ([int]$v) { 2{'General Availability (2)'} 4{'Release Preview (4)'} 8{'Beta (8)'} 16{'Dev (16)'} 32{'Canary (32)'} default{"$v"} } }
        & $addWuRow 'WU Drivers in Quality Updates'  'ExcludeWUDriversInQualityUpdate'        $wuGp  'ExcludeWUDriversInQualityUpdate'        { param($v) if ([int]$v -eq 1) { 'Excluded (1)' } else { 'Included (0)' } }
        & $addWuRow 'Hotpatch (Rebootless Updates)'  'AllowRebootlessUpdates'                 $null  $null                                    { param($v) if ([int]$v -eq 1) { 'Enabled (1)' } else { "Disabled ($v)" } }
        & $addWuRow 'Disable Safeguard Holds'        'DisableWUfBSafeguards'                  $wuGp  'DisableWUfBSafeguards'                  { param($v) if ([int]$v -eq 1) { 'Holds disabled (1)' } else { 'Holds active (0)' } }
        if ($wuGpAu) {
            $noAuto = $wuGpAu.NoAutoUpdate
            if ($null -ne $noAuto) { [void]$wuConsumedProps.Add('NoAutoUpdate'); $wuRows.Add([PSCustomObject]@{ Policy='Disable Automatic Updates'; Value=if([int]$noAuto -eq 1){'Disabled (1)'}else{"Enabled ($noAuto)"}; Source='Group Policy' }) }
            $noUpd = $wuGpAu.NoAutoRebootWithLoggedOnUsers
            if ($null -ne $noUpd) { [void]$wuConsumedProps.Add('NoAutoRebootWithLoggedOnUsers'); $wuRows.Add([PSCustomObject]@{ Policy='No Auto-Reboot with Logged-on Users'; Value=if([int]$noUpd -eq 1){'Suppressed (1)'}else{"Off ($noUpd)"}; Source='Group Policy' }) }
            $wsus = $wuGpAu.UseWUServer
            if ($null -ne $wsus) { [void]$wuConsumedProps.Add('UseWUServer'); $wuRows.Add([PSCustomObject]@{ Policy='Use WSUS Server'; Value=if([int]$wsus -eq 1){'Yes (1)'}else{"No ($wsus)"}; Source='Group Policy' }) }
        }
        if ($wuGp) {
            $wsusUrl = $wuGp.WUServer
            if ($wsusUrl) { [void]$wuConsumedProps.Add('WUServer'); $wuRows.Add([PSCustomObject]@{ Policy='WSUS Server URL'; Value="$wsusUrl"; Source='Group Policy' }) }
            $wsusStatUrl = $wuGp.WUStatusServer
            if ($wsusStatUrl) { [void]$wuConsumedProps.Add('WUStatusServer'); $wuRows.Add([PSCustomObject]@{ Policy='WSUS Status Server URL'; Value="$wsusStatUrl"; Source='Group Policy' }) }
        }
        # Dynamic catch-all: pick up any WU policy not already listed above
        $wuSkipProps = @('PSPath','PSParentPath','PSChildName','PSDrive','PSProvider')
        # Scan MDM registry (Update CSP)
        if ($wuMdm) {
            $wuMdm.PSObject.Properties | Where-Object { $_.Name -notin $wuSkipProps -and $_.Name -notmatch '_(ProviderSet|WinningProvider)$' } | ForEach-Object {
                if (-not $wuConsumedProps.Contains($_.Name)) {
                    $displayName = $_.Name -creplace '([a-z])([A-Z])','$1 $2'
                    [void]$wuConsumedProps.Add($_.Name)
                    $wuRows.Add([PSCustomObject]@{ Policy=$displayName; Value="$($_.Value)"; Source='MDM/Intune' })
                }
            }
        }
        # Scan GP registry (WindowsUpdate)
        if ($wuGp) {
            $wuGp.PSObject.Properties | Where-Object { $_.Name -notin $wuSkipProps } | ForEach-Object {
                if (-not $wuConsumedProps.Contains($_.Name)) {
                    $displayName = $_.Name -creplace '([a-z])([A-Z])','$1 $2'
                    [void]$wuConsumedProps.Add($_.Name)
                    $wuRows.Add([PSCustomObject]@{ Policy=$displayName; Value="$($_.Value)"; Source='Group Policy' })
                }
            }
        }
        # Scan GP registry (WindowsUpdate\AU)
        if ($wuGpAu) {
            $wuGpAu.PSObject.Properties | Where-Object { $_.Name -notin $wuSkipProps } | ForEach-Object {
                if (-not $wuConsumedProps.Contains($_.Name)) {
                    $displayName = $_.Name -creplace '([a-z])([A-Z])','$1 $2'
                    [void]$wuConsumedProps.Add($_.Name)
                    $wuRows.Add([PSCustomObject]@{ Policy=$displayName; Value="$($_.Value)"; Source='Group Policy (AU)' })
                }
            }
        }
        $policies = if ($wuRows.Count -gt 0) { $wuRows } else { $null }

        # ── Feature update readiness ──────────────────────────────────────
        $readPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\TargetVersionUpgradeExperienceIndicators'
        # Global safeguard hold from Appraiser\GWX
        $gwxPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Appraiser\GWX'
        $gwx = Get-ItemProperty $gwxPath -EA SilentlyContinue
        $gwxHold = ($null -ne $gwx -and $null -ne $gwx.GStatus -and [int]$gwx.GStatus -eq 0)
        $readItems = @()
        if (Test-Path $readPath) {
            Get-ChildItem $readPath -EA SilentlyContinue | ForEach-Object {
                $p = Get-ItemProperty $_.PSPath -EA SilentlyContinue
                if ($p.DestBuildNum) {
                    $gStatus = $p.GStatus
                    $channelHold = ($null -ne $gStatus -and [int]$gStatus -eq 0)
                    $hasSafeguardHold = $channelHold -or $gwxHold
                    $statusColor = if ($hasSafeguardHold) {
                        'Safeguard Hold'
                    } else {
                        switch ($p.UpgEx) {
                            'Green'  { 'Ready' }
                            'Red'    { 'Blocked' }
                            default  { $p.UpgEx }
                        }
                    }
                    # Prefer per-channel GatedBlockId/Reason, fall back to GWX global values
                    $chBlockId = if ($p.GatedBlockId -and $p.GatedBlockId -ne '0' -and $p.GatedBlockId -ne '{None}') { "$($p.GatedBlockId)" } else { $null }
                    $chBlockReason = if ($p.GatedBlockReason -and $p.GatedBlockReason -ne '{None}') { $p.GatedBlockReason } else { $null }
                    $safeguardId = if ($hasSafeguardHold) {
                        if ($chBlockId) { $chBlockId }
                        elseif ($gwxHold -and $gwx.GatedBlockId -and $gwx.GatedBlockId -ne '0' -and $gwx.GatedBlockId -ne '{None}') { "$($gwx.GatedBlockId)" }
                        else { '' }
                    } else { '' }
                    $blockReason = if ($hasSafeguardHold) {
                        if ($chBlockReason) { $chBlockReason }
                        elseif ($gwxHold -and $gwx.GatedBlockReason -and $gwx.GatedBlockReason -ne '{None}') { $gwx.GatedBlockReason }
                        else { '' }
                    } else { '' }
                    $failedPrereqs = if ($p.FailedPrereqs -and $p.FailedPrereqs -ne '{None}') { $p.FailedPrereqs } else { '' }
                    $readItems += [PSCustomObject]@{
                        Channel       = $_.PSChildName
                        TargetVersion = $p.CurrentTargetOs
                        TargetBuild   = $p.DestBuildNum
                        Status        = $statusColor
                        SafeguardId   = $safeguardId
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

        return [PSCustomObject]@{
            Error        = $null
            History      = ($history | Sort-Object Time)
            WuService    = if ($wuSvc) { [string]$wuSvc } else { 'Unknown' }
            LastScan     = if ($lastScan) { $lastScan } else { 'N/A' }
            LastDownload = if ($lastDownload) { $lastDownload } else { 'N/A' }
            LastInstall  = if ($lastInstall) { $lastInstall } else { 'N/A' }
            Services     = $services
            SvcHealthy   = $svcHealthy
            Pending      = $pendingList
            Policies     = $policies
            Readiness    = $readItems
        }
    }

    # ── Delivery Optimization: collect scriptblock (runs in separate runspace) ──
    $doCollectScript = {
        $doModeMap   = @{ 0='Off (HTTP only)'; 1='LAN only'; 2='Group'; 3='Internet'; 99='Simple (no peering)'; 100='Bypass' }
        $fmtBytes    = { param($b) if ($b -ge 1GB) { "{0:N1} GB" -f ($b/1GB) } elseif ($b -ge 1MB) { "{0:N1} MB" -f ($b/1MB) } elseif ($b -ge 1KB) { "{0:N1} KB" -f ($b/1KB) } else { "$b B" } }

        $doSnap      = Get-DeliveryOptimizationPerfSnap -EA SilentlyContinue
        $doMonth     = Get-DeliveryOptimizationPerfSnapThisMonth -EA SilentlyContinue

        $doStats = [ordered]@{
            'Download Mode'    = if ($doSnap) { if ($doModeMap.ContainsKey([int]$doSnap.DownloadMode)) { $doModeMap[[int]$doSnap.DownloadMode] } else { "Mode $($doSnap.DownloadMode)" } } else { 'N/A' }
            'Active Downloads' = if ($doSnap) { $doSnap.BackgroundDownloadCount + $doSnap.ForegroundDownloadCount } else { 'N/A' }
            'Connected Peers'  = if ($doSnap) { $doSnap.NumberOfPeers } else { 'N/A' }
            'Cache Size'       = if ($doSnap) { & $fmtBytes $doSnap.CacheSizeBytes } else { 'N/A' }
            'Available Disk'   = if ($doSnap) { & $fmtBytes $doSnap.AvailableDiskBytes } else { 'N/A' }
            'Downlink Speed'   = if ($doSnap) { "{0:N0} Kbps" -f ($doSnap.DownlinkBps / 1000) } else { 'N/A' }
            'Uplink Speed'     = if ($doSnap) { "{0:N0} Kbps" -f ($doSnap.UplinkBps / 1000) } else { 'N/A' }
        }
        $doMonthStart = if ($doMonth) { $doMonth.MonthStartDate.ToString('yyyy-MM-dd') } else { '' }
        $doMonthData = [ordered]@{
            "From CDN (since $doMonthStart)"              = if ($doMonth) { & $fmtBytes $doMonth.DownloadHttpBytes } else { 'N/A' }
            "From MCC / Cache Host (since $doMonthStart)" = if ($doMonth) { & $fmtBytes $doMonth.DownloadCacheHostBytes } else { 'N/A' }
            "From LAN Peers (since $doMonthStart)"        = if ($doMonth) { & $fmtBytes $doMonth.DownloadLanBytes } else { 'N/A' }
            "From Internet Peers (since $doMonthStart)"   = if ($doMonth) { & $fmtBytes $doMonth.DownloadInternetBytes } else { 'N/A' }
            "Uploaded to Peers (since $doMonthStart)"     = if ($doMonth) { & $fmtBytes ($doMonth.UploadLanBytes + $doMonth.UploadInternetBytes) } else { 'N/A' }
        }
        $doAnalysis = Get-DeliveryOptimizationLogAnalysis -EA SilentlyContinue
        $doAnalysisData = if ($doAnalysis) { [ordered]@{
            'Total Files Seen'        = $doAnalysis.TotalNumFiles
            'Peering-Eligible Files'  = $doAnalysis.NumFilesEligible
            'Files That Got Peers'    = $doAnalysis.NumFilesGotPeers
            'Overall Efficiency (%)'  = [Math]::Round($doAnalysis.OverallEfficiency * 100, 1)
            'Peering Efficiency (%)'  = [Math]::Round($doAnalysis.EfficiencyInPeeringFiles * 100, 1)
        }} else { $null }

        # DO active configuration (from Get-DOConfig cmdlet)
        $doConfig = $null
        try { $doConfig = Get-DOConfig -EA Stop } catch { }
        $doConfigData = if ($doConfig) { [ordered]@{
            'Download Mode'               = "$($doConfig.DownloadMode) (via $($doConfig.DownloadModeProvider))"
            'BG Download Limit (bps)'     = if ($doConfig.DownBackLimitBps -eq 0) { "0 (unlimited) — $($doConfig.DownBackLimitBpsProvider)" } else { "$($doConfig.DownBackLimitBps) bps — $($doConfig.DownBackLimitBpsProvider)" }
            'FG Download Limit (bps)'     = if ($doConfig.DownloadForegroundLimitBps -eq 0) { "0 (unlimited) — $($doConfig.DownloadForegroundLimitBpsProvider)" } else { "$($doConfig.DownloadForegroundLimitBps) bps — $($doConfig.DownloadForegroundLimitBpsProvider)" }
            'BG Download Limit (%)'       = "$($doConfig.DownBackLimitPct) % — $($doConfig.DownBackLimitPctProvider)"
            'FG Download Limit (%)'       = "$($doConfig.DownloadForegroundLimitPct) % — $($doConfig.DownloadForegroundLimitPctProvider)"
            'Max Upload Rate (%)'         = "$($doConfig.MaxUploadRatePct) % — $($doConfig.MaxUploadRateProvider)"
            'Monthly Upload Cap (GB)'     = if ($doConfig.UploadLimitMonthlyGB -eq 0) { "0 (unlimited) — $($doConfig.UploadLimitMonthlyGBProvider)" } else { "$($doConfig.UploadLimitMonthlyGB) GB — $($doConfig.UploadLimitMonthlyGBProvider)" }
        }} else { $null }

        # DO known-error lookup table
        $doErrorTable = @{
            # ── DO Service (0x80D01xxx) ──
            [Convert]::ToInt32('0x80D01001',16) = 'DO was unable to provide the service'
            # ── DO Job/Download (0x80D02xxx) ──
            [Convert]::ToInt32('0x80D02002',16) = 'Download saw no progress within the defined period'
            [Convert]::ToInt32('0x80D02003',16) = 'Job was not found'
            [Convert]::ToInt32('0x80D02004',16) = 'There were no files in the job'
            [Convert]::ToInt32('0x80D02005',16) = 'No downloads currently exist'
            [Convert]::ToInt32('0x80D0200B',16) = 'Memory stream transfer is not supported'
            [Convert]::ToInt32('0x80D0200C',16) = 'Job not completed/cancelled before max age'
            [Convert]::ToInt32('0x80D0200D',16) = 'No local file path specified for download'
            [Convert]::ToInt32('0x80D02010',16) = 'No file available — no URL generated an error'
            [Convert]::ToInt32('0x80D02011',16) = 'SetProperty/GetProperty called with unknown ID'
            [Convert]::ToInt32('0x80D02012',16) = 'SetProperty() on a read-only property'
            [Convert]::ToInt32('0x80D02013',16) = 'Action not allowed in current job state'
            [Convert]::ToInt32('0x80D02014',16) = 'No errors have occurred (error info unavailable)'
            [Convert]::ToInt32('0x80D02015',16) = 'GetProperty() on a write-only property'
            [Convert]::ToInt32('0x80D02016',16) = 'Integrity check required but info not specified'
            [Convert]::ToInt32('0x80D02017',16) = 'Integrity check required but info not retrievable'
            [Convert]::ToInt32('0x80D02018',16) = 'No download sink (file or stream) specified'
            [Convert]::ToInt32('0x80D02019',16) = 'Cannot set download sink — another type already set'
            [Convert]::ToInt32('0x80D0201A',16) = 'Unable to determine file size from HTTP 200'
            [Convert]::ToInt32('0x80D0201B',16) = 'Decryption key given but CDN file not encrypted'
            [Convert]::ToInt32('0x80D0201C',16) = 'Unable to determine file size from HTTP 206'
            [Convert]::ToInt32('0x80D0201D',16) = 'Unable to determine file size from HTTP 2xx'
            [Convert]::ToInt32('0x80D0201E',16) = 'User consent to access network required'
            [Convert]::ToInt32('0x80D02200',16) = 'Download started without providing a URI'
            [Convert]::ToInt32('0x80D02201',16) = 'Download started without providing content ID'
            [Convert]::ToInt32('0x80D02202',16) = 'Specified content ID is invalid'
            [Convert]::ToInt32('0x80D02203',16) = 'Ranges unexpected for current download'
            [Convert]::ToInt32('0x80D02204',16) = 'Ranges expected for current download'
            # ── DO Policy/Throttling (0x80D03xxx) ──
            [Convert]::ToInt32('0x80D03001',16) = 'Download not allowed — participation throttling'
            [Convert]::ToInt32('0x80D03002',16) = 'Download not allowed — user/admin settings'
            [Convert]::ToInt32('0x80D03801',16) = 'Paused — cost policy restrictions'
            [Convert]::ToInt32('0x80D03802',16) = 'Download mode restricted by content policy'
            [Convert]::ToInt32('0x80D03803',16) = 'Paused — cellular network + policy restrictions'
            [Convert]::ToInt32('0x80D03804',16) = 'Paused — non-AC power (battery)'
            [Convert]::ToInt32('0x80D03805',16) = 'Paused — loss of network connectivity'
            [Convert]::ToInt32('0x80D03806',16) = 'Download mode restricted by policy'
            [Convert]::ToInt32('0x80D03807',16) = 'Paused — VPN network detected'
            [Convert]::ToInt32('0x80D03808',16) = 'Paused — critical memory usage on system'
            [Convert]::ToInt32('0x80D03809',16) = 'Download mode restricted — cache folder absent'
            [Convert]::ToInt32('0x80D0380A',16) = 'Unable to contact DO cloud services'
            [Convert]::ToInt32('0x80D0380B',16) = 'Download mode restricted — unregistered caller'
            [Convert]::ToInt32('0x80D0380C',16) = 'Using simple ranges download in simple mode'
            [Convert]::ToInt32('0x80D0380D',16) = 'Paused — unexpected HTTP response (e.g. 204)'
            # ── DO HTTP/Transport (0x80D04xxx) — undocumented internal range ──
            [Convert]::ToInt32('0x80D04001',16) = 'HTTP invalid server response'
            [Convert]::ToInt32('0x80D04002',16) = 'DNS name not resolved'
            [Convert]::ToInt32('0x80D04003',16) = 'HTTP access denied'
            [Convert]::ToInt32('0x80D04004',16) = 'HTTP invalid URL'
            [Convert]::ToInt32('0x80D04005',16) = 'HTTP resource not found'
            [Convert]::ToInt32('0x80D0401B',16) = 'HTTP request timed out'
            [Convert]::ToInt32('0x80D04801',16) = 'MCC/Connected Cache — connection failed'
            [Convert]::ToInt32('0x80D04802',16) = 'MCC/Connected Cache — connectivity issue'
            [Convert]::ToInt32('0x80D04803',16) = 'MCC/Connected Cache — server not reachable'
            [Convert]::ToInt32('0x80D0482A',16) = 'MCC/Connected Cache — download error'
            # ── DO HTTP Server (0x80D05xxx) ──
            [Convert]::ToInt32('0x80D05001',16) = 'HTTP response data size mismatch'
            [Convert]::ToInt32('0x80D05002',16) = 'HTTP server certificate validation failed'
            [Convert]::ToInt32('0x80D05010',16) = 'Specified byte range is invalid'
            [Convert]::ToInt32('0x80D05011',16) = 'Server does not support Range protocol header'
            [Convert]::ToInt32('0x80D05012',16) = 'Byte ranges contain overlapping ranges'
            # ── DO Core/P2P (0x80D06xxx) ──
            [Convert]::ToInt32('0x80D06800',16) = 'Too many bad pieces found during upload'
            [Convert]::ToInt32('0x80D06802',16) = 'Fatal error encountered in core'
            [Convert]::ToInt32('0x80D06803',16) = 'Services response was empty JSON'
            [Convert]::ToInt32('0x80D06804',16) = 'Received bad or incomplete data for piece'
            [Convert]::ToInt32('0x80D06805',16) = 'Content piece hash check failed'
            [Convert]::ToInt32('0x80D06806',16) = 'Piece hash failed but source not banned yet'
            [Convert]::ToInt32('0x80D06807',16) = 'Piece rejected — already exists in cache'
            [Convert]::ToInt32('0x80D06808',16) = 'Piece no longer available in cache'
            [Convert]::ToInt32('0x80D06809',16) = 'Invalid metainfo content'
            [Convert]::ToInt32('0x80D0680A',16) = 'Invalid metainfo version'
            [Convert]::ToInt32('0x80D0680B',16) = 'Swarm is not running'
            [Convert]::ToInt32('0x80D0680C',16) = 'Peer not recognized by connection manager'
            [Convert]::ToInt32('0x80D0680D',16) = 'Peer is banned'
            [Convert]::ToInt32('0x80D0680E',16) = 'Client trying to connect to itself'
            [Convert]::ToInt32('0x80D0680F',16) = 'Socket or peer already connected'
            [Convert]::ToInt32('0x80D06810',16) = 'Max number of connections reached'
            [Convert]::ToInt32('0x80D06811',16) = 'Connection was lost'
            [Convert]::ToInt32('0x80D06812',16) = 'Swarm ID not recognized'
            [Convert]::ToInt32('0x80D06813',16) = 'Handshake length is invalid'
            [Convert]::ToInt32('0x80D06814',16) = 'Socket has been closed'
            [Convert]::ToInt32('0x80D06815',16) = 'Message is too long'
            [Convert]::ToInt32('0x80D06816',16) = 'Message is invalid'
            [Convert]::ToInt32('0x80D06817',16) = 'Peer is an upload'
            [Convert]::ToInt32('0x80D06818',16) = 'Cannot pin swarm — not in peering mode'
            [Convert]::ToInt32('0x80D06819',16) = 'Cannot delete pinned swarm without force flag'
            # ── Common Windows HRESULTs (frequently seen in DO logs) ──
            [int]0x80004002  = 'E_NOINTERFACE — COM interface not supported'
            [int]0x80004005  = 'E_FAIL — unspecified failure'
            [int]0x8000FFFF  = 'E_UNEXPECTED — unexpected failure'
            [Convert]::ToInt32('0x80070002',16) = 'ERROR_FILE_NOT_FOUND — file or registry key not found'
            [Convert]::ToInt32('0x80070005',16) = 'E_ACCESSDENIED — access denied'
            [Convert]::ToInt32('0x80070006',16) = 'E_HANDLE — invalid handle'
            [Convert]::ToInt32('0x8007000E',16) = 'E_OUTOFMEMORY — out of memory'
            [Convert]::ToInt32('0x8007054C',16) = 'ERROR_NO_SYSTEM_RESOURCES — insufficient system resources'
            [Convert]::ToInt32('0x8007070C',16) = 'RPC_S_INVALID_OBJECT — invalid RPC object'
            [Convert]::ToInt32('0x80072EE2',16) = 'WININET_E_TIMEOUT — HTTP request timed out'
            [Convert]::ToInt32('0x80072EE7',16) = 'WININET_E_NAME_NOT_RESOLVED — server name could not be resolved'
            [Convert]::ToInt32('0x80072EFD',16) = 'WININET_E_CONNECTION_ABORTED — connection with server reset'
            [Convert]::ToInt32('0x80072F8F',16) = 'WININET_E_DECODING_FAILED — SSL certificate error'
            [Convert]::ToInt32('0x80190190',16) = 'HTTP_E_STATUS_BAD_REQUEST — HTTP 400'
            [Convert]::ToInt32('0x80190191',16) = 'HTTP_E_STATUS_DENIED — HTTP 401 Unauthorized'
            [Convert]::ToInt32('0x80190193',16) = 'HTTP_E_STATUS_NOT_FOUND — HTTP 403/404'
            [Convert]::ToInt32('0x80190194',16) = 'HTTP_E_STATUS_NOT_FOUND — HTTP 404'
            [Convert]::ToInt32('0x80190197',16) = 'HTTP_E_STATUS_PROXY_AUTH_REQ — HTTP 407'
            [Convert]::ToInt32('0x80190198',16) = 'HTTP_E_STATUS_REQUEST_TIMEOUT — HTTP 408'
            [Convert]::ToInt32('0x801901F4',16) = 'HTTP_E_STATUS_SERVER_ERROR — HTTP 500'
            [Convert]::ToInt32('0x801901F7',16) = 'HTTP_E_STATUS_BAD_GATEWAY — HTTP 503'
            [Convert]::ToInt32('0x80190003',16) = 'HTTP redirect (302) — resource moved'
        }

        # DO log entries (all levels, last 15 days) — from Get-DeliveryOptimizationLog
        $doErrors = @()
        try {
            $startDate = (Get-Date).AddDays(-15)
            $doLogEntries = Get-DeliveryOptimizationLog -EA Stop
            $allEntries = $doLogEntries | Where-Object { $_.TimeCreated -gt $startDate } | Sort-Object TimeCreated -Descending
            foreach ($entry in $allEntries) {
                $hasCode = $null -ne $entry.ErrorCode
                $hexCode = if ($hasCode) { '0x{0:X8}' -f $entry.ErrorCode } else { '' }
                $desc = if ($hasCode) { $doErrorTable[$entry.ErrorCode] } else { $null }

                # For entries without ErrorCode, try to extract inline HRESULT from Message
                $inlineHex = ''
                if (-not $hasCode -and $entry.Message -match '(?:failed|hr|error)[:\s]+([0-9A-Fa-f]{8})\b') {
                    $inlineHex = "0x$($Matches[1].ToUpper())"
                    try {
                        $inlineInt = [Convert]::ToInt32($inlineHex, 16)
                        if (-not $desc) { $desc = $doErrorTable[$inlineInt] }
                    } catch {}
                }

                $lvl = if ($entry.LevelName) { $entry.LevelName } else { 'Info' }
                # Normalize level names
                if ($lvl -eq 'Information') { $lvl = 'Info' }
                switch ($lvl) {
                    'Critical' { $sbg = '#FDECEA'; $sfg = '#C62828' }
                    'Error'    { $sbg = '#FDECEA'; $sfg = '#C62828' }
                    'Warning'  { $sbg = '#FFF9C4'; $sfg = '#F57F17' }
                    'Info'     { $sbg = '#E6F4EA'; $sfg = '#1E7E34' }
                    default    { $sbg = '#E3F2FD'; $sfg = '#1565C0' }
                }

                $displayCode = if ($hexCode) { $hexCode } elseif ($inlineHex) { "$inlineHex *" } else { '' }
                $shortMsg = if ($desc) { $desc } elseif ($entry.Message.Length -gt 150) { $entry.Message.Substring(0,150) + '...' } else { $entry.Message }
                $fullMsg = $entry.Message
                $tip = "Time: $($entry.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'))`nLevel: $lvl"
                if ($displayCode) { $tip += "`nError Code: $displayCode" }
                $tip += "`nFunction: $($entry.Function)"
                if ($desc) { $tip += "`nDescription: $desc" }
                $tip += "`n`nMessage:`n$fullMsg"
                $doErrors += [PSCustomObject]@{
                    Time         = $entry.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')
                    Level        = $lvl
                    StatusBg     = $sbg
                    StatusFg     = $sfg
                    ErrorCode    = $displayCode
                    Function     = $entry.Function
                    Description  = if ($desc) { $desc } else { '' }
                    ShortMessage = $shortMsg
                    FullMessage  = $fullMsg
                    ToolTip      = $tip
                }
            }
        } catch { }

        # DO policies
        $mdmPol = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\DeliveryOptimization' -EA SilentlyContinue
        $gpPol  = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'             -EA SilentlyContinue
        $doVal = {
            param($mdmProp, $gpProp)
            $mdmV = if ($mdmPol) { $mdmPol.$mdmProp } else { $null }
            $gpV  = if ($gpPol)  { $gpPol.$gpProp   } else { $null }
            if ($null -ne $mdmV) { [PSCustomObject]@{ V=$mdmV; Src='MDM/Intune' } }
            elseif ($null -ne $gpV) { [PSCustomObject]@{ V=$gpV;  Src='Group Policy' } }
            else { $null }
        }
        $doRows = [System.Collections.Generic.List[PSCustomObject]]::new()
        $doConsumedProps = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $addDoRow = {
            param($label, $mdmProp, $gpProp, $fmtScript)
            $r = & $doVal $mdmProp $gpProp
            if ($null -ne $r) {
                $display = if ($fmtScript) { & $fmtScript $r.V } else { "$($r.V)" }
                $doRows.Add([PSCustomObject]@{ Policy=$label; Value=$display; Source=$r.Src })
            }
            if ($mdmProp) { [void]$doConsumedProps.Add($mdmProp) }
            if ($gpProp)  { [void]$doConsumedProps.Add($gpProp)  }
        }
        $dmPol = & $doVal 'DODownloadMode' 'DODownloadMode'
        [void]$doConsumedProps.Add('DODownloadMode')
        if ($dmPol) {
            $v = [int]$dmPol.V
            $dmLabel = if ($doModeMap.ContainsKey($v)) { $doModeMap[$v] } else { "Mode $v" }
            $doRows.Add([PSCustomObject]@{ Policy='Download Mode'; Value="$dmLabel ($v)"; Source=$dmPol.Src })
        } elseif ($doSnap) {
            $v = [int]$doSnap.DownloadMode
            $dmLabel = if ($doModeMap.ContainsKey($v)) { $doModeMap[$v] } else { "Mode $v" }
            $doRows.Add([PSCustomObject]@{ Policy='Download Mode'; Value="$dmLabel ($v) [not policy-set]"; Source='Live (DO service)' })
        }
        & $addDoRow 'Group ID Source'            'DOGroupIdSource'               'DOGroupIdSource' {
            param($v) $l = switch ([int]$v) { 0{'Not Set (auto)'} 1{'AD Site'} 2{'Authenticated Domain SID'} 3{'DHCP Option ID (opt 234)'} 4{'DNS Suffix'} 5{'Entra ID Tenant ID'} default{"Unknown ($v)"} }; "$l ($v)"
        }
        & $addDoRow 'Group ID (custom GUID)'     'DOGroupId'                     'DOGroupId'       { param($v) "$v" }
        & $addDoRow 'Cache Host'                 'DOCacheHost'                   'DOCacheHost'     { param($v) "$v" }
        & $addDoRow 'Cache Host Source'          'DOCacheHostSource'             'DOCacheHostSource' {
            param($v) $l = switch ([int]$v) { 0{'Not Set'} 1{'DHCP Option 235'} 2{'DHCP Option 235 (Force)'} default{"Unknown ($v)"} }; "$l ($v)"
        }
        & $addDoRow 'Restrict Peer Selection By' 'DORestrictPeerSelectionBy'     'DORestrictPeerSelectionBy' {
            param($v) $l = switch ([int]$v) { 0{'None'} 1{'Subnet Mask'} 2{'Local Discovery (DNS-SD)'} default{"Unknown ($v)"} }; "$l ($v)"
        }
        & $addDoRow 'Max Cache Size (%)'         'DOMaxCacheSize'                'DOMaxCacheSize'              { param($v) if ([int]$v -eq 0) { "0 (default 20%)" } else { "$v %" } }
        & $addDoRow 'Max Cache Size (GB)'        'DOAbsoluteMaxCacheSize'        'DOAbsoluteMaxCacheSize'      { param($v) if ([int]$v -eq 0) { "0 (not set)" } else { "$v GB" } }
        & $addDoRow 'Max Cache Age'              'DOMaxCacheAge'                 'DOMaxCacheAge'               { param($v) if ([int]$v -eq 0) { "0 (unlimited)" } else { "$v sec ($([Math]::Round([int]$v/86400,1)) days)" } }
        & $addDoRow 'Max BG Bandwidth (KB/s)'    'DOMaxBackgroundDownloadBandwidth' 'DOMaxBackgroundDownloadBandwidth' { param($v) if ([int]$v -eq 0) { "0 (dynamic)" } else { "$v KB/s" } }
        & $addDoRow 'Max FG Bandwidth (KB/s)'    'DOMaxForegroundDownloadBandwidth' 'DOMaxForegroundDownloadBandwidth' { param($v) if ([int]$v -eq 0) { "0 (dynamic)" } else { "$v KB/s" } }
        & $addDoRow 'Allow VPN Peer Caching'     'DOAllowVPNPeerCaching'         'DOAllowVPNPeerCaching'       { param($v) if ([int]$v -eq 1) { 'Yes (1)' } else { 'No (0)' } }
        & $addDoRow 'Monthly Upload Cap (GB)'    'DOMonthlyUploadDataCap'        'DOMonthlyUploadDataCap'      { param($v) if ([int]$v -eq 0) { "0 (unlimited)" } else { "$v GB" } }

        # Dynamic catch-all: pick up any DO policy not already listed above
        $skipProps = @('PSPath','PSParentPath','PSChildName','PSDrive','PSProvider')
        # Scan MDM registry
        if ($mdmPol) {
            $mdmPol.PSObject.Properties | Where-Object { $_.Name -notin $skipProps -and $_.Name -like 'DO*' -and $_.Name -notmatch '_(ProviderSet|WinningProvider)$' } | ForEach-Object {
                if (-not $doConsumedProps.Contains($_.Name)) {
                    $displayName = ($_.Name -replace '^DO','') -creplace '([a-z])([A-Z])','$1 $2'
                    [void]$doConsumedProps.Add($_.Name)
                    $doRows.Add([PSCustomObject]@{ Policy=$displayName; Value="$($_.Value)"; Source='MDM/Intune' })
                }
            }
        }
        # Scan GP registry
        if ($gpPol) {
            $gpPol.PSObject.Properties | Where-Object { $_.Name -notin $skipProps -and $_.Name -like 'DO*' } | ForEach-Object {
                if (-not $doConsumedProps.Contains($_.Name)) {
                    $displayName = ($_.Name -replace '^DO','') -creplace '([a-z])([A-Z])','$1 $2'
                    [void]$doConsumedProps.Add($_.Name)
                    $doRows.Add([PSCustomObject]@{ Policy=$displayName; Value="$($_.Value)"; Source='Group Policy' })
                }
            }
        }

        $doPolicies = if ($doRows.Count -gt 0) { $doRows } else { $null }

        # Merge Get-DOConfig active values into policies list, deduplicating by policy name
        $mergedPolicies = [System.Collections.Generic.List[PSCustomObject]]::new()
        $policyNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        # Add MDM/GP policies first (they take precedence)
        if ($doPolicies) {
            foreach ($row in $doPolicies) {
                $mergedPolicies.Add($row)
                [void]$policyNames.Add($row.Policy)
            }
        }
        # Add Get-DOConfig entries only if not already covered by a policy
        if ($doConfigData) {
            foreach ($kv in $doConfigData.GetEnumerator()) {
                if (-not $policyNames.Contains($kv.Key)) {
                    $mergedPolicies.Add([PSCustomObject]@{ Policy=$kv.Key; Value=$kv.Value; Source='Default' })
                }
            }
        }
        $finalPolicies = if ($mergedPolicies.Count -gt 0) { $mergedPolicies } else { $null }

        return [PSCustomObject]@{
            Error        = $null
            DOStats      = $doStats
            DOMonth      = $doMonthData
            DOAnalysis   = $doAnalysisData
            DOConfig     = $doConfigData
            DOErrors     = $doErrors
            DOPolicies   = $finalPolicies
        }
    }

    # ── Windows Updates: spinner helpers ─────────────────────────────────────────
    $startWuSpinner = {
        param($canvas)
        $canvas.Children.Clear()
        $dots = [System.Collections.Generic.List[System.Windows.Shapes.Ellipse]]::new()
        for ($d = 0; $d -lt 5; $d++) {
            $el = [System.Windows.Shapes.Ellipse]::new()
            $el.Width = 10; $el.Height = 10
            $el.Fill = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#0067C0')
            $el.Opacity = 0.25
            [System.Windows.Controls.Canvas]::SetLeft($el, $d * 12)
            [System.Windows.Controls.Canvas]::SetTop($el, 20)
            $canvas.Children.Add($el) | Out-Null; $dots.Add($el)
        }
        $Script:_wu_tab_dots = $dots; $Script:_wu_tab_idx = 0
        $Script:_wu_tab_timer = New-Object System.Windows.Threading.DispatcherTimer
        $Script:_wu_tab_timer.Interval = [TimeSpan]::FromMilliseconds(120)
        $Script:_wu_tab_timer.Add_Tick({
            for ($d = 0; $d -lt $Script:_wu_tab_dots.Count; $d++) {
                $Script:_wu_tab_dots[$d].Opacity = if ($d -eq $Script:_wu_tab_idx) { 1.0 } else { 0.25 }
            }
            $Script:_wu_tab_idx = ($Script:_wu_tab_idx + 1) % $Script:_wu_tab_dots.Count
        })
        $Script:_wu_tab_timer.Start()
    }
    $stopWuSpinner = { if ($Script:_wu_tab_timer) { $Script:_wu_tab_timer.Stop() } }

    # ── Windows Updates: filter helper ───────────────────────────────────────────
    $Script:_wu_tab_allHistory = @()
    $Script:_wu_tab_loaded     = $false

    $applyWuFilters = {
        if (-not $Script:_wu_tab_loaded) { return }
        $wuHistoryList.Items.Clear()
        $tf = ($wuFilterType.SelectedItem).Content
        $sf = ($wuFilterSource.SelectedItem).Content
        $kw = $wuFilterSearch.Text.Trim()
        $fromDate = $wuFilterFrom.SelectedDate
        $toDate   = $wuFilterTo.SelectedDate
        $filtered = $Script:_wu_tab_allHistory
        if ($tf -ne 'All')  { $filtered = @($filtered | Where-Object { $_.Type   -eq $tf }) }
        if ($sf -ne 'All')  { $filtered = @($filtered | Where-Object { $_.Source -eq $sf }) }
        if ($fromDate) {
            $fromDt = [datetime]$fromDate
            $filtered = @($filtered | Where-Object {
                try { [datetime]::Parse($_.Time) -ge $fromDt } catch { $true }
            })
        }
        if ($toDate) {
            $toDt = ([datetime]$toDate).Date.AddDays(1)
            $filtered = @($filtered | Where-Object {
                try { [datetime]::Parse($_.Time) -lt $toDt } catch { $true }
            })
        }
        if ($kw -ne '')     { $filtered = @($filtered | Where-Object { $_.Title -like "*$kw*" -or $_.KB -like "*$kw*" -or $_.Source -like "*$kw*" -or $_.ErrorCode -like "*$kw*" }) }

        # Group consecutive identical events (same Type + Title + KB + Source + ErrorCode)
        $grouped = [System.Collections.Generic.List[PSCustomObject]]::new()
        $totalBeforeGroup = $filtered.Count
        foreach ($row in $filtered) {
            $key = "$($row.Type)|$($row.Title)|$($row.KB)|$($row.Source)|$($row.ErrorCode)"
            $prev = if ($grouped.Count -gt 0) { $grouped[$grouped.Count - 1] } else { $null }
            if ($prev -and $prev._groupKey -eq $key) {
                $prev._repeatTimes.Add($row.Time)
            } else {
                $clone = $row.PSObject.Copy()
                $clone | Add-Member -NotePropertyName _groupKey    -NotePropertyValue $key -Force
                $clone | Add-Member -NotePropertyName _repeatTimes -NotePropertyValue ([System.Collections.Generic.List[string]]::new()) -Force
                $grouped.Add($clone)
            }
        }

        foreach ($row in $grouped) {
            $repeatCount = $row._repeatTimes.Count
            # Badge properties
            $row | Add-Member -NotePropertyName RepeatBadge      -NotePropertyValue "x$($repeatCount + 1)" -Force
            $row | Add-Member -NotePropertyName RepeatBadgeVis   -NotePropertyValue $(if ($repeatCount -gt 0) { 'Visible' } else { 'Collapsed' }) -Force
            $row | Add-Member -NotePropertyName RepeatSectionVis -NotePropertyValue $(if ($repeatCount -gt 0) { 'Visible' } else { 'Collapsed' }) -Force
            # Timestamps for the expand panel
            if ($repeatCount -gt 0) {
                $allTimes = @($row.Time) + @($row._repeatTimes)
                $row | Add-Member -NotePropertyName RepeatTimestamps -NotePropertyValue ($allTimes -join '  |  ') -Force
            } else {
                $row | Add-Member -NotePropertyName RepeatTimestamps -NotePropertyValue '' -Force
            }
            # Build tooltip
            $parts = @()
            if ($row.Title)      { $parts += $row.Title }
            if ($row.Source)     { $parts += "Source    : $($row.Source)" }
            if ($row.Version)    { $parts += "Version   : $($row.Version)" }
            if ($row.ClientId)   { $parts += "Client ID : $($row.ClientId)" }
            if ($row.UpdateGuid) { $parts += "GUID      : $($row.UpdateGuid)" }
            if ($row.ErrorCode)  { $parts += "Error     : $($row.ErrorCode)" }
            if ($row.RawMessage) { $parts += ''; $parts += $row.RawMessage }
            $row | Add-Member -NotePropertyName ToolTip -NotePropertyValue (($parts -join "`n").Trim()) -Force
            $wuHistoryList.Items.Add($row) | Out-Null
        }
        $shownCount = $wuHistoryList.Items.Count
        $collapsed  = $totalBeforeGroup - $shownCount
        $statusText = "$shownCount event(s) shown."
        if ($collapsed -gt 0) { $statusText += " ($collapsed repeated event(s) grouped)" }
        $wuStatusBar.Text = $statusText
        if ($wuHistoryList.Items.Count -gt 0) {
            $wuHistoryList.ScrollIntoView($wuHistoryList.Items[$wuHistoryList.Items.Count - 1])
        }
    }

    # ── Windows Updates: async loader ────────────────────────────────────────────
    $startWuLoadAsync = {
        if ($Script:_ulv_wu_pollTimer) { try { $Script:_ulv_wu_pollTimer.Stop() } catch {} }
        if ($Script:_ulv_wu_ps) { try { $Script:_ulv_wu_ps.Dispose() } catch {} }
        if ($Script:_ulv_wu_rs) { try { $Script:_ulv_wu_rs.Dispose() } catch {} }

        $wuLoadingOverlay.Visibility = 'Visible'
        & $startWuSpinner -canvas $wuSpinnerCanvas

        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $rs.Open()
        $ps = [System.Management.Automation.PowerShell]::Create()
        $ps.Runspace = $rs
        $ps.AddScript($wuCollectScript) | Out-Null

        $Script:_ulv_wu_ps          = $ps
        $Script:_ulv_wu_rs          = $rs
        $Script:_ulv_wu_asyncResult = $ps.BeginInvoke()

        $Script:_ulv_wu_pollTimer = New-Object System.Windows.Threading.DispatcherTimer
        $Script:_ulv_wu_pollTimer.Interval = [TimeSpan]::FromMilliseconds(300)
        $Script:_ulv_wu_pollTimer.Add_Tick({
            if (-not $Script:_ulv_wu_asyncResult.IsCompleted) { return }
            $Script:_ulv_wu_pollTimer.Stop()
            & $stopWuSpinner
            try {
                $result = $Script:_ulv_wu_ps.EndInvoke($Script:_ulv_wu_asyncResult)
                if ($result -and $result.Error) {
                    $wuLoadingOverlay.Visibility = 'Collapsed'
                    $wuStatusBar.Text = "Error loading update data."
                } elseif ($result -and $result.History) {
                    $Script:_wu_tab_allHistory = $result.History
                    $Script:_wu_tab_loaded = $true
                    # Update summary strip
                    $bc = [System.Windows.Media.BrushConverter]::new()
                    $isHealthy = $result.SvcHealthy
                    $wuSumService.Text  = if ($isHealthy) { 'Healthy' } else { 'Unhealthy' }
                    $wuSumService.Foreground = if ($isHealthy) { $bc.ConvertFromString('#107C10') } else { $bc.ConvertFromString('#C42B1C') }
                    $wuSumService.Tag = $result.Services
                    $wuSumScan.Text     = $result.LastScan
                    $wuSumDownload.Text = $result.LastDownload
                    $wuSumInstall.Text  = $result.LastInstall
                    # Store pending + result for popup (filter nulls — empty arrays become $null across runspace boundaries)
                    $Script:_wu_tab_pending = @($result.Pending | Where-Object { $_ })
                    $wuSumPending.Tag = $Script:_wu_tab_pending
                    $Script:_wu_tab_result  = $result
                    $pendCount = $Script:_wu_tab_pending.Count
                    $wuSumPending.Text  = [string]$pendCount
                    $wuSumPending.Foreground = if ($pendCount -gt 0) { $bc.ConvertFromString('#9D5D00') } else { $bc.ConvertFromString('#107C10') }
                    $wuSumTotal.Text    = [string]$result.History.Count

                    # Populate Update Logs
                    & $applyWuFilters

                    # Populate WU Policies page
                    $wuPolicyList.Items.Clear()
                    if ($result.Policies) {
                        foreach ($row in $result.Policies) { $wuPolicyList.Items.Add($row) | Out-Null }
                    } else {
                        $wuPolicyList.Items.Add([PSCustomObject]@{ Policy='Status'; Value='No WU policies found in MDM or Group Policy'; Source='—' }) | Out-Null
                    }

                    # Populate Feature Readiness page
                    $wuReadinessList.Items.Clear()
                    if ($result.Readiness -and $result.Readiness.Count -gt 0) {
                        foreach ($r in $result.Readiness) { $wuReadinessList.Items.Add($r) | Out-Null }
                    } else {
                        $wuReadinessList.Items.Add([PSCustomObject]@{
                            Channel='N/A'; TargetVersion='N/A'; TargetBuild='N/A'
                            Status='Not available'; BlockReason=''; FailedPrereqs=''; Assessed=''; DataExpiry=''
                        }) | Out-Null
                    }

                    $wuLoadingOverlay.Visibility = 'Collapsed'
                } else {
                    $wuLoadingOverlay.Visibility = 'Collapsed'
                    $wuStatusBar.Text = "No update data found."
                }
            } catch {
                $wuLoadingOverlay.Visibility = 'Collapsed'
                $wuStatusBar.Text = "Error loading update data."
            }
            try { $Script:_ulv_wu_ps.Dispose(); $Script:_ulv_wu_rs.Close(); $Script:_ulv_wu_rs.Dispose() } catch {}
        })
        $Script:_ulv_wu_pollTimer.Start()
    }

    # ── Delivery Optimization: async loader ──────────────────────────────────────
    $Script:_do_tab_loaded  = $false
    $Script:_do_tab_loading = $false
    $startDoLoadAsync = {
        if ($Script:_do_tab_loaded -or $Script:_do_tab_loading) { return }
        $Script:_do_tab_loading = $true
        if ($Script:_ulv_do_pollTimer) { try { $Script:_ulv_do_pollTimer.Stop() } catch {} }
        if ($Script:_ulv_do_ps) { try { $Script:_ulv_do_ps.Dispose() } catch {} }
        if ($Script:_ulv_do_rs) { try { $Script:_ulv_do_rs.Dispose() } catch {} }

        $wuLoadingOverlay.Visibility = 'Visible'
        $wuLoadingLabel.Text = 'Loading Delivery Optimization data...'
        & $startWuSpinner -canvas $wuSpinnerCanvas

        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $rs.Open()
        $ps = [System.Management.Automation.PowerShell]::Create()
        $ps.Runspace = $rs
        $ps.AddScript($doCollectScript) | Out-Null

        $Script:_ulv_do_ps          = $ps
        $Script:_ulv_do_rs          = $rs
        $Script:_ulv_do_asyncResult = $ps.BeginInvoke()

        $Script:_ulv_do_pollTimer = New-Object System.Windows.Threading.DispatcherTimer
        $Script:_ulv_do_pollTimer.Interval = [TimeSpan]::FromMilliseconds(300)
        $Script:_ulv_do_pollTimer.Add_Tick({
            if (-not $Script:_ulv_do_asyncResult.IsCompleted) { return }
            $Script:_ulv_do_pollTimer.Stop()
            & $stopWuSpinner
            try {
                $result = $Script:_ulv_do_ps.EndInvoke($Script:_ulv_do_asyncResult)
                if ($result -and -not $result.Error) {
                    $Script:_do_tab_loaded = $true

                    # Populate DO Stats/Month/Analysis pages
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
                    $wuDOStatsPanel.Children.Clear()
                    $wuDOMonthPanel.Children.Clear()
                    $wuDOAnalysisPanel.Children.Clear()
                    if ($result.DOStats) {
                        foreach ($kv in $result.DOStats.GetEnumerator()) { & $addKV $wuDOStatsPanel $kv.Key $kv.Value }
                    }
                    if ($result.DOMonth) {
                        foreach ($kv in $result.DOMonth.GetEnumerator()) { & $addKV $wuDOMonthPanel $kv.Key $kv.Value }
                    }
                    if ($result.DOAnalysis) {
                        foreach ($kv in $result.DOAnalysis.GetEnumerator()) { & $addKV $wuDOAnalysisPanel $kv.Key $kv.Value }
                    } else {
                        & $addKV $wuDOAnalysisPanel 'Status' 'No analysis data available'
                    }
                    $wuDOErrorList.Items.Clear()
                    $Script:_doLogAllEntries = [System.Collections.ArrayList]@()
                    if ($result.DOErrors -and $result.DOErrors.Count -gt 0) {
                        foreach ($e in $result.DOErrors) { [void]$Script:_doLogAllEntries.Add($e) }
                        $wuDOFilterLevel.SelectedIndex = 0
                        $wuDOFilterSearch.Text = ''
                        & $Script:_applyDOLogFilters
                    } else {
                        $wuDOErrorList.Items.Add([PSCustomObject]@{ Time='—'; Level='Info'; StatusBg='#E6F4EA'; StatusFg='#1E7E34'; ErrorCode=''; Function='—'; ShortMessage='No DO log entries found (last 15 days) or admin rights required'; ToolTip='No data found' }) | Out-Null
                        $wuDOErrorStatus.Text = 'No DO log entries found (last 15 days) or admin rights required'
                    }
                    $wuDOPoliciesList.Items.Clear()
                    if ($result.DOPolicies) {
                        foreach ($row in $result.DOPolicies) { $wuDOPoliciesList.Items.Add($row) | Out-Null }
                    } else {
                        $wuDOPoliciesList.Items.Add([PSCustomObject]@{ Policy='Status'; Value='No configuration or policies found'; Source='—' }) | Out-Null
                    }
                }
            } catch { }
            $Script:_do_tab_loading = $false
            $wuLoadingOverlay.Visibility = 'Collapsed'
            $wuLoadingLabel.Text = 'Loading Windows Update data...'
            try { $Script:_ulv_do_ps.Dispose(); $Script:_ulv_do_rs.Close(); $Script:_ulv_do_rs.Dispose() } catch {}
        })
        $Script:_ulv_do_pollTimer.Start()
    }

    # ── IME Timeline: spinner helpers ───────────────────────────────────────────
    $startImeSpinner = {
        param($canvas)
        $canvas.Children.Clear()
        $dots = [System.Collections.Generic.List[System.Windows.Shapes.Ellipse]]::new()
        for ($d = 0; $d -lt 5; $d++) {
            $el = [System.Windows.Shapes.Ellipse]::new()
            $el.Width = 10; $el.Height = 10
            $el.Fill = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#0067C0')
            $el.Opacity = 0.25
            [System.Windows.Controls.Canvas]::SetLeft($el, $d * 12)
            [System.Windows.Controls.Canvas]::SetTop($el, 20)
            $canvas.Children.Add($el) | Out-Null; $dots.Add($el)
        }
        $Script:_ime_tab_dots = $dots; $Script:_ime_tab_idx = 0
        $Script:_ime_tab_timer = New-Object System.Windows.Threading.DispatcherTimer
        $Script:_ime_tab_timer.Interval = [TimeSpan]::FromMilliseconds(120)
        $Script:_ime_tab_timer.Add_Tick({
            for ($d = 0; $d -lt $Script:_ime_tab_dots.Count; $d++) {
                $Script:_ime_tab_dots[$d].Opacity = if ($d -eq $Script:_ime_tab_idx) { 1.0 } else { 0.25 }
            }
            $Script:_ime_tab_idx = ($Script:_ime_tab_idx + 1) % $Script:_ime_tab_dots.Count
        })
        $Script:_ime_tab_timer.Start()
    }
    $stopImeSpinner = { if ($Script:_ime_tab_timer) { $Script:_ime_tab_timer.Stop() } }

    # ── IME Timeline: filter helper ─────────────────────────────────────────────
    $applyImeFilters = {
        # Don't run during XAML init / before data is available
        if (-not $Script:_ime_tab_loaded) { return }

        $typeVal   = $imeTypeFilter.SelectedItem.Content   -as [string]
        $statusVal = $imeStatusFilter.SelectedItem.Content -as [string]
        $searchVal = $imeSearchBox.Text.Trim()
        $fromDate  = $imeFromDate.SelectedDate
        $toDate    = $imeToDate.SelectedDate

        # Set a Filter predicate on the CollectionView — this never modifies the
        # underlying ObservableCollection so WPF keeps the scroll position intact.
        $Script:_ime_cvs.View.Filter = [Predicate[object]]{
            param($item)
            ($typeVal   -eq 'All Types'    -or $item.Type   -like "*$typeVal*") -and
            ($statusVal -eq 'All Statuses' -or $item.Status -like "*$statusVal*") -and
            ($searchVal -eq ''             -or $item.Detail  -like "*$searchVal*" -or $item.ToolTip -like "*$searchVal*") -and
            (-not $fromDate -or ($item.RawDate -and $item.RawDate -ge $fromDate)) -and
            (-not $toDate   -or ($item.RawDate -and $item.RawDate -lt ([datetime]$toDate).AddDays(1)))
        }

        $all = $Script:_ime_tab_allEvents
        $imeTotalEvents.Text  = $all.Count
        $imeSuccessCount.Text = ($all | Where-Object { $_.Status -eq 'Success' }).Count
        $imeFailedCount.Text  = ($all | Where-Object { $_.Status -like 'Fail*' }).Count

        $dates = @($all | Where-Object { $_.RawDate -and $_.RawDate -ne [datetime]::MinValue } | Select-Object -ExpandProperty RawDate | Sort-Object)
        $imeLogRange.Text = if ($dates.Count -ge 2) {
            "$($dates[0].ToString('yyyy-MM-dd HH:mm'))  →  $($dates[-1].ToString('yyyy-MM-dd HH:mm'))"
        } elseif ($dates.Count -eq 1) { $dates[0].ToString('yyyy-MM-dd HH:mm') } else { '—' }
    }

    # ── IME Timeline: async parse start ─────────────────────────────────────────
    $Script:_ime_tab_allEvents  = [System.Collections.ObjectModel.ObservableCollection[PSObject]]::new()
    $Script:_ime_tab_loaded     = $false

    # Bind via CollectionViewSource — filtering never touches the underlying
    # collection so the scroll position is fully preserved across filter changes.
    $Script:_ime_cvs = [System.Windows.Data.CollectionViewSource]::new()
    $Script:_ime_cvs.Source = $Script:_ime_tab_allEvents
    $imeTimeline.ItemsSource = $Script:_ime_cvs.View

    $startImeParseAsync = {
        if ($Script:_ulv_ime_pollTimer) { try { $Script:_ulv_ime_pollTimer.Stop() } catch {} }
        if ($Script:_ulv_ime_ps) { try { $Script:_ulv_ime_ps.Dispose() } catch {} }
        if ($Script:_ulv_ime_rs) { try { $Script:_ulv_ime_rs.Dispose() } catch {} }

        $imeLoadingOverlay.Visibility = 'Visible'
        $imeReloadBtn.IsEnabled       = $false
        & $startImeSpinner -canvas $imeSpinnerCanvas

        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $rs.Open()
        $ps = [System.Management.Automation.PowerShell]::Create()
        $ps.Runspace = $rs
        $ps.AddScript($imeParseScript).AddArgument("$env:ProgramData\Microsoft\IntuneManagementExtension\Logs") | Out-Null

        $Script:_ulv_ime_ps          = $ps
        $Script:_ulv_ime_rs          = $rs
        $Script:_ulv_ime_asyncResult = $ps.BeginInvoke()

        $Script:_ulv_ime_pollTimer = New-Object System.Windows.Threading.DispatcherTimer
        $Script:_ulv_ime_pollTimer.Interval = [TimeSpan]::FromMilliseconds(300)
        $Script:_ulv_ime_pollTimer.Add_Tick({
            if (-not $Script:_ulv_ime_asyncResult.IsCompleted) { return }
            $Script:_ulv_ime_pollTimer.Stop()
            & $stopImeSpinner
            try {
                $result = $Script:_ulv_ime_ps.EndInvoke($Script:_ulv_ime_asyncResult)
                if ($result -and $result.Error) {
                    $imeLoadingOverlay.Visibility = 'Collapsed'
                    $imeReloadBtn.IsEnabled = $true
                    Show-WpfDialog -Heading 'IME Timeline' -Message $result.Error -Type 'Warning'
                } elseif ($result -and $result.Timeline) {
                    $Script:_ime_tab_allEvents.Clear()
                    foreach ($ev in $result.Timeline) { $Script:_ime_tab_allEvents.Add($ev) }
                    $Script:_ime_tab_loaded = $true
                    & $applyImeFilters
                    $imeLoadingOverlay.Visibility = 'Collapsed'
                    $imeReloadBtn.IsEnabled = $true
                    # Scroll to the most recent event (bottom of the timeline)
                    if ($imeTimeline.Items.Count -gt 0) {
                        $imeTimeline.ScrollIntoView($imeTimeline.Items[$imeTimeline.Items.Count - 1])
                    }
                } else {
                    $imeLoadingOverlay.Visibility = 'Collapsed'
                    $imeReloadBtn.IsEnabled = $true
                }
            } catch {
                $imeLoadingOverlay.Visibility = 'Collapsed'
                $imeReloadBtn.IsEnabled = $true
            }
            try { $Script:_ulv_ime_ps.Dispose(); $Script:_ulv_ime_rs.Close(); $Script:_ulv_ime_rs.Dispose() } catch {}
        })
        $Script:_ulv_ime_pollTimer.Start()
    }

    # ── EPM Timeline: parse scriptblock ────────────────────────────────────────
    # Parses EpmService*.log + EpmConsentUI*.log (custom text format, NOT CMTrace).
    # Log line format: Log <Level>: 1 : yyyy-MM-dd H:mm:ss AM/PM | thread[N] | message
    #
    # Uses a thread-scoped session approach:
    #   - "Getting elevation result of file: X..." marks the session start for a thread.
    #   - All subsequent lines on that thread are collected as diagnostic context.
    #   - "Elevation denied for file: X" or "ElevationType = X" closes the session.
    #   - ONE timeline event is emitted per elevation attempt, with the full check
    #     sequence embedded in the tooltip / detail pane.
    $epmParseScript = {
        param($LogFolder)

        $timeline = [System.Collections.Generic.List[PSObject]]@()

        function Add-EpmEvent {
            param($Date, $RawDate, $Status, $Type, $User, $Detail, $LogEntry, $ToolTip)
            $colors = switch -Wildcard ($Status) {
                'Approved'         { @{ Bg='#E6F4EA'; Fg='#1E7E34'; Color='Green'  } ; break }
                'Auto-Approved'    { @{ Bg='#E8F5E9'; Fg='#2E7D32'; Color='Green'  } ; break }
                'Denied'           { @{ Bg='#FDECEA'; Fg='#C62828'; Color='Red'    } ; break }
                'Error'            { @{ Bg='#FDECEA'; Fg='#C62828'; Color='Red'    } ; break }
                'Warning'          { @{ Bg='#FFF9C4'; Fg='#F57F17'; Color='Orange' } ; break }
                'Support Approval' { @{ Bg='#FFF3E0'; Fg='#E65100'; Color='Orange' } ; break }
                'Info'             { @{ Bg='#F3F3F3'; Fg='#555555'; Color='None'   } ; break }
                default            { @{ Bg='#F5F5F5'; Fg='#444444'; Color='None'   } }
            }
            $timeline.Add([PSCustomObject]@{
                Date        = $Date
                RawDate     = $RawDate
                Status      = $Status
                StatusBg    = $colors.Bg
                StatusFg    = $colors.Fg
                StatusColor = $colors.Color
                Type        = $Type
                Intent      = $User
                Detail      = $Detail
                LogEntry    = $LogEntry
                ToolTip     = if ($ToolTip) { $ToolTip } else { $Detail }
            })
        }

        if (-not (Test-Path $LogFolder)) {
            return [PSCustomObject]@{ Error = "EPM log folder not found:`n$LogFolder"; Timeline = $null }
        }

        # EpmService*.log — rotated copies named EpmService-YYYYMMDD.log, current is EpmService.log
        # EpmConsentUI*.log — small UI consent log, included for consent outcome events
        # Skip EpmServiceJobs*/EPM*/MEMEPMAgent* — ETW driver trace, too verbose
        $logFiles = Get-ChildItem -Path $LogFolder -File -Filter '*.log' -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^EpmService(-\d|\.log$)|^EpmConsentUI-' } |
            Sort-Object Name   # YYYYMMDD in name → alphabetical = chronological; .log (no date) last

        if (-not $logFiles) {
            return [PSCustomObject]@{ Error = 'No EpmService log files found in the EPM log folder.'; Timeline = $null }
        }

        # EpmService custom log format:
        #   Log Information: 1 : 2026-03-31 08:40:03 AM | thread[13] | message text
        $lineRx = '^Log (?<level>\w+): \d+ : (?<dt>\d{4}-\d{2}-\d{2} \d{1,2}:\d{2}:\d{2} (?:AM|PM)) \| thread\[(?<tid>\d+)\] \| (?<msg>.+)$'
        $dtFmts  = @('yyyy-MM-dd h:mm:ss tt', 'yyyy-MM-dd hh:mm:ss tt')

        # Lines that carry no diagnostic value for an elevation decision — skip from context.
        # These are internal plumbing messages (token checks, pipe management, process launch).
        # Only filter truly internal pipe/connection plumbing that carries zero diagnostic value.
        # Everything else (token state, process launch, elevation decision) stays visible in the detail pane.
        $noiseRx = '^(successfully split command line|Impersonating IPC|Getting client (token|information|settings)|Get client token succeeded|Getting session ID|Get session ID succeeded|Client has (dis)?connected|(Preparing|Updating|Setting up) pipe|There are currently \[\d+\] pipe|Waiting for client|Verifying client has access to file|Duplicating user token|Verifying if elevated token has access|Token has access to the target|Checking if driver needs|Verifying UAC|PolicySource ->|Client settings\.|Successfully impersonated|FileHash .+ StubHash|Retrieving user token|User token retrieved|HandlerTypeSelector\.(Resolve|AdjustFileBasedRequest)|Get hash of |Writing RegistrationCode|Done processing message)'

        # ── Thread-scoped elevation session tracking ──────────────────────────
        # $sessions: tid → Stack of sessions (handles thread reuse within a file)
        # Files are already sorted chronologically by name; lines within each file
        # are in write order. We process file-by-file in order — NO global sort —
        # to preserve the natural log sequence that the EPM service writes.
        $sessions = @{}

        # Helper: extract a concise one-line reason from the accumulated context lines
        function Get-EpmReason {
            param([System.Collections.Generic.List[string]]$Lines, [string]$DefaultStatus)
            # 1. Definitive outcome line — present for all matched-rule cases
            foreach ($ln in $Lines) {
                if ($ln -match 'Rule lookup result for file .+ is (\w+) \(RuleId: ([0-9a-f\-]+)') {
                    $short = $Matches[2].Substring(0, [Math]::Min(8, $Matches[2].Length))
                    return "Rule: $($Matches[1]) (id:$short…)"
                }
            }
            # 2. Certificate / condition validation failure
            foreach ($ln in $Lines) {
                if ($ln -match ';Match=False;Message=(.+)') {
                    $msg = $Matches[1].Trim()
                    $msg = $msg -replace 'with expected payload [0-9A-Fa-f]{10}[0-9A-Fa-f]*', 'with unexpected cert payload'
                    return "Cert mismatch: $msg"
                }
            }
            # 3. No-rule-found path
            $noRule = $false; $searchTypes = [System.Collections.Generic.List[string]]::new()
            $defaultPolicy = ''
            foreach ($ln in $Lines) {
                if ($ln -match 'No Rule found by matching (\w+)') { $noRule = $true; $searchTypes.Add($Matches[1]) }
                if ($ln -match 'Lookup result is null')            { $noRule = $true }
                if ($ln -match 'Default elevation: (.+?) Default validation: (.+?)\.?$') {
                    $defaultPolicy = "default: $($Matches[1]), validation: $($Matches[2])"
                }
            }
            if ($noRule) {
                $checks = if ($searchTypes.Count -gt 0) { " ($($searchTypes -join '+') checked)" } else { '' }
                $suffix = if ($defaultPolicy) { " — $defaultPolicy" } else { '' }
                return "No matching rule$checks$suffix"
            }
            return ''
        }

        # Helper: format the context lines for the detail pane tooltip
        function Format-EpmContext {
            param([string]$FilePath, [string]$User, [string]$Outcome, [string]$ElevType = '',
                  [string]$DateStr, [System.Collections.Generic.List[string]]$Lines, [string]$LogFile)
            $ctx = $Lines | ForEach-Object { "  · $_" }
            $typeInfo = if ($ElevType -and $ElevType -ne $Outcome) { "`nElevType: $ElevType" } else { '' }
            return ("Outcome : $Outcome$typeInfo`n" +
                    "File    : $FilePath`n" +
                    "User    : $(if($User){$User}else{'N/A'})`n" +
                    "Time    : $DateStr`n" +
                    "Source  : $(if($LogFile -is [System.IO.FileInfo]){$LogFile.FullName}else{$LogFile})`n" +
                    "`nCheck Sequence:`n" + ($ctx -join "`n"))
        }

        # Process each file in file order — do NOT sort by timestamp.
        # Files are already chronological (YYYYMMDD names). Lines within each file
        # are in write order. Global sorting breaks per-thread session sequencing.
        $anyLines = $false
        foreach ($file in $logFiles) {
            $rawLines = Get-Content -Path $file.FullName -ErrorAction SilentlyContinue
            if (-not $rawLines) { continue }
            $anyLines = $true
            foreach ($line in $rawLines) {
                if ($line -notmatch $lineRx) { continue }
                $dtRaw = $Matches['dt']
                $dt = [datetime]::MinValue
                foreach ($fmt in $dtFmts) {
                    try { $dt = [datetime]::ParseExact($dtRaw, $fmt, [System.Globalization.CultureInfo]::InvariantCulture); break } catch {}
                }
                $tid     = $Matches['tid']
                $msg     = $Matches['msg'].Trim()
                $level   = $Matches['level']
                $dateStr = if ($dt -ne [datetime]::MinValue) { $dt.ToString('yyyy-MM-dd HH:mm:ss') } else { '—' }

                # ── Policy notification (not thread-scoped, always emit immediately) ──
            if ($msg -match '^Policy notification received, policyType=(\w+),') {
                Add-EpmEvent -Date $dateStr -RawDate $dt -Status 'Info' -Type 'Policy Sync' `
                    -User '' -Detail "Policy update received: $($Matches[1])" -LogEntry $file `
                    -ToolTip "Outcome : Info`nTime    : $dateStr`nSource  : $($file.FullName)`n`nMessage :`n  $msg"
                continue
            }

            # ── Session start: elevation request ──────────────────────────────
            if ($msg -match '^Getting elevation result of file: (.+?)\.\.\.$') {
                # Use a stack per thread — handles thread reuse and out-of-order buffered log lines.
                # Push a new session on top; the previous one (if any) stays below and resumes after.
                if (-not $sessions.ContainsKey($tid)) { $sessions[$tid] = [System.Collections.Generic.Stack[hashtable]]::new() }
                $sessions[$tid].Push(@{
                    FilePath   = $Matches[1].Trim()
                    StartDt    = $dt
                    StartDtStr = $dateStr
                    Lines      = [System.Collections.Generic.List[string]]::new()
                    File       = $file
                })
                continue
            }

            # ── Lines outside any active session: emit warnings/errors as-is ──
            if (-not $sessions.ContainsKey($tid) -or $sessions[$tid].Count -eq 0) {
                if ($level -eq 'Warning' -and
                    $msg -notmatch 'process name could not be gathered|virtual account for session|remove all permissions from ETW|Elevation denied') {
                    Add-EpmEvent -Date $dateStr -RawDate $dt -Status 'Warning' -Type 'Warning' `
                        -User '' -Detail $msg -LogEntry $file `
                        -ToolTip "Outcome : Warning`nTime    : $dateStr`nSource  : $($file.FullName)`n`nMessage :`n  $msg"
                } elseif ($level -eq 'Error') {
                    Add-EpmEvent -Date $dateStr -RawDate $dt -Status 'Error' -Type 'Error' `
                        -User '' -Detail $msg -LogEntry $file `
                        -ToolTip "Outcome : Error`nTime    : $dateStr`nSource  : $($file.FullName)`n`nMessage :`n  $msg"
                }
                continue
            }

            # ── Active session: accumulate diagnostic context ─────────────────
            $s = $sessions[$tid].Peek()

            # Add to context unless it's noise
            if ($msg -notmatch $noiseRx) {
                $s.Lines.Add("[$dateStr] $msg")
            }

            # ── Universal session close: "Done processing message" ────────────
            # This line appears at the very end of every elevation attempt regardless
            # of outcome (Denied, Automatic, SelfElevation, SupportArbitrated, etc.).
            # All useful lines — decision, user identity, token checks, process launch —
            # have already been accumulated in $s.Lines by the time we reach here.
            if ($msg -ne 'Done processing message') { continue }

            # Determine outcome from Lines
            $elevType = ''
            foreach ($ln in $s.Lines) {
                if ($ln -match 'result\.ElevationType = (\w+) resut?\.DefaultsUsed =') {
                    $elevType = $Matches[1]; break
                }
            }

            $status = switch ($elevType) {
                'Automatic'            { 'Auto-Approved'    }
                'SelfElevation'        { 'Approved'         }
                'SelfElevationWithTTL' { 'Approved'         }
                'SupportArbitrated'    { 'Support Approval' }
                'SupportApproval'      { 'Support Approval' }
                'Denied'               { 'Denied'           }
                default                { if ($elevType) { $elevType } else { 'Warning' } }
            }

            # Get the file path — "Elevation denied for file:" carries the real path for Denied;
            # for all others use the session start path.
            $filePath = $s.FilePath
            foreach ($ln in $s.Lines) {
                if ($ln -match 'Elevation denied for file: (.+)$')  { $filePath = $Matches[1].Trim(); break }
                if ($ln -match 'Self-elevation for file: (.+)$')    { $filePath = $Matches[1].Trim(); break }
                if ($ln -match 'Automatic elevation for file: (.+)$') { $filePath = $Matches[1].Trim(); break }
            }
            $filePath = $filePath.TrimEnd('.')

            # Extract user identity from post-decision lines
            $domain = ''; $uname = ''
            foreach ($ln in $s.Lines) {
                if ($ln -match 'Domain from session: (.+)$')                               { $domain = $Matches[1].Trim() }
                if ($ln -match 'Username from session: (.+)$')                             { $uname  = $Matches[1].Trim() }
                if ($ln -match 'for user[: ]+\[([A-Za-z0-9_\-\\\.@]+\\[A-Za-z0-9_\-\.@]+)\]') { $uname = $Matches[1].Trim() }
                if ($ln -match 'Verifying user token for user \[([^\]]+)\]')                { $uname  = $Matches[1].Trim() }
            }
            $user = if ($uname) { if ($domain -and $uname -notmatch '\\') { "$domain\$uname" } else { $uname } }
                    elseif ($filePath -match '\\[Uu]sers\\([^\\]+)\\') { $Matches[1] }
                    else { '' }

            $fileName = [System.IO.Path]::GetFileName($filePath)
            $reason   = Get-EpmReason -Lines $s.Lines -DefaultStatus $status
            $detail   = "${status}: $fileName$(if($reason){"  [$reason]"})$(if($user){"  ($user)"})"
            $tooltip  = Format-EpmContext -FilePath $filePath -User $user -Outcome $status `
                            -ElevType $elevType -DateStr $s.StartDtStr -Lines $s.Lines -LogFile $s.File
            Add-EpmEvent -Date $s.StartDtStr -RawDate $s.StartDt -Status $status -Type 'Elevation' `
                -User $user -Detail $detail -LogEntry $s.File -ToolTip $tooltip
            $sessions[$tid].Pop() | Out-Null
            if ($sessions[$tid].Count -eq 0) { $sessions.Remove($tid) }
            } # end foreach line
        } # end foreach file

        if (-not $anyLines) {
            return [PSCustomObject]@{ Error = 'No parseable log lines found in the EpmService logs.'; Timeline = $null }
        }

        # Flush orphaned sessions (log truncated before "Done processing message")
        foreach ($tid in @($sessions.Keys)) {
            foreach ($s in $sessions[$tid].ToArray()) {
                $fileName = [System.IO.Path]::GetFileName($s.FilePath)
                Add-EpmEvent -Date $s.StartDtStr -RawDate $s.StartDt -Status 'Warning' -Type 'Elevation' `
                    -User '' -Detail "Incomplete: $fileName  (log truncated?)" -LogEntry $s.File `
                    -ToolTip "Outcome : Warning`nFile    : $($s.FilePath)`nTime    : $($s.StartDtStr)`nSource  : $(if($s.File -is [System.IO.FileInfo]){$s.File.FullName}else{$s.File})`n`nMessage :`n  Incomplete elevation request — no outcome found in log"
            }
        }

        # ── EpmConsentUI: user interaction events ─────────────────────────────
        # Dedicated pass for ConsentUI logs — captures the user's dialog interactions
        # (confirmed, canceled, denied notification, support request).
        $consentFiles = Get-ChildItem -Path $LogFolder -File -Filter 'EpmConsentUI-*.log' -ErrorAction SilentlyContinue |
            Sort-Object Name
        foreach ($cf in $consentFiles) {
            $cLines = Get-Content -Path $cf.FullName -ErrorAction SilentlyContinue
            if (-not $cLines) { continue }
            # Track per-session: target file, mode, outcome
            $cTarget = ''; $cPublisher = ''; $cMode = ''
            $cStartDt = [datetime]::MinValue; $cStartDtS = ''; $cContext = [System.Collections.Generic.List[string]]::new()
            foreach ($cl in $cLines) {
                if ($cl -notmatch $lineRx) { continue }
                $cDtRaw = $Matches['dt']; $cMsg = $Matches['msg'].Trim()
                $cDt = [datetime]::MinValue
                foreach ($fmt in $dtFmts) {
                    try { $cDt = [datetime]::ParseExact($cDtRaw, $fmt, [System.Globalization.CultureInfo]::InvariantCulture); break } catch {}
                }
                $cDtStr = if ($cDt -ne [datetime]::MinValue) { $cDt.ToString('yyyy-MM-dd HH:mm:ss') } else { '—' }

                # Session start — target file info
                if ($cMsg -match '^Target full path:\s+(.+)$') {
                    $cTarget = $Matches[1].Trim()
                    $cStartDt = $cDt; $cStartDtS = $cDtStr
                    $cPublisher = ''; $cMode = ''
                    $cContext.Clear()
                    $cContext.Add("[$cDtStr] Target: $cTarget")
                    continue
                }
                if ($cMsg -match '^Target publisher:\s+(.+)$') {
                    $cPublisher = $Matches[1].Trim()
                    $cContext.Add("[$cDtStr] Publisher: $cPublisher")
                    continue
                }
                if ($cMsg -match 'ConsentUI loaded in \[(\w+)\] mode') {
                    $cMode = $Matches[1]
                    $cContext.Add("[$cDtStr] Mode: $cMode")
                    continue
                }
                if ($cMsg -match 'ConsentUI loaded successfully to display error.*ErrorCategory: \[(\w+)\].*ErrorCode: \[([^\]]+)\]') {
                    $cMode = $Matches[1]
                    $cContext.Add("[$cDtStr] Error dialog: $($Matches[1]) (code: $($Matches[2]))")
                    continue
                }
                if ($cMsg -match 'Authentication is not required') {
                    $cContext.Add("[$cDtStr] No authentication required")
                    continue
                }
                if ($cMsg -match 'Writing elevation data') {
                    $cContext.Add("[$cDtStr] User confirmed elevation")
                    continue
                }

                # User canceled
                if ($cMsg -match 'User canceled elevation request.*for \[(.+?)\]') {
                    $cFileName = $Matches[1].Trim()
                    $cContext.Add("[$cDtStr] User canceled")
                    $tooltip = "Action  : Canceled`nFile    : $cTarget`nApp     : $cFileName`nPublisher: $(if($cPublisher){$cPublisher}else{'N/A'})`nMode    : $cMode`nTime    : $cStartDtS`nSource  : $($cf.FullName)`n`nSequence:`n" + ($cContext | ForEach-Object { "  · $_" }) -join "`n"
                    Add-EpmEvent -Date $cStartDtS -RawDate $cStartDt -Status 'Warning' -Type 'Consent UI' `
                        -User '' -Detail "Canceled: $cFileName  ($cMode)" -LogEntry $cf -ToolTip $tooltip
                    $cTarget = ''; $cContext.Clear()
                    continue
                }

                # Session end — exit code determines outcome
                if ($cMsg -match 'Exiting EpmConsentUI mode: (\w+) with exit code \[([^\]]+)\]') {
                    if (-not $cTarget) { continue }  # skip if no target tracked
                    $exitMode = $Matches[1]; $exitCode = $Matches[2]
                    $cFileName = [System.IO.Path]::GetFileName($cTarget)
                    $isSuccess = $exitCode -match '0x00000000'
                    $cContext.Add("[$cDtStr] Exit: $exitMode code $exitCode")

                    $cStatus = 'Info'; $cAction = 'Confirmed'
                    if ($exitMode -eq 'CONSENTUI_ERROR_MODE' -or $cMode -eq 'CONSENTUI_ERRORMODE_DENIED') {
                        $cStatus = 'Denied'; $cAction = 'Denied notification'
                    } elseif (-not $isSuccess) {
                        $cStatus = 'Warning'; $cAction = 'Canceled'
                    } elseif ($exitMode -eq 'CONSENTUI_REQUEST_MODE') {
                        $cStatus = 'Support Approval'; $cAction = 'Support approval requested'
                    } else {
                        $cStatus = 'Approved'; $cAction = 'Confirmed'
                    }

                    $tooltip = "Action   : $cAction`nFile     : $cTarget`nApp      : $cFileName`nPublisher: $(if($cPublisher){$cPublisher}else{'N/A'})`nMode     : $exitMode`nExit Code: $exitCode`nTime     : $cStartDtS`nSource   : $($cf.FullName)`n`nSequence:`n" + (($cContext | ForEach-Object { "  · $_" }) -join "`n")
                    Add-EpmEvent -Date $cStartDtS -RawDate $cStartDt -Status $cStatus -Type 'Consent UI' `
                        -User '' -Detail "${cAction}: $cFileName  ($exitMode)" -LogEntry $cf -ToolTip $tooltip
                    $cTarget = ''; $cContext.Clear()
                }
            }
        }

        return [PSCustomObject]@{ Error = $null; Timeline = ($timeline | Sort-Object RawDate) }
    }

    # ── EPM Timeline: spinner helpers ───────────────────────────────────────────
    $startEpmSpinner = {
        param($canvas)
        $canvas.Children.Clear()
        $dots = [System.Collections.Generic.List[System.Windows.Shapes.Ellipse]]::new()
        for ($d = 0; $d -lt 5; $d++) {
            $el = [System.Windows.Shapes.Ellipse]::new()
            $el.Width = 10; $el.Height = 10
            $el.Fill = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#0067C0')
            $el.Opacity = 0.25
            [System.Windows.Controls.Canvas]::SetLeft($el, $d * 12)
            [System.Windows.Controls.Canvas]::SetTop($el, 20)
            $canvas.Children.Add($el) | Out-Null; $dots.Add($el)
        }
        $Script:_epm_tab_dots = $dots; $Script:_epm_tab_idx = 0
        $Script:_epm_tab_timer = New-Object System.Windows.Threading.DispatcherTimer
        $Script:_epm_tab_timer.Interval = [TimeSpan]::FromMilliseconds(120)
        $Script:_epm_tab_timer.Add_Tick({
            for ($d = 0; $d -lt $Script:_epm_tab_dots.Count; $d++) {
                $Script:_epm_tab_dots[$d].Opacity = if ($d -eq $Script:_epm_tab_idx) { 1.0 } else { 0.25 }
            }
            $Script:_epm_tab_idx = ($Script:_epm_tab_idx + 1) % $Script:_epm_tab_dots.Count
        })
        $Script:_epm_tab_timer.Start()
    }
    $stopEpmSpinner = { if ($Script:_epm_tab_timer) { $Script:_epm_tab_timer.Stop() } }

    # ── EPM Timeline: filter helper ─────────────────────────────────────────────
    $applyEpmFilters = {
        if (-not $Script:_epm_tab_loaded) { return }

        $typeVal   = $epmTypeFilter.SelectedItem.Content   -as [string]
        $statusVal = $epmStatusFilter.SelectedItem.Content -as [string]
        $searchVal = $epmSearchBox.Text.Trim()
        $fromDate  = $epmFromDate.SelectedDate
        $toDate    = $epmToDate.SelectedDate

        $Script:_epm_cvs.View.Filter = [Predicate[object]]{
            param($item)
            ($typeVal   -eq 'All Types'    -or $item.Type   -like "*$typeVal*") -and
            ($statusVal -eq 'All Statuses' -or $item.Status -like "*$statusVal*") -and
            ($searchVal -eq ''             -or $item.Detail  -like "*$searchVal*" -or $item.ToolTip -like "*$searchVal*") -and
            (-not $fromDate -or ($item.RawDate -and $item.RawDate -ge $fromDate)) -and
            (-not $toDate   -or ($item.RawDate -and $item.RawDate -lt ([datetime]$toDate).AddDays(1)))
        }

        $all = $Script:_epm_tab_allEvents
        $epmTotalEvents.Text   = $all.Count
        $epmApprovedCount.Text = ($all | Where-Object { $_.Status -in 'Approved','Auto-Approved' }).Count
        $epmDeniedCount.Text   = ($all | Where-Object { $_.Status -eq 'Denied' }).Count

        $dates = @($all | Where-Object { $_.RawDate -and $_.RawDate -ne [datetime]::MinValue } |
                       Select-Object -ExpandProperty RawDate | Sort-Object)
        $epmLogRange.Text = if ($dates.Count -ge 2) {
            "$($dates[0].ToString('yyyy-MM-dd HH:mm'))  →  $($dates[-1].ToString('yyyy-MM-dd HH:mm'))"
        } elseif ($dates.Count -eq 1) { $dates[0].ToString('yyyy-MM-dd HH:mm') } else { '—' }
    }

    # ── EPM Timeline: state + CollectionViewSource ───────────────────────────────
    $Script:_epm_tab_allEvents = [System.Collections.ObjectModel.ObservableCollection[PSObject]]::new()
    $Script:_epm_tab_loaded    = $false

    $Script:_epm_cvs        = [System.Windows.Data.CollectionViewSource]::new()
    $Script:_epm_cvs.Source = $Script:_epm_tab_allEvents
    $epmTimeline.ItemsSource = $Script:_epm_cvs.View

    # ── EPM Timeline: async parse start ─────────────────────────────────────────
    $startEpmParseAsync = {
        if ($Script:_ulv_epm_pollTimer) { try { $Script:_ulv_epm_pollTimer.Stop() } catch {} }
        if ($Script:_ulv_epm_ps)        { try { $Script:_ulv_epm_ps.Dispose()    } catch {} }
        if ($Script:_ulv_epm_rs)        { try { $Script:_ulv_epm_rs.Dispose()    } catch {} }

        $epmLoadingOverlay.Visibility = 'Visible'
        $epmReloadBtn.IsEnabled       = $false
        & $startEpmSpinner -canvas $epmSpinnerCanvas

        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $rs.Open()
        $ps = [System.Management.Automation.PowerShell]::Create()
        $ps.Runspace = $rs
        $ps.AddScript($epmParseScript).AddArgument("$env:ProgramFiles\Microsoft EPM Agent\Logs") | Out-Null

        $Script:_ulv_epm_ps          = $ps
        $Script:_ulv_epm_rs          = $rs
        $Script:_ulv_epm_asyncResult = $ps.BeginInvoke()

        $Script:_ulv_epm_pollTimer          = New-Object System.Windows.Threading.DispatcherTimer
        $Script:_ulv_epm_pollTimer.Interval = [TimeSpan]::FromMilliseconds(300)
        $Script:_ulv_epm_pollTimer.Add_Tick({
            if (-not $Script:_ulv_epm_asyncResult.IsCompleted) { return }
            $Script:_ulv_epm_pollTimer.Stop()
            & $stopEpmSpinner
            try {
                $result = $Script:_ulv_epm_ps.EndInvoke($Script:_ulv_epm_asyncResult)
                if ($result -and $result.Error) {
                    $epmLoadingOverlay.Visibility = 'Collapsed'
                    $epmReloadBtn.IsEnabled       = $true
                    Show-WpfDialog -Heading 'EPM Timeline' -Message $result.Error -Type 'Warning'
                } elseif ($result -and $result.Timeline) {
                    $Script:_epm_tab_allEvents.Clear()
                    foreach ($ev in $result.Timeline) { $Script:_epm_tab_allEvents.Add($ev) }
                    $Script:_epm_tab_loaded = $true
                    & $applyEpmFilters
                    $epmLoadingOverlay.Visibility = 'Collapsed'
                    $epmReloadBtn.IsEnabled       = $true
                    # Scroll to the most recent event (bottom of the timeline)
                    if ($epmTimeline.Items.Count -gt 0) {
                        $epmTimeline.ScrollIntoView($epmTimeline.Items[$epmTimeline.Items.Count - 1])
                    }
                } else {
                    $epmLoadingOverlay.Visibility = 'Collapsed'
                    $epmReloadBtn.IsEnabled       = $true
                }
            } catch {
                $epmLoadingOverlay.Visibility = 'Collapsed'
                $epmReloadBtn.IsEnabled       = $true
            }
            try { $Script:_ulv_epm_ps.Dispose(); $Script:_ulv_epm_rs.Close(); $Script:_ulv_epm_rs.Dispose() } catch {}
        })
        $Script:_ulv_epm_pollTimer.Start()
    }

    # ── IME Timeline: wire events ───────────────────────────────────────────────

    # Track the previously selected tab index so we can detect actual tab switches
    # without relying on $e.OriginalSource (unreliable in PS WPF) or GotFocus
    # (which bubbles from every focusable child inside the tab).
    $Script:_ime_tab_prevTabIdx = $mainTabs.SelectedIndex

    $mainTabs.Add_SelectionChanged({
        $newIdx = $mainTabs.SelectedIndex
        if ($newIdx -eq $Script:_ime_tab_prevTabIdx) { return }   # bubbled from child — index unchanged
        $Script:_ime_tab_prevTabIdx = $newIdx
        # OpenFolderBtn and LogOpenToolBtn are only relevant on the Log Files tab (index 2) with a file loaded
        $hasFile = ($Script:_ulv_currentPath -ne $null -and $Script:_ulv_currentPath -ne '')
        $openFolderBtn.IsEnabled  = ($newIdx -eq 2 -and $hasFile)
        $logOpenToolBtn.IsEnabled = ($newIdx -eq 2 -and $hasFile -and $Script:_ulv_hasCmTrace)
        # CopyLineBtn context: on timeline tabs enable only if an item is selected
        if ($newIdx -eq 3) {
            $copyLineBtn.IsEnabled = ($null -ne $evtEventList.SelectedItem)
        } elseif ($newIdx -eq 4) {
            if ($wuPageDOErrors.Visibility -eq 'Visible') {
                $copyLineBtn.IsEnabled = ($null -ne $wuDOErrorList.SelectedItem)
            } else {
                $copyLineBtn.IsEnabled = ($null -ne $wuHistoryList.SelectedItem)
            }
        } elseif ($newIdx -eq 5) {
            $copyLineBtn.IsEnabled = ($null -ne $imeTimeline.SelectedItem)
        } elseif ($newIdx -eq 6) {
            $copyLineBtn.IsEnabled = ($null -ne $epmTimeline.SelectedItem)
        } elseif ($newIdx -eq 2) {
            # Logs tab — restore based on whether a file is loaded
            $copyLineBtn.IsEnabled = ($Script:_ulv_currentPath -ne $null -and $Script:_ulv_currentPath -ne '')
        } else {
            $copyLineBtn.IsEnabled = $false
        }
        if ($newIdx -eq 4 -and -not $Script:_wu_tab_loaded) {
            & $startWuLoadAsync
        } elseif ($newIdx -eq 5 -and -not $Script:_ime_tab_loaded) {
            & $startImeParseAsync
        } elseif ($newIdx -eq 6 -and -not $Script:_epm_tab_loaded) {
            # Check if EPM Agent is installed before attempting to parse
            $epmSvc = Get-Service 'MEMEPMSvc' -ErrorAction SilentlyContinue
            if ($null -eq $epmSvc) {
                $epmNotInstalledOverlay.Visibility = 'Visible'
            } else {
                $epmNotInstalledOverlay.Visibility = 'Collapsed'
                & $startEpmParseAsync
            }
        }
    })

    $imeReloadBtn.Add_Click({ & $startImeParseAsync })
    $imeApplyFilter.Add_Click({ & $applyImeFilters })
    $imeClearFilter.Add_Click({
        $imeTypeFilter.SelectedIndex   = 0
        $imeStatusFilter.SelectedIndex = 0
        $imeFromDate.SelectedDate = $null
        $imeToDate.SelectedDate   = $null
        $imeSearchBox.Text = ''
        & $applyImeFilters
    })
    $imeSearchBox.Add_KeyDown({
        param($s, $e)
        if ($e.Key -eq [System.Windows.Input.Key]::Return) { & $applyImeFilters }
    })

    $imeTimeline.Add_SelectionChanged({ $copyLineBtn.IsEnabled = ($null -ne $imeTimeline.SelectedItem) })
    $imeTimeline.Add_PreviewMouseLeftButtonDown({
        param($s, $e)
        $hit = $imeTimeline.InputHitTest($e.GetPosition($imeTimeline))
        $item = $hit
        while ($item -and $item -isnot [System.Windows.Controls.ListViewItem]) {
            $item = [System.Windows.Media.VisualTreeHelper]::GetParent($item)
        }
        if ($item -and $item.IsSelected) {
            $item.IsSelected = $false
            $e.Handled = $true
        }
    })

    # ── Event Viewer: wire events ───────────────────────────────────────────────
    $evtOpenToolBtn.Add_Click({ Start-Process 'eventvwr.msc' })
    $evtReloadBtn.Add_Click({
        $Script:_evt_tab_loaded = $false
        & $startEvtLoadAsync
    })
    $evtLogNav.Add_SelectionChanged({
        $tag = $evtLogNav.SelectedItem.Tag
        if (-not $tag -or $tag -eq '__group__' -or $tag -eq '__subgroup__') { return }
        # Reset filters on source change
        $evtFilterLevel.SelectedIndex = 0
        $evtFilterEventId.Text = ''
        $evtFilterSearch.Text  = ''
        $evtFilterFrom.SelectedDate = $null
        $evtFilterTo.SelectedDate   = $null
        $Script:_evt_tab_loaded = $false
        & $startEvtLoadAsync
    })
    $evtApplyFilter.Add_Click({ & $applyEvtFilters })
    $evtClearFilter.Add_Click({
        $evtFilterLevel.SelectedIndex = 0; $evtFilterEventId.Text = ''; $evtFilterSearch.Text = ''
        $evtFilterFrom.SelectedDate = $null; $evtFilterTo.SelectedDate = $null
        & $applyEvtFilters
    })
    $evtEventList.Add_SelectionChanged({ $copyLineBtn.IsEnabled = ($null -ne $evtEventList.SelectedItem) })
    $evtEventList.Add_PreviewMouseLeftButtonDown({
        param($s, $e)
        $hit = $evtEventList.InputHitTest($e.GetPosition($evtEventList))
        $item = $hit
        while ($item -and $item -isnot [System.Windows.Controls.ListViewItem]) {
            $item = [System.Windows.Media.VisualTreeHelper]::GetParent($item)
        }
        if ($item -and $item.IsSelected) {
            $item.IsSelected = $false
            $e.Handled = $true
        }
    })

    # ── Windows Updates: wire events ────────────────────────────────────────────
    # Left nav: page switching
    $wuAllPages = @($wuPageLogs, $wuPageReadiness, $wuPagePolicies, $wuPageDOErrors, $wuPageDOStats, $wuPageDOPolicies)
    $wuPageMap = @{
        'wuLogs'      = $wuPageLogs
        'wuReadiness' = $wuPageReadiness
        'wuPolicies'  = $wuPagePolicies
        'doErrors'    = $wuPageDOErrors
        'doStats'     = $wuPageDOStats
        'doPolicies'  = $wuPageDOPolicies
    }
    $showWuPage = {
        param($page)
        foreach ($p in $wuAllPages) { $p.Visibility = 'Collapsed' }
        $page.Visibility = 'Visible'
    }
    $wuNav.Add_SelectionChanged({
        $sel = $wuNav.SelectedItem
        if (-not $sel) { return }
        $tag = $sel.Tag
        if ($tag -eq '__group__') { return }
        $target = $wuPageMap[$tag]
        if ($target) { & $showWuPage $target }
        # Lazy-load DO data on first navigation to any DO page
        if ($tag -in @('doErrors','doStats','doPolicies') -and -not $Script:_do_tab_loaded) {
            & $startDoLoadAsync
        }
    })
    $wuNav.SelectedIndex = 1

    # DO Log: filter logic
    $Script:_doLogAllEntries = [System.Collections.ArrayList]@()
    $Script:_applyDOLogFilters = {
        $wuDOErrorList.Items.Clear()
        $levelSel = $wuDOFilterLevel.SelectedItem.Content
        $searchTxt = $wuDOFilterSearch.Text.Trim()
        $filtered = $Script:_doLogAllEntries
        if ($levelSel -ne 'All') {
            $filtered = $filtered | Where-Object { $_.Level -eq $levelSel }
        }
        if ($searchTxt) {
            $filtered = $filtered | Where-Object {
                $_.FullMessage -like "*$searchTxt*" -or
                $_.Function -like "*$searchTxt*" -or
                $_.ErrorCode -like "*$searchTxt*"
            }
        }
        # Group consecutive identical entries
        $totalBeforeGroup = @($filtered).Count
        $grouped = [System.Collections.Generic.List[PSCustomObject]]::new()
        foreach ($e in $filtered) {
            $key = "$($e.Level)|$($e.Function)|$($e.ErrorCode)|$($e.ShortMessage)"
            $prev = if ($grouped.Count -gt 0) { $grouped[$grouped.Count - 1] } else { $null }
            if ($prev -and $prev._groupKey -eq $key) {
                $prev._repeatTimes.Add($e.Time)
            } else {
                $clone = $e.PSObject.Copy()
                $clone | Add-Member -NotePropertyName _groupKey    -NotePropertyValue $key -Force
                $clone | Add-Member -NotePropertyName _repeatTimes -NotePropertyValue ([System.Collections.Generic.List[string]]::new()) -Force
                $grouped.Add($clone)
            }
        }
        $errC  = 0; $warnC = 0; $infoC = 0
        foreach ($row in $grouped) {
            $repeatCount = $row._repeatTimes.Count
            $row | Add-Member -NotePropertyName RepeatBadge      -NotePropertyValue "x$($repeatCount + 1)" -Force
            $row | Add-Member -NotePropertyName RepeatBadgeVis   -NotePropertyValue $(if ($repeatCount -gt 0) { 'Visible' } else { 'Collapsed' }) -Force
            $row | Add-Member -NotePropertyName RepeatSectionVis -NotePropertyValue $(if ($repeatCount -gt 0) { 'Visible' } else { 'Collapsed' }) -Force
            if ($repeatCount -gt 0) {
                $allTimes = @($row.Time) + @($row._repeatTimes)
                $row | Add-Member -NotePropertyName RepeatTimestamps -NotePropertyValue ($allTimes -join '  |  ') -Force
            } else {
                $row | Add-Member -NotePropertyName RepeatTimestamps -NotePropertyValue '' -Force
            }
            $wuDOErrorList.Items.Add($row) | Out-Null
            switch ($row.Level) {
                'Error'   { $errC++ }
                'Critical'{ $errC++ }
                'Warning' { $warnC++ }
                default   { $infoC++ }
            }
        }
        $count = $wuDOErrorList.Items.Count
        $collapsed = $totalBeforeGroup - $count
        $total = $Script:_doLogAllEntries.Count
        $statusText = "$count of $total entries shown — $errC error(s), $warnC warning(s), $infoC info"
        if ($collapsed -gt 0) { $statusText += " ($collapsed repeated entry(ies) grouped)" }
        $wuDOErrorStatus.Text = $statusText
    }

    # DO Log: click-to-toggle expand panel (same pattern as Event Viewer)
    $wuDOErrorList.Add_SelectionChanged({ $copyLineBtn.IsEnabled = ($null -ne $wuDOErrorList.SelectedItem) })
    $wuDOErrorList.Add_PreviewMouseLeftButtonDown({
        param($s, $e)
        $hit = $wuDOErrorList.InputHitTest($e.GetPosition($wuDOErrorList))
        $item = $hit
        while ($item -and $item -isnot [System.Windows.Controls.ListViewItem]) {
            $item = [System.Windows.Media.VisualTreeHelper]::GetParent($item)
        }
        if ($item -and $item.IsSelected) {
            $item.IsSelected = $false
            $e.Handled = $true
        }
    })
    $wuDOApplyFilter.Add_Click({ & $Script:_applyDOLogFilters })
    $wuDOClearFilter.Add_Click({
        $wuDOFilterLevel.SelectedIndex = 0
        $wuDOFilterSearch.Text = ''
        & $Script:_applyDOLogFilters
    })

    # Readiness: helper to re-read registry and refresh the list
    $refreshReadiness = {
        $wuReadinessList.Items.Clear()
        $wuReadinessStatus.Text = 'Reading registry...'
        $readPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\TargetVersionUpgradeExperienceIndicators'
        # Global safeguard hold from Appraiser\GWX
        $gwxPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Appraiser\GWX'
        $gwx = Get-ItemProperty $gwxPath -EA SilentlyContinue
        $gwxHold = ($null -ne $gwx -and $null -ne $gwx.GStatus -and [int]$gwx.GStatus -eq 0)
        $readItems = @()
        if (Test-Path $readPath) {
            Get-ChildItem $readPath -EA SilentlyContinue | ForEach-Object {
                $p = Get-ItemProperty $_.PSPath -EA SilentlyContinue
                if ($p.DestBuildNum) {
                    $gStatus = $p.GStatus
                    $channelHold = ($null -ne $gStatus -and [int]$gStatus -eq 0)
                    $hasSafeguardHold = $channelHold -or $gwxHold
                    $statusColor = if ($hasSafeguardHold) {
                        'Safeguard Hold'
                    } else {
                        switch ($p.UpgEx) {
                            'Green'  { 'Ready' }
                            'Red'    { 'Blocked' }
                            default  { $p.UpgEx }
                        }
                    }
                    # Prefer per-channel GatedBlockId/Reason, fall back to GWX global values
                    $chBlockId = if ($p.GatedBlockId -and $p.GatedBlockId -ne '0' -and $p.GatedBlockId -ne '{None}') { "$($p.GatedBlockId)" } else { $null }
                    $chBlockReason = if ($p.GatedBlockReason -and $p.GatedBlockReason -ne '{None}') { $p.GatedBlockReason } else { $null }
                    $safeguardId = if ($hasSafeguardHold) {
                        if ($chBlockId) { $chBlockId }
                        elseif ($gwxHold -and $gwx.GatedBlockId -and $gwx.GatedBlockId -ne '0' -and $gwx.GatedBlockId -ne '{None}') { "$($gwx.GatedBlockId)" }
                        else { '' }
                    } else { '' }
                    $blockReason = if ($hasSafeguardHold) {
                        if ($chBlockReason) { $chBlockReason }
                        elseif ($gwxHold -and $gwx.GatedBlockReason -and $gwx.GatedBlockReason -ne '{None}') { $gwx.GatedBlockReason }
                        else { '' }
                    } else { '' }
                    $failedPrereqs = if ($p.FailedPrereqs -and $p.FailedPrereqs -ne '{None}') { $p.FailedPrereqs } else { '' }
                    $readItems += [PSCustomObject]@{
                        Channel       = $_.PSChildName
                        TargetVersion = $p.CurrentTargetOs
                        TargetBuild   = $p.DestBuildNum
                        Status        = $statusColor
                        SafeguardId   = $safeguardId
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
        if ($readItems.Count -gt 0) {
            foreach ($r in $readItems) { $wuReadinessList.Items.Add($r) | Out-Null }
            $wuReadinessStatus.Text = "$($readItems.Count) channel(s) found.  Last refreshed: $(Get-Date -Format 'HH:mm:ss')"
        } else {
            $wuReadinessList.Items.Add([PSCustomObject]@{
                Channel='N/A'; TargetVersion='N/A'; TargetBuild='N/A'
                Status='Not available'; SafeguardId=''; BlockReason=''; FailedPrereqs=''; Assessed=''; DataExpiry=''
            }) | Out-Null
            $wuReadinessStatus.Text = "No readiness data found.  Last refreshed: $(Get-Date -Format 'HH:mm:ss')"
        }
    }

    # Run Appraiser button
    $wuRunAppraiserBtn.Add_Click({
        $wuReadinessStatus.Text = 'Starting Compatibility Appraiser task...'
        try {
            Get-ScheduledTask | Where-Object { $_.TaskName -like 'Microsoft Compatibility Appraiser*' } | Start-ScheduledTask -EA Stop
            $wuReadinessStatus.Text = 'Appraiser task started. It may take several minutes to complete — click Refresh afterwards.'
        } catch {
            $wuReadinessStatus.Text = "Failed to start Appraiser: $($_.Exception.Message)"
        }
    })

    # Refresh Readiness button
    $wuRefreshReadinessBtn.Add_Click({ & $refreshReadiness })

    # Open in Regedit button
    $wuOpenEventViewerBtn.Add_Click({
        Invoke-OpenRegedit -KeyPath 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\TargetVersionUpgradeExperienceIndicators'
    })

    # Safeguard Holds — open Microsoft release health page for the detected build
    $window.FindName('WuSafeguardHoldsBtn').Add_Click({
        $baseUrl = 'https://learn.microsoft.com/en-us/windows/release-health/status-windows-11-'
        $readPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\TargetVersionUpgradeExperienceIndicators'
        $builds = @()
        if (Test-Path $readPath) {
            Get-ChildItem $readPath -EA SilentlyContinue | ForEach-Object {
                $chName = $_.PSChildName
                if ($chName -match '^GE(\d{2}H\d)$') { $builds += $Matches[1] }
            }
        }
        $builds = @($builds | Sort-Object -Unique -Descending)

        if ($builds.Count -eq 0) {
            Show-WpfDialog -Heading 'No Builds Detected' -Message 'No feature update readiness data found in the registry. Unable to determine the target build.' -Type 'Warning'
            return
        }

        $selectedBuild = $builds[0]
        $targetUrl = "$baseUrl$selectedBuild"

        $sfAccent = if ($Script:Theme -eq 'topnav') { '#2E78D2' } else { '#0067C0' }
        $chooseBtnVis = if ($builds.Count -gt 1) { 'Visible' } else { 'Collapsed' }
        $comboItems = ($builds | ForEach-Object { "<ComboBoxItem Content=`"$_`"/>" }) -join "`n                            "

        [xml]$sfXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Safeguard Holds" Width="500" SizeToContent="Height"
        WindowStartupLocation="CenterScreen" WindowStyle="None"
        AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize">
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
            </Grid.RowDefinitions>

            <!-- Header -->
            <Border Grid.Row="0" Padding="20,18,20,0" Name="SfTitleBar">
                <StackPanel Orientation="Horizontal">
                    <Border Width="36" Height="36" CornerRadius="18"
                            Background="$sfAccent" Margin="0,0,14,0">
                        <TextBlock Text="&#x2139;" Foreground="White"
                                   FontSize="18" HorizontalAlignment="Center"
                                   VerticalAlignment="Center"/>
                    </Border>
                    <StackPanel VerticalAlignment="Center">
                        <TextBlock Text="Open Safeguard Holds" FontWeight="SemiBold" FontSize="14"
                                   Foreground="#1A1A1A"/>
                        <TextBlock Text="Windows Release Health" FontSize="11"
                                   Foreground="#888888" Margin="0,2,0,0"/>
                    </StackPanel>
                </StackPanel>
            </Border>

            <!-- Body -->
            <StackPanel Grid.Row="1" Margin="20,14,20,0">
                <TextBlock TextWrapping="Wrap" FontSize="13" Foreground="#444444"
                           Text="This action will open the default web browser to the following URL:"/>
                <TextBlock Name="SfUrlText" TextWrapping="Wrap" FontSize="12" Foreground="$sfAccent"
                           Margin="0,8,0,0" FontWeight="SemiBold"/>
            </StackPanel>

            <!-- Build chooser (hidden when single build) -->
            <StackPanel Grid.Row="2" Margin="20,12,20,0" Name="SfChoosePanel" Visibility="Collapsed">
                <TextBlock Text="Select a different build:" FontSize="12" Foreground="#444444" Margin="0,0,0,6"/>
                <ComboBox Name="SfBuildCombo" Width="140" HorizontalAlignment="Left" FontSize="13">
                            $comboItems
                </ComboBox>
            </StackPanel>

            <!-- Footer -->
            <Border Grid.Row="3" Padding="20,16">
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                    <Button Name="SfChooseBtn" Content="Choose a different build" Width="180" Height="32"
                            Margin="0,0,10,0" Background="White" Foreground="$sfAccent"
                            FontWeight="SemiBold" BorderBrush="$sfAccent" BorderThickness="1"
                            Cursor="Hand" Visibility="$chooseBtnVis"/>
                    <Button Name="SfCancelBtn" Content="Cancel" Width="90" Height="32"
                            Margin="0,0,10,0" Background="White" Foreground="#444444"
                            FontWeight="SemiBold" BorderBrush="#CCC" BorderThickness="1"
                            Cursor="Hand" IsCancel="True"/>
                    <Button Name="SfOkBtn" Content="OK" Width="90" Height="32"
                            Background="$sfAccent" Foreground="White" FontWeight="SemiBold"
                            BorderThickness="0" Cursor="Hand" IsDefault="True"/>
                </StackPanel>
            </Border>
        </Grid>
    </Border>
</Window>
"@
        $sfReader = [System.Xml.XmlNodeReader]::new($sfXaml)
        $sfWindow = [Windows.Markup.XamlReader]::Load($sfReader)
        Register-WpfRenderFix $sfWindow

        $sfWindow.FindName('SfTitleBar').Add_MouseLeftButtonDown({ $sfWindow.DragMove() })
        $sfWindow.FindName('SfUrlText').Text = $targetUrl

        $sfCombo = $sfWindow.FindName('SfBuildCombo')
        $sfCombo.SelectedIndex = 0

        # "Choose a different build" toggles the combo panel
        $sfChoosePanel = $sfWindow.FindName('SfChoosePanel')
        $sfChooseBtn   = $sfWindow.FindName('SfChooseBtn')
        $sfUrlText     = $sfWindow.FindName('SfUrlText')

        $sfChooseBtn.Add_Click({
            if ($sfChoosePanel.Visibility -eq 'Collapsed') {
                $sfChoosePanel.Visibility = 'Visible'
                $sfChooseBtn.Content = 'Hide build selector'
            } else {
                $sfChoosePanel.Visibility = 'Collapsed'
                $sfChooseBtn.Content = 'Choose a different build'
            }
        })

        $sfCombo.Add_SelectionChanged({
            $pick = $sfCombo.SelectedItem.Content
            $sfUrlText.Text = "$baseUrl$pick"
        })

        $sfWindow.FindName('SfCancelBtn').Add_Click({ $sfWindow.Close() })
        $sfWindow.FindName('SfOkBtn').Add_Click({
            $urlToOpen = $sfUrlText.Text
            $sfWindow.Close()
            Start-Process $urlToOpen
        })

        $sfWindow.ShowDialog() | Out-Null
    })

    # Health click — show service health summary
    $wuSumService.Add_MouseLeftButtonDown({
        $svcs = @($this.Tag | Where-Object { $_ })
        if ($svcs.Count -eq 0) {
            Show-WpfDialog -Heading 'Service Health' -Message 'No service data loaded yet.' -Type 'Information'
            return
        }
        $lines = @()
        foreach ($s in $svcs) {
            $icon = if ($s.Healthy) { [char]0x2713 } else { [char]0x2717 }
            $lines += "$icon  $($s.Display) ($($s.Name)) — $($s.StartType)"
        }
        $unhealthy = @($svcs | Where-Object { -not $_.Healthy })
        $heading = if ($unhealthy.Count -eq 0) { 'All Services Healthy' } else { "$($unhealthy.Count) Service(s) Unhealthy" }
        $msg = $lines -join "`n"
        Show-WpfDialog -Heading $heading -Message $msg -Type $(if ($unhealthy.Count -eq 0) { 'Information' } else { 'Warning' })
    })

    # Pending Updates click — show popup
    $wuSumPending.Add_MouseLeftButtonDown({
        $pending = @($this.Tag | Where-Object { $_ })
        if ($pending.Count -eq 0) {
            Show-WpfDialog -Heading 'Pending Updates' -Message 'No pending updates found.' -Type 'Information'
            return
        }
        $pendCount = $pending.Count
        $pendAccent = if ($Script:Theme -eq 'topnav') { '#2E78D2' } else { '#0067C0' }
        [xml]$pendXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="Pending Updates" Width="820" SizeToContent="Height"
        WindowStartupLocation="CenterScreen" WindowStyle="None"
        AllowsTransparency="True" Background="Transparent"
        ResizeMode="NoResize">
    <Border Background="White" CornerRadius="8" Margin="16"
            BorderBrush="#E0E0E0" BorderThickness="1">
        <Border.Effect>
            <DropShadowEffect BlurRadius="20" ShadowDepth="4" Opacity="0.25" Color="#000000"/>
        </Border.Effect>
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <!-- Header with icon -->
            <Border Grid.Row="0" Padding="20,18,20,0" Name="PTitleBar">
                <StackPanel Orientation="Horizontal">
                    <Border Width="36" Height="36" CornerRadius="18"
                            Background="$pendAccent" Margin="0,0,14,0">
                        <TextBlock Text="&#x2193;" Foreground="White"
                                   FontSize="18" HorizontalAlignment="Center"
                                   VerticalAlignment="Center"/>
                    </Border>
                    <StackPanel VerticalAlignment="Center">
                        <TextBlock Text="Pending Updates" FontWeight="SemiBold" FontSize="14"
                                   Foreground="#1A1A1A"/>
                        <TextBlock Text="$pendCount update(s) waiting to be installed" FontSize="11"
                                   Foreground="#888888" Margin="0,2,0,0"/>
                    </StackPanel>
                </StackPanel>
            </Border>

            <!-- List -->
            <ListView Name="PendingList" Grid.Row="1" Margin="20,14,20,0"
                      MaxHeight="340" FontFamily="Segoe UI" FontSize="12"
                      BorderBrush="#E0E0E0" BorderThickness="1"
                      ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <ListView.View>
                    <GridView>
                        <GridViewColumn Header="KB"        Width="90"  DisplayMemberBinding="{Binding KB}"/>
                        <GridViewColumn Header="Category"  Width="160" DisplayMemberBinding="{Binding Category}"/>
                        <GridViewColumn Header="Size (MB)" Width="80"  DisplayMemberBinding="{Binding Size}"/>
                        <GridViewColumn Header="Title"     Width="400" DisplayMemberBinding="{Binding Title}"/>
                    </GridView>
                </ListView.View>
            </ListView>

            <!-- Footer -->
            <Border Grid.Row="2" Padding="20,16">
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                    <Button Name="POpenWUBtn" Content="&#x2197; Open Windows Update" Width="170" Height="32"
                            Margin="0,0,10,0" Background="#F5F5F5" Foreground="#1A1A1A" FontWeight="SemiBold"
                            BorderBrush="#CCCCCC" BorderThickness="1" Cursor="Hand"/>
                    <Button Name="PCloseBtn" Content="Close" Width="90" Height="32"
                            IsDefault="True" IsCancel="True"
                            Background="$pendAccent" Foreground="White" FontWeight="SemiBold"
                            BorderThickness="0" Cursor="Hand"/>
                </StackPanel>
            </Border>
        </Grid>
    </Border>
</Window>
"@
        $pReader = [System.Xml.XmlNodeReader]::new($pendXaml)
        $pWindow = [Windows.Markup.XamlReader]::Load($pReader)
        Register-WpfRenderFix $pWindow
        $pWindow.Owner = $window
        $pList = $pWindow.FindName('PendingList')
        foreach ($u in $pending) { $pList.Items.Add($u) | Out-Null }
        $pWindow.FindName('PTitleBar').Add_MouseLeftButtonDown({ $pWindow.DragMove() })
        $pWindow.FindName('POpenWUBtn').Add_Click({ Start-Process 'ms-settings:windowsupdate' })
        $pWindow.FindName('PCloseBtn').Add_Click({ $pWindow.Close() })
        $pWindow.ShowDialog() | Out-Null
    })

    $window.FindName('WuDOOpenSettingsBtn').Add_Click({ Start-Process 'ms-settings:delivery-optimization' })

    $wuReloadBtn.Add_Click({
        $Script:_wu_tab_loaded  = $false
        $Script:_do_tab_loaded  = $false
        $Script:_do_tab_loading = $false
        & $startWuLoadAsync
        # If currently on a DO page, also reload DO data
        $sel = $wuNav.SelectedItem
        if ($sel -and $sel.Tag -in @('doErrors','doStats','doPolicies')) {
            & $startDoLoadAsync
        }
    })
    $wuApplyFilter.Add_Click({ & $applyWuFilters })
    $wuClearFilter.Add_Click({
        $wuFilterType.SelectedIndex = 0; $wuFilterSource.SelectedIndex = 0; $wuFilterSearch.Text = ''
        $wuFilterFrom.SelectedDate = $null; $wuFilterTo.SelectedDate = $null
        & $applyWuFilters
    })
    $wuHistoryList.Add_SelectionChanged({ $copyLineBtn.IsEnabled = ($null -ne $wuHistoryList.SelectedItem) })
    $wuHistoryList.Add_PreviewMouseLeftButtonDown({
        param($s, $e)
        $hit = $wuHistoryList.InputHitTest($e.GetPosition($wuHistoryList))
        $item = $hit
        while ($item -and $item -isnot [System.Windows.Controls.ListViewItem]) {
            $item = [System.Windows.Media.VisualTreeHelper]::GetParent($item)
        }
        if ($item -and $item.IsSelected) {
            $item.IsSelected = $false
            $e.Handled = $true
        }
    })

    # ── EPM Timeline: wire events ───────────────────────────────────────────────
    $epmReloadBtn.Add_Click({
        $epmSvc = Get-Service 'MEMEPMSvc' -ErrorAction SilentlyContinue
        if ($null -eq $epmSvc) {
            $epmNotInstalledOverlay.Visibility = 'Visible'
        } else {
            $epmNotInstalledOverlay.Visibility = 'Collapsed'
            & $startEpmParseAsync
        }
    })
    $epmApplyFilter.Add_Click({ & $applyEpmFilters })
    $epmClearFilter.Add_Click({
        $epmTypeFilter.SelectedIndex   = 0
        $epmStatusFilter.SelectedIndex = 0
        $epmFromDate.SelectedDate = $null
        $epmToDate.SelectedDate   = $null
        $epmSearchBox.Text = ''
        & $applyEpmFilters
    })
    $epmSearchBox.Add_KeyDown({
        param($s, $e)
        if ($e.Key -eq [System.Windows.Input.Key]::Return) { & $applyEpmFilters }
    })

    # PreviewMouseLeftButtonDown fires before ListView selection change;
    # at this point IsSelected=True only for a re-click on an already-selected row.
    $epmTimeline.Add_SelectionChanged({ $copyLineBtn.IsEnabled = ($null -ne $epmTimeline.SelectedItem) })
    $epmTimeline.Add_PreviewMouseLeftButtonDown({
        param($s, $e)
        $hit = $epmTimeline.InputHitTest($e.GetPosition($epmTimeline))
        $item = $hit
        while ($item -and $item -isnot [System.Windows.Controls.ListViewItem]) {
            $item = [System.Windows.Media.VisualTreeHelper]::GetParent($item)
        }
        if ($item -and $item.IsSelected) {
            $item.IsSelected = $false
            $e.Handled = $true
        }
    })

    # ── Overview: spinner helpers ───────────────────────────────────────────────
    $startOvSpinner = {
        param($canvas)
        $canvas.Children.Clear()
        $dots = [System.Collections.Generic.List[System.Windows.Shapes.Ellipse]]::new()
        for ($d = 0; $d -lt 5; $d++) {
            $el = [System.Windows.Shapes.Ellipse]::new()
            $el.Width = 10; $el.Height = 10
            $el.Fill = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#0067C0')
            $el.Opacity = 0.25
            [System.Windows.Controls.Canvas]::SetLeft($el, $d * 12)
            [System.Windows.Controls.Canvas]::SetTop($el, 20)
            $canvas.Children.Add($el) | Out-Null; $dots.Add($el)
        }
        $Script:_ov_tab_dots = $dots; $Script:_ov_tab_idx = 0
        $Script:_ov_tab_timer = New-Object System.Windows.Threading.DispatcherTimer
        $Script:_ov_tab_timer.Interval = [TimeSpan]::FromMilliseconds(120)
        $Script:_ov_tab_timer.Add_Tick({
            for ($d = 0; $d -lt $Script:_ov_tab_dots.Count; $d++) {
                $Script:_ov_tab_dots[$d].Opacity = if ($d -eq $Script:_ov_tab_idx) { 1.0 } else { 0.25 }
            }
            $Script:_ov_tab_idx = ($Script:_ov_tab_idx + 1) % $Script:_ov_tab_dots.Count
        })
        $Script:_ov_tab_timer.Start()
    }
    $stopOvSpinner = { if ($Script:_ov_tab_timer) { $Script:_ov_tab_timer.Stop() } }

    # ── Overview: WPF builder helpers (same pattern as SystemInfo.ps1) ─────────
    $ovAccent = if ($Script:Theme -eq 'topnav') { '#2E78D2' } else { '#0067C0' }
    $ovAddSubSection = {
        param($panel, [string]$title)
        $tb            = [System.Windows.Controls.TextBlock]::new()
        $tb.Text       = $title
        $tb.FontWeight = [System.Windows.FontWeights]::SemiBold
        $tb.FontSize   = 12
        $tb.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($ovAccent)
        $tb.Margin     = [System.Windows.Thickness]::new(0, 10, 0, 3)
        [void]$panel.Children.Add($tb)
    }

    $ovAddRow = {
        param($panel, [string]$label, [string]$value)
        $grid = [System.Windows.Controls.Grid]::new()
        $c0   = [System.Windows.Controls.ColumnDefinition]::new()
        $c0.Width = [System.Windows.GridLength]::new(160)
        $c1   = [System.Windows.Controls.ColumnDefinition]::new()
        $c1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        [void]$grid.ColumnDefinitions.Add($c0)
        [void]$grid.ColumnDefinitions.Add($c1)

        $lbl            = [System.Windows.Controls.TextBlock]::new()
        $lbl.Text       = $label
        $lbl.FontWeight = [System.Windows.FontWeights]::SemiBold
        $lbl.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#333333')
        $lbl.FontSize   = 12
        $lbl.VerticalAlignment = [System.Windows.VerticalAlignment]::Top
        [System.Windows.Controls.Grid]::SetColumn($lbl, 0)

        $val              = [System.Windows.Controls.TextBlock]::new()
        $val.Text         = $value
        $val.FontSize     = 12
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

    $ovAddDriveBar = {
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

        $namePanel = [System.Windows.Controls.StackPanel]::new()
        $namePanel.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        [System.Windows.Controls.Grid]::SetColumn($namePanel, 0)

        $lName            = [System.Windows.Controls.TextBlock]::new()
        $lName.Text       = $drive.Label
        $lName.FontWeight = [System.Windows.FontWeights]::SemiBold
        [void]$namePanel.Children.Add($lName)

        if ($drive.Encrypted) {
            $blBadge              = [System.Windows.Controls.TextBlock]::new()
            $blBadge.Text         = 'BitLocker'
            $blBadge.FontSize     = 10
            $blBadge.Foreground   = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#107C10')
            $blBadge.Margin       = [System.Windows.Thickness]::new(8, 0, 0, 0)
            $blBadge.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            [void]$namePanel.Children.Add($blBadge)
        }

        $usedGB    = [Math]::Round($drive.TotalGB - $drive.FreeGB, 1)
        $lStats    = [System.Windows.Controls.TextBlock]::new()
        $lStats.Text       = "$usedGB GB used of $($drive.TotalGB) GB  ($($drive.FreeGB) GB free)"
        $lStats.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#555555')
        $lStats.FontSize   = 11
        [System.Windows.Controls.Grid]::SetColumn($lStats, 1)

        [void]$hg.Children.Add($namePanel)
        [void]$hg.Children.Add($lStats)
        [void]$sp.Children.Add($hg)

        $fillColor             = if ($drive.UsedPct -ge 90) { '#C42B1C' } elseif ($drive.UsedPct -ge 75) { '#9D5D00' } else { '#0067C0' }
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

    # ── Overview: DHCP Options popup helper ───────────────────────────────────
    $Script:_ovShowDhcpPopup = {
        param([byte[]]$rawBytes, [string]$adapterName, [string]$dhcpServer, [string]$dhcpLease)

        # Option name catalogue
        $optNames = @{
            1='Subnet Mask'; 3='Default Gateway'; 6='DNS Servers'; 12='Hostname'
            15='Domain Name'; 28='Broadcast Address'; 42='NTP Servers'
            43='Vendor Specific Info'; 44='WINS/NBNS Servers'; 46='NetBIOS Node Type'
            51='Lease Time'; 53='DHCP Message Type'; 54='DHCP Server'
            58='Renewal Time (T1)'; 59='Rebinding Time (T2)'; 60='Vendor Class ID'
            61='Client Identifier'; 77='User Class'; 81='Client FQDN'
            119='Domain Search List'; 121='Classless Static Route'
            234='Delivery Optimization Group ID'; 235='Delivery Optimization Cache Server Hostname'
            249='MSFT Classless Static Route'; 252='WPAD/PAC Proxy Auto Configuration File'
        }

        $toIp = { param([byte[]]$b,[int]$o) "$($b[$o]).$($b[$o+1]).$($b[$o+2]).$($b[$o+3])" }
        $toUint = { param([byte[]]$b,[int]$o) ([int]$b[$o] -shl 24) -bor ([int]$b[$o+1] -shl 16) -bor ([int]$b[$o+2] -shl 8) -bor [int]$b[$o+3] }
        $fmtSecs = { param([long]$s) $d=[Math]::Floor($s/86400);$s-=$d*86400;$h=[Math]::Floor($s/3600);$s-=$h*3600;$m=[Math]::Floor($s/60);$s-=$m*60; $p=@();if($d){$p+="${d}d"};if($h){$p+="${h}h"};if($m){$p+="${m}m"};if($s-or!$p){$p+="${s}s"};$p -join ' ' }

        $decodeOpt = {
            param([int]$id,[byte[]]$bytes)
            if (-not $bytes -or $bytes.Count -eq 0) { return '(empty)' }
            switch ($id) {
                { $_ -in @(1,3,16,28,32,50,54) } { if ($bytes.Count -ge 4) { return (& $toIp $bytes 0) } }
                { $_ -in @(6,42,44) } { $ips=@(); for($x=0;$x+3-lt$bytes.Count;$x+=4){$ips+=(& $toIp $bytes $x)}; if($ips){return ($ips -join ', ')} }
                { $_ -in @(51,58,59) } { if ($bytes.Count -ge 4) { $sec=& $toUint $bytes 0; return "$(& $fmtSecs $sec) ($sec s)" } }
                46 { $t=$bytes[0]; $m=@{1='B-node';2='P-node';4='M-node';8='H-node'}; return "$(if($m[$t]){$m[$t]}else{'Unknown'}) ($t)" }
                53 { $t=$bytes[0]; $m=@{1='DISCOVER';2='OFFER';3='REQUEST';4='DECLINE';5='ACK';6='NAK';7='RELEASE';8='INFORM'}; return "$(if($m[$t]){$m[$t]}else{'Unknown'}) ($t)" }
                { $_ -in @(121,249) } {
                    try { $routes=@();$pos=0; while($pos-lt$bytes.Count){$pl=$bytes[$pos++];$oc=[Math]::Ceiling($pl/8);$nb=[byte[]](0,0,0,0);for($x=0;$x-lt$oc;$x++){$nb[$x]=$bytes[$pos++]};$gw=(& $toIp $bytes $pos);$pos+=4;$routes+="$(& $toIp $nb 0)/$pl via $gw"};return ($routes -join '; ') } catch {} }
                default {
                    $isPrint=($bytes|Where-Object{$_ -ne 0 -and ($_-lt32-or$_-gt126)}).Count -eq 0
                    if($isPrint){return [System.Text.Encoding]::UTF8.GetString($bytes).TrimEnd([char]0)}
                    $hex=($bytes|ForEach-Object{$_.ToString('X2')})-join ' '
                    $asc=-join($bytes|ForEach-Object{$c=[char]$_;if($_-ge32-and$_-le126){$c}else{'.'}})
                    return "$hex | $asc"
                }
            }
            return ($bytes|ForEach-Object{$_.ToString('X2')})-join ' '
        }

        # Parse blob
        $rows = [System.Collections.Generic.List[pscustomobject]]::new()
        $i = 0
        while ($i -lt $rawBytes.Count) {
            if ($i + 20 -gt $rawBytes.Count) { break }
            $optId   = [BitConverter]::ToUInt32($rawBytes, $i)
            $dataLen = [BitConverter]::ToUInt32($rawBytes, $i + 8)
            $ds = $i + 20; $da = [Math]::Ceiling([double]$dataLen / 4) * 4
            if ($dataLen -gt 0 -and ($ds + $dataLen) -le $rawBytes.Count) {
                $payload = $rawBytes[$ds..($ds + $dataLen - 1)]
                $name = if ($optNames.ContainsKey([int]$optId)) { $optNames[[int]$optId] } else { "Option $optId" }
                $rows.Add([pscustomobject]@{ ID=$optId; Name=$name; Value=(& $decodeOpt $optId $payload) })
            }
            $i = $ds + $da
        }
        $rows = $rows | Sort-Object ID

        # Build popup window
        $bc = [System.Windows.Media.BrushConverter]::new()
        $popup = [System.Windows.Window]::new()
        $popup.Title = "DHCP Options — $adapterName"
        $popup.Width = 620; $popup.Height = 500
        $popup.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterOwner
        $popup.WindowStyle  = [System.Windows.WindowStyle]::None
        $popup.ResizeMode   = [System.Windows.ResizeMode]::NoResize
        $popup.Background   = $bc.ConvertFromString('#F3F3F3')
        $popup.Owner        = $Script:_ulv_win
        Register-WpfRenderFix $popup

        $outerPanel = [System.Windows.Controls.DockPanel]::new()

        # Title bar
        $titleBar = [System.Windows.Controls.Border]::new()
        $titleBar.Background = $bc.ConvertFromString('#0A2E5E')
        $titleBar.Padding    = [System.Windows.Thickness]::new(14, 8, 14, 8)
        [System.Windows.Controls.DockPanel]::SetDock($titleBar, [System.Windows.Controls.Dock]::Top)

        $titleGrid = [System.Windows.Controls.DockPanel]::new()
        $titleGrid.LastChildFill = $true

        $closeBtn = [System.Windows.Controls.Button]::new()
        $closeBtn.Content    = [char]0x2715
        $closeBtn.FontSize   = 14
        $closeBtn.Foreground = [System.Windows.Media.Brushes]::White
        $closeBtn.Background = [System.Windows.Media.Brushes]::Transparent
        $closeBtn.BorderThickness = [System.Windows.Thickness]::new(0)
        $closeBtn.Cursor     = [System.Windows.Input.Cursors]::Hand
        $closeBtn.Padding    = [System.Windows.Thickness]::new(4,0,4,0)
        [System.Windows.Controls.DockPanel]::SetDock($closeBtn, [System.Windows.Controls.Dock]::Right)
        $capturedPopup = $popup
        $closeBtn.Add_Click({ $capturedPopup.Close() }.GetNewClosure())

        $titleTb = [System.Windows.Controls.TextBlock]::new()
        $titleTb.Text       = "DHCP Options — $adapterName"
        $titleTb.Foreground = [System.Windows.Media.Brushes]::White
        $titleTb.FontSize   = 13
        $titleTb.FontWeight = [System.Windows.FontWeights]::SemiBold
        $titleTb.VerticalAlignment = [System.Windows.VerticalAlignment]::Center

        [void]$titleGrid.Children.Add($closeBtn)
        [void]$titleGrid.Children.Add($titleTb)
        $titleBar.Child = $titleGrid
        $titleBar.Add_MouseLeftButtonDown({ $capturedPopup.DragMove() }.GetNewClosure())
        [void]$outerPanel.Children.Add($titleBar)

        # Server info strip
        if ($dhcpServer -or $dhcpLease) {
            $infoBorder = [System.Windows.Controls.Border]::new()
            $infoBorder.Background = $bc.ConvertFromString('#E8F0FE')
            $infoBorder.Padding    = [System.Windows.Thickness]::new(14, 6, 14, 6)
            [System.Windows.Controls.DockPanel]::SetDock($infoBorder, [System.Windows.Controls.Dock]::Top)
            $infoTb = [System.Windows.Controls.TextBlock]::new()
            $parts = @()
            if ($dhcpServer) { $parts += "Server: $dhcpServer" }
            if ($dhcpLease)  { $parts += "Lease Expires: $dhcpLease" }
            $infoTb.Text       = $parts -join '    |    '
            $infoTb.FontSize   = 11
            $infoTb.Foreground = $bc.ConvertFromString('#333')
            $infoBorder.Child  = $infoTb
            [void]$outerPanel.Children.Add($infoBorder)
        }

        # Options list
        $sv = [System.Windows.Controls.ScrollViewer]::new()
        $sv.VerticalScrollBarVisibility = [System.Windows.Controls.ScrollBarVisibility]::Auto
        $sv.Padding = [System.Windows.Thickness]::new(14, 8, 14, 8)

        $sp = [System.Windows.Controls.StackPanel]::new()

        if ($rows.Count -eq 0) {
            $noData = [System.Windows.Controls.TextBlock]::new()
            $noData.Text = 'No DHCP options found for this adapter.'
            $noData.Foreground = $bc.ConvertFromString('#888')
            $noData.Margin = [System.Windows.Thickness]::new(0, 20, 0, 0)
            $noData.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
            [void]$sp.Children.Add($noData)
        } else {
            # Single shared grid so all columns align
            $tg = [System.Windows.Controls.Grid]::new()
            $tc0 = [System.Windows.Controls.ColumnDefinition]::new(); $tc0.Width = [System.Windows.GridLength]::new(35)
            $tc1 = [System.Windows.Controls.ColumnDefinition]::new(); $tc1.Width = [System.Windows.GridLength]::Auto
            $tc2 = [System.Windows.Controls.ColumnDefinition]::new(); $tc2.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
            [void]$tg.ColumnDefinitions.Add($tc0)
            [void]$tg.ColumnDefinitions.Add($tc1)
            [void]$tg.ColumnDefinitions.Add($tc2)

            $rowIdx = 0
            foreach ($row in $rows) {
                [void]$tg.RowDefinitions.Add([System.Windows.Controls.RowDefinition]::new())

                $tbId = [System.Windows.Controls.TextBlock]::new(); $tbId.Text = $row.ID; $tbId.FontSize = 11; $tbId.Foreground = $bc.ConvertFromString('#888')
                $tbId.Margin = [System.Windows.Thickness]::new(0, 4, 0, 4)
                [System.Windows.Controls.Grid]::SetColumn($tbId, 0); [System.Windows.Controls.Grid]::SetRow($tbId, $rowIdx)

                $tbName = [System.Windows.Controls.TextBlock]::new(); $tbName.Text = $row.Name; $tbName.FontSize = 11; $tbName.FontWeight = [System.Windows.FontWeights]::SemiBold
                $tbName.Margin = [System.Windows.Thickness]::new(0, 4, 16, 4)
                [System.Windows.Controls.Grid]::SetColumn($tbName, 1); [System.Windows.Controls.Grid]::SetRow($tbName, $rowIdx)

                $tbVal = [System.Windows.Controls.TextBlock]::new(); $tbVal.Text = $row.Value; $tbVal.FontSize = 11; $tbVal.TextWrapping = [System.Windows.TextWrapping]::Wrap
                $tbVal.Margin = [System.Windows.Thickness]::new(0, 4, 0, 4)
                [System.Windows.Controls.Grid]::SetColumn($tbVal, 2); [System.Windows.Controls.Grid]::SetRow($tbVal, $rowIdx)

                # Row separator
                $sep = [System.Windows.Controls.Border]::new()
                $sep.BorderBrush = $bc.ConvertFromString('#E8E8E8'); $sep.BorderThickness = [System.Windows.Thickness]::new(0,0,0,1)
                $sep.VerticalAlignment = [System.Windows.VerticalAlignment]::Bottom
                [System.Windows.Controls.Grid]::SetRow($sep, $rowIdx); [System.Windows.Controls.Grid]::SetColumnSpan($sep, 3)

                [void]$tg.Children.Add($sep); [void]$tg.Children.Add($tbId); [void]$tg.Children.Add($tbName); [void]$tg.Children.Add($tbVal)
                $rowIdx++
            }
            [void]$sp.Children.Add($tg)
        }

        $sv.Content = $sp
        [void]$outerPanel.Children.Add($sv)
        $popup.Content = $outerPanel
        [void]$popup.ShowDialog()
    }

    # ── Overview: rounded button ControlTemplate (shared) ───────────────────
    $Script:_ovRoundBtnTemplate = {
        param([System.Windows.Controls.Button]$btn)
        [xml]$tplXaml = @"
<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                 xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
                 TargetType="Button">
    <Border Background="{TemplateBinding Background}"
            CornerRadius="10" Padding="{TemplateBinding Padding}"
            BorderBrush="{TemplateBinding BorderBrush}"
            BorderThickness="{TemplateBinding BorderThickness}">
        <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
</ControlTemplate>
"@
        $btn.Template = [System.Windows.Markup.XamlReader]::Load([System.Xml.XmlNodeReader]::new($tplXaml))
    }

    # ── Overview: populate UI from collected data ───────────────────────────
    # Shared scriptblock that fills the overview panels from a hashtable
    $populateOverview = {
        param($ovCollected)
        try {
            $bc = [System.Windows.Media.BrushConverter]::new()

            # Summary strip
            $ovSumHostname.Text = $ovCollected['devHostname']
            $ovSumModel.Text    = "$($ovCollected['devMfr']) $($ovCollected['devModel'])".Trim()
            $ovSumBuild.Text    = if ($ovCollected['osVersion'] -and $ovCollected['osVersion'] -ne 'N/A') {
                "$($ovCollected['osVersion']) ($($ovCollected['osFullBuild']))"
            } else { $ovCollected['osFullBuild'] }
            $rawRam = $ovCollected['ramGB']
            $ovSumRAM.Text = if ($rawRam -is [double] -and $rawRam -gt 0) { "$rawRam GB" } else { 'N/A' }

            # Identity panel
            [void](& $ovAddSubSection $ovPanelIdentity 'Device')
            [void](& $ovAddRow $ovPanelIdentity 'Serial Number'      $ovCollected['devSerial'])
            [void](& $ovAddRow $ovPanelIdentity 'BIOS'               $ovCollected['devBiosVer'])

            # Last MDM Check-in row with "Open Workplace Settings" button
            $mdmGrid = [System.Windows.Controls.Grid]::new()
            $mc0 = [System.Windows.Controls.ColumnDefinition]::new(); $mc0.Width = [System.Windows.GridLength]::new(160)
            $mc1 = [System.Windows.Controls.ColumnDefinition]::new(); $mc1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
            $mc2 = [System.Windows.Controls.ColumnDefinition]::new(); $mc2.Width = [System.Windows.GridLength]::Auto
            [void]$mdmGrid.ColumnDefinitions.Add($mc0)
            [void]$mdmGrid.ColumnDefinitions.Add($mc1)
            [void]$mdmGrid.ColumnDefinitions.Add($mc2)
            $mdmLbl = [System.Windows.Controls.TextBlock]::new()
            $mdmLbl.Text = 'Last MDM Attempt'; $mdmLbl.FontWeight = [System.Windows.FontWeights]::SemiBold
            $mdmLbl.Foreground = $bc.ConvertFromString('#333333'); $mdmLbl.FontSize = 12
            $mdmLbl.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            [System.Windows.Controls.Grid]::SetColumn($mdmLbl, 0)
            $mdmVal = [System.Windows.Controls.TextBlock]::new()
            $mdmVal.Text = $ovCollected['lastSync']; $mdmVal.FontSize = 12
            $mdmVal.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            [System.Windows.Controls.Grid]::SetColumn($mdmVal, 1)
            $mdmBtn = [System.Windows.Controls.Button]::new()
            $mdmBtn.Content = '↗ Workplace Settings'; $mdmBtn.FontSize = 10
            $mdmBtn.Padding = [System.Windows.Thickness]::new(8, 2, 8, 2)
            $mdmBtn.Margin  = [System.Windows.Thickness]::new(8, 0, 0, 0)
            $mdmBtn.Background = $bc.ConvertFromString('#0067C0')
            $mdmBtn.Foreground = [System.Windows.Media.Brushes]::White
            $mdmBtn.BorderThickness = [System.Windows.Thickness]::new(0)
            $mdmBtn.Cursor = [System.Windows.Input.Cursors]::Hand
            $mdmBtn.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            & $Script:_ovRoundBtnTemplate $mdmBtn
            $mdmBtn.Add_Click({ Start-Process 'ms-settings:workplace' })
            [System.Windows.Controls.Grid]::SetColumn($mdmBtn, 2)
            [void]$mdmGrid.Children.Add($mdmLbl)
            [void]$mdmGrid.Children.Add($mdmVal)
            [void]$mdmGrid.Children.Add($mdmBtn)
            $mdmBorder = [System.Windows.Controls.Border]::new()
            $mdmBorder.BorderBrush = $bc.ConvertFromString('#EEEEEE')
            $mdmBorder.BorderThickness = [System.Windows.Thickness]::new(0, 0, 0, 1)
            $mdmBorder.Padding = [System.Windows.Thickness]::new(2, 5, 2, 5)
            $mdmBorder.Child = $mdmGrid
            [void]$ovPanelIdentity.Children.Add($mdmBorder)

            [void](& $ovAddRow $ovPanelIdentity 'Last MDM Success'   $ovCollected['lastSyncSuccess'])
            [void](& $ovAddRow $ovPanelIdentity 'Last Policy Change' $ovCollected['lastPolicySync'])
            [void](& $ovAddSubSection $ovPanelIdentity 'Entra ID / Azure AD')
            [void](& $ovAddRow $ovPanelIdentity 'Join Type'      $ovCollected['idJoinType'])
            [void](& $ovAddRow $ovPanelIdentity 'Device ID'      $ovCollected['idDeviceId'])
            [void](& $ovAddRow $ovPanelIdentity 'Tenant ID'      $ovCollected['idTenantId'])
            [void](& $ovAddRow $ovPanelIdentity 'Tenant Name'    $ovCollected['idTenantName'])
            [void](& $ovAddRow $ovPanelIdentity 'User (UPN)'     $ovCollected['idUpn'])
            [void](& $ovAddRow $ovPanelIdentity 'PRT Status'     $ovCollected['idPrtStatus'])
            [void](& $ovAddSubSection $ovPanelIdentity 'MDM Enrollment')
            [void](& $ovAddRow $ovPanelIdentity 'MDM URL'        $ovCollected['idMdmUrl'])
            [void](& $ovAddRow $ovPanelIdentity 'Compliance URL' $ovCollected['idComplUrl'])
            [void](& $ovAddRow $ovPanelIdentity 'Enrollment ID'  $ovCollected['enrollId'])

            # OS panel
            $osEdDisplay = if ($ovCollected['osVersion'] -and $ovCollected['osVersion'] -ne 'N/A') {
                "$($ovCollected['osEdition']) ($($ovCollected['osVersion']))"
            } else { $ovCollected['osEdition'] }
            [void](& $ovAddRow $ovPanelOS 'Edition'           $osEdDisplay)
            [void](& $ovAddRow $ovPanelOS 'Cumulative Update' $ovCollected['osLatestKb'])
            [void](& $ovAddRow $ovPanelOS 'Build'             $ovCollected['osFullBuild'])
            [void](& $ovAddRow $ovPanelOS 'Architecture'      $ovCollected['osArch'])
            [void](& $ovAddRow $ovPanelOS 'Install Date'      $ovCollected['osInstall'])
            [void](& $ovAddRow $ovPanelOS 'Last Boot'         $ovCollected['osLastBoot'])

            # Hardware panel
            [void](& $ovAddSubSection $ovPanelHW 'General')
            [void](& $ovAddRow $ovPanelHW 'CPU'             $ovCollected['cpuName'])
            [void](& $ovAddRow $ovPanelHW 'Cores / Threads' $ovCollected['cpuCores'])
            $ramDisplay = if ($rawRam -is [double] -and $rawRam -gt 0) { "$rawRam GB" } else { 'N/A' }
            [void](& $ovAddRow $ovPanelHW 'Total RAM'       $ramDisplay)
            [void](& $ovAddRow $ovPanelHW 'GPU'             $ovCollected['gpu'])
            $tpmDisplay = if ($ovCollected['tpmPresent']) { "Yes — Version $($ovCollected['tpmVersion'])" } else { 'Not detected' }
            [void](& $ovAddRow $ovPanelHW 'TPM'             $tpmDisplay)
            $sbDisplay = if ($ovCollected['secureBoot'] -eq $true) { 'Enabled' } elseif ($ovCollected['secureBoot'] -eq $false) { 'Disabled' } else { 'N/A' }
            [void](& $ovAddRow $ovPanelHW 'Secure Boot'     $sbDisplay)
            [void](& $ovAddSubSection $ovPanelHW 'Storage')
            $drives = $ovCollected['drives']
            if ($drives -and $drives.Count -gt 0) {
                foreach ($d in $drives) { [void](& $ovAddDriveBar $ovPanelHW $d) }
            } else {
                [void](& $ovAddRow $ovPanelHW 'Drives' 'No fixed drives found')
            }

            # Network panel
            $adapters = $ovCollected['adapters']
            if ($adapters -and $adapters.Count -gt 0) {
                for ($i = 0; $i -lt $adapters.Count; $i++) {
                    $a = $adapters[$i]

                    # Adapter header with optional DHCP Options button
                    $headerPanel = [System.Windows.Controls.Grid]::new()
                    $hc0 = [System.Windows.Controls.ColumnDefinition]::new()
                    $hc0.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
                    $hc1 = [System.Windows.Controls.ColumnDefinition]::new()
                    $hc1.Width = [System.Windows.GridLength]::Auto
                    [void]$headerPanel.ColumnDefinitions.Add($hc0)
                    [void]$headerPanel.ColumnDefinitions.Add($hc1)

                    $headerTb            = [System.Windows.Controls.TextBlock]::new()
                    $headerTb.Text       = "Adapter $($i + 1) — $($a.Name)"
                    $headerTb.FontWeight = [System.Windows.FontWeights]::SemiBold
                    $headerTb.FontSize   = 12
                    $headerTb.Foreground = $bc.ConvertFromString('#0067C0')
                    $headerTb.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
                    [System.Windows.Controls.Grid]::SetColumn($headerTb, 0)
                    [void]$headerPanel.Children.Add($headerTb)

                    if ($a.DHCP -eq 'Enabled' -and $a.DhcpRaw -and $a.DhcpRaw.Count -gt 0) {
                        $dhcpBtn = [System.Windows.Controls.Button]::new()
                        $dhcpBtn.Content         = 'Show DHCP Options'
                        $dhcpBtn.FontSize        = 10
                        $dhcpBtn.Padding         = [System.Windows.Thickness]::new(8, 2, 8, 2)
                        $dhcpBtn.Margin          = [System.Windows.Thickness]::new(10, 0, 0, 0)
                        $dhcpBtn.Background      = $bc.ConvertFromString('#0067C0')
                        $dhcpBtn.Foreground      = [System.Windows.Media.Brushes]::White
                        $dhcpBtn.BorderThickness = [System.Windows.Thickness]::new(0)
                        $dhcpBtn.Cursor          = [System.Windows.Input.Cursors]::Hand
                        $dhcpBtn.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
                        [System.Windows.Controls.Grid]::SetColumn($dhcpBtn, 1)
                        & $Script:_ovRoundBtnTemplate $dhcpBtn

                        $capRaw      = $a.DhcpRaw
                        $capName     = $a.Name
                        $capServer   = $a.DhcpServer
                        $capLease    = $a.DhcpLease
                        $capShowDhcp = $Script:_ovShowDhcpPopup
                        $dhcpBtn.Add_Click({ & $capShowDhcp $capRaw $capName $capServer $capLease }.GetNewClosure())
                        [void]$headerPanel.Children.Add($dhcpBtn)
                    }

                    $headerPanel.Margin = [System.Windows.Thickness]::new(0, 10, 0, 3)
                    [void]$ovPanelNetwork.Children.Add($headerPanel)

                    [void](& $ovAddRow $ovPanelNetwork 'IPv4 Address'    $a.IPv4)
                    [void](& $ovAddRow $ovPanelNetwork 'MAC Address'     $a.MAC)
                    [void](& $ovAddRow $ovPanelNetwork 'DHCP'            $a.DHCP)
                    [void](& $ovAddRow $ovPanelNetwork 'Default Gateway' $a.Gateway)
                    [void](& $ovAddRow $ovPanelNetwork 'DNS Servers'     $a.DNS)
                }
            } else {
                [void](& $ovAddRow $ovPanelNetwork 'Adapters' 'No active network adapters found')
            }
        }
        catch {
            $ovSumHostname.Text = "Error: $($_.Exception.Message)"
        }
        finally {
            $ovLoadingOverlay.Visibility = 'Collapsed'
        }
    }

    # ── Overview: use pre-collected data or fall back to async collection ──
    if ($Script:OverviewPreCollected -and $Script:OverviewPreCollected.Count -gt 0) {
        # Data was already gathered during splash — populate immediately
        & $populateOverview $Script:OverviewPreCollected
    } else {
        # Fallback: async collection (e.g. when launched from tray)
        & $startOvSpinner -canvas $ovSpinnerCanvas

        $ovCollected = [hashtable]::Synchronized(@{})
        $ovRs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $ovRs.Open()
        $ovRs.SessionStateProxy.SetVariable('collected', $ovCollected)
        $Script:_ulv_ov_rs = $ovRs

        $ovPs = [System.Management.Automation.PowerShell]::Create()
        $ovPs.Runspace = $ovRs
        $Script:_ulv_ov_ps = $ovPs

        [void]$ovPs.AddScript({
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
                # Fallback: parse manage-bde output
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

        $Script:_ulv_ov_asyncResult = $ovPs.BeginInvoke()

        # Poll for completion
        $ovPollTimer = [System.Windows.Threading.DispatcherTimer]::new()
        $Script:_ulv_ov_pollTimer = $ovPollTimer
        $ovPollTimer.Interval = [timespan]::FromMilliseconds(300)
        $ovPollTimer.Add_Tick({
            if (-not $Script:_ulv_ov_asyncResult.IsCompleted) { return }
            $Script:_ulv_ov_pollTimer.Stop()
            & $stopOvSpinner

            try {
                $Script:_ulv_ov_ps.EndInvoke($Script:_ulv_ov_asyncResult)
                & $populateOverview $ovCollected
            }
            catch {
                $ovSumHostname.Text = "Error: $($_.Exception.Message)"
                $ovLoadingOverlay.Visibility = 'Collapsed'
            }
            finally {
                try { $Script:_ulv_ov_ps.Dispose() } catch {}
                try { $Script:_ulv_ov_rs.Dispose() } catch {}
                $Script:_ulv_ov_ps          = $null
                $Script:_ulv_ov_rs          = $null
                $Script:_ulv_ov_asyncResult = $null
            }
        })
        $ovPollTimer.Start()
    }

    $window.Add_Closing({
        & $stopOvSpinner
        & $stopLogSpinner
        & $stopEvtSpinner
        & $stopWuSpinner
        & $stopImeSpinner
        & $stopEpmSpinner
        if ($Script:_ulv_evt_pollTimer) { try { $Script:_ulv_evt_pollTimer.Stop() } catch {} }
        if ($Script:_ulv_evt_ps) { try { $Script:_ulv_evt_ps.Stop(); $Script:_ulv_evt_ps.Dispose() } catch {} }
        if ($Script:_ulv_evt_rs) { try { $Script:_ulv_evt_rs.Close(); $Script:_ulv_evt_rs.Dispose() } catch {} }
        if ($Script:_ulv_wu_pollTimer) { try { $Script:_ulv_wu_pollTimer.Stop() } catch {} }
        if ($Script:_ulv_wu_ps) { try { $Script:_ulv_wu_ps.Stop(); $Script:_ulv_wu_ps.Dispose() } catch {} }
        if ($Script:_ulv_wu_rs) { try { $Script:_ulv_wu_rs.Close(); $Script:_ulv_wu_rs.Dispose() } catch {} }
        if ($Script:_ulv_ime_pollTimer) { try { $Script:_ulv_ime_pollTimer.Stop() } catch {} }
        if ($Script:_ulv_ime_ps) { try { $Script:_ulv_ime_ps.Stop(); $Script:_ulv_ime_ps.Dispose() } catch {} }
        if ($Script:_ulv_ime_rs) { try { $Script:_ulv_ime_rs.Close(); $Script:_ulv_ime_rs.Dispose() } catch {} }
        if ($Script:_ulv_epm_pollTimer) { try { $Script:_ulv_epm_pollTimer.Stop() } catch {} }
        if ($Script:_ulv_epm_ps) { try { $Script:_ulv_epm_ps.Stop(); $Script:_ulv_epm_ps.Dispose() } catch {} }
        if ($Script:_ulv_epm_rs) { try { $Script:_ulv_epm_rs.Close(); $Script:_ulv_epm_rs.Dispose() } catch {} }
        if ($Script:_ulv_ov_pollTimer) { try { $Script:_ulv_ov_pollTimer.Stop() } catch {} }
        if ($Script:_ulv_ov_ps) { try { $Script:_ulv_ov_ps.Stop(); $Script:_ulv_ov_ps.Dispose() } catch {} }
        if ($Script:_ulv_ov_rs) { try { $Script:_ulv_ov_rs.Close(); $Script:_ulv_ov_rs.Dispose() } catch {} }

        # ── Auto-cleanup custom tools on close (if enabled) ──
        try {
            $closeCfg = Get-Content (Join-Path $Script:RootPath 'config.json') -Raw | ConvertFrom-Json
            if ($closeCfg.settings.cleanupOnClose -eq $true) {
                Invoke-Cleanup -Silent
            }
        } catch {}
    })

    # ── About tab: populate ──────────────────────────────────────────────────
    $aboutVersion.Text       = "Version $Script:Version"
    $aboutPSVersion.Text     = "$($PSVersionTable.PSVersion)"
    $aboutDotNetVersion.Text = [System.Runtime.InteropServices.RuntimeInformation]::FrameworkDescription
    $aboutTheme.Text         = if ($Script:Theme -eq 'topnav') { 'Top Nav' } else { 'Fluent' }
    $aboutRepoHyperlink.Add_Click({
        $repoUrl  = 'https://github.com/RicardoGFGomes/Intune/tree/main/Windows/EndpointDiagnosticsHub'
        $abAccent = if ($Script:Theme -eq 'topnav') { '#2E78D2' } else { '#0067C0' }

        [xml]$abXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Open Repository" Width="500" SizeToContent="Height"
        WindowStartupLocation="CenterScreen" WindowStyle="None"
        AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize">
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

            <!-- Header -->
            <Border Grid.Row="0" Padding="20,18,20,0" Name="AbTitleBar">
                <StackPanel Orientation="Horizontal">
                    <Border Width="36" Height="36" CornerRadius="18"
                            Background="$abAccent" Margin="0,0,14,0">
                        <TextBlock Text="&#x1F310;" Foreground="White"
                                   FontSize="18" FontFamily="Segoe UI Emoji"
                                   HorizontalAlignment="Center"
                                   VerticalAlignment="Center"/>
                    </Border>
                    <StackPanel VerticalAlignment="Center">
                        <TextBlock Text="Open GitHub Repository" FontWeight="SemiBold" FontSize="14"
                                   Foreground="#1A1A1A"/>
                        <TextBlock Text="Endpoint Diagnostics Hub" FontSize="11"
                                   Foreground="#888888" Margin="0,2,0,0"/>
                    </StackPanel>
                </StackPanel>
            </Border>

            <!-- Body -->
            <StackPanel Grid.Row="1" Margin="20,14,20,0">
                <TextBlock TextWrapping="Wrap" FontSize="13" Foreground="#444444"
                           Text="This action will open the default web browser to the following URL:"/>
                <TextBlock TextWrapping="Wrap" FontSize="12" Foreground="$abAccent"
                           Margin="0,8,0,0" FontWeight="SemiBold"
                           Text="$repoUrl"/>
            </StackPanel>

            <!-- Footer -->
            <Border Grid.Row="2" Padding="20,16">
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                    <Button Name="AbCancelBtn" Content="Cancel" Width="90" Height="32"
                            Margin="0,0,10,0" Background="White" Foreground="#444444"
                            FontWeight="SemiBold" BorderBrush="#CCC" BorderThickness="1"
                            Cursor="Hand" IsCancel="True"/>
                    <Button Name="AbOkBtn" Content="OK" Width="90" Height="32"
                            Background="$abAccent" Foreground="White" FontWeight="SemiBold"
                            BorderThickness="0" Cursor="Hand" IsDefault="True"/>
                </StackPanel>
            </Border>
        </Grid>
    </Border>
</Window>
"@
        $abReader = [System.Xml.XmlNodeReader]::new($abXaml)
        $abWindow = [Windows.Markup.XamlReader]::Load($abReader)
        Register-WpfRenderFix $abWindow

        $abWindow.FindName('AbTitleBar').Add_MouseLeftButtonDown({ $abWindow.DragMove() })
        $abWindow.FindName('AbCancelBtn').Add_Click({ $abWindow.Close() })
        $abWindow.FindName('AbOkBtn').Add_Click({
            $abWindow.Close()
            Start-Process $repoUrl
        })

        $abWindow.ShowDialog() | Out-Null
    })

    # About logo — reuse app icon (logo.ico)
    $aboutLogoPath = Join-Path $Script:ImagesPath 'logo.ico'
    if (Test-Path -LiteralPath $aboutLogoPath) {
        try {
            $stream  = [System.IO.File]::OpenRead($aboutLogoPath)
            $decoder = [System.Windows.Media.Imaging.BitmapDecoder]::Create(
                $stream,
                [System.Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat,
                [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
            $aboutLogo.Source = $decoder.Frames | Sort-Object PixelWidth -Descending | Select-Object -First 1
            $stream.Dispose()
        } catch {}
    }

    # GitHub icon
    $ghIconPath = Join-Path $Script:ImagesPath 'github.png'
    if (Test-Path -LiteralPath $ghIconPath) {
        try {
            $bi = New-Object System.Windows.Media.Imaging.BitmapImage
            $bi.BeginInit()
            $bi.UriSource      = [Uri]::new($ghIconPath)
            $bi.CacheOption    = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $bi.DecodePixelWidth = 32
            $bi.EndInit()
            $aboutGitHubIcon.Source = $bi
        } catch {}
    }

    # ── Show ───────────────────────────────────────────────────────────────────
    # Close the splash screen (if any) once the main window has rendered
    $window.Add_ContentRendered({
        if ($Script:SplashWindow) {
            $Script:SplashWindow.Close()
            $Script:SplashWindow = $null
        }

        # ── Startup check: detect missing custom tools (after splash closes) ──
        $cfgPathForCheck = Join-Path $Script:RootPath 'config.json'
        if (Test-Path -LiteralPath $cfgPathForCheck) {
            $startupCfg = Get-Content -LiteralPath $cfgPathForCheck -Raw | ConvertFrom-Json
            if ($startupCfg.tools.custom -and $startupCfg.tools.custom.Count -gt 0) {
                $binCheckDir = Join-Path $Script:RootPath 'bin'

                $findPsScript = {
                    param([string]$Name)
                    $candidates = @(
                        (Join-Path ([Environment]::GetFolderPath('MyDocuments')) "WindowsPowerShell\Scripts\$Name.ps1"),
                        (Join-Path ([Environment]::GetFolderPath('MyDocuments')) "PowerShell\Scripts\$Name.ps1"),
                        (Join-Path $env:USERPROFILE "Documents\WindowsPowerShell\Scripts\$Name.ps1"),
                        (Join-Path $env:USERPROFILE "Documents\PowerShell\Scripts\$Name.ps1")
                    ) | Select-Object -Unique
                    $found = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
                    if ($found) { return $true }
                    try { $info = Get-InstalledScript -Name $Name -ErrorAction Stop; return ($null -ne $info) } catch { return $false }
                }

                $missingTools = [System.Collections.Generic.List[object]]::new()
                foreach ($ct in $startupCfg.tools.custom) {
                    if ($ct.sourceType -eq 'PSGallery') {
                        if (-not (& $findPsScript $ct.scriptName)) { $missingTools.Add($ct) }
                    } else {
                        if ($ct.file -and $ct.file -ne '') {
                            $target = Join-Path $binCheckDir $ct.file
                            if (-not (Test-Path -LiteralPath $target)) { $missingTools.Add($ct) }
                        }
                    }
                }

                if ($missingTools.Count -gt 0) {
                    $namesList = ($missingTools | ForEach-Object { "  `u{2022} $($_.name)" }) -join "`n"
                    $answer = Show-WpfConfirm `
                        -Heading 'Missing custom tools detected' `
                        -Message "The following custom tools are not installed or their files are missing:`n`n$namesList`n`nWould you like to re-download them? (You will need to re-verify hashes on first launch.)`n`nIf you choose No, these entries will be removed from your configuration." `
                        -Type 'Warning'

                    if ($answer) {
                        # Build progress stages — one per missing tool
                        $dlStages = @($missingTools | ForEach-Object {
                            @{ Label = "Downloading $($_.name)..."; Weight = 100 }
                        })

                        Show-WpfProgress `
                            -Title          'EDH — Downloading Tools' `
                            -SuccessMessage 'All tools downloaded.' `
                            -AutoCloseDelay 2000 `
                            -Stages         $dlStages `
                            -Variables      @{ tools = $missingTools; binDir = $binCheckDir } `
                            -ScriptBlock    {
                                $outcome = @{ Success = $false; Error = '' }
                                $errs    = [System.Collections.Generic.List[string]]::new()
                                [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12

                                for ($i = 0; $i -lt $tools.Count; $i++) {
                                    $sharedState.StageIndex = $i
                                    $ct = $tools[$i]
                                    try {
                                        if ($ct.sourceType -eq 'PSGallery') {
                                            Install-Script -Name $ct.scriptName -Force -Scope CurrentUser -Confirm:$false -ErrorAction Stop
                                        }
                                        elseif ($ct.sourceType -eq 'GitHubFile') {
                                            $rawUrl = $ct.fileUrl
                                            if ($rawUrl -match '^https://github\.com/([^/]+)/([^/]+)/blob/(.+)$') {
                                                $rawUrl = "https://raw.githubusercontent.com/$($Matches[1])/$($Matches[2])/refs/heads/$($Matches[3])"
                                            }
                                            $fileName = [System.IO.Path]::GetFileName(($rawUrl -split '\?' | Select-Object -First 1))
                                            $ext      = [System.IO.Path]::GetExtension($fileName).ToLower()
                                            if ($ext -eq '.ps1') {
                                                $scriptsDir = Join-Path $binDir 'Scripts'
                                                if (-not (Test-Path $scriptsDir)) { New-Item -ItemType Directory -Path $scriptsDir -Force | Out-Null }
                                                $destPath = Join-Path $scriptsDir $fileName
                                            } else {
                                                $destPath = Join-Path $binDir $fileName
                                            }
                                            $wc = [System.Net.WebClient]::new()
                                            $wc.Headers.Add('User-Agent', 'EDH/1.0')
                                            $wc.DownloadFile($rawUrl, $destPath)
                                            Unblock-File -LiteralPath $destPath -ErrorAction SilentlyContinue
                                        }
                                        elseif ($ct.sourceType -in 'GitHubRelease','GitHub') {
                                            $repoUrl = $ct.repoUrl -replace '/$', ''
                                            $apiPath = $repoUrl -replace '^https://github\.com/', ''
                                            $apiUrl  = "https://api.github.com/repos/$apiPath/releases/latest"
                                            $headers = @{ 'User-Agent' = 'EDH/1.0'; 'Accept' = 'application/vnd.github+json' }
                                            $release = Invoke-RestMethod -Uri $apiUrl -Headers $headers -ErrorAction Stop

                                            $storedFile = [System.IO.Path]::GetFileName($ct.file)
                                            $asset = $release.assets | Where-Object { $_.name -eq $storedFile } | Select-Object -First 1
                                            if (-not $asset) { $asset = $release.assets | Select-Object -First 1 }

                                            if ($asset) {
                                                $assetName = $asset.name
                                                $ext = [System.IO.Path]::GetExtension($assetName).ToLower()
                                                if ($ext -eq '.zip') {
                                                    $tmpZip = Join-Path $env:TEMP "WH_$($ct.name)-latest.zip"
                                                    $tmpDir = Join-Path $env:TEMP "WH_$($ct.name)-extract"
                                                    $wc = [System.Net.WebClient]::new()
                                                    $wc.Headers.Add('User-Agent', 'EDH/1.0')
                                                    $wc.DownloadFile($asset.browser_download_url, $tmpZip)
                                                    if (Test-Path $tmpDir) { Remove-Item $tmpDir -Recurse -Force }
                                                    Expand-Archive -LiteralPath $tmpZip -DestinationPath $tmpDir -Force -ErrorAction Stop
                                                    $toolDir = Join-Path $binDir $ct.name
                                                    if (Test-Path $toolDir) { Remove-Item $toolDir -Recurse -Force }
                                                    New-Item -ItemType Directory -Path $toolDir -Force | Out-Null
                                                    $extractedItems = Get-ChildItem -Path $tmpDir
                                                    $sourceDir = if ($extractedItems.Count -eq 1 -and $extractedItems[0].PSIsContainer) { $extractedItems[0].FullName } else { $tmpDir }
                                                    Get-ChildItem -Path $sourceDir | Copy-Item -Destination $toolDir -Recurse -Force
                                                    Get-ChildItem -Path $toolDir -Recurse -File | ForEach-Object { Unblock-File -LiteralPath $_.FullName -ErrorAction SilentlyContinue }
                                                    Remove-Item $tmpZip -Force -ErrorAction SilentlyContinue
                                                    Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
                                                } else {
                                                    if ($ext -eq '.ps1') {
                                                        $scriptsDir = Join-Path $binDir 'Scripts'
                                                        if (-not (Test-Path $scriptsDir)) { New-Item -ItemType Directory -Path $scriptsDir -Force | Out-Null }
                                                        $destPath = Join-Path $scriptsDir $assetName
                                                    } else {
                                                        $destPath = Join-Path $binDir $assetName
                                                    }
                                                    $wc = [System.Net.WebClient]::new()
                                                    $wc.Headers.Add('User-Agent', 'EDH/1.0')
                                                    $wc.DownloadFile($asset.browser_download_url, $destPath)
                                                    Unblock-File -LiteralPath $destPath -ErrorAction SilentlyContinue
                                                }
                                            } else {
                                                throw "No release assets found for '$apiPath'."
                                            }
                                        }
                                    } catch {
                                        $errs.Add("'$($ct.name)': $($_.Exception.Message)")
                                    }

                                    $ct | Add-Member -NotePropertyName 'hashConfirmed' -NotePropertyValue $false -Force
                                }

                                if ($errs.Count -eq 0) { $outcome.Success = $true }
                                else { $outcome.Error = "Some tools failed to re-download:`n`n" + ($errs -join "`n") }
                                return $outcome
                            }

                        $startupCfg | ConvertTo-Json -Depth 10 |
                            Set-Content -LiteralPath $cfgPathForCheck -Encoding UTF8

                        # Rebuild custom tool tiles after re-downloading
                        & $script:_rebuildCustomTiles
                    }
                    else {
                        $startupCfg.tools.custom = @()
                        $startupCfg | ConvertTo-Json -Depth 10 |
                            Set-Content -LiteralPath $cfgPathForCheck -Encoding UTF8

                        # Rebuild custom tool tiles after removal
                        & $script:_rebuildCustomTiles
                    }
                }
            }
        }

        # If the auto-check found updates during splash, show the banner and
        # wire its "Update Now" button to the shared update flow
        if ($Script:AvailableUpdates -and $Script:AvailableUpdates.Count -gt 0) {
            $banner    = $window.FindName('TbxUpdateBanner')
            $title     = $window.FindName('TbxUpdateTitle')
            $details   = $window.FindName('TbxUpdateDetails')
            $dismiss   = $window.FindName('TbxUpdateDismiss')
            $updateBtn = $window.FindName('TbxUpdateNow')

            $count = $Script:AvailableUpdates.Count
            $title.Text = "$count tool update$(if ($count -gt 1) { 's' }) available"

            $lines = @()
            foreach ($u in $Script:AvailableUpdates) {
                $lines += "$($u.Name): $($u.Current) $([char]0x2192) $($u.Latest)"
            }
            $details.Text = $lines -join '  |  '

            $capturedUpdates = $Script:AvailableUpdates
            $dismiss.Add_Click({ $banner.Visibility = 'Collapsed' }.GetNewClosure())
            $updateBtn.Add_Click({
                $banner.Visibility = 'Collapsed'
                Invoke-ToolUpdateFlow -PreComputedUpdates @($capturedUpdates)
            }.GetNewClosure())

            $banner.Visibility = 'Visible'
        }
    })

    $window.ShowDialog() | Out-Null
}
