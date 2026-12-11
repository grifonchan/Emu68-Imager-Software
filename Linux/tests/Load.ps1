# Checks the Linux script loading without a display: path conversion, variables, overrides.
#   pwsh -NoProfile -File Linux/tests/Load.ps1

$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
Set-Location $Root
[System.IO.Directory]::SetCurrentDirectory($Root)

$Failures = [System.Collections.Generic.List[string]]::new()
function Fail([string]$m) { $Failures.Add($m); Write-Host "FAIL: $m" -ForegroundColor Red }
function Pass([string]$m) { Write-Host "ok:   $m" -ForegroundColor Green }

. ./Assets/Functions/Linux/ConvertTo-LinuxScriptBlock.ps1

# 1. Every converted script still parses.
$all = Get-ChildItem ./Assets, ./Script -Recurse -Include *.ps1
foreach ($f in $all) {
    $text = ConvertTo-LinuxScriptText -Path $f.FullName
    $t = $null; $e = $null
    $null = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$t, [ref]$e)
    if ($e.Count) { Fail "$($f.FullName): converted script does not parse: $($e[0].Message)" }
}
Pass "$($all.Count) scripts convert and parse"

# 2. Conversion examples
$sample = Join-Path ([System.IO.Path]::GetTempPath()) 'emu68-path-sample.ps1'
@'
$a = "$($Script:GUIActions.OutputPath)\mbr\$Counter"
$b = '.\Temp\HSTCommandstoRun.txt'
$c = $x -match '\d+\\'
$d = $y -replace '\\','/'
'@ | Set-Content -Path $sample
$converted = ConvertTo-LinuxScriptText -Path $sample
$expected = @'
$a = "$($Script:GUIActions.OutputPath)/mbr/$Counter"
$b = './Temp/HSTCommandstoRun.txt'
$c = $x -match '\d+\\'
$d = $y -replace '\\','/'
'@
if ($converted.Trim() -ne $expected.Trim()) { Fail "conversion sample:`n$converted" } else { Pass 'conversion sample' }

# 3. Load like Script/Main.ps1 does on Linux
Get-ChildItem -Path './Assets/Variables/' -File -Recurse | ForEach-Object { . (ConvertTo-LinuxScriptBlock -Path $_.FullName) }
Get-ChildItem -Path './Assets/Functions/' -File -Recurse | Sort-Object { $_.FullName -match '[\\/]Functions[\\/]Linux[\\/]' } | ForEach-Object {
    . (ConvertTo-LinuxScriptBlock -Path $_.FullName)
}
Pass 'variables and functions loaded'

if ($Script:Settings.TempFolder -ne './Temp') { Fail "TempFolder = $($Script:Settings.TempFolder)" } else { Pass 'settings paths use /' }
if ($Script:Settings.Architecture -notmatch '64') { Fail "Architecture = $($Script:Settings.Architecture)" }
if ((Test-Architecture -Architecture $Script:Settings.Architecture) -eq 'Other') { Fail 'Test-Architecture' }
if ($Script:ExternalProgramSettings.SevenZipFilePath -ne './Linux/bin/7z') { Fail '7z path' }
if (-not (Test-Path $Script:ExternalProgramSettings.SevenZipFilePath)) { Fail '7z wrapper missing' }
if ((Test-Administrator) -ne $true) { Fail 'Test-Administrator override' }
if ((Join-PathMulti './Temp' 'a\b' 'c' -ExtendedPrefix) -ne './Temp/a/b/c') { Fail "Join-PathMulti -> $(Join-PathMulti './Temp' 'a\b' 'c' -ExtendedPrefix)" }
if ((Confirm-RunParallelFiles) -ne 'No') { Fail 'Confirm-RunParallelFiles override' }
$null = Get-RemovableMedia
$expected = 'Join-PathMulti','Test-Administrator','Confirm-Scaling','Set-WindowState','Confirm-RunParallelFiles',
    'Get-InputFiles','Get-StartupFiles','Get-RemovableMedia','Get-MouseCoordinatesRelativetoWindow','Show-DecisionBox',
    'Get-FolderPath','Get-SettingsSavePath','Get-SettingsLoadPath','Set-ImageLocation','Start-Process','Test-Connection','Copy-FileEmu68Imager','Remove-TempFolderFiles'
# every function the overrides file defines must be the active one
$overrideText = Get-Content -Raw ./Assets/Functions/Linux/LinuxOverrides.ps1
foreach ($name in $expected) {
    if ($overrideText -notmatch "function $([regex]::Escape($name)) \{") { Fail "Linux override missing from LinuxOverrides.ps1: $name"; continue }
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if (-not $cmd -or $cmd.CommandType -ne 'Function' -or -not $overrideText.Contains($cmd.Definition.Trim().Substring(0, [Math]::Min(60, $cmd.Definition.Trim().Length)))) {
        Fail "Linux override not active: $name"
    }
}
if ((Get-Command Test-Connection).CommandType -ne 'Function') { Fail 'Test-Connection still the cmdlet (needs ping)' }
# every cmdlet the scripts call with a file path must go through a letter-case proxy
$pathParams = 'Path','LiteralPath','FilePath','Destination','DestinationPath','OutFile','InFile'
$notFiles = 'Add-Type','Join-Path','Split-Path','Start-Job','Start-ThreadJob','Start-Process'
$usedCmdlets = Get-ChildItem ./Assets, ./Script -Recurse -Include *.ps1 | Where-Object FullName -notmatch '[\\/]Linux[\\/]' | ForEach-Object {
    $t = $null; $e = $null
    $a = [System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$t, [ref]$e)
    $a.FindAll({ param($x) $x -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() }
} | Where-Object { $_ } | Sort-Object -Unique
foreach ($n in $usedCmdlets) {
    $cmdlet = Get-Command -Name $n -CommandType Cmdlet -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $cmdlet -or $n -in $notFiles) { continue }
    if (-not ($cmdlet.Parameters.Keys | Where-Object { $_ -in $pathParams })) { continue }
    if ((Get-Command $n).CommandType -ne 'Function') { Fail "$n takes file paths but has no letter-case proxy" }
}

