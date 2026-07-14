[CmdletBinding()]
param(
    [switch]$ParseOnly,
    [int]$SmokeTestSeconds = 0
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$appName = 'CodexUsageBall'
$appDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$launcherPath = Join-Path $appDir 'Launch Codex Usage Ball.vbs'
$settingsDir = Join-Path $env:LOCALAPPDATA $appName
$settingsPath = Join-Path $settingsDir 'settings.json'
$statePath = Join-Path $settingsDir 'state.json'
$sessionRoot = Join-Path $env:USERPROFILE '.codex\sessions'

function Get-LatestCodexUsage {
    if (-not (Test-Path -LiteralPath $sessionRoot)) {
        return [pscustomobject]@{ Available = $false; Error = '未找到 Codex 会话目录' }
    }

    $files = @(Get-ChildItem -LiteralPath $sessionRoot -Filter '*.jsonl' -File -Recurse -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTimeUtc -Descending |
        Select-Object -First 40)

    $best = $null
    foreach ($file in $files) {
        $lines = @(Get-Content -LiteralPath $file.FullName -Tail 1200 -ErrorAction SilentlyContinue)
        for ($i = $lines.Count - 1; $i -ge 0; $i--) {
            $line = $lines[$i]
            if ($line -notmatch '"rate_limits"') { continue }

            try {
                $event = $line | ConvertFrom-Json
                $limits = $event.payload.rate_limits
                if ($null -eq $limits) { continue }

                # A session can contain unrelated feature/model buckets (for example
                # codex_bengalfox) whose unused 7-day window reports 0%. Only the
                # main Codex plan bucket represents the allowance shown by this app.
                if ([string]$limits.limit_id -ne 'codex') { continue }

                $windows = @()
                if ($null -ne $limits.primary) { $windows += $limits.primary }
                if ($null -ne $limits.secondary) { $windows += $limits.secondary }
                $weekly = $windows | Where-Object { [int]$_.window_minutes -eq 10080 } | Select-Object -First 1
                if ($null -eq $weekly) { continue }

                $used = [math]::Max(0, [math]::Min(100, [double]$weekly.used_percent))
                $remaining = 100 - $used
                $reset = [DateTimeOffset]::FromUnixTimeSeconds([long]$weekly.resets_at).ToLocalTime()
                $updated = if ($event.timestamp) {
                    [DateTimeOffset]::Parse([string]$event.timestamp).ToLocalTime()
                } else {
                    [DateTimeOffset]$file.LastWriteTime
                }

                $candidate = [pscustomobject]@{
                    Available    = $true
                    Used         = $used
                    Remaining    = $remaining
                    ResetAt      = $reset
                    UpdatedAt    = $updated
                    PlanType     = [string]$limits.plan_type
                    SourceFile   = $file.FullName
                }
                if ($null -eq $best -or $candidate.UpdatedAt -gt $best.UpdatedAt) {
                    $best = $candidate
                }
            } catch {
                continue
            }
        }
    }

    if ($null -ne $best) { return $best }
    return [pscustomobject]@{ Available = $false; Error = '尚未找到 7 天额度快照，请先在 Codex 中完成一次任务' }
}

if ($ParseOnly) {
    Get-LatestCodexUsage | ConvertTo-Json -Depth 4
    exit 0
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms

$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\CodexUsageBall.Singleton', [ref]$createdNew)
if (-not $createdNew) { exit 0 }

function Read-Settings {
    if (Test-Path -LiteralPath $settingsPath) {
        try { return Get-Content -Raw -LiteralPath $settingsPath | ConvertFrom-Json } catch { }
    }
    return [pscustomobject]@{ Left = $null; Top = $null }
}

function Save-Settings([double]$left, [double]$top) {
    New-Item -ItemType Directory -Force -Path $settingsDir | Out-Null
    @{ Left = $left; Top = $top } | ConvertTo-Json | Set-Content -LiteralPath $settingsPath -Encoding UTF8
}

function Get-IsLightTheme {
    try {
        $value = Get-ItemPropertyValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme
        return [int]$value -eq 1
    } catch { return $false }
}

function Get-StartupShortcutPath {
    $startup = [Environment]::GetFolderPath([Environment+SpecialFolder]::Startup)
    return Join-Path $startup 'Codex 余量球.lnk'
}

function Get-StartupEnabled {
    Test-Path -LiteralPath (Get-StartupShortcutPath)
}

function Set-StartupEnabled([bool]$enabled) {
    $shortcutPath = Get-StartupShortcutPath
    if ($enabled) {
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($shortcutPath)
        $shortcut.TargetPath = Join-Path $env:WINDIR 'System32\wscript.exe'
        $shortcut.Arguments = '"' + $launcherPath + '"'
        $shortcut.WorkingDirectory = $appDir
        $shortcut.Description = '显示 Codex 7 天额度剩余用量'
        $shortcut.Save()
    } else {
        Remove-Item -LiteralPath $shortcutPath -Force -ErrorAction SilentlyContinue
    }
}

[xml]$ballXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Codex Usage Ball" Width="56" Height="56" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" Topmost="True" ShowInTaskbar="False"
        ResizeMode="NoResize" SnapsToDevicePixels="True">
  <Grid x:Name="Root" ToolTipService.InitialShowDelay="250">
    <Ellipse x:Name="Shadow" Width="54" Height="54" Fill="#33000000" Margin="2,3,0,0"/>
    <Ellipse x:Name="Surface" Width="52" Height="52" StrokeThickness="1"/>
    <Ellipse x:Name="Track" Width="44" Height="44" Fill="Transparent" StrokeThickness="4"/>
    <Ellipse x:Name="FullRing" Width="44" Height="44" Fill="Transparent" StrokeThickness="4" Visibility="Collapsed"/>
    <Path x:Name="ProgressArc" StrokeThickness="4" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Fill="Transparent"/>
    <TextBlock x:Name="PercentText" HorizontalAlignment="Center" VerticalAlignment="Center"
               FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="13" FontWeight="SemiBold"/>
  </Grid>
</Window>
'@

[xml]$detailXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="270" Height="184" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" Topmost="True" ShowInTaskbar="False" ResizeMode="NoResize">
  <Border x:Name="Card" CornerRadius="14" BorderThickness="1" Padding="18">
    <Grid>
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/><RowDefinition Height="12"/><RowDefinition Height="Auto"/>
        <RowDefinition Height="8"/><RowDefinition Height="Auto"/><RowDefinition Height="6"/><RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>
      <DockPanel Grid.Row="0">
        <Ellipse x:Name="Dot" Width="9" Height="9" Margin="0,1,8,0" VerticalAlignment="Center"/>
        <TextBlock x:Name="Title" Text="Codex · 7 天额度" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="15" FontWeight="SemiBold"/>
      </DockPanel>
      <Grid Grid.Row="2">
        <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
        <StackPanel Grid.Column="0">
          <TextBlock x:Name="RemainingLabel" Text="剩余" FontSize="12"/>
          <TextBlock x:Name="RemainingValue" Text="--" FontSize="28" FontWeight="SemiBold"/>
        </StackPanel>
        <StackPanel Grid.Column="1">
          <TextBlock x:Name="UsedLabel" Text="已用" FontSize="12"/>
          <TextBlock x:Name="UsedValue" Text="--" FontSize="28" FontWeight="SemiBold"/>
        </StackPanel>
      </Grid>
      <TextBlock x:Name="ResetText" Grid.Row="4" FontSize="12"/>
      <TextBlock x:Name="UpdatedText" Grid.Row="6" FontSize="11"/>
    </Grid>
  </Border>
</Window>
'@

$ball = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $ballXaml))
$detail = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $detailXaml))

