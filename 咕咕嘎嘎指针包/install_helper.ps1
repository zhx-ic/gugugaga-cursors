param(
    [int]$Size = 0,
    [switch]$Restore,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class CursorNative {
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, IntPtr pvParam, uint fWinIni);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, ref int pvParam, uint fWinIni);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool SendNotifyMessage(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam);

    public const uint SPI_SETCURSORS    = 0x0057;
    public const uint SPI_GETCURSORSIZE = 0x2028;
    public const uint SPI_SETCURSORSIZE = 0x2029;
    public const uint SPIF_UPDATEINIFILE = 0x01;
    public const uint WM_SETTINGCHANGE  = 0x001A;
    public static readonly IntPtr HWND_BROADCAST = new IntPtr(0xFFFF);

    public static int GetCursorBaseSize() {
        int val = 32;
        if (SystemParametersInfo(SPI_GETCURSORSIZE, 0, ref val, 0) && val >= 16) {
            return val;
        }
        return 32;
    }

    public static void ApplyCursorSizeAndReload(int sizePx) {
        // Use SPIF_UPDATEINIFILE (instant, <10ms) + async SendNotifyMessage so UI never freezes waiting on hung apps
        SystemParametersInfo(SPI_SETCURSORSIZE, 0, new IntPtr(sizePx), SPIF_UPDATEINIFILE);
        SystemParametersInfo(SPI_SETCURSORS, 0, IntPtr.Zero, SPIF_UPDATEINIFILE);
        SendNotifyMessage(HWND_BROADCAST, WM_SETTINGCHANGE, UIntPtr.Zero, "Cursors");
    }
}
"@

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$adaptiveSrc = Join-Path $scriptDir '自适应高清版_推荐'
$dstDir = Join-Path $env:LOCALAPPDATA 'MengWaCursors'
$regCursors = 'HKCU:\Control Panel\Cursors'
$regSchemes = 'HKCU:\Control Panel\Cursors\Schemes'
$regAccess  = 'HKCU:\Software\Microsoft\Accessibility'

function Get-CurrentCursorSize {
    try {
        $regVal = (Get-ItemProperty -Path $regCursors -Name 'CursorBaseSize' -ErrorAction SilentlyContinue).CursorBaseSize
        if ($regVal -and [int]$regVal -ge 24 -and [int]$regVal -le 256) {
            return [int]$regVal
        }
    } catch {}
    return [CursorNative]::GetCursorBaseSize()
}

function Apply-MengWaCursors {
    param([int]$TargetSize)

    if ($TargetSize -lt 32) { $TargetSize = 32 }
    if ($TargetSize -gt 128) { $TargetSize = 128 }

    # Always deploy the multi-resolution .cur / .ani set
    # so every size change renders razor-sharp without upscaling blur!
    New-Item -ItemType Directory -Force -Path $dstDir | Out-Null
    Copy-Item -Path (Join-Path $adaptiveSrc '*.cur') -Destination $dstDir -Force
    Copy-Item -Path (Join-Path $adaptiveSrc '*.ani') -Destination $dstDir -Force
    Remove-Item -Path (Join-Path $dstDir 'appstarting.cur') -ErrorAction SilentlyContinue
    Remove-Item -Path (Join-Path $dstDir 'wait.cur') -ErrorAction SilentlyContinue

    $schemeName = '咕咕嘎嘎指针 (自适应高清)'
    $cursorMap = @{
        Arrow       = 'normal.cur'
        AppStarting = 'appstarting.ani'
        Wait        = 'wait.ani'
        Crosshair   = 'crosshair.cur'
        IBeam       = 'ibeam.cur'
        No          = 'no.cur'
        SizeNS      = 'ns.cur'
        SizeWE      = 'ew.cur'
        SizeNWSE    = 'nwse.cur'
        SizeNESW    = 'nesw.cur'
        SizeAll     = 'move.cur'
        Hand        = 'hand.cur'
    }

    Set-ItemProperty -Path $regCursors -Name '(Default)' -Value $schemeName
    Set-ItemProperty -Path $regCursors -Name 'Scheme Source' -Value 1
    Set-ItemProperty -Path $regCursors -Name 'CursorBaseSize' -Value ([int]$TargetSize) -Type DWord

    foreach ($k in $cursorMap.Keys) {
        Set-ItemProperty -Path $regCursors -Name $k -Value (Join-Path $dstDir $cursorMap[$k])
    }

    $schemeVal = ('{0},,{1},{2},{3},{4},,{5},{6},{7},{8},{9},{10},,{11},,' -f
        (Join-Path $dstDir 'normal.cur'),
        (Join-Path $dstDir 'appstarting.ani'),
        (Join-Path $dstDir 'wait.ani'),
        (Join-Path $dstDir 'crosshair.cur'),
        (Join-Path $dstDir 'ibeam.cur'),
        (Join-Path $dstDir 'no.cur'),
        (Join-Path $dstDir 'ns.cur'),
        (Join-Path $dstDir 'ew.cur'),
        (Join-Path $dstDir 'nwse.cur'),
        (Join-Path $dstDir 'nesw.cur'),
        (Join-Path $dstDir 'move.cur'),
        (Join-Path $dstDir 'hand.cur')
    )
    New-Item -Path $regSchemes -Force | Out-Null
    Set-ItemProperty -Path $regSchemes -Name $schemeName -Value $schemeVal

    # Sync Windows Settings -> Accessibility -> Mouse pointer size slider level (1..15)
    # Windows mapping: Level 1 = 32px, Level 2 = 48px, ..., Level N = 16 * (N + 1)
    try {
        New-Item -Path $regAccess -Force | Out-Null
        $level = [Math]::Max(1, [Math]::Min(15, [int][Math]::Round(($TargetSize - 16) / 16.0)))
        Set-ItemProperty -Path $regAccess -Name 'CursorSize' -Value $level -Type DWord
    } catch {}

    [CursorNative]::ApplyCursorSizeAndReload($TargetSize)
}

