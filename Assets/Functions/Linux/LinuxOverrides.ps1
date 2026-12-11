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

    # ------------------------------------------------------ input spreadsheet

    # The spreadsheet stores paths with Windows separators (e.g. "Devs\AHI"); on Linux they
    # become "/". DosType values such as "PFS\3" are not paths and stay as they are.
    ${function:Get-InputFilesWindows} = ${function:Get-InputFiles}

    function Get-InputFiles {
        $result = Get-InputFilesWindows
        if ($Script:InputCSVs) {
            foreach ($section in $Script:InputCSVs.PSObject.Properties) {
                $headers = @($section.Value.Headers)
                $skip = for ($i = 0; $i -lt $headers.Count; $i++) { if ($headers[$i] -match 'DosType') { $i } }
                foreach ($row in $section.Value.Rows) {
                    for ($i = 0; $i -lt $row.Length; $i++) {
                        if ($row[$i] -and $row[$i].Contains('\') -and $i -notin $skip) {
                            $row[$i] = $row[$i].Replace('\', '/')
                        }
                    }
                }
            }
        }
        return $result
    }

    # -------------------------------------------------------- startup tools

    # The input spreadsheet lists the Windows builds of the external programs (HST Imager,
    # HST Amiga, unadf, unlzx). On Linux those rows are skipped; HST Imager and HST Amiga are
    # fetched as their Linux builds of the same release, the rest come from the system
    # (see Linux/bin). Everything else in the list (Amiga files) is handled as on Windows.
    ${function:Get-StartupFilesWindows} = ${function:Get-StartupFiles}

    function Install-LinuxHstTools {
        param ($InstallTime)

        $arch = if ([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString() -eq 'Arm64') { 'linux_arm64' } else { 'linux_x64' }
        $rows = @((Get-InputFileCSV -CSV 'StartupFiles').where({ $_.InstallTime -eq $InstallTime -and $_.PackageName -in @('HST-Imager', 'HST-Amiga') }))

        foreach ($Line in $rows) {
            $folder = if ($Line.PackageName -eq 'HST-Imager') { './Programs/Linux/HSTImager' } else { './Programs/Linux/HSTAmiga' }
            $exe = if ($Line.PackageName -eq 'HST-Imager') { 'hst.imager' } else { 'hst.amiga' }
            $exePath = Join-Path $folder $exe

            $wanted = if ($Line.Source -eq 'Github') { "$($Line.GithubRelease) $($Line.GithubName -replace 'windows_x64', $arch)" } else { $Line.SourceLocation -replace 'windows_x64', $arch }
            $marker = Join-Path $folder '.emu68imager-version'
            if ((Test-Path $exePath) -and (Test-Path $marker) -and ((Get-Content -Raw $marker).Trim() -eq $wanted)) {
                Write-InformationMessage -Message "$($Line.PackageName) (Linux) is up to date"
                continue
            }

            Write-InformationMessage -Message "Downloading $($Line.PackageName) for Linux ($wanted)"
            if ($Line.Source -eq 'Github') {
                $DownloadURL = Get-GithubRelease -GithubRepository $Line.SourceLocation -GithubReleaseType $Line.GithubReleaseType -Tag_Name $Line.GithubRelease -Name ($Line.GithubName -replace 'windows_x64', $arch) -GithubNameExclude $Line.GithubNameExclude -GithubSortTagPrefix $Line.GithubSortTagPrefix -GithubSortSemanticVersion $Line.GithubSortSemanticVersion -MinimumPublishedDate $Line.GithubMinimumPublishedDate
            }
            else {
                $DownloadURL = $Line.SourceLocation -replace 'windows_x64', $arch
            }
            if (-not $DownloadURL) {
                Write-ErrorMessage -Message "Could not find the Linux build of $($Line.PackageName)! Cannot continue!"
                return $false
            }

            $null = New-Item -ItemType Directory -Force -Path (Join-Path $Script:Settings.TempFolder 'StartupFiles')
            $zip = Join-Path $Script:Settings.TempFolder "StartupFiles/$($Line.PackageName)-linux.zip"
            if (-not (Get-AmigaFileWeb -URL $DownloadURL -LocationforDL $zip -NumberofAttempts 3 -RunParallel $false -turranclient $Script:GUICurrentStatus.HttpClientTurran -httpclient $Script:GUICurrentStatus.HttpClientPowerShell)) {
                Write-ErrorMessage -Message "Error downloading $($Line.PackageName)! Cannot continue!"
                return $false
            }
            if (Test-Path $folder) { Remove-Item -Recurse -Force $folder }
            $null = New-Item -ItemType Directory -Force -Path $folder
            $OutputMessage = & $Script:ExternalProgramSettings.SevenZipFilePath x "-o$folder" $zip -y 2>&1
            if ($LASTEXITCODE -ne 0 -or -not (Test-Path $exePath)) {
                Write-ErrorMessage -Message "Error extracting $($Line.PackageName) for Linux!"
                $OutputMessage | Out-File -FilePath (Join-Path $Script:Settings.LogFolder 'SevenZipError.txt') -Encoding UTF8
                return $false
            }
            & chmod +x $exePath
            Set-Content -Path $marker -Value $wanted
        }
        return $true
    }

    function Get-StartupFiles {
        param ($InstallTime)

        if (-not (Install-LinuxHstTools -InstallTime $InstallTime)) { return $false }

        $csv = $Script:InputCSVs.StartupFiles
        if (-not $csv) { return (Get-StartupFilesWindows -InstallTime $InstallTime) }
        $index = [array]::IndexOf(@($csv.Headers), 'LocationtoInstall')
        $saved = $csv.Rows
        $kept = [System.Collections.Generic.List[String[]]]::new()
        foreach ($row in $saved) {
            if ($index -lt 0 -or $row[$index] -notmatch '^\.?[\\/]?Programs[\\/]') { $kept.Add($row) }
        }
        $csv.Rows = $kept
        try { return (Get-StartupFilesWindows -InstallTime $InstallTime) }
        finally { $csv.Rows = $saved }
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

    function Select-LinuxPath {
        # File and folder pickers. The desktop's own dialog (kdialog on KDE, zenity elsewhere)
        # is used when installed; otherwise Avalonia's picker. A failing picker shows its error
        # instead of closing the imager.
        param (
            [ValidateSet('Folder', 'Open', 'Save')] [string] $Mode,
            [string] $Title,
            [string] $Start,
            [string] $FilterName,
            [string] $Pattern,          # e.g. '*.e68' or '*.vhd *.img'
            [string] $DefaultExtension  # e.g. 'e68'
        )

        if ($Start -and -not (Test-Path -LiteralPath $Start)) { $Start = $null }
        if (-not $Start) { $Start = [Environment]::GetFolderPath('UserProfile') }
        $Start = $Start.TrimEnd('/')
        if (-not $Start) { $Start = '/' }

        $isKde = "$env:XDG_CURRENT_DESKTOP" -match 'KDE'
        $tool = if ($isKde -and (Get-Command kdialog -ErrorAction SilentlyContinue)) { 'kdialog' }
                elseif (Get-Command zenity -ErrorAction SilentlyContinue) { 'zenity' }
                elseif (Get-Command kdialog -ErrorAction SilentlyContinue) { 'kdialog' }
                else { $null }

        $result = $null
        if ($tool -eq 'kdialog') {
            $filter = if ($Pattern) { "$Pattern|$FilterName" } else { '' }
            $args = switch ($Mode) {
                'Folder' { @('--title', $Title, '--getexistingdirectory', "$Start/") }
                'Open'   { @('--title', $Title, '--getopenfilename', "$Start/", $filter) }
                'Save'   { @('--title', $Title, '--getsavefilename', "$Start/", $filter) }
            }
            $result = (& kdialog @args 2>$null | Select-Object -First 1)
        }
        elseif ($tool -eq 'zenity') {
            $args = @('--file-selection', "--title=$Title", "--filename=$Start/")
            if ($Mode -eq 'Folder') { $args += '--directory' }
            if ($Mode -eq 'Save') { $args += @('--save', '--confirm-overwrite') }
            if ($Pattern) { $args += "--file-filter=$FilterName | $Pattern"; $args += '--file-filter=All files | *' }
            $result = (& zenity @args 2>$null | Select-Object -First 1)
        }
        else {
            try {
                $filter = if ($Pattern) { "$FilterName|$($Pattern -replace ' ', ';')" } else { '' }
                $result = switch ($Mode) {
                    'Folder' { [Emu68Imager.AvaloniaHost.UiHost]::PickFolder($Title, $Start) }
                    'Open'   { [Emu68Imager.AvaloniaHost.UiHost]::OpenFile($Title, $Start, $filter) }
                    'Save'   { [Emu68Imager.AvaloniaHost.UiHost]::SaveFile($Title, $Start, $filter, $DefaultExtension, '') }
                }
            }
            catch {
                $msg = $_.Exception.GetBaseException().Message
                Write-WarningMessage -Message "File dialog failed: $msg"
                $null = [Emu68Imager.AvaloniaHost.UiHost]::MessageBox("The file dialog could not be opened ($msg).`n`nInstall 'zenity' (or 'kdialog' on KDE) and try again.", 'File dialog', 'OK', 'Error')
                $result = $null
            }
        }

        if ([string]::IsNullOrWhiteSpace($result)) { return }
        $result = $result.Trim()
        if ($Mode -eq 'Save' -and $DefaultExtension -and -not [System.IO.Path]::HasExtension($result)) {
            $result = "$result.$DefaultExtension"
        }
        return $result
    }

    function Get-FolderPath {
        param ($InitialDirectory, $RootFolder, $Message, [switch]$ShowNewFolderButton)
        $Script:GUICurrentStatus.FileBoxOpen = $true
        try { return (Select-LinuxPath -Mode Folder -Title "$Message" -Start "$InitialDirectory") }
        finally { $Script:GUICurrentStatus.FileBoxOpen = $false }
    }

    function Get-SettingsSavePath {
        $Script:GUICurrentStatus.FileBoxOpen = $true
        try {
            $start = [System.IO.Path]::GetFullPath($Script:Settings.DefaultSettingsLocation)
            return (Select-LinuxPath -Mode Save -Title 'Save your Settings File' -Start $start -FilterName 'Emu68 Imager Settings Files' -Pattern '*.e68' -DefaultExtension 'e68')
        }
        finally { $Script:GUICurrentStatus.FileBoxOpen = $false }
    }

    function Get-SettingsLoadPath {
        if ($Script:GUICurrentStatus.FileBoxOpen -eq $true) { return }
        $Script:GUICurrentStatus.FileBoxOpen = $true
        try {
            $start = [System.IO.Path]::GetFullPath($Script:Settings.DefaultSettingsLocation)
            return (Select-LinuxPath -Mode Open -Title 'Load your Settings File' -Start $start -FilterName 'Emu68 Imager Settings Files' -Pattern '*.e68')
        }
        finally { $Script:GUICurrentStatus.FileBoxOpen = $false }
    }

    function Set-ImageLocation {
        $Script:GUICurrentStatus.FileBoxOpen = $true
        try {
            $start = [System.IO.Path]::GetFullPath($Script:Settings.DefaultOutputImageLocation)
            return (Select-LinuxPath -Mode Save -Title 'Save Image File' -Start $start -FilterName 'Image files' -Pattern '*.vhd *.img' -DefaultExtension 'vhd')
        }
        finally { $Script:GUICurrentStatus.FileBoxOpen = $false }
    }

    # ------------------------------------------------------ connection test

    function Test-Connection {
        # Ping (ICMP) needs the 'ping' program or extra rights on Linux and is often blocked;
        # the server check only needs to know whether HTTPS works, so test TCP port 443.
        [CmdletBinding()]
        param (
            [Parameter(Position = 0)] [string[]] $TargetName,
            [int] $Count = 1,
            [switch] $Quiet,
            [int] $TcpPort = 443
        )
        foreach ($t in $TargetName) {
            Microsoft.PowerShell.Management\Test-Connection -TargetName $t -TcpPort $TcpPort -TimeoutSeconds 5 -Quiet:$Quiet
        }
    }

    # --------------------------------------------------- temporary files cleanup

    function Remove-TempFolderFiles {
        # Same cleanup as on Windows, done with rm: it does not depend on Windows file
        # attributes, and copes with names in the Amiga character set left by earlier runs.
        param ()
        Write-InformationMessage -Message "Checking for temporary files from previous use and removing" -NewLineAfter

        $TempFolder = [System.IO.Path]::GetFullPath($Script:Settings.TempFolder)
        $WebPackagesPath = [System.IO.Path]::GetFullPath($Script:Settings.WebPackagesDownloadLocation)
        $errors = @()
        if ([System.IO.Directory]::Exists($TempFolder)) {
            $errors += & find $TempFolder -mindepth 1 -maxdepth 1 ! -name 'WebPackagesDownload' -exec rm -rf -- '{}' + 2>&1
        }
        if ([System.IO.Directory]::Exists($WebPackagesPath)) {
            $errors += & find $WebPackagesPath -mindepth 1 -maxdepth 1 -type d -exec rm -rf -- '{}' + 2>&1
        }
        $errors = @($errors | Where-Object { "$_".Trim() })
        if ($errors.Count) {
            Write-ErrorMessage "Unable to delete files!"
            Write-InformationMessage ($errors -join ' ')
            Exit
        }
        Write-InformationMessage -Message "Removal of temporary files complete "
    }

    # ------------------------------------------- file names: letter case (Linux)

    # Paths inside the imager's folder are matched regardless of letter case, as on Windows
    # and AmigaOS (see Linux/AvaloniaHost/PathCase.cs). Used by the file functions below.
    function Resolve-LinuxPathCase {
        param ([string]$Path)
        if (-not $Path) { return $Path }
        if (-not ('Emu68Imager.AvaloniaHost.PathCase' -as [type])) { return $Path }
        if (-not [Emu68Imager.AvaloniaHost.PathCase]::Root) {
            [Emu68Imager.AvaloniaHost.PathCase]::Root = (Get-Location).Path
        }
        $full = if ([System.IO.Path]::IsPathRooted($Path)) { $Path } else { [System.IO.Path]::GetFullPath($Path, (Get-Location).ProviderPath) }
        $resolved = [Emu68Imager.AvaloniaHost.PathCase]::Resolve($full)
        # keep the caller's spelling when nothing had to change
        if ($resolved -ceq $full) { return $Path }
        return $resolved
    }

    ${function:Copy-FileEmu68ImagerWindows} = ${function:Copy-FileEmu68Imager}

    function Copy-FileEmu68Imager {
        param ($SourcePath, $DestinationPath, $OriginalLinetoProcess)
        $SourcePath = Resolve-LinuxPathCase -Path "$SourcePath"
        $DestinationPath = Resolve-LinuxPathCase -Path "$DestinationPath"
        $parent = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($DestinationPath))
        if ($parent -and -not [System.IO.Directory]::Exists($parent)) { $null = [System.IO.Directory]::CreateDirectory($parent) }
        Copy-FileEmu68ImagerWindows -SourcePath $SourcePath -DestinationPath $DestinationPath -OriginalLinetoProcess $OriginalLinetoProcess
    }

    function Update-LinuxHstScript {
        # Before HST Imager / HST Amiga run on Linux:
        #  * folders and files of the Amiga drives being prepared that differ only in letter case
        #    are merged (AmigaOS sees them as one), and
        #  * local paths in the commands are matched to the files on disk regardless of case.
        param ([string]$ScriptPath)

        $interim = Resolve-LinuxPathCase -Path ([System.IO.Path]::GetFullPath($Script:Settings.InterimAmigaDrives))
        if ([System.IO.Directory]::Exists($interim) -and ('Emu68Imager.AvaloniaHost.PathCase' -as [type])) {
            $merged = [Emu68Imager.AvaloniaHost.PathCase]::MergeCaseDuplicates($interim)
            if ($merged) { Write-InformationMessage -Message "Merged $merged file(s)/folder(s) whose names differed only in letter case" }
        }

        $lines = [System.IO.File]::ReadAllLines($ScriptPath)
        $root = (Get-Location).Path
        $out = foreach ($line in $lines) {
            # quoted paths, then unquoted tokens starting with / or ./
            $line = [regex]::Replace($line, '"([^"]+)"', {
                param($m)
                $v = $m.Groups[1].Value
                if ($v.StartsWith('/') -or $v.StartsWith('./')) { '"' + (Resolve-LinuxPathCase -Path $v) + '"' } else { $m.Value }
            })
            [regex]::Replace($line, '(?<=^|\s)(\.?/[^\s"]+)', {
                param($m)
                Resolve-LinuxPathCase -Path $m.Groups[1].Value
            })
        }
        [System.IO.File]::WriteAllLines($ScriptPath, [string[]]$out)
    }

    # File cmdlets: path parameters are matched to existing files and folders regardless of
    # letter case before the real cmdlet runs. The proxies are generated from the cmdlets'
    # own definitions, so every parameter keeps working.
    function Update-LinuxCasePathParameters {
        param ($Bound)
        foreach ($name in 'Path', 'LiteralPath', 'Destination', 'DestinationPath', 'FilePath', 'OutFile', 'InFile') {
            if ($Bound.ContainsKey($name) -and $null -ne $Bound[$name]) {
                $value = $Bound[$name]
                if ($value -is [string]) { $Bound[$name] = Resolve-LinuxPathCase -Path $value }
                elseif ($value -is [array]) { $Bound[$name] = [string[]]@($value | ForEach-Object { if ($_ -is [string]) { Resolve-LinuxPathCase -Path $_ } else { $_ } }) }
            }
        }
    }

    foreach ($cmdName in 'Test-Path', 'New-Item', 'Get-ChildItem', 'Get-Item', 'Get-Content', 'Set-Content', 'Add-Content',
                         'Out-File', 'Remove-Item', 'Copy-Item', 'Move-Item', 'Rename-Item', 'Get-FileHash', 'Resolve-Path',
                         'Push-Location', 'Set-Location', 'Expand-Archive', 'Get-ItemProperty', 'Import-Csv', 'Export-Csv',
                         'Select-String', 'Invoke-WebRequest', 'Get-ItemPropertyValue', 'Clear-Content') {
        $cmd = Get-Command -Name $cmdName -CommandType Cmdlet -ErrorAction SilentlyContinue
        if (-not $cmd) { continue }
        $proxy = [System.Management.Automation.ProxyCommand]::Create([System.Management.Automation.CommandMetadata]::new($cmd))
        $proxy = $proxy -replace '(?m)^begin\s*\r?\n\{', "begin`n{`n    Update-LinuxCasePathParameters -Bound `$PSBoundParameters"
        # -Encoding 'utf8' is converted by an attribute the generated proxy does not carry;
        # take any value and let the real cmdlet convert it.
        $proxy = $proxy -replace '\[System\.Text\.Encoding\]', '[object]' 
        Set-Item -Path "function:$cmdName" -Value ([scriptblock]::Create($proxy))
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
