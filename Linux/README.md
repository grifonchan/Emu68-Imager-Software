# Emu68 Imager on Linux

This fork runs Emu68 Imager natively on Linux. The imager itself is unchanged: the same
PowerShell scripts, the same input spreadsheet, the same HST Imager commands. Only the parts
that exist on Windows alone have a Linux replacement.

> Status: **experimental**. The user interface and the start-up steps are tested
> automatically (see *How it works*). Writing a real SD card still needs testing by people
> with the hardware. Keep a backup and double-check the disk you pick.

## Requirements

| Program | Debian / Ubuntu | Fedora | Arch |
|---|---|---|---|
| PowerShell 7.4+ (`pwsh`) | [Microsoft packages](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-linux) or `snap install powershell --classic` | same | `powershell-bin` (AUR) |
| 7-Zip | `7zip` | `p7zip p7zip-plugins` | `7zip` |
| unar (LZX archives) | `unar` | `unar` | `unar` |
| unadf | `unadf` (or the bundled build) | `adflib` | `adflib` |
| .NET 8 SDK (only when running from git) | `dotnet-sdk-8.0` | `dotnet-sdk-8.0` | `dotnet-sdk-8.0` |

`lsblk`, `findmnt` and `sudo` are already part of nearly every distribution.

HST Imager and HST Amiga are downloaded automatically, as their Linux builds, the first time
the imager starts (same versions the Windows version uses).

## Running

From a Linux release archive (`Emu68Imager-<version>-linux-x64.tar.gz`, built by the
*Linux build and test* workflow):

```sh
tar xzf Emu68Imager-*-linux-x64.tar.gz
cd Emu68Imager-*-linux-x64
./emu68imager.sh
```

From a git checkout:

```sh
./emu68imager.sh          # builds the UI helper on first start (needs the .NET 8 SDK)
bash Linux/build-unadf.sh # optional: the same unadf build the Windows version uses
```

Start it as your normal user, **not** with `sudo`. The launcher asks for your sudo password
once, keeps that sudo session alive, and only HST Imager runs as root when it writes to a
physical disk. Creating an image file (`.img` / `.vhd`) needs no root at all.

Only removable disks (USB card readers, SD slots) are offered as targets; the disk the imager
runs from and the system disk are never listed.

## How it works

| Windows | Linux |
|---|---|
| WPF windows (`Assets/WPF/*.xaml`) | the same layouts converted to Avalonia (`Assets/Avalonia/*.axaml`) by `Linux/tools/wpf2avalonia.py` |
| WPF members used by the scripts (`Visibility`, `.Background = "Red"`, `Checked`, `MouseMove`, `ShowDialog()`, DataTable grids, ...) | provided on Avalonia controls by `Assets/Functions/Linux/Initialize-LinuxUI.ps1` and `Linux/AvaloniaHost` |
| Paths written as `"$Folder\File"` | turned into `/` in memory when Linux loads the scripts (`ConvertTo-LinuxScriptBlock.ps1`); regexes, here-strings and comments are left alone; the files on disk are not changed |
| WinForms dialogs, message boxes, WMI disk list, user32 calls | `Assets/Functions/Linux/LinuxOverrides.ps1` (Avalonia pickers, `lsblk`, ...) |
| `7z.exe`, `unadf.exe`, `unlzx.exe` | `Linux/bin/*` wrappers around the system tools |
| Run as Administrator | `sudo` for HST Imager only |

Every Linux change on shared files is inside `if ($IsLinux)`, so the Windows version behaves
exactly as before.

### Tests

The workflow `.github/workflows/linux.yml`:

* builds the UI helper and unadf,
* checks that `Assets/Avalonia` matches the WPF layouts,
* `Linux/tests/Load.ps1`: every script converts and parses, settings and Linux overrides load,
* `Linux/tests/Smoke.ps1`: every window loads under a virtual display, every named control is
  found, the WPF shims behave, a screenshot of each window is saved,
* an end-to-end run of the real `Script/Main.ps1`, driven by `EMU68IMAGER_AUTOTEST_*`
  (`Linux/AvaloniaHost/AutoTest.cs`): disclaimer, downloads, main window and its tabs,
* packages a Linux archive.

### When upstream changes

Merge upstream as usual, then run `python3 Linux/tools/wpf2avalonia.py` if any
`Assets/WPF` file changed, and let the workflow run.