function Restore-WindowsDefaults {
    Set-ItemProperty -Path $regCursors -Name '(Default)' -Value 'Windows Aero'
    Set-ItemProperty -Path $regCursors -Name 'Scheme Source' -Value 2
    Set-ItemProperty -Path $regCursors -Name 'CursorBaseSize' -Value 32 -Type DWord

    $defaults = @{
        Arrow       = '%SystemRoot%\cursors\aero_arrow.cur'
        AppStarting = '%SystemRoot%\cursors\aero_working.ani'
        Wait        = '%SystemRoot%\cursors\aero_busy.ani'
        Crosshair   = ''
        IBeam       = ''
        No          = '%SystemRoot%\cursors\aero_unavail.cur'
        SizeNS      = '%SystemRoot%\cursors\aero_ns.cur'
        SizeWE      = '%SystemRoot%\cursors\aero_ew.cur'
        SizeNWSE    = '%SystemRoot%\cursors\aero_nwse.cur'
        SizeNESW    = '%SystemRoot%\cursors\aero_nesw.cur'
        SizeAll     = '%SystemRoot%\cursors\aero_move.cur'
        Hand        = '%SystemRoot%\cursors\aero_link.cur'
    }
    foreach ($k in $defaults.Keys) {
        Set-ItemProperty -Path $regCursors -Name $k -Value $defaults[$k]
    }
    try {
        New-Item -Path $regAccess -Force | Out-Null
        Set-ItemProperty -Path $regAccess -Name 'CursorSize' -Value 1 -Type DWord
    } catch {}

    [CursorNative]::ApplyCursorSizeAndReload(32)
}

# CLI mode support:
#   powershell -File install_helper.ps1 -Size 64
#   powershell -File install_helper.ps1 -Restore
if ($DryRun) {
    Write-Output ("DRYRUN_OK current_size=" + (Get-CurrentCursorSize) + " src_exists=" + (Test-Path (Join-Path $adaptiveSrc 'normal.cur')))
    exit 0
}
if ($Restore) {
    Restore-WindowsDefaults
    exit 0
}
if ($Size -gt 0) {
    Apply-MengWaCursors -TargetSize $Size
    exit 0
}

# Interactive WinForms Live Slider GUI
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$bgColor      = [System.Drawing.Color]::FromArgb(244, 247, 241)
$cardColor    = [System.Drawing.Color]::White
$primaryColor = [System.Drawing.Color]::FromArgb(41, 70, 59)
$accentColor  = [System.Drawing.Color]::FromArgb(164, 107, 72)
$pillColor    = [System.Drawing.Color]::FromArgb(234, 240, 232)
$mutedColor   = [System.Drawing.Color]::FromArgb(107, 126, 116)

$form = New-Object System.Windows.Forms.Form
$form.Text = '咕咕嘎嘎指针 · 鼠标指针尺寸调节器'
$form.ClientSize = New-Object System.Drawing.Size(500, 415)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.BackColor = $bgColor
$form.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9.5)

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = '咕咕嘎嘎指针 · 鼠标指针实时调节'
$lblTitle.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 14, [System.Drawing.FontStyle]::Bold)
$lblTitle.ForeColor = $primaryColor
$lblTitle.Location = New-Object System.Drawing.Point(24, 18)
$lblTitle.AutoSize = $true
$form.Controls.Add($lblTitle)

