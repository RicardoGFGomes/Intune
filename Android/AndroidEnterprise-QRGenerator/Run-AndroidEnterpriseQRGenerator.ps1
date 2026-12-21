# Advanced QR generator using QRCodeGenerator PowerShell module

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Drawing

if (-not ('QrGeneratorWindowChrome' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class QrGeneratorWindowChrome {
    private const int WmGetMinMaxInfo = 0x0024;
    private const int MonitorDefaultToNearest = 2;
    [StructLayout(LayoutKind.Sequential)]
    private struct Point { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)]
    private struct Rect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)]
    private struct MinMaxInfo {
        public Point Reserved, MaxSize, MaxPosition, MinTrackSize, MaxTrackSize;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct MonitorInfo {
        public int Size;
        public Rect Monitor, Work;
        public int Flags;
    }

    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromWindow(IntPtr window, int flags);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);

    public static IntPtr WindowProc(IntPtr hwnd, int message, IntPtr wParam, IntPtr lParam, ref bool handled) {
        if (message != WmGetMinMaxInfo) return IntPtr.Zero;
        IntPtr monitor = MonitorFromWindow(hwnd, MonitorDefaultToNearest);
        MonitorInfo info = new MonitorInfo();
        info.Size = Marshal.SizeOf(typeof(MonitorInfo));
        if (monitor == IntPtr.Zero || !GetMonitorInfo(monitor, ref info)) return IntPtr.Zero;

        MinMaxInfo bounds = (MinMaxInfo)Marshal.PtrToStructure(lParam, typeof(MinMaxInfo));
        bounds.MaxPosition.X = info.Work.Left - info.Monitor.Left;
        bounds.MaxPosition.Y = info.Work.Top - info.Monitor.Top;
        bounds.MaxSize.X = info.Work.Right - info.Work.Left;
        bounds.MaxSize.Y = info.Work.Bottom - info.Work.Top;
        Marshal.StructureToPtr(bounds, lParam, false);
        handled = true;
        return IntPtr.Zero;
    }
}
'@
}

# Check if QRCodeGenerator module is installed
if (-not (Get-Module -ListAvailable -Name QRCodeGenerator)) {
    Write-Host "Installing QRCodeGenerator module..." -ForegroundColor Yellow
    try {
        Install-Module -Name QRCodeGenerator -Force -Scope CurrentUser
        Import-Module QRCodeGenerator
    } catch {
        Write-Warning "Could not install QRCodeGenerator module. Please install it manually: Install-Module QRCodeGenerator"
    }
} else {
    Import-Module QRCodeGenerator -ErrorAction SilentlyContinue
}

function New-QRCodeAdvanced {
    param([string]$Text, [string]$OutputPath)
    
    if (Get-Command -Name New-QRCodeText -ErrorAction SilentlyContinue) {
        # Use QRCodeGenerator module
        New-QRCodeText -Text $Text -OutPath $OutputPath
        return $true
    } else {
        throw "QRCodeGenerator module is required. Please install it using: Install-Module QRCodeGenerator"
    }
}

