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
    'Get-FolderPath','Get-SettingsSavePath','Get-SettingsLoadPath','Set-ImageLocation','Start-Process','Test-Connection'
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
Pass 'overrides active'

Write-Host ""
if ($Failures.Count) { Write-Host "$($Failures.Count) failure(s)" -ForegroundColor Red; exit 1 }
Write-Host "All load tests passed" -ForegroundColor Green
