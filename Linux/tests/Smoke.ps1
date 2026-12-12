# Smoke test for the Linux UI layer. Run under a display (CI uses xvfb-run):
#   xvfb-run -a pwsh -NoProfile -File Linux/tests/Smoke.ps1 -OutDir /tmp/shots
# Loads every Avalonia layout through the same Get-XAML the imager uses, checks that every
# named control is found, exercises the WPF shims and saves a PNG per layout.

param (
    [string]$OutDir = (Join-Path ([System.IO.Path]::GetTempPath()) 'emu68imager-shots')
)

$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
Set-Location $Root
[System.IO.Directory]::SetCurrentDirectory($Root)
$null = New-Item -ItemType Directory -Force -Path $OutDir

$Failures = [System.Collections.Generic.List[string]]::new()
function Fail([string]$m) { $Failures.Add($m); Write-Host "FAIL: $m" -ForegroundColor Red }
function Pass([string]$m) { Write-Host "ok:   $m" -ForegroundColor Green }

# Same loading as Script/Main.ps1
. ./Assets/Functions/Linux/ConvertTo-LinuxScriptBlock.ps1
Get-ChildItem -Path './Assets/Variables/' -File -Recurse | ForEach-Object { . (ConvertTo-LinuxScriptBlock -Path $_.FullName) }
Get-ChildItem -Path './Assets/Functions/' -File -Recurse | Sort-Object { $_.FullName -match '[\\/]Functions[\\/]Linux[\\/]' } | ForEach-Object {
    . (ConvertTo-LinuxScriptBlock -Path $_.FullName)
}
Pass "all scripts dot-sourced"

Initialize-LinuxUI
Pass "Avalonia started"

$i = 0
foreach ($wpf in Get-ChildItem -Path './Assets/WPF' -Filter '*.xaml' -Recurse) {
    $i++
    $rel = [System.IO.Path]::GetRelativePath($Root, $wpf.FullName)
    $prefix = "T${i}_"
    try {
        $rootEl = Get-XAML -WPFPrefix $prefix -XMLFile ".\$($rel -replace '/', '\')" -AddWPFVariables
    }
    catch {
        Fail "$rel failed to load: $($_.Exception.GetBaseException().Message)"
        continue
    }
    $loaded = Import-AvaloniaXaml -WpfPath $rel
    $missing = @($loaded.Names | Where-Object { $_ -notmatch 'Window' } | Where-Object {
        $null -eq (Get-Variable -Scope Script -Name "$prefix$_" -ValueOnly -ErrorAction SilentlyContinue)
    })
    if ($missing.Count) { Fail "$rel : controls not found: $($missing -join ', ')" } else { Pass "$rel loaded, $($loaded.Names.Count) names" }

    $png = Join-Path $OutDir (($rel -replace '[\\/]', '_') + '.png')
    try {
        if ($rootEl -is [Avalonia.Controls.Window]) {
            [Emu68Imager.AvaloniaHost.UiHost]::SaveScreenshot($rootEl, $png)
            $rootEl.Close()
        }
        else {
            $w = [Avalonia.Controls.Window]::new()
            $w.Width = 1400; $w.Height = 1000
            $w.Content = $rootEl
            [Emu68Imager.AvaloniaHost.UiHost]::SaveScreenshot($w, $png)
            $w.Close()
        }
        Pass "screenshot $png"
    }
    catch { Fail "$rel screenshot: $($_.Exception.GetBaseException().Message)" }
}

# ---- every Get-XAML call in the scripts must find its layout (letter case matters on Linux)
$xamlRefs = Get-ChildItem ./Assets, ./Script -Recurse -Include *.ps1 | Select-String -Pattern "-XMLFile\s+'([^']+)'" -AllMatches |
    ForEach-Object { $_.Matches } | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
foreach ($ref in $xamlRefs) {
    $resolved = Get-AvaloniaXamlPath -WpfPath $ref
    if (-not [System.IO.File]::Exists($resolved)) { Fail "layout used by the scripts not found (exact name): $ref" }
}
Pass "$(@($xamlRefs).Count) layouts referenced by the scripts resolve"