$themeResources = @'
    <Window.Resources>
        <Style TargetType="TextBlock">
            <Setter Property="Foreground" Value="#1A1A1A"/>
        </Style>
        <Style TargetType="TextBox">
            <Setter Property="Background" Value="White"/>
            <Setter Property="BorderBrush" Value="#D1D1D1"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="8,6"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
        </Style>
        <Style TargetType="PasswordBox">
            <Setter Property="Background" Value="White"/>
            <Setter Property="BorderBrush" Value="#D1D1D1"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="8,6"/>
        </Style>
        <Style TargetType="ComboBox">
            <Setter Property="Height" Value="28"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBox">
                        <Grid>
                            <ToggleButton x:Name="DropDownToggle" Focusable="False" ClickMode="Press" Cursor="Hand"
                                          BorderBrush="#D1D1D1"
                                          IsChecked="{Binding IsDropDownOpen, RelativeSource={RelativeSource TemplatedParent}, Mode=TwoWay}">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType="ToggleButton">
                                        <Border Background="White" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
                                            <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="#606060"
                                                       HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,10,0"/>
                                        </Border>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                            </ToggleButton>
                            <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"
                                              IsHitTestVisible="False" Margin="10,0,32,0" VerticalAlignment="Center"/>
                            <Popup x:Name="PART_Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}"
                                   AllowsTransparency="True" Focusable="False">
                                <Border Background="White" BorderBrush="#D1D1D1" BorderThickness="1" CornerRadius="6" Padding="4"
                                        MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
                                    <ScrollViewer MaxHeight="{TemplateBinding MaxDropDownHeight}">
                                        <ItemsPresenter/>
                                    </ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="DropDownToggle" Property="BorderBrush" Value="#909090"/>
                            </Trigger>
                            <Trigger Property="IsKeyboardFocusWithin" Value="True">
                                <Setter TargetName="DropDownToggle" Property="BorderBrush" Value="#0067C0"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="ComboBoxItem">
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBoxItem">
                        <Border x:Name="ItemBorder" Background="Transparent" CornerRadius="4" Padding="6,5">
                            <ContentPresenter VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsHighlighted" Value="True">
                                <Setter TargetName="ItemBorder" Property="Background" Value="#F1F3F5"/>
                            </Trigger>
                            <Trigger Property="IsSelected" Value="True">
                                <Setter TargetName="ItemBorder" Property="Background" Value="#E3EFFC"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="CheckBox">
            <Setter Property="Foreground" Value="#1A1A1A"/>
            <Setter Property="Margin" Value="0,0,0,10"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
        </Style>
        <Style x:Key="SecondaryButton" TargetType="Button">
            <Setter Property="Background" Value="White"/>
            <Setter Property="Foreground" Value="#1A1A1A"/>
            <Setter Property="BorderBrush" Value="#D1D1D1"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="14,7"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="ButtonBorder" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="ButtonBorder" Property="Opacity" Value="0.85"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="ButtonBorder" Property="Opacity" Value="0.7"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="ButtonBorder" Property="Opacity" Value="0.5"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="PrimaryButton" TargetType="Button" BasedOn="{StaticResource SecondaryButton}">
            <Setter Property="Background" Value="#0067C0"/>
            <Setter Property="BorderBrush" Value="#0067C0"/>
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
        </Style>
        <Style x:Key="ChromeButton" TargetType="Button">
            <Setter Property="Width" Value="34"/>
            <Setter Property="Height" Value="30"/>
            <Setter Property="Margin" Value="2,0,0,0"/>
            <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/>
            <Setter Property="FontSize" Value="10"/>
            <Setter Property="Foreground" Value="#606060"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="ChromeButtonBorder" Background="{TemplateBinding Background}" CornerRadius="6">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="ChromeButtonBorder" Property="Background" Value="#F1F3F5"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="ChromeButtonBorder" Property="Background" Value="#E5E8EB"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="ChromeCloseButton" TargetType="Button" BasedOn="{StaticResource ChromeButton}">
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="ChromeCloseBorder" Background="{TemplateBinding Background}" CornerRadius="6">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"
                                              TextElement.Foreground="{TemplateBinding Foreground}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="ChromeCloseBorder" Property="Background" Value="#C42B1C"/>
                                <Setter Property="Foreground" Value="White"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="ChromeCloseBorder" Property="Background" Value="#A52319"/>
                                <Setter Property="Foreground" Value="White"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="Button" BasedOn="{StaticResource SecondaryButton}"/>
    </Window.Resources>
'@