$lblSub = New-Object System.Windows.Forms.Label
$lblSub.Text = '拖动滑块或点击快捷尺寸，鼠标指针实时缩放生效（可无限次反复调节）'
$lblSub.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 8.8)
$lblSub.ForeColor = $mutedColor
$lblSub.Location = New-Object System.Drawing.Point(25, 48)
$lblSub.AutoSize = $true
$form.Controls.Add($lblSub)

# Main white panel
$panel = New-Object System.Windows.Forms.Panel
$panel.Location = New-Object System.Drawing.Point(22, 80)
$panel.Size = New-Object System.Drawing.Size(456, 230)
$panel.BackColor = $cardColor
$panel.BorderStyle = 'FixedSingle'
$form.Controls.Add($panel)

$initSize = [Math]::Max(32, [Math]::Min(128, (Get-CurrentCursorSize)))

$lblSizeCaption = New-Object System.Windows.Forms.Label
$lblSizeCaption.Text = '当前指针尺寸：'
$lblSizeCaption.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10.5, [System.Drawing.FontStyle]::Bold)
$lblSizeCaption.ForeColor = $primaryColor
$lblSizeCaption.Location = New-Object System.Drawing.Point(20, 18)
$lblSizeCaption.AutoSize = $true
$panel.Controls.Add($lblSizeCaption)

$lblSizeValue = New-Object System.Windows.Forms.Label
$lblSizeValue.Text = "$initSize px"
$lblSizeValue.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 16, [System.Drawing.FontStyle]::Bold)
$lblSizeValue.ForeColor = $accentColor
$lblSizeValue.Location = New-Object System.Drawing.Point(132, 12)
$lblSizeValue.AutoSize = $true
$panel.Controls.Add($lblSizeValue)

$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.Text = '就绪 · 拖动下方滑块即时预览'
$lblStatus.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 8.5)
$lblStatus.ForeColor = $mutedColor
$lblStatus.Location = New-Object System.Drawing.Point(232, 20)
$lblStatus.Size = New-Object System.Drawing.Size(210, 22)
$lblStatus.TextAlign = 'MiddleRight'
$panel.Controls.Add($lblStatus)

# Minus button, TrackBar (32..128), Plus button
$btnMinus = New-Object System.Windows.Forms.Button
$btnMinus.Text = '－'
$btnMinus.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 11, [System.Drawing.FontStyle]::Bold)
$btnMinus.Location = New-Object System.Drawing.Point(20, 62)
$btnMinus.Size = New-Object System.Drawing.Size(38, 34)
$btnMinus.BackColor = $pillColor
$btnMinus.ForeColor = $primaryColor
$btnMinus.FlatStyle = 'Flat'
$btnMinus.FlatAppearance.BorderSize = 0
$panel.Controls.Add($btnMinus)

$track = New-Object System.Windows.Forms.TrackBar
$track.Minimum = 32
$track.Maximum = 128
$track.SmallChange = 4
$track.LargeChange = 16
$track.TickFrequency = 16
$track.Value = $initSize
$track.Location = New-Object System.Drawing.Point(64, 58)
$track.Size = New-Object System.Drawing.Size(328, 45)
$panel.Controls.Add($track)

$btnPlus = New-Object System.Windows.Forms.Button
$btnPlus.Text = '＋'
$btnPlus.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 11, [System.Drawing.FontStyle]::Bold)
$btnPlus.Location = New-Object System.Drawing.Point(398, 62)
$btnPlus.Size = New-Object System.Drawing.Size(38, 34)
$btnPlus.BackColor = $pillColor
$btnPlus.ForeColor = $primaryColor
$btnPlus.FlatStyle = 'Flat'
$btnPlus.FlatAppearance.BorderSize = 0
$panel.Controls.Add($btnPlus)

$lblPresets = New-Object System.Windows.Forms.Label
$lblPresets.Text = '快捷尺寸档位（点击立即生效）：'
$lblPresets.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
$lblPresets.ForeColor = $mutedColor
$lblPresets.Location = New-Object System.Drawing.Point(20, 114)
$lblPresets.AutoSize = $true
$panel.Controls.Add($lblPresets)

# Helper to apply size safely and update UI
$script:isUpdating = $false
$applyAction = {
    param([int]$px)
    $px = [Math]::Max(32, [Math]::Min(128, $px))
    $script:isUpdating = $true
    $track.Value = $px
    $lblSizeValue.Text = "$px px"
    $script:isUpdating = $false
    try {
        Apply-MengWaCursors -TargetSize $px
        $lblStatus.Text = "已应用萌娃指针 ($px px)"
        $lblStatus.ForeColor = $primaryColor
    } catch {
        $lblStatus.Text = "应用失败：$($_.Exception.Message)"
        $lblStatus.ForeColor = [System.Drawing.Color]::Firebrick
    }
}