# ---- shims
try {
    $tb = [Avalonia.Controls.TextBox]::new()
    $tb.Visibility = 'Hidden';  if ($tb.Visibility -ne 'Hidden' -or -not $tb.Classes.Contains('wpfhidden')) { Fail 'Visibility Hidden' }
    $tb.Visibility = 'Collapsed'; if ($tb.IsVisible) { Fail 'Visibility Collapsed' }
    $tb.Visibility = 'Visible'; if (-not $tb.IsVisible -or $tb.Visibility -ne 'Visible') { Fail 'Visibility Visible' }
    $tb.Background = '#FF6688BB'; if ($tb.Background.Color.ToString() -notmatch '6688bb') { Fail "Background string -> $($tb.Background)" }
    $tb.Foreground = 'Red'
    $tb.ToolTip = 'tip'; if ($tb.ToolTip -ne 'tip') { Fail 'ToolTip' }
    $tb.Margin = [System.Windows.Thickness]"12,0,0,0"; if ($tb.Margin.Left -ne 12) { Fail 'Thickness facade' }
    $tb.Cursor = 'SizeWE'; $tb.Cursor = ''
    $tb.Text = '8.000'; $tb.SelectionLength = $tb.Text.Length; $tb.SelectionStart = 0
    if ($tb.SelectionLength -ne 5) { Fail "SelectionLength ($($tb.SelectionStart)..$($tb.SelectionEnd))" }
    $null = $tb.ActualHeight
    $mw = Get-XAML -WPFPrefix 'TRES_' -XMLFile '.\Assets\WPF\Main_Window.xaml'
    if ($null -eq $mw.Resources.DefaultMBRBrush) { Fail 'window resources not readable from scripts' }
    $r = [Avalonia.Controls.Shapes.Rectangle]::new(); $r.Fill = $mw.Resources.DefaultMBRBrush
    if ($r.Fill -isnot [Avalonia.Media.VisualBrush]) { Fail "hatched brush not assigned ($($r.Fill))" }
    $cb = [Avalonia.Controls.ComboBox]::new(); $cb.IsReadOnly = 1; if ($cb.IsHitTestVisible) { Fail 'ComboBox.IsReadOnly' }
    $chk = [Avalonia.Controls.CheckBox]::new()
    $Script:CheckedHits = 0
    $chk.add_Checked({ $Script:CheckedHits++ })
    $chk.add_UnChecked({ $Script:CheckedHits += 10 })
    $chk.IsChecked = $true; $chk.IsChecked = $false
    if ($Script:CheckedHits -ne 11) { Fail "Checked/Unchecked shim ($Script:CheckedHits)" }
    $txb = [Avalonia.Controls.TextBlock]::new(); $txb.Inlines.Clear()
    $g = [Avalonia.Controls.Grid]::new(); $g.AddChild([Avalonia.Controls.Button]::new()); if ($g.Children.Count -ne 1) { Fail 'AddChild' }

    $dt = [System.Data.DataTable]::new()
    $null = $dt.Columns.Add('PackageName', [string]); $null = $dt.Columns.Add('Selected', [bool])
    $null = $dt.Rows.Add('MUI', $true); $null = $dt.Rows.Add('WHDLoad', $false)
    $dg = [Avalonia.Controls.DataGrid]::new()
    $dg.ItemsSource = $dt.DefaultView
    if ($dg.Columns.Count -ne 2) { Fail "DataGrid autogen columns ($($dg.Columns.Count))" }
    $first = @($dg.ItemsSource)[0]
    if ($first.PackageName -ne 'MUI') { Fail "RowItem dynamic member ($($first.PackageName))" }
    $first.Selected = $false
    if ($dt.Rows[0].Selected -ne $false) { Fail 'RowItem write-back' }
    $null = $dt.Rows.Add('IBrowse', $true)
    if (@($dg.ItemsSource).Count -ne 3) { Fail 'DataView live update' }
    Pass 'shims exercised'
}
catch { Fail "shims: $($_.Exception.GetBaseException().Message) at $($_.InvocationInfo.PositionMessage)" }