$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Android Enterprise QR Code Generator" SizeToContent="Height" Width="1000"
        MinHeight="600" MinWidth="800" WindowStartupLocation="CenterScreen"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="CanResize"
        FontFamily="Segoe UI" FontSize="13"
        UseLayoutRounding="True" SnapsToDevicePixels="True">
    $themeResources
    <WindowChrome.WindowChrome>
        <WindowChrome CaptionHeight="0" ResizeBorderThickness="6" GlassFrameThickness="0" CornerRadius="0" UseAeroCaptionButtons="False"/>
    </WindowChrome.WindowChrome>
    <Border x:Name="ChromeOuter" Margin="20" Background="Transparent">
        <Border.Effect>
            <DropShadowEffect BlurRadius="32" ShadowDepth="2" Opacity="0.45" Color="#000000"/>
        </Border.Effect>
        <Border x:Name="ChromeCard" CornerRadius="12" Background="#F3F3F3">
            <Border.OpacityMask>
                <VisualBrush>
                    <VisualBrush.Visual>
                        <Border Background="Black" CornerRadius="{Binding CornerRadius, ElementName=ChromeCard}"
                                Width="{Binding ActualWidth, ElementName=ChromeCard}"
                                Height="{Binding ActualHeight, ElementName=ChromeCard}"/>
                    </VisualBrush.Visual>
                </VisualBrush>
            </Border.OpacityMask>
    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="3"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
        </Grid.RowDefinitions>
        <Border Grid.Row="0" Background="#0067C0"/>
        <Border Grid.Row="1" x:Name="TitleBar" Background="White" BorderBrush="#E0E0E0" BorderThickness="0,0,0,1" Padding="12,4">
            <DockPanel>
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                    <Button x:Name="MinimizeBtn" Style="{StaticResource ChromeButton}" Content="&#xE921;" ToolTip="Minimize"/>
                    <Button x:Name="MaximizeBtn" Style="{StaticResource ChromeButton}" Content="&#xE922;" ToolTip="Maximize"/>
                    <Button x:Name="CloseWinBtn" Style="{StaticResource ChromeCloseButton}" Content="&#xE8BB;" ToolTip="Close"/>
                </StackPanel>
                <TextBlock Text="Android Enterprise QR Code Generator" FontSize="14" FontWeight="SemiBold" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
            </DockPanel>
        </Border>
        <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
            <Grid Margin="24" VerticalAlignment="Top">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="16"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <Border Grid.Column="0" Background="White" BorderBrush="#E0E0E0" BorderThickness="1" CornerRadius="10" Padding="20">
                    <StackPanel>
                        <TextBlock Text="Enrollment configuration" FontSize="16" FontWeight="SemiBold"/>
                        <TextBlock Text="Configure provisioning and Wi-Fi settings." Foreground="#606060" Margin="0,4,0,18"/>

                        <TextBlock Text="Enrollment Token" FontWeight="SemiBold" Margin="0,0,0,5"/>
                        <TextBox x:Name="EnrollmentTokenInput" Height="28" Padding="8,3" HorizontalScrollBarVisibility="Hidden" Margin="0,0,0,14"/>
                        <TextBlock Text="WiFi SSID" FontWeight="SemiBold" Margin="0,0,0,5"/>
                        <TextBox x:Name="WifiSsidInput" MinHeight="32" Margin="0,0,0,14"/>
                        <TextBlock Text="WiFi Password" FontWeight="SemiBold" Margin="0,0,0,5"/>
                        <PasswordBox x:Name="WifiPasswordInput" MinHeight="32" Margin="0,0,0,14"/>
                        <TextBlock Text="Security Type" FontWeight="SemiBold" Margin="0,0,0,5"/>
                        <ComboBox x:Name="SecurityTypeCombo" Margin="0,0,0,16">
                            <ComboBoxItem Content="None"/>
                            <ComboBoxItem Content="WEP"/>
                            <ComboBoxItem Content="WPA" IsSelected="True"/>
                            <ComboBoxItem Content="EAP"/>
                        </ComboBox>

                        <CheckBox x:Name="HiddenWifiCheck" Content="Hidden WiFi"/>
                        <CheckBox x:Name="SkipEncryptionCheck" Content="Skip Device Encryption"/>
                        <CheckBox x:Name="LeaveSystemAppsCheck" Content="Leave Android System Apps Enabled" Margin="0,0,0,18"/>

                        <TextBlock Text="Save QR to" FontWeight="SemiBold" Margin="0,0,0,5"/>
                        <DockPanel Margin="0,0,0,12">
                            <Button x:Name="BrowseButton" DockPanel.Dock="Right" Margin="8,0,0,0" Content="Browse"/>
                            <TextBox x:Name="OutputPathInput"/>
                        </DockPanel>
                        <CheckBox x:Name="DeleteOnExitCheck" Content="Delete QR code image when closing app" Margin="0"/>
                    </StackPanel>
                </Border>
                <Border Grid.Column="2" Background="White" BorderBrush="#E0E0E0" BorderThickness="1" CornerRadius="10" Padding="20">
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>
                        <TextBlock Text="QR code preview" FontSize="16" FontWeight="SemiBold"/>
                        <TextBlock Grid.Row="1" Text="Scan the generated code to enroll your device." Foreground="#606060" Margin="0,4,0,18" TextWrapping="Wrap"/>
                        <Border Grid.Row="2" Background="#F3F3F3" BorderBrush="#E0E0E0" BorderThickness="1" CornerRadius="8" MinHeight="322" Padding="10">
                            <Grid>
                                <Image x:Name="QrImage" Stretch="Uniform" MaxHeight="300" MaxWidth="300"/>
                                <TextBlock x:Name="PlaceholderText" HorizontalAlignment="Center" VerticalAlignment="Center"
                                           Foreground="#606060" TextAlignment="Center" TextWrapping="Wrap" Text="QR code will be generated locally"/>
                            </Grid>
                        </Border>
                        <Border Grid.Row="3" Background="#E3EFFC" CornerRadius="6" Padding="12,10" Margin="0,16,0,0">
                            <TextBlock Foreground="#0067C0" TextWrapping="Wrap" Text="All QR codes are generated locally on your device"/>
                        </Border>
                        <WrapPanel Grid.Row="4" HorizontalAlignment="Right" Margin="0,16,0,0">
                            <Button x:Name="GenerateButton" Style="{StaticResource PrimaryButton}" Margin="0,0,8,0" Content="Generate QR Code"/>
                            <Button x:Name="DebugButton" Background="#924F00" Foreground="White" BorderBrush="#804600" Margin="0,0,8,0" Content="Debug"/>
                            <Button x:Name="ExitButton" Content="Exit"/>
                        </WrapPanel>
                    </Grid>
                </Border>
            </Grid>
        </ScrollViewer>
    </Grid>
        </Border>
    </Border>
