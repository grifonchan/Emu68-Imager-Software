# Linux support: start the Avalonia UI and teach Avalonia controls the WPF members the shared
# scripts use (Visibility, string brushes, ToolTip, ShowDialog(), Checked, MouseMove, ...).
#
# Everything in this folder only defines functions, so it is harmless when dot-sourced on
# Windows; nothing here runs unless $IsLinux.

function Initialize-LinuxUI {
    param (
        [string]$AvaloniaPath = (Join-Path (Get-Location).Path 'Programs/Avalonia')
    )

    if ($Script:LinuxUIInitialised) { return }

    $HostDll = Join-Path $AvaloniaPath 'Emu68Imager.AvaloniaHost.dll'
    if (-not (Test-Path $HostDll)) {
        throw "The Linux UI files are missing ($HostDll). Run ./emu68imager.sh again (it builds them) or download a Linux release."
    }

    # Load every managed assembly of the UI folder; the native .so files next to them are found
    # by .NET because DllImport probes the folder of the calling assembly.
    Get-ChildItem -Path $AvaloniaPath -Filter '*.dll' | ForEach-Object {
        try { $null = [System.Reflection.Assembly]::LoadFrom($_.FullName) } catch { }
    }

    $StylesPath = Join-Path (Get-Location).Path 'Assets/Avalonia/Styles.axaml'
    [Emu68Imager.AvaloniaHost.UiHost]::Start($StylesPath)

    Register-AvaloniaWpfShims

    $Script:LinuxUIInitialised = $true
}