# ---- real data in report windows and pickers (dialogs close themselves: autotest driver)
$env:EMU68IMAGER_AUTOTEST_DIR = Join-Path $OutDir 'dialogs'
try {
    $Script:Settings.Version = [version]'2.2.13.2'
    $Script:GUIActions.ScriptPath = $Root
    Write-Emu68ImagerLog -start
    $null = Get-InputFiles
    Pass 'input spreadsheet read'

    $rows = @(
        [PSCustomObject]@{ Type = 'Main Kickstart ROM'; Status = 'Found'; Kickstart = 'Kickstart 3.1 (40.068) A1200'; Path = '/home/user/roms/kick40068.A1200' },
        [PSCustomObject]@{ Type = 'WHDLoad ROM'; Status = 'Found'; Kickstart = 'Kickstart 1.3 (34.5) A500'; Path = '/home/user/roms/kick34005.A500' }
    )
    Get-GUIADFKickstartReport -Title 'Kickstarts to be used' -Text 'The following Kickstarts will be used:' -DatatoPopulate $rows -WindowWidth 700 -WindowHeight 300 -DataGridWidth 570 -DataGridHeight 180 -GridLinesVisibility 'None' -FieldsSorted ('Type','Status','Kickstart','Path')
    $adfRows = @([PSCustomObject]@{ Status = 'Found'; 'ADF Name' = 'Workbench 3.1 Install'; Path = '/home/user/adf/install.adf' })
    Get-GUIADFKickstartReport -Title 'ADFs to be used' -Text 'The following ADFs will be used:' -DatatoPopulate $adfRows -WindowWidth 800 -WindowHeight 350 -DataGridWidth 670 -DataGridHeight 200 -GridLinesVisibility 'None' -FieldsSorted ('Status','ADF Name','Path')
    Pass 'report windows shown'

    # one click on a check box in the Select Packages grid must tick it and run the script's handler
    $pkg = [System.Data.DataTable]::new()
    foreach ($c in 'PackageNameUserSelected','PackageNameDefaultInstall') { $null = $pkg.Columns.Add($c, [bool]) }
    foreach ($c in 'PackageName','PackageNameFriendlyName','PackageNameGroup','PackageType') { $null = $pkg.Columns.Add($c, [string]) }
    $null = $pkg.Rows.Add($false, $false, 'MUI', 'MUI 3.8', 'GUI', 'Package')
    $null = $pkg.Rows.Add($true, $true, 'WHDLoad', 'WHDLoad', 'Games', 'Package')
    $grid = Get-XAML -WPFPrefix 'TPKG_' -XMLFile '.\Assets\WPF\Grid_PackageSelection.xaml' -AddWPFVariables
    $gw = [Avalonia.Controls.Window]::new(); $gw.Title = 'GridClickTest'; $gw.Width = 1400; $gw.Height = 1000
    $gw.Content = $grid
    $TPKG_Datagrid_Packages.ItemsSource = $pkg.DefaultView
    $Script:PreparingHits = 0
    $TPKG_Datagrid_Packages.add_PreparingCellForEdit({ $Script:PreparingHits++ })
    $env:EMU68IMAGER_AUTOTEST_STEPS = 'GridClickTest=wait,xclickgrid:Datagrid_Packages:0:0,wait,xclickgrid:Datagrid_Packages:1:0,wait,shot,close'
    $null = $gw.ShowDialog()
    Remove-Item Env:EMU68IMAGER_AUTOTEST_STEPS
    if ($pkg.Rows[0].PackageNameUserSelected -ne $true -or $pkg.Rows[1].PackageNameUserSelected -ne $false) { Fail "package check boxes not toggled by one click each (values: $($pkg.Rows[0].PackageNameUserSelected), $($pkg.Rows[1].PackageNameUserSelected))" }
    elseif ($Script:PreparingHits -lt 2) { Fail "PreparingCellForEdit handler ran $Script:PreparingHits times" }
    else { Pass 'package check boxes tick with one click' }

    # Add Partition: accepting the proposed size (the maximum) with OK must return it
    $env:EMU68IMAGER_AUTOTEST_STEPS = 'Add Partition=wait,shot,click:OK_Button,wait,shot,close'
    $maxBytes = [int64]42123456789
    $newSize = Get-NewPartitionSize -DefaultScale 'GiB' -MaximumSizeBytes $maxBytes -MinimumSizeBytes (10MB)
    Remove-Item Env:EMU68IMAGER_AUTOTEST_STEPS
    if (-not $newSize -or $newSize -gt $maxBytes -or $newSize -lt ($maxBytes - 20MB)) { Fail "Add Partition with the proposed maximum size returned '$newSize'" }
    else { Pass "Add Partition accepts the proposed size ($newSize bytes)" }

    # many candidate files: parent folder below the limit, sub folders above it
    $romDir = Join-Path ([System.IO.Path]::GetTempPath()) 'emu68-many-roms'
    $null = New-Item -ItemType Directory -Force -Path $romDir
    $blob = [byte[]]::new(262144)
    1..5 | ForEach-Object { [System.IO.File]::WriteAllBytes((Join-Path $romDir "rom$_.rom"), $blob) }
    1..30 | ForEach-Object {
        $d = Join-Path $romDir "sub$_"; $null = New-Item -ItemType Directory -Force -Path $d
        1..20 | ForEach-Object { [System.IO.File]::WriteAllBytes((Join-Path $d "f$_.rom"), $blob) }
    }
    $Script:GUIActions.KickstartVersiontoUse = '3.1'
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $found = Compare-KickstartHashes -PathtoKickstartFiles $romDir -MaximumFilestoCheck 500
    Pass "Kickstart scan over 605 files returned in $([int]$sw.Elapsed.TotalSeconds)s ($(@($found).Count) results)"
}
catch { Fail "dialogs: $($_.Exception.GetBaseException().Message) at $($_.InvocationInfo.PositionMessage)" }
finally { Remove-Item Env:EMU68IMAGER_AUTOTEST_DIR }

Write-Host ""
if ($Failures.Count) {
    Write-Host "$($Failures.Count) failure(s)" -ForegroundColor Red
    exit 1
}
Write-Host "All smoke tests passed" -ForegroundColor Green