</Window>
"@

$reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]$xaml)
$window = [System.Windows.Markup.XamlReader]::Load($reader)

function Initialize-WindowChrome {
    param([System.Windows.Window]$Window)

    $titleBar = $Window.FindName('TitleBar')
    $maxButton = $Window.FindName('MaximizeBtn')
    $chromeOuter = $Window.FindName('ChromeOuter')
    $chromeCard = $Window.FindName('ChromeCard')
    $shadow = $chromeOuter.Effect
    $hook = [System.Delegate]::CreateDelegate([System.Windows.Interop.HwndSourceHook], [QrGeneratorWindowChrome].GetMethod('WindowProc'))

    $Window.Add_SourceInitialized({
        $handle = (New-Object System.Windows.Interop.WindowInteropHelper $Window).Handle
        $source = [System.Windows.Interop.HwndSource]::FromHwnd($handle)
        $source.AddHook($hook)
    }.GetNewClosure())

    $Window.Add_StateChanged({
        if ($Window.WindowState -eq [System.Windows.WindowState]::Maximized) {
            $maxButton.Content = [string][char]0xE923
            $maxButton.ToolTip = 'Restore'
            $chromeOuter.Margin = [System.Windows.Thickness]::new(0)
            $chromeCard.CornerRadius = [System.Windows.CornerRadius]::new(0)
            $chromeOuter.Effect = $null
        } else {
            $maxButton.Content = [string][char]0xE922
            $maxButton.ToolTip = 'Maximize'
            $chromeOuter.Margin = [System.Windows.Thickness]::new(20)
            $chromeCard.CornerRadius = [System.Windows.CornerRadius]::new(12)
            $chromeOuter.Effect = $shadow
        }
    }.GetNewClosure())

    $titleBar.Add_MouseLeftButtonDown({
        param($sender, $eventArgs)
        if ($eventArgs.ClickCount -eq 2) {
            if ($Window.WindowState -eq [System.Windows.WindowState]::Maximized) {
                $Window.WindowState = [System.Windows.WindowState]::Normal
            } else {
                $Window.WindowState = [System.Windows.WindowState]::Maximized
            }
        } elseif ($eventArgs.ButtonState -eq [System.Windows.Input.MouseButtonState]::Pressed) {
            $Window.DragMove()
        }
    }.GetNewClosure())

    $Window.FindName('MinimizeBtn').Add_Click({ $Window.WindowState = [System.Windows.WindowState]::Minimized }.GetNewClosure())
    $maxButton.Add_Click({
        if ($Window.WindowState -eq [System.Windows.WindowState]::Maximized) {
            $Window.WindowState = [System.Windows.WindowState]::Normal
        } else {
            $Window.WindowState = [System.Windows.WindowState]::Maximized
        }
    }.GetNewClosure())
    $Window.FindName('CloseWinBtn').Add_Click({ $Window.Close() }.GetNewClosure())
}

