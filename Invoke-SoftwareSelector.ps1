<#
.SYNOPSIS
    A native graphical UI for selecting Windows applications to install.
    Mimics the Chris Titus Tech WinUtil UI natively without depending on it.
#>

[CmdletBinding()]
param (
    [string]$JsonPath = "winutil_apps.json",
    [string]$OutConfig = "apps-config.json"
)

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

# 1. Load Applications
if (-not (Test-Path $JsonPath)) {
    Write-Error "Could not find $JsonPath"
    exit
}
$AppsDict = Get-Content $JsonPath -Raw | ConvertFrom-Json

# Group apps by category
$Categories = @{}
foreach ($key in $AppsDict.PSObject.Properties.Name) {
    $appInfo = $AppsDict.$key
    if (-not $appInfo.category) { continue }
    
    # Store key, name, winget/choco, description inside category
    if (-not $Categories.ContainsKey($appInfo.category)) {
        $Categories[$appInfo.category] = [System.Collections.Generic.List[PSObject]]::new()
    }
    
    $obj = [PSCustomObject]@{
        Key         = $key
        Name        = $appInfo.content
        Description = $appInfo.description
        Winget      = $appInfo.winget
        Choco       = $appInfo.choco
    }
    $Categories[$appInfo.category].Add($obj)
}

# 2. Define WPF Window XAML
$XAML = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Software Selector (God Drive)" Height="750" Width="900"
        Background="#1E1E1E" Foreground="White" WindowStartupLocation="CenterScreen">
    <Window.Resources>
        <!-- Custom Styles -->
        <Style TargetType="Button">
            <Setter Property="Background" Value="#333333"/>
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="Padding" Value="10,5"/>
            <Setter Property="Margin" Value="5,0"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Background="{TemplateBinding Background}" CornerRadius="4" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="#555555"/>
                </Trigger>
            </Style.Triggers>
        </Style>
        <Style TargetType="CheckBox">
            <Setter Property="Foreground" Value="#DDDDDD"/>
            <Setter Property="Margin" Value="5"/>
            <Setter Property="FontSize" Value="14"/>
        </Style>
        <Style TargetType="RadioButton">
            <Setter Property="Foreground" Value="#DDDDDD"/>
            <Setter Property="Margin" Value="10,0"/>
            <Setter Property="FontSize" Value="14"/>
        </Style>
        <Style TargetType="TextBlock">
            <Setter Property="Foreground" Value="#DDDDDD"/>
        </Style>
    </Window.Resources>

    <Grid Margin="15">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Header Controls -->
        <Border Grid.Row="0" Background="#2D2D30" CornerRadius="8" Padding="15" Margin="0,0,0,10">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <TextBlock Text="Installer Preference:" FontSize="14" FontWeight="Bold" Margin="0,0,10,0" VerticalAlignment="Center"/>
                    <RadioButton Name="rbWinget" Content="Winget" IsChecked="True"/>
                    <RadioButton Name="rbChoco" Content="Chocolatey"/>
                </StackPanel>
                
                <StackPanel Grid.Column="1" Orientation="Horizontal">
                    <TextBlock Name="lblSelectCount" Text="0 Apps Selected" FontSize="14" FontWeight="Bold" Margin="0,0,20,0" VerticalAlignment="Center" Foreground="#007ACC"/>
                    <Button Name="btnClear" Content="Clear Selection"/>
                    <Button Name="btnCollapse" Content="Collapse All"/>
                    <Button Name="btnExpand" Content="Expand All"/>
                </StackPanel>
            </Grid>
        </Border>

        <!-- Search / Sub-header -->
        <TextBlock Grid.Row="1" Text="Select Applications to Automate" FontSize="20" FontWeight="Bold" Margin="5"/>

        <!-- Dynamic Content ScrollViewer -->
        <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto" Margin="0,10,0,10">
            <StackPanel Name="CategoryPanel"/>
        </ScrollViewer>

        <!-- Footer Actions -->
        <Border Grid.Row="3" Background="#2D2D30" CornerRadius="8" Padding="15" Margin="0,10,0,0">
            <Grid>
                <Button Name="btnExport" Content="Export &amp; Save Configuration" HorizontalAlignment="Right" Background="#007ACC" Foreground="White" FontSize="14" FontWeight="Bold" Padding="15,8"/>
            </Grid>
        </Border>
    </Grid>
</Window>
"@

# Read XAML
$reader = (New-Object System.Xml.XmlNodeReader ([xml]$XAML))
$window = [Windows.Markup.XamlReader]::Load($reader)

# Get Controls
$CategoryPanel = $window.FindName("CategoryPanel")
$rbWinget      = $window.FindName("rbWinget")
$rbChoco       = $window.FindName("rbChoco")
$btnClear      = $window.FindName("btnClear")
$btnCollapse   = $window.FindName("btnCollapse")
$btnExpand     = $window.FindName("btnExpand")
$btnExport     = $window.FindName("btnExport")
$lblSelectCount= $window.FindName("lblSelectCount")

# State
$AllCheckBoxes  = [System.Collections.Generic.List[object]]::new()
$AllExpanders   = [System.Collections.Generic.List[object]]::new()

# Update Count Function
function Update-Count {
    $count = ($AllCheckBoxes | Where-Object IsChecked -eq $true).Count
    $lblSelectCount.Text = "$count Apps Selected"
}

# 3. Populate Categories dynamically
foreach ($cat in ($Categories.Keys | Sort-Object)) {
    # WPF Expander
    $expander = New-Object System.Windows.Controls.Expander
    $expander.Header = $cat
    $expander.IsExpanded = $true
    $expander.Foreground = "White"
    $expander.FontWeight = "Bold"
    $expander.FontSize = 16
    $expander.Margin = "0,5,0,0"
    
    $AllExpanders.Add($expander)

    $wrapPanel = New-Object System.Windows.Controls.WrapPanel
    $wrapPanel.Margin = "10,10,0,10"
    
    # Sort Apps by Name
    $sortedApps = $Categories[$cat] | Sort-Object Name
    foreach ($app in $sortedApps) {
        $chk = New-Object System.Windows.Controls.CheckBox
        $chk.Content = $app.Name
        $chk.Tag = $app.Key # Store the JSON Key
        $chk.ToolTip = $app.Description
        $chk.Width = 200
        $chk.FontWeight = "Normal"
        
        $chk.Add_Click({ Update-Count })
        
        $AllCheckBoxes.Add($chk)
        $wrapPanel.Children.Add($chk)
    }
    
    $expander.Content = $wrapPanel
    $CategoryPanel.Children.Add($expander)
}

# 4. Wire up Events
$btnClear.Add_Click({
    foreach ($chk in $AllCheckBoxes) { $chk.IsChecked = $false }
    Update-Count
})

$btnCollapse.Add_Click({
    foreach ($exp in $AllExpanders) { $exp.IsExpanded = $false }
})

$btnExpand.Add_Click({
    foreach ($exp in $AllExpanders) { $exp.IsExpanded = $true }
})

$btnExport.Add_Click({
    $selectedApps = $AllCheckBoxes | Where-Object IsChecked -eq $true | Select-Object -ExpandProperty Tag
    
    $pm = if ($rbWinget.IsChecked) { "winget" } else { "chocolatey" }
    
    $configObject = @{
        selectedApps      = $selectedApps
        installPreference = $pm
    }
    
    $configObject | ConvertTo-Json -Depth 5 | Out-File $OutConfig -Encoding utf8
    
    [System.Windows.MessageBox]::Show("Configuration saved to $OutConfig", "Export Success", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information)
    $window.Close()
})

# Show UI
$window.ShowDialog() | Out-Null