function Register-AvaloniaWpfShims {
    param ()

    $Add = {
        param($TypeName, $MemberType, $MemberName, $Value, $SecondValue)
        $params = @{ TypeName = $TypeName; MemberType = $MemberType; MemberName = $MemberName; Value = $Value; Force = $true }
        if ($SecondValue) { $params.SecondValue = $SecondValue }
        Update-TypeData @params
    }

    # --- Visibility: WPF Visible / Hidden / Collapsed -> Avalonia IsVisible
    #     Hidden keeps the element's place in the layout (class "wpfhidden", see Styles.axaml).
    & $Add 'Avalonia.Visual' ScriptProperty 'Visibility' {
        if (-not $this.IsVisible) { 'Collapsed' }
        elseif ($this -is [Avalonia.StyledElement] -and $this.Classes.Contains('wpfhidden')) { 'Hidden' }
        else { 'Visible' }
    } {
        param($v)
        $state = "$v"
        if ($this -is [Avalonia.StyledElement]) {
            if ($state -eq 'Hidden') { if (-not $this.Classes.Contains('wpfhidden')) { $this.Classes.Add('wpfhidden') } }
            else { $null = $this.Classes.Remove('wpfhidden') }
        }
        $this.IsVisible = ($state -ne 'Collapsed') -and ($state -ne 'None')
    }

    # --- Brushes given as strings ("Red", "#FF6688BB")
    $BrushProperties = @(
        @('Avalonia.Controls.Primitives.TemplatedControl', 'Background'),
        @('Avalonia.Controls.Primitives.TemplatedControl', 'Foreground'),
        @('Avalonia.Controls.Primitives.TemplatedControl', 'BorderBrush'),
        @('Avalonia.Controls.TextBlock', 'Background'),
        @('Avalonia.Controls.TextBlock', 'Foreground'),
        @('Avalonia.Controls.Panel', 'Background'),
        @('Avalonia.Controls.Border', 'Background'),
        @('Avalonia.Controls.Border', 'BorderBrush'),
        @('Avalonia.Controls.Shapes.Shape', 'Fill'),
        @('Avalonia.Controls.Shapes.Shape', 'Stroke'),
        @('Avalonia.Controls.Documents.TextElement', 'Foreground'),
        @('Avalonia.Controls.Documents.TextElement', 'Background')
    )
    foreach ($bp in $BrushProperties) {
        $type = $bp[0]; $prop = $bp[1]
        $getter = [scriptblock]::Create("`$this.GetValue([$type]::${prop}Property)")
        $setter = [scriptblock]::Create("param(`$v) `$null = `$this.SetValue([$type]::${prop}Property, [Emu68Imager.AvaloniaHost.UiHost]::ParseBrush(`$v))")
        & $Add $type ScriptProperty $prop $getter $setter
    }

    # --- ToolTip (attached property in Avalonia)
    & $Add 'Avalonia.Controls.Control' ScriptProperty 'ToolTip' {
        [Emu68Imager.AvaloniaHost.UiHost]::GetToolTip($this)
    } {
        param($v)
        [Emu68Imager.AvaloniaHost.UiHost]::SetToolTip($this, $v)
    }

    & $Add 'Avalonia.Input.InputElement' ScriptProperty 'IsMouseOver' { $this.IsPointerOver }

    # --- Cursor names: WPF "SizeWE"/"Hand"/"" -> Avalonia cursors
    & $Add 'Avalonia.Input.InputElement' ScriptProperty 'Cursor' {
        $this.GetValue([Avalonia.Input.InputElement]::CursorProperty)
    } {
        param($v)
        $name = "$v"
        $kind = switch ($name) {
            ''        { $null }
            'SizeWE'  { 'SizeWestEast' }
            'SizeNS'  { 'SizeNorthSouth' }
            'Wait'    { 'Wait' }
            'Hand'    { 'Hand' }
            'Arrow'   { 'Arrow' }
            'IBeam'   { 'Ibeam' }
            default   { $name }
        }
        if ($null -eq $kind) {
            $null = $this.SetValue([Avalonia.Input.InputElement]::CursorProperty, $null)
        }
        else {
            $null = $this.SetValue([Avalonia.Input.InputElement]::CursorProperty, [Avalonia.Input.Cursor]::new([Avalonia.Input.StandardCursorType]$kind))
        }
    }

    # --- WPF IAddChild.AddChild
    & $Add 'Avalonia.Controls.Control' ScriptMethod 'AddChild' {
        param($child)
        if ($this -is [Avalonia.Controls.Panel]) { $this.Children.Add($child) }
        elseif ($this -is [Avalonia.Controls.ItemsControl]) { $null = $this.Items.Add($child) }
        elseif ($this -is [Avalonia.Controls.ContentControl]) { $this.Content = $child }
        elseif ($this -is [Avalonia.Controls.Decorator]) { $this.Child = $child }
        else { throw "AddChild not supported on $($this.GetType().FullName)" }
    }

    # --- ComboBox.IsReadOnly (WPF only): a read-only combo just ignores the mouse
    & $Add 'Avalonia.Controls.ComboBox' ScriptProperty 'IsReadOnly' {
        -not $this.IsHitTestVisible
    } {
        param($v)
        $this.IsHitTestVisible = -not [bool]$v
    }

    # --- ComboBox.SelectedItem: WPF ignores a value that is not in the list (the scripts rely
    #     on that, e.g. setting the internal name of an entry after its display name);
    #     Avalonia would clear the selection instead.
    & $Add 'Avalonia.Controls.ComboBox' ScriptProperty 'SelectedItem' {
        $this.GetValue([Avalonia.Controls.Primitives.SelectingItemsControl]::SelectedItemProperty)
    } {
        param($v)
        if ($null -ne $v -and -not $this.Items.Contains($v)) { return }
        $null = $this.SetValue([Avalonia.Controls.Primitives.SelectingItemsControl]::SelectedItemProperty, $v)
    }

    # --- ComboBox.Text: in WPF a non-editable combo's Text is the selected item's text
    #     (Avalonia keeps Text only for editable combos and leaves it empty otherwise).
    & $Add 'Avalonia.Controls.ComboBox' ScriptProperty 'Text' {
        $item = $this.GetValue([Avalonia.Controls.Primitives.SelectingItemsControl]::SelectedItemProperty)
        if ($null -eq $item) { '' }
        elseif ($item -is [Avalonia.Controls.ContentControl]) { "$($item.Content)" }
        else { "$item" }
    } {
        param($v)
        if ($this.Items.Contains($v)) { $null = $this.SetValue([Avalonia.Controls.Primitives.SelectingItemsControl]::SelectedItemProperty, $v) }
    }

    # --- Resources: the scripts read brushes as $window.Resources.Name. PowerShell cannot do that
    #     on Avalonia's dictionary (generic only), so hand them a hashtable with the same entries.
    $ResourcesProperty = [Avalonia.StyledElement].GetProperty('Resources')
    Set-Variable -Scope Script -Name LinuxResourcesProperty -Value $ResourcesProperty
    & $Add 'Avalonia.StyledElement' ScriptProperty 'Resources' {
        $dict = $Script:LinuxResourcesProperty.GetValue($this)
        $table = @{}
        if ($dict) { foreach ($key in $dict.Keys) { $table["$key"] = $dict[$key] } }
        , $table
    }

    # --- TextBox.SelectionLength (Avalonia has SelectionStart/SelectionEnd)
    & $Add 'Avalonia.Controls.TextBox' ScriptProperty 'SelectionLength' {
        [Math]::Abs($this.SelectionEnd - $this.SelectionStart)
    } {
        param($v)
        $len = if ($this.Text) { $this.Text.Length } else { 0 }
        $this.SelectionEnd = [Math]::Min($len, [Math]::Max(0, $this.SelectionStart + [int]$v))
    }

    # --- ActualWidth / ActualHeight (Avalonia: Bounds)
    & $Add 'Avalonia.Visual' ScriptProperty 'ActualWidth' { $this.Bounds.Width }
    & $Add 'Avalonia.Visual' ScriptProperty 'ActualHeight' { $this.Bounds.Height }

    # --- TextBlock.Inlines may be null in Avalonia
    & $Add 'Avalonia.Controls.TextBlock' ScriptProperty 'Inlines' {
        $current = $this.GetValue([Avalonia.Controls.TextBlock]::InlinesProperty)
        if ($null -eq $current) {
            $current = [Avalonia.Controls.Documents.InlineCollection]::new()
            $null = $this.SetValue([Avalonia.Controls.TextBlock]::InlinesProperty, $current)
        }
        , $current
    }

    # --- Window: blocking ShowDialog(), Left/Top
    & $Add 'Avalonia.Controls.Window' ScriptMethod 'ShowDialog' {
        [Emu68Imager.AvaloniaHost.UiHost]::ShowBlocking($this)
    }
    & $Add 'Avalonia.Controls.Window' ScriptProperty 'Left' { $this.Position.X } {
        param($v)
        $this.Position = [Avalonia.PixelPoint]::new([int]$v, $this.Position.Y)
    }
    & $Add 'Avalonia.Controls.Window' ScriptProperty 'Top' { $this.Position.Y } {
        param($v)
        $this.Position = [Avalonia.PixelPoint]::new($this.Position.X, [int]$v)
    }

    # --- DataGrid bound to System.Data views
    & $Add 'Avalonia.Controls.DataGrid' ScriptProperty 'ItemsSource' {
        $this.GetValue([Avalonia.Controls.DataGrid]::ItemsSourceProperty)
    } {
        param($v)
        if ($v -is [System.Data.DataView] -or $v -is [System.Data.DataTable]) {
            $null = [Emu68Imager.AvaloniaHost.DataTableBridge]::Bind($this, $v)
        }
        else {
            $null = $this.SetValue([Avalonia.Controls.DataGrid]::ItemsSourceProperty, $v)
        }
    }

    # --- Events with WPF names. The handler block is converted to the typed delegate by
    #     PowerShell, so it keeps its own scope and $this / $_ as in WPF.
    & $Add 'Avalonia.Controls.Primitives.ToggleButton' ScriptMethod 'add_Checked' {
        param($h) [Emu68Imager.AvaloniaHost.EventShims]::AddChecked($this, $h)
    }
    & $Add 'Avalonia.Controls.Primitives.ToggleButton' ScriptMethod 'add_Unchecked' {
        param($h) [Emu68Imager.AvaloniaHost.EventShims]::AddUnchecked($this, $h)
    }
    & $Add 'Avalonia.Input.InputElement' ScriptMethod 'add_KeyDown' {
        param($h) [Emu68Imager.AvaloniaHost.EventShims]::AddKeyDown($this, $h)
    }
    & $Add 'Avalonia.Input.InputElement' ScriptMethod 'add_MouseMove' {
        param($h) [Emu68Imager.AvaloniaHost.EventShims]::AddMouseMove($this, $h)
    }
    & $Add 'Avalonia.Input.InputElement' ScriptMethod 'add_MouseLeftButtonDown' {
        param($h) [Emu68Imager.AvaloniaHost.EventShims]::AddMouseLeftButtonDown($this, $h)
    }
    & $Add 'Avalonia.Input.InputElement' ScriptMethod 'add_MouseLeftButtonUp' {
        param($h) [Emu68Imager.AvaloniaHost.EventShims]::AddMouseLeftButtonUp($this, $h)
    }
    & $Add 'Avalonia.Input.InputElement' ScriptMethod 'add_MouseLeave' {
        param($h) $this.add_PointerExited($h)
    }
    & $Add 'Avalonia.Controls.Button' ScriptMethod 'add_RequestNavigate' {
        param($h) [Emu68Imager.AvaloniaHost.EventShims]::AddRequestNavigate($this, $h)
    }
    & $Add 'Avalonia.Controls.ComboBox' ScriptMethod 'add_SelectionChanged' {
        param($h) [Emu68Imager.AvaloniaHost.EventShims]::AddSelectionChangedDeferred($this, $h)
    }
    & $Add 'Avalonia.Controls.DataGrid' ScriptMethod 'add_PreparingCellForEdit' {
        param($h) [Emu68Imager.AvaloniaHost.EventShims]::AddPreparingCellForEdit($this, $h)
    }
    & $Add 'Avalonia.Controls.DataGrid' ScriptMethod 'add_SelectedCellsChanged' {
        param($h) [Emu68Imager.AvaloniaHost.EventShims]::AddSelectedCellsChanged($this, $h)
    }
}