Initialize-WindowChrome $window

# Fit the first layout, then let Windows handle resizing and maximizing.
$window.Add_Loaded({
    param($sender, $eventArgs)
    $sender.Height = $sender.ActualHeight
    $sender.SizeToContent = 'Manual'
})

$enrollmentTokenInput = $window.FindName("EnrollmentTokenInput")
$wifiSsidInput = $window.FindName("WifiSsidInput")
$wifiPasswordInput = $window.FindName("WifiPasswordInput")
$securityTypeCombo = $window.FindName("SecurityTypeCombo")
$hiddenWifiCheck = $window.FindName("HiddenWifiCheck")
$skipEncryptionCheck = $window.FindName("SkipEncryptionCheck")
$leaveSystemAppsCheck = $window.FindName("LeaveSystemAppsCheck")
$outputInput = $window.FindName("OutputPathInput")
$browseButton = $window.FindName("BrowseButton")
$deleteOnExitCheck = $window.FindName("DeleteOnExitCheck")
$generateButton = $window.FindName("GenerateButton")
$debugButton = $window.FindName("DebugButton")
$exitButton = $window.FindName("ExitButton")
$qrImage = $window.FindName("QrImage")
$placeholderText = $window.FindName("PlaceholderText")

# Set defaults
$wifiSsidInput.Text = ""
$defaultPath = Join-Path ($env:temp) "android-enrollment-qr.png"
$outputInput.Text = $defaultPath
$deleteOnExitCheck.IsChecked = $true

# Add Browse button functionality
$browseButton.Add_Click({
    [System.Reflection.Assembly]::LoadWithPartialName("System.Windows.Forms") | Out-Null
    $saveDialog = New-Object System.Windows.Forms.SaveFileDialog
    $saveDialog.Filter = "PNG Image|*.png|All Files|*.*"
    $saveDialog.FileName = "android-enrollment-qr.png"
    $saveDialog.InitialDirectory = $defaultPath
    
    if ($saveDialog.ShowDialog() -eq "OK") {
        $outputInput.Text = $saveDialog.FileName
    }
})