# letter case: files are found whatever the case, no duplicate folders are created
Add-Type -Path ./Linux/AvaloniaHost/PathCase.cs, ./Linux/AvaloniaHost/CaseIO.cs
$caseRoot = Join-Path ([System.IO.Path]::GetTempPath()) "emu68-case-$PID"
[Emu68Imager.AvaloniaHost.PathCase]::Root = $caseRoot
$null = [System.IO.Directory]::CreateDirectory("$caseRoot/ADFFiles/GlowIcons/Storage/DOSDrivers")
[System.IO.File]::WriteAllText("$caseRoot/ADFFiles/GlowIcons/Storage/DOSDrivers/PC1.info", 'x')
$null = New-Item -ItemType Directory -Force -Path "$caseRoot/Interim/System/Storage/DOSDrivers"
$null = New-Item -ItemType Directory -Force -Path "$caseRoot/Interim/System/Storage/DosDrivers"
Copy-FileEmu68Imager -SourcePath "$caseRoot/ADFFiles/GlowIcons/Storage/DosDrivers/PC1.info" -DestinationPath "$caseRoot/Interim/System/storage/DosDrivers/SMB0.info" -OriginalLinetoProcess 'test'
$dirs = @(Get-ChildItem -Directory "$caseRoot/Interim/System/Storage" | ForEach-Object Name)
if ($dirs.Count -ne 1 -or -not (Test-Path "$caseRoot/Interim/System/Storage/DOSDrivers/SMB0.info")) { Fail "letter case: $($dirs -join ',')" }
if (-not (Test-Path "$caseRoot/adffiles/glowicons/storage/dosdrivers/pc1.info")) { Fail 'Test-Path ignoring case' }
if (@(Get-ChildItem -Path "$caseRoot/ADFFiles/GlowIcons/Storage/DosDrivers/*.info").Count -ne 1) { Fail 'Get-ChildItem wildcard ignoring folder case' }
if ([Emu68Imager.AvaloniaHost.CaseFile]::ReadAllBytes("$caseRoot/adffiles/GLOWICONS/storage/dosdrivers/PC1.INFO").Length -ne 1) { Fail 'CaseFile.ReadAllBytes' }
'x' | Out-File -FilePath "$caseRoot/enc.txt" -Encoding utf8
'y' | Set-Content -Path "$caseRoot/enc.txt" -Encoding ascii
if ((Get-Content -Path "$caseRoot/ENC.TXT" -Encoding utf8) -ne 'y') { Fail 'Encoding parameter through proxies' }
$null = New-Item -ItemType Directory -Force -Path "$caseRoot/Storage/DOSDrivers"
"a;b`n1;2" | Set-Content -Path "$caseRoot/Storage/DOSDrivers/SMB0.info.txt"
if ((Import-Csv "$caseRoot/storage/DosDrivers/SMB0.info.txt" -Delimiter ';').a -ne '1') { Fail 'Import-Csv ignoring case' }
if (-not (Select-String -Path "$caseRoot/STORAGE/dosdrivers/smb0.INFO.txt" -Pattern '1;2' -Quiet)) { Fail 'Select-String ignoring case' }
Remove-Item -Recurse -Force $caseRoot

# every [System.IO.File]/[System.IO.Directory] method the scripts call exists in CaseFile/CaseDirectory
$used = Get-ChildItem ./Assets -Recurse -Include *.ps1 | Where-Object { $_.FullName -notmatch '[\/]Linux[\/]' } | Select-String -Pattern '\[System\.IO\.(File|Directory)\]::([A-Za-z]+)' -AllMatches |
    ForEach-Object { $_.Matches } | ForEach-Object { "$($_.Groups[1].Value).$($_.Groups[2].Value)" } | Sort-Object -Unique
foreach ($u in $used) {
    $cls, $method = $u.Split('.')
    $type = if ($cls -eq 'File') { [Emu68Imager.AvaloniaHost.CaseFile] } else { [Emu68Imager.AvaloniaHost.CaseDirectory] }
    if (-not $type.GetMethod($method, [type[]]@()) -and -not ($type.GetMethods() | Where-Object Name -eq $method)) { Fail "CaseIO lacks $u" }
}
Pass 'overrides active'

Write-Host ""
if ($Failures.Count) { Write-Host "$($Failures.Count) failure(s)" -ForegroundColor Red; exit 1 }
Write-Host "All load tests passed" -ForegroundColor Green