function Get-AvaloniaXamlPath {
    # .\Assets\WPF\Main_Window.xaml -> <root>/Assets/Avalonia/Main_Window.axaml
    param ([string]$WpfPath)
    $p = $WpfPath -replace '\\', '/'
    $p = $p -replace '(^|/)Assets/WPF/', '$1Assets/Avalonia/'
    $p = [System.IO.Path]::ChangeExtension($p, '.axaml')
    $full = [System.IO.Path]::GetFullPath($p, (Get-Location).Path)
    if ([System.IO.File]::Exists($full)) { return $full }

    # Windows file names ignore letter case and the scripts rely on it
    # (e.g. "Window_SetImageSize.xaml" for the file "WIndow_SetImageSize.xaml").
    $dir = Split-Path -Parent $full
    $name = Split-Path -Leaf $full
    if ([System.IO.Directory]::Exists($dir)) {
        $match = [System.IO.DirectoryInfo]::new($dir).GetFiles() | Where-Object { $_.Name -ieq $name } | Select-Object -First 1
        if ($match) { return $match.FullName }
    }
    return $full
}

function Import-AvaloniaXaml {
    # Linux half of Get-XAML: returns the loaded root and the list of x:Name values.
    param ([string]$WpfPath)

    if (-not $Script:LinuxUIInitialised) { Initialize-LinuxUI }

    $Path = Get-AvaloniaXamlPath -WpfPath $WpfPath
    if (-not (Test-Path $Path)) { throw "Avalonia layout not found: $Path (from $WpfPath)" }

    $Root = [Emu68Imager.AvaloniaHost.UiHost]::LoadXamlFile($Path)

    [xml]$Parsed = Get-Content -Raw -Path $Path
    $ns = [System.Xml.XmlNamespaceManager]::new($Parsed.NameTable)
    $ns.AddNamespace('x', 'http://schemas.microsoft.com/winfx/2006/xaml')
    $Names = @($Parsed.SelectNodes('//*[@x:Name or @Name]', $ns) | ForEach-Object {
        $n = $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml')
        if (-not $n) { $n = $_.GetAttribute('Name') }
        $n
    } | Where-Object { $_ })

    if ($Root -is [Avalonia.Controls.Window]) {
        [Emu68Imager.AvaloniaHost.EventShims]::TrackPointer($Root)
    }

    [PSCustomObject]@{ Root = $Root; Names = $Names }
}

function Open-UrlInBrowser {
    # The imager runs as root (it writes to disks); open links as the desktop user.
    param ([string]$Url)
    if (-not $IsLinux) { Start-Process $Url; return }
    $sudoUser = $env:SUDO_USER
    try {
        if ($sudoUser -and $sudoUser -ne 'root') {
            $null = Start-Process -FilePath 'sudo' -ArgumentList @('-u', $sudoUser, 'xdg-open', $Url) -NoNewWindow
        }
        else {
            $null = Start-Process -FilePath 'xdg-open' -ArgumentList @($Url) -NoNewWindow
        }
    }
    catch {
        Write-InformationMessage -Message "Could not open a browser. Link: $Url"
    }
}