function Get-PayloadJson {
    $payload = [ordered]@{
        "android.app.extra.PROVISIONING_DEVICE_ADMIN_COMPONENT_NAME" = "com.google.android.apps.work.clouddpc/.receivers.CloudDeviceAdminReceiver"
        "android.app.extra.PROVISIONING_DEVICE_ADMIN_PACKAGE_DOWNLOAD_LOCATION" = "https://play.google.com/managed/downloadManagingApp?identifier=setup"
        "android.app.extra.PROVISIONING_DEVICE_ADMIN_SIGNATURE_CHECKSUM" = "I5YvS0O5hXY46mb01BlRjq4oJJGs2kuUcHvVkAPEXlg"
    }

    # Add WiFi configuration if provided
    if (-not [string]::IsNullOrWhiteSpace($wifiSsidInput.Text)) {
        $payload["android.app.extra.PROVISIONING_WIFI_SSID"] = $wifiSsidInput.Text
        
        if ($wifiPasswordInput.Password) {
            $payload["android.app.extra.PROVISIONING_WIFI_PASSWORD"] = $wifiPasswordInput.Password
        }
        
        $securityType = $securityTypeCombo.SelectedItem.Content
        if ($securityType -ne "None") {
            $payload["android.app.extra.PROVISIONING_WIFI_SECURITY_TYPE"] = $securityType.ToUpper()
        }
        
        # Convert boolean to lowercase string for JSON
        $payload["android.app.extra.PROVISIONING_WIFI_HIDDEN"] = if ($hiddenWifiCheck.IsChecked) { $true } else { $false }
    }

    # Convert booleans to proper JSON format
    $payload["android.app.extra.PROVISIONING_SKIP_ENCRYPTION"] = if ($skipEncryptionCheck.IsChecked) { $true } else { $false }
    $payload["android.app.extra.PROVISIONING_LEAVE_ALL_SYSTEM_APPS_ENABLED"] = if ($leaveSystemAppsCheck.IsChecked) { $true } else { $false }

    # Add enrollment token if provided
    if (-not [string]::IsNullOrWhiteSpace($enrollmentTokenInput.Text)) {
        $payload["android.app.extra.PROVISIONING_ADMIN_EXTRAS_BUNDLE"] = @{
            "com.google.android.apps.work.clouddpc.EXTRA_ENROLLMENT_TOKEN" = $enrollmentTokenInput.Text.Trim()
        }
    }

    return $payload
}

function Format-PayloadJson {
    param([System.Collections.IDictionary]$Payload)

    # Windows PowerShell 5.1 aligns nested values under the opening brace after a long key.
    $json = $Payload | ConvertTo-Json -Depth 3
    $depth = 0
    $lines = foreach ($line in $json -split '\r?\n') {
        $text = $line.TrimStart()
        if ($text.StartsWith('}') -or $text.StartsWith(']')) { $depth-- }
        ('    ' * $depth) + $text
        if ($text.EndsWith('{') -or $text.EndsWith('[')) { $depth++ }
    }
    return $lines -join [Environment]::NewLine
}

