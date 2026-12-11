# Linux replacements for the functions that only make sense on Windows (WinForms dialogs,
# WMI disk queries, user32 calls). On Linux this file is loaded after all other functions
# (see Script/Main.ps1), so these definitions win. On Windows nothing here is defined.

if ($IsLinux) {

    # ----------------------------------------------------------------- paths

    function Join-PathMulti {
        # Same as the Windows version, but there is no \\?\ long-path prefix on Linux.
        [CmdletBinding()]
        param(
            [Parameter(Mandatory = $false, Position = 0, ValueFromRemainingArguments = $true)]
            [AllowEmptyString()]
            [string[]]$Path,
            [Switch]$UseFullPath,
            [switch]$ExtendedPrefix
        )
        process {
            $CleanPath = @($Path).Where({ -not [string]::IsNullOrWhiteSpace($_) }) | ForEach-Object { $_ -replace '\\', '/' }
            if (@($CleanPath).Count -eq 0) { return "" }
            $ResultPath = [System.IO.Path]::Combine([string[]]@($CleanPath))
            if ($UseFullPath -and -not [string]::IsNullOrWhiteSpace($ResultPath)) {
                try { $ResultPath = [System.IO.Path]::GetFullPath($ResultPath) } catch { }
            }
            return $ResultPath
        }
    }

    # --------------------------------------------------------- prerequisites

    function Test-Administrator {
        # The UI runs as the desktop user; HST Imager is started with sudo when it writes to a drive.
        return $true
    }

    function Confirm-Scaling { }

    function Set-WindowState {
        [CmdletBinding()]
        param(
            [Parameter(Position = 0, ValueFromPipeline = $true)] [Object[]] $InputObject,
            [string] $State = 'SHOW',
            [switch] $SuppressErrors,
            [switch] $SetForegroundWindow,
            [int] $ThresholdHours = 24
        )
        process { }
    }

    function Confirm-RunParallelFiles {
        # The parallel download workers load some scripts directly from disk, without the Linux
        # path conversion, so Linux downloads packages one after another.
        return "No"
    }

    # ---------------------------------------------------------------- disks

    function Get-RemovableMedia {
        param ()

        $json = & lsblk --json --bytes --nodeps --output NAME,PATH,SIZE,MODEL,VENDOR,TRAN,RM,HOTPLUG,TYPE,RO 2>$null
        if (-not $json) { return @() }
        $devices = ($json | Out-String | ConvertFrom-Json).blockdevices

        # Never offer the disk the imager runs from, or the one holding the system.
        $protected = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($target in @($Script:GUIActions.ScriptPath, '/')) {
            if (-not $target) { continue }
            $source = (& findmnt --noheadings --output SOURCE --target $target 2>$null | Select-Object -First 1)
            if ($source -and $source.StartsWith('/dev/')) {
                $parent = (& lsblk --noheadings --nodeps --output PKNAME $source 2>$null | Select-Object -First 1)
                if ($parent) { $null = $protected.Add($parent.Trim()) }
                $null = $protected.Add(($source -replace '^/dev/', '').Trim())
            }
        }

        $RemovableMediaList = @()
        foreach ($Disk in $devices) {
            if ($protected.Contains($Disk.name)) { continue }
            if ($Disk.ro -eq $true -or "$($Disk.ro)" -eq '1') { continue }
            $size = [int64]$Disk.size
            if ($size -le 0) { continue }

            $model = (("$($Disk.vendor) $($Disk.model)").Trim() -replace '\s+', ' ')
            if (-not $model) { $model = $Disk.name }

            $IsVirtual = ($Disk.type -eq 'loop') -or ($Disk.name -match '^(loop|zram|ram|nbd)') -or ($model -match 'Virtual|VMware|VBOX|QEMU')
            $isRemovable = (("$($Disk.rm)" -in @('true', '1')) -or ("$($Disk.hotplug)" -in @('true', '1')) -or ($Disk.tran -in @('usb', 'mmc')) -or ($Disk.name -match '^mmcblk')) -and -not $IsVirtual
            $isValidTarget = ($Disk.type -eq 'disk' -and $isRemovable) -or ($IsVirtual -and $Script:GUICurrentStatus.AllowVirtualDrives -eq $true -and $Disk.type -in @('disk', 'loop'))
            if (-not $isValidTarget) { continue }

            $SizeofDiskwithBuffer = $size - (3076 * 1024)
            $RemovableMediaList += [PSCustomObject]@{
                DeviceID               = $Disk.path
                Model                  = $model
                SizeofDisk             = $SizeofDiskwithBuffer / 1024 # KiB
                EnglishSize            = ([math]::Round($SizeofDiskwithBuffer / 1GB, 3).ToString())
                FriendlyName           = "$($Disk.path) $model $([math]::Round($SizeofDiskwithBuffer/1GB,3).ToString())GiB"
                HSTDiskName            = $Disk.path
                HSTDiskNumber          = $Disk.name
                DeviceisScriptRunDevice = ""
            }
        }
        return $RemovableMediaList
    }

    # ------------------------------------------------------- mouse position

    function Get-MouseCoordinatesRelativetoWindow {
        param ()
        # Avalonia reports positions relative to the window content already.
        [PSCustomObject]@{
            MousePositionX                 = [Emu68Imager.AvaloniaHost.EventShims]::PointerX
            MousePositionY                 = [Emu68Imager.AvaloniaHost.EventShims]::PointerY
            MousePositionRelativetoWindowX = [Emu68Imager.AvaloniaHost.EventShims]::PointerX
            MousePositionRelativetoWindowY = [Emu68Imager.AvaloniaHost.EventShims]::PointerY
            MouseButtons                   = if ([Emu68Imager.AvaloniaHost.EventShims]::LeftButtonPressed) { 'Left' } else { 'None' }
        }
    }

    # ------------------------------------------------------ dialog windows

    function Show-DecisionBox {
        param ($Msg_Body, $Msg_Header)
        $pressed = [Emu68Imager.AvaloniaHost.UiHost]::MessageBox("$Msg_Body", "$Msg_Header", 'Yes,No,Never Again', 'Question')
        switch ($pressed) {
            'Yes'         { return 'Yes' }
            'Never Again' { return 'Never' }
            default       { return 'No' }
        }
    }

    function Get-FolderPath {
        param ($InitialDirectory, $RootFolder, $Message, [switch]$ShowNewFolderButton)
        $Script:GUICurrentStatus.FileBoxOpen = $true
        try {
            return [Emu68Imager.AvaloniaHost.UiHost]::PickFolder("$Message", "$InitialDirectory")
        }
        finally { $Script:GUICurrentStatus.FileBoxOpen = $false }
    }

    function Get-SettingsSavePath {
        $Script:GUICurrentStatus.FileBoxOpen = $true
        try {
            $start = [System.IO.Path]::GetFullPath($Script:Settings.DefaultSettingsLocation)
            $path = [Emu68Imager.AvaloniaHost.UiHost]::SaveFile('Save your Settings File', $start, 'Emu68 Imager Settings Files (.e68)|*.e68', 'e68', '')
            if ($path) { return $path }
        }
        finally { $Script:GUICurrentStatus.FileBoxOpen = $false }
    }

    function Get-SettingsLoadPath {
        if ($Script:GUICurrentStatus.FileBoxOpen -eq $true) { return }
        $Script:GUICurrentStatus.FileBoxOpen = $true
        try {
            $start = [System.IO.Path]::GetFullPath($Script:Settings.DefaultSettingsLocation)
            $path = [Emu68Imager.AvaloniaHost.UiHost]::OpenFile('Load your Settings File', $start, 'Emu68 Imager Settings Files (.e68)|*.e68')
            if ($path) { return $path }
        }
        finally { $Script:GUICurrentStatus.FileBoxOpen = $false }
    }

    function Set-ImageLocation {
        $Script:GUICurrentStatus.FileBoxOpen = $true
        try {
            $start = [System.IO.Path]::GetFullPath($Script:Settings.DefaultOutputImageLocation)
            $path = [Emu68Imager.AvaloniaHost.UiHost]::SaveFile('Save Image File', $start, 'Image Virtual File (.vhd)|*.vhd|Image files (.img)|*.img', 'vhd', '')
            if ($path) { return $path }
        }
        finally { $Script:GUICurrentStatus.FileBoxOpen = $false }
    }

    # ------------------------------------------------------- browser links

    function Start-Process {
        # Links ("Start-Process https://...") open in the desktop user's browser; everything else
        # goes to the real Start-Process.
        [CmdletBinding()]
        param (
            [Parameter(Position = 0)] [string] $FilePath,
            [Parameter(Position = 1, ValueFromRemainingArguments = $true)] $ArgumentList,
            [string] $WorkingDirectory,
            [switch] $NoNewWindow,
            [switch] $PassThru,
            [switch] $Wait,
            [string] $RedirectStandardOutput,
            [string] $RedirectStandardError,
            [string] $Verb,
            [string] $WindowStyle
        )
        if ($FilePath -match '^(https?|mailto):') {
            Open-UrlInBrowser -Url $FilePath
            return
        }
        $params = @{} + $PSBoundParameters
        $null = $params.Remove('Verb'); $null = $params.Remove('WindowStyle')
        Microsoft.PowerShell.Management\Start-Process @params
    }
}