$root = $ball.FindName('Root')
$surface = $ball.FindName('Surface')
$track = $ball.FindName('Track')
$fullRing = $ball.FindName('FullRing')
$progressArc = $ball.FindName('ProgressArc')
$percentText = $ball.FindName('PercentText')
$card = $detail.FindName('Card')
$dot = $detail.FindName('Dot')
$title = $detail.FindName('Title')
$remainingLabel = $detail.FindName('RemainingLabel')
$remainingValue = $detail.FindName('RemainingValue')
$usedLabel = $detail.FindName('UsedLabel')
$usedValue = $detail.FindName('UsedValue')
$resetText = $detail.FindName('ResetText')
$updatedText = $detail.FindName('UpdatedText')

function New-Brush([string]$hex) { New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($hex)) }

$script:usage = [pscustomobject]@{ Available = $false; Error = '正在读取额度…' }
$script:isDragging = $false
$script:hasMoved = $false
$script:mouseStart = $null
$script:windowStart = $null
$script:allowClose = $false

function Get-Scale {
    try { return [Windows.Media.VisualTreeHelper]::GetDpi($ball).DpiScaleX } catch { return 1.0 }
}

function Get-WorkingArea([double]$x, [double]$y) {
    $scale = Get-Scale
    $point = New-Object System.Drawing.Point([int]($x * $scale), [int]($y * $scale))
    $area = [System.Windows.Forms.Screen]::FromPoint($point).WorkingArea
    return [pscustomobject]@{
        Left = $area.Left / $scale; Top = $area.Top / $scale
        Width = $area.Width / $scale; Height = $area.Height / $scale
        Right = $area.Right / $scale; Bottom = $area.Bottom / $scale
    }
}