$debugButton.Add_Click({
    try {
        $payload = Get-PayloadJson
        $jsonFormatted = Format-PayloadJson -Payload $payload
        $jsonCompressed = $payload | ConvertTo-Json -Depth 3 -Compress
        $debugWidth = [Math]::Min(1200.0, [System.Windows.SystemParameters]::WorkArea.Width)

        $debugXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Debug - QR Code Payload" Height="600" Width="$debugWidth" MinHeight="400" MinWidth="550"
        WindowStartupLocation="CenterScreen" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" ResizeMode="CanResize" FontFamily="Segoe UI" FontSize="13">
    $themeResources
    <WindowChrome.WindowChrome>
        <WindowChrome CaptionHeight="0" ResizeBorderThickness="6" GlassFrameThickness="0" CornerRadius="0" UseAeroCaptionButtons="False"/>
    </WindowChrome.WindowChrome>
    <Border x:Name="ChromeOuter" Margin="20" Background="Transparent">
        <Border.Effect>
            <DropShadowEffect BlurRadius="32" ShadowDepth="2" Opacity="0.45" Color="#000000"/>
        </Border.Effect>
        <Border x:Name="ChromeCard" CornerRadius="12" Background="#F3F3F3">
            <Border.OpacityMask>
                <VisualBrush>
                    <VisualBrush.Visual>
                        <Border Background="Black" CornerRadius="{Binding CornerRadius, ElementName=ChromeCard}"
                                Width="{Binding ActualWidth, ElementName=ChromeCard}"
                                Height="{Binding ActualHeight, ElementName=ChromeCard}"/>
                    </VisualBrush.Visual>
                </VisualBrush>
            </Border.OpacityMask>
    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="3"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
        </Grid.RowDefinitions>
        <Border Background="#0067C0"/>
        <Border Grid.Row="1" x:Name="TitleBar" Background="White" BorderBrush="#E0E0E0" BorderThickness="0,0,0,1" Padding="12,4">
            <DockPanel>
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                    <Button x:Name="MinimizeBtn" Style="{StaticResource ChromeButton}" Content="&#xE921;" ToolTip="Minimize"/>
                    <Button x:Name="MaximizeBtn" Style="{StaticResource ChromeButton}" Content="&#xE922;" ToolTip="Maximize"/>
                    <Button x:Name="CloseWinBtn" Style="{StaticResource ChromeCloseButton}" Content="&#xE8BB;" ToolTip="Close"/>
                </StackPanel>
                <TextBlock Text="QR code payload" FontSize="14" FontWeight="SemiBold" VerticalAlignment="Center"/>
            </DockPanel>
        </Border>
        <Border Grid.Row="2" Background="White" BorderBrush="#E0E0E0" BorderThickness="1" CornerRadius="10" Padding="20" Margin="24">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="100"/>
                    <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>
                <TextBlock Grid.Row="0" FontWeight="SemiBold" Margin="0,0,0,6" Text="Formatted JSON (for readability)"/>
                <TextBox Grid.Row="1" x:Name="FormattedJson" IsReadOnly="True" TextWrapping="Wrap"
                         VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
                         VerticalContentAlignment="Top" FontFamily="Consolas" FontSize="12"/>
                <TextBlock Grid.Row="2" FontWeight="SemiBold" Margin="0,14,0,6" Text="Compressed JSON (actual QR content)"/>
                <TextBox Grid.Row="3" x:Name="CompressedJson" IsReadOnly="True" TextWrapping="Wrap"
                         VerticalScrollBarVisibility="Auto" VerticalContentAlignment="Top" FontFamily="Consolas" FontSize="11"/>
                <StackPanel Grid.Row="4" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
                    <TextBlock x:Name="CharCount" VerticalAlignment="Center" Margin="0,0,20,0" Foreground="#606060"/>
                    <Button x:Name="CopyButton" Style="{StaticResource PrimaryButton}" Margin="0,0,8,0" Content="Copy to Clipboard"/>
                    <Button x:Name="CloseButton" Content="Close"/>
                </StackPanel>
            </Grid>
        </Border>
    </Grid>
        </Border>
    </Border>
</Window>
"@

        $debugReader = [System.Xml.XmlReader]::Create([System.IO.StringReader]$debugXaml)
        $debugWindow = [System.Windows.Markup.XamlReader]::Load($debugReader)
        Initialize-WindowChrome $debugWindow
        
        $formattedTextBox = $debugWindow.FindName("FormattedJson")
        $compressedTextBox = $debugWindow.FindName("CompressedJson")
        $charCountText = $debugWindow.FindName("CharCount")
        $copyButton = $debugWindow.FindName("CopyButton")
        $closeButton = $debugWindow.FindName("CloseButton")
        
        $formattedTextBox.Text = $jsonFormatted
        $compressedTextBox.Text = $jsonCompressed
        $charCountText.Text = "Character count: $($jsonCompressed.Length)"
        
        $copyButton.Add_Click({
            [System.Windows.Clipboard]::SetText($jsonCompressed)
            [System.Windows.MessageBox]::Show("JSON copied to clipboard!", "Debug") | Out-Null
        })
        
        $closeButton.Add_Click({ $debugWindow.Close() })
        
        [void]$debugWindow.ShowDialog()
    }
    catch {
        [System.Windows.MessageBox]::Show("Error showing debug info: $($_.Exception.Message)") | Out-Null
    }
})

