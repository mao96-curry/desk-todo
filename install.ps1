$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$vbs = Get-ChildItem -LiteralPath $here -Filter '*.vbs' -File | Select-Object -First 1 -ExpandProperty FullName
if (-not $vbs) { throw 'RemindMe launcher (.vbs) not found' }
$ico = Join-Path $here 'RemindMe.ico'

# stable icon copy
$stableDir = Join-Path $env:LOCALAPPDATA 'DeskTodo'
$stableIco = Join-Path $stableDir 'RemindMe.ico'
New-Item -ItemType Directory -Force -Path $stableDir | Out-Null
if (Test-Path -LiteralPath $ico) { Copy-Item -LiteralPath $ico -Destination $stableIco -Force }

# desktop shortcut
$desktop = [Environment]::GetFolderPath('Desktop')
$lnkPath = Join-Path $desktop 'RemindMe.lnk'
$ws = New-Object -ComObject WScript.Shell
$sc = $ws.CreateShortcut($lnkPath)
$sc.TargetPath = 'wscript.exe'
$sc.Arguments = '"' + $vbs + '"'
$sc.WorkingDirectory = $here
$sc.Description = 'RemindMe'
if (Test-Path -LiteralPath $stableIco) { $sc.IconLocation = $stableIco + ',0' }
$sc.Save()

# refresh icon cache
try {
    Add-Type @"
using System;
using System.Runtime.InteropServices;
public class RemindMeInstallRefresh {
    [DllImport("shell32.dll")] public static extern void SHChangeNotify(int eventId, uint flags, IntPtr item1, IntPtr item2);
}
"@
    [RemindMeInstallRefresh]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Process -FilePath 'ie4uinit.exe' -ArgumentList '-show' -WindowStyle Hidden -ErrorAction SilentlyContinue
} catch { }

# launch the app
Start-Process -FilePath 'wscript.exe' -ArgumentList ('"' + $vbs + '"')
Write-Host 'RemindMe installed and started.'
Start-Sleep -Milliseconds 900