function Set-ProgressArc([double]$percent) {
    $percent = [math]::Max(0, [math]::Min(100, $percent))
    if ($percent -ge 99.95) {
        $fullRing.Visibility = 'Visible'
        $progressArc.Data = $null
        return
    }
    $fullRing.Visibility = 'Collapsed'
    if ($percent -le 0.05) { $progressArc.Data = $null; return }

    $center = 28.0
    $radius = 22.0
    $angle = 360.0 * ($percent / 100.0)
    $radians = ($angle - 90.0) * [math]::PI / 180.0
    $end = New-Object Windows.Point(($center + $radius * [math]::Cos($radians)), ($center + $radius * [math]::Sin($radians)))
    $figure = New-Object Windows.Media.PathFigure
    $figure.StartPoint = New-Object Windows.Point($center, ($center - $radius))
    $figure.IsClosed = $false
    $arc = New-Object Windows.Media.ArcSegment
    $arc.Point = $end
    $arc.Size = New-Object Windows.Size($radius, $radius)
    $arc.IsLargeArc = $angle -gt 180
    $arc.SweepDirection = [Windows.Media.SweepDirection]::Clockwise
    $figure.Segments.Add($arc)
    $geometry = New-Object Windows.Media.PathGeometry
    $geometry.Figures.Add($figure)
    $progressArc.Data = $geometry
}