# 6 quick preset buttons (2 rows x 3 cols)
$presets = @(
    @{ Label = '32px 小号';     Size = 32  },
    @{ Label = '48px 标准推荐'; Size = 48  },
    @{ Label = '64px 大号清晰'; Size = 64  },
    @{ Label = '80px 特大号';   Size = 80  },
    @{ Label = '96px 超大号';   Size = 96  },
    @{ Label = '128px 巨无霸';  Size = 128 }
)

for ($i = 0; $i -lt $presets.Count; $i++) {
    $col = $i % 3
    $row = [int][Math]::Floor($i / 3)
    $p = $presets[$i]
    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = $p.Label
    $btn.Tag = $p.Size
    $btn.Location = New-Object System.Drawing.Point((20 + $col * 142), (140 + $row * 42))
    $btn.Size = New-Object System.Drawing.Size(132, 34)
    $btn.BackColor = $pillColor
    $btn.ForeColor = $primaryColor
    $btn.FlatStyle = 'Flat'
    $btn.FlatAppearance.BorderSize = 0
    $btn.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btn.Add_Click({
        & $applyAction ([int]$this.Tag)
    })
    $panel.Controls.Add($btn)
}

$track.Add_Scroll({
    if (-not $script:isUpdating) {
        $lblSizeValue.Text = "$($track.Value) px"
        $lblStatus.Text = '松开鼠标立即生效...'
        $lblStatus.ForeColor = $accentColor
    }
})

$track.Add_MouseUp({
    if (-not $script:isUpdating) {
        & $applyAction $track.Value
    }
})

$track.Add_KeyUp({
    if (-not $script:isUpdating) {
        & $applyAction $track.Value
    }
})

$btnMinus.Add_Click({
    $next = [Math]::Max(32, $track.Value - 4)
    & $applyAction $next
})

$btnPlus.Add_Click({
    $next = [Math]::Min(128, $track.Value + 4)
    & $applyAction $next
})

# Bottom action buttons
$btnApplyNow = New-Object System.Windows.Forms.Button
$btnApplyNow.Text = '立即应用萌娃指针'
$btnApplyNow.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9.5, [System.Drawing.FontStyle]::Bold)
$btnApplyNow.Location = New-Object System.Drawing.Point(22, 326)
$btnApplyNow.Size = New-Object System.Drawing.Size(166, 38)
$btnApplyNow.BackColor = $primaryColor
$btnApplyNow.ForeColor = [System.Drawing.Color]::White
$btnApplyNow.FlatStyle = 'Flat'
$btnApplyNow.FlatAppearance.BorderSize = 0
$btnApplyNow.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnApplyNow.Add_Click({
    & $applyAction $track.Value
})
$form.Controls.Add($btnApplyNow)

$btnWinSettings = New-Object System.Windows.Forms.Button
$btnWinSettings.Text = '打开系统鼠标设置'
$btnWinSettings.Location = New-Object System.Drawing.Point(198, 326)
$btnWinSettings.Size = New-Object System.Drawing.Size(134, 38)
$btnWinSettings.BackColor = $cardColor
$btnWinSettings.ForeColor = $primaryColor
$btnWinSettings.FlatStyle = 'Flat'
$btnWinSettings.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(210, 222, 208)
$btnWinSettings.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnWinSettings.Add_Click({
    Start-Process 'ms-settings:easeofaccess-mousepointer'
})
$form.Controls.Add($btnWinSettings)

$btnRestore = New-Object System.Windows.Forms.Button
$btnRestore.Text = '恢复系统默认'
$btnRestore.Location = New-Object System.Drawing.Point(342, 326)
$btnRestore.Size = New-Object System.Drawing.Size(136, 38)
$btnRestore.BackColor = [System.Drawing.Color]::FromArgb(247, 232, 224)
$btnRestore.ForeColor = $accentColor
$btnRestore.FlatStyle = 'Flat'
$btnRestore.FlatAppearance.BorderSize = 0
$btnRestore.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnRestore.Add_Click({
    Restore-WindowsDefaults
    $script:isUpdating = $true
    $track.Value = 32
    $lblSizeValue.Text = '32 px'
    $script:isUpdating = $false
    $lblStatus.Text = '已恢复 Windows 默认指针 (32 px)'
    $lblStatus.ForeColor = $mutedColor
})
$form.Controls.Add($btnRestore)

$lblTip = New-Object System.Windows.Forms.Label
$lblTip.Text = '提示：内置 32/48/64/80/96/112/128px 七档高清位图，任意尺寸都清晰不发糊。'
$lblTip.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 8.3)
$lblTip.ForeColor = $mutedColor
$lblTip.Location = New-Object System.Drawing.Point(24, 378)
$lblTip.AutoSize = $true
$form.Controls.Add($lblTip)

[void]$form.ShowDialog()