$generateButton.Add_Click({
    try {
        # Check if QRCodeGenerator module is available
        if (-not (Get-Command -Name New-QRCodeText -ErrorAction SilentlyContinue)) {
            $result = [System.Windows.MessageBox]::Show(
                "QRCodeGenerator module is not loaded. Android Enterprise enrollment requires valid QR codes.`n`nWould you like to try installing it now?",
                "QRCodeGenerator Required",
                [System.Windows.MessageBoxButton]::YesNo,
                [System.Windows.MessageBoxImage]::Warning
            )
            
            if ($result -eq [System.Windows.MessageBoxResult]::Yes) {
                try {
                    Install-Module -Name QRCodeGenerator -Force -Scope CurrentUser
                    Import-Module QRCodeGenerator
                    [System.Windows.MessageBox]::Show("QRCodeGenerator installed successfully. Please click Generate again.") | Out-Null
                } catch {
                    [System.Windows.MessageBox]::Show("Failed to install QRCodeGenerator: $_") | Out-Null
                }
            }
            return
        }

        $payload = Get-PayloadJson
        
        # Use ConvertTo-Json with specific depth and ensure proper formatting
        $jsonContent = $payload | ConvertTo-Json -Depth 3 -Compress
        
        # Ensure booleans are lowercase in JSON
        $jsonContent = $jsonContent -replace ':\s*"?True"?', ':true' -replace ':\s*"?False"?', ':false'

        $output = $outputInput.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($output)) {
            [System.Windows.MessageBox]::Show("Specify where to save the QR code.") | Out-Null
            return
        }

        $folder = [System.IO.Path]::GetDirectoryName($output)
        if ($folder -and -not (Test-Path -LiteralPath $folder)) {
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
        }

        # Generate QR code using the PowerShell module
        New-QRCodeText -Text $jsonContent -OutPath $output

        # Load the generated image into the preview
        $bitmap = New-Object System.Windows.Media.Imaging.BitmapImage
        $bitmap.BeginInit()
        $bitmap.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bitmap.UriSource = New-Object System.Uri($output)
        $bitmap.EndInit()
        $qrImage.Source = $bitmap
        $placeholderText.Visibility = "Collapsed"
        
        #[System.Windows.MessageBox]::Show("Android Enterprise enrollment QR code generated successfully!`nSaved to: $output") | Out-Null
    }
    catch {
        [System.Windows.MessageBox]::Show("Failed to generate QR code.`n$($_.Exception.Message)") | Out-Null
    }
})

$exitButton.Add_Click({ 
    # Check if we need to delete the QR code file
    if ($deleteOnExitCheck.IsChecked -and (Test-Path $outputInput.Text)) {
        try {
            Remove-Item -Path $outputInput.Text -Force
            Write-Host "QR code image deleted: $($outputInput.Text)" -ForegroundColor Green
        } catch {
            Write-Warning "Could not delete QR code image: $_"
        }
    }
    $window.Close() 
})

# Add window closing event handler for cleanup
$window.Add_Closing({
    param($sender, $e)
    
    if ($deleteOnExitCheck.IsChecked -and (Test-Path $outputInput.Text)) {
        try {
            Remove-Item -Path $outputInput.Text -Force
            Write-Host "QR code image deleted on exit: $($outputInput.Text)" -ForegroundColor Green
        } catch {
            Write-Warning "Could not delete QR code image on exit: $_"
        }
    }
})

[void]$window.ShowDialog()