function Apply-ThemeAndUsage {
    $light = Get-IsLightTheme
    if ($light) {
        $surface.Fill = New-Brush '#EEF7F7F9'; $surface.Stroke = New-Brush '#55FFFFFF'
        $track.Stroke = New-Brush '#22000000'; $percentText.Foreground = New-Brush '#E5101114'
        $card.Background = New-Brush '#F7FAFAFC'; $card.BorderBrush = New-Brush '#22000000'
        $title.Foreground = New-Brush '#F0101114'
        $remainingLabel.Foreground = New-Brush '#99101114'; $usedLabel.Foreground = New-Brush '#99101114'
        $remainingValue.Foreground = New-Brush '#F0101114'; $usedValue.Foreground = New-Brush '#F0101114'
        $resetText.Foreground = New-Brush '#C0101114'; $updatedText.Foreground = New-Brush '#80101114'
    } else {
        $surface.Fill = New-Brush '#EE202126'; $surface.Stroke = New-Brush '#44FFFFFF'
        $track.Stroke = New-Brush '#33FFFFFF'; $percentText.Foreground = New-Brush '#F5FFFFFF'
        $card.Background = New-Brush '#F525262C'; $card.BorderBrush = New-Brush '#33FFFFFF'
        $title.Foreground = New-Brush '#F5FFFFFF'
        $remainingLabel.Foreground = New-Brush '#99FFFFFF'; $usedLabel.Foreground = New-Brush '#99FFFFFF'
        $remainingValue.Foreground = New-Brush '#F5FFFFFF'; $usedValue.Foreground = New-Brush '#F5FFFFFF'
        $resetText.Foreground = New-Brush '#CCFFFFFF'; $updatedText.Foreground = New-Brush '#88FFFFFF'
    }

    if ($script:usage.Available) {
        $remaining = [double]$script:usage.Remaining
        $color = if ($remaining -lt 10) { '#FF5D5D' } elseif ($remaining -lt 30) { '#FFAA3B' } else { '#39D98A' }
        $brush = New-Brush $color
        $progressArc.Stroke = $brush; $fullRing.Stroke = $brush; $dot.Fill = $brush
        $percentText.Text = ('{0:0}%' -f $remaining)
        $ball.Title = ('Codex Usage Ball - {0:0}% remaining' -f $remaining)
        $remainingValue.Text = ('{0:0}%' -f $remaining)
        $usedValue.Text = ('{0:0}%' -f [double]$script:usage.Used)
        $resetText.Text = '重置：' + $script:usage.ResetAt.ToString('M月d日 HH:mm')
        $updatedText.Text = '数据更新：' + $script:usage.UpdatedAt.ToString('HH:mm:ss')
        $root.ToolTip = ("7 天额度剩余 {0:0}%`n重置：{1}" -f $remaining, $script:usage.ResetAt.ToString('M月d日 HH:mm'))
        Set-ProgressArc $remaining
    } else {
        $neutral = New-Brush '#7D8590'
        $progressArc.Stroke = $neutral; $fullRing.Stroke = $neutral; $dot.Fill = $neutral
        $percentText.Text = '--'; $remainingValue.Text = '--'; $usedValue.Text = '--'
        $ball.Title = 'Codex Usage Ball - unavailable'
        $resetText.Text = $script:usage.Error
        $updatedText.Text = '右键可立即刷新'
        $root.ToolTip = $script:usage.Error
        Set-ProgressArc 0
    }
}

function Position-Detail {
    $area = Get-WorkingArea ($ball.Left + 28) ($ball.Top + 28)
    $gap = 10
    $left = if (($ball.Left + 28) -lt ($area.Left + $area.Width / 2)) { $ball.Left + $ball.Width + $gap } else { $ball.Left - $detail.Width - $gap }
    $top = $ball.Top + ($ball.Height - $detail.Height) / 2
    $detail.Left = [math]::Max($area.Left + 8, [math]::Min($area.Right - $detail.Width - 8, $left))
    $detail.Top = [math]::Max($area.Top + 8, [math]::Min($area.Bottom - $detail.Height - 8, $top))
}

function Toggle-Detail {
    if ($detail.IsVisible) { $detail.Hide() } else { Position-Detail; $detail.Show() }
}

function Snap-And-Save {
    $area = Get-WorkingArea ($ball.Left + 28) ($ball.Top + 28)
    $ball.Top = [math]::Max($area.Top + 6, [math]::Min($area.Bottom - $ball.Height - 6, $ball.Top))
    if (($ball.Left + 28) -lt ($area.Left + $area.Width / 2)) { $ball.Left = $area.Left + 8 } else { $ball.Left = $area.Right - $ball.Width - 8 }
    Save-Settings $ball.Left $ball.Top
    if ($detail.IsVisible) { Position-Detail }
}

function Refresh-Usage {
    try { $script:usage = Get-LatestCodexUsage } catch { $script:usage = [pscustomobject]@{ Available = $false; Error = '读取失败：' + $_.Exception.Message } }
    Apply-ThemeAndUsage
    try {
        New-Item -ItemType Directory -Force -Path $settingsDir | Out-Null
        $state = if ($script:usage.Available) {
            [ordered]@{
                available = $true; used = $script:usage.Used; remaining = $script:usage.Remaining
                resetAt = $script:usage.ResetAt.ToString('o'); updatedAt = $script:usage.UpdatedAt.ToString('o')
                sourceFile = $script:usage.SourceFile
            }
        } else {
            [ordered]@{ available = $false; error = $script:usage.Error }
        }
        $state | ConvertTo-Json | Set-Content -LiteralPath $statePath -Encoding UTF8
    } catch { }
}

$menu = New-Object Windows.Controls.ContextMenu
$refreshItem = New-Object Windows.Controls.MenuItem
$refreshItem.Header = '立即刷新'
$startupItem = New-Object Windows.Controls.MenuItem
$startupItem.Header = '开机自动启动'
$startupItem.IsCheckable = $true
$startupItem.IsChecked = Get-StartupEnabled
$exitItem = New-Object Windows.Controls.MenuItem
$exitItem.Header = '退出'
$menu.Items.Add($refreshItem) | Out-Null
$menu.Items.Add($startupItem) | Out-Null
$menu.Items.Add((New-Object Windows.Controls.Separator)) | Out-Null
$menu.Items.Add($exitItem) | Out-Null
$root.ContextMenu = $menu

$refreshItem.Add_Click({ Refresh-Usage })
$startupItem.Add_Click({
    try { Set-StartupEnabled $startupItem.IsChecked } catch {
        $startupItem.IsChecked = -not $startupItem.IsChecked
        [System.Windows.MessageBox]::Show('无法修改开机启动：' + $_.Exception.Message, 'Codex 余量球') | Out-Null
    }
})
$exitItem.Add_Click({
    $script:allowClose = $true
    $detail.Close()
    $ball.Close()
})

$root.Add_MouseLeftButtonDown({
    param($sender, $e)
    $script:isDragging = $true; $script:hasMoved = $false
    $cursor = [System.Windows.Forms.Cursor]::Position
    $scale = Get-Scale
    $script:mouseStart = New-Object Windows.Point(($cursor.X / $scale), ($cursor.Y / $scale))
    $script:windowStart = New-Object Windows.Point($ball.Left, $ball.Top)
    $root.CaptureMouse() | Out-Null
})
$root.Add_MouseMove({
    param($sender, $e)
    if (-not $script:isDragging -or $e.LeftButton -ne [Windows.Input.MouseButtonState]::Pressed) { return }
    $cursor = [System.Windows.Forms.Cursor]::Position
    $scale = Get-Scale
    $current = New-Object Windows.Point(($cursor.X / $scale), ($cursor.Y / $scale))
    $dx = $current.X - $script:mouseStart.X; $dy = $current.Y - $script:mouseStart.Y
    if ([math]::Abs($dx) -gt 3 -or [math]::Abs($dy) -gt 3) { $script:hasMoved = $true }
    $ball.Left = $script:windowStart.X + $dx; $ball.Top = $script:windowStart.Y + $dy
    if ($detail.IsVisible) { Position-Detail }
})
$root.Add_MouseLeftButtonUp({
    $root.ReleaseMouseCapture()
    $script:isDragging = $false
    if ($script:hasMoved) { Snap-And-Save } else { Toggle-Detail }
})

$ball.Add_Closing({
    if (-not $script:allowClose) {
        $script:allowClose = $true
        $detail.Close()
    }
})
$detail.Add_Closing({ param($sender, $e) if (-not $script:allowClose) { $e.Cancel = $true; $detail.Hide() } })

$settings = Read-Settings
$area = Get-WorkingArea 100 100
if ($null -ne $settings.Left -and $null -ne $settings.Top) {
    $ball.Left = [double]$settings.Left; $ball.Top = [double]$settings.Top
} else {
    $ball.Left = $area.Right - $ball.Width - 18; $ball.Top = $area.Top + 120
}
$ball.Add_Loaded({ Snap-And-Save; Refresh-Usage })

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(15)
$timer.Add_Tick({ Refresh-Usage })
$timer.Start()

if ($SmokeTestSeconds -gt 0) {
    $smokeTimer = New-Object Windows.Threading.DispatcherTimer
    $smokeTimer.Interval = [TimeSpan]::FromSeconds($SmokeTestSeconds)
    $smokeTimer.Add_Tick({
        $smokeTimer.Stop(); $script:allowClose = $true; $detail.Close(); $ball.Close()
    })
    $smokeTimer.Start()
}

$ball.ShowDialog() | Out-Null
$timer.Stop()
$mutex.ReleaseMutex()
$mutex.Dispose()
