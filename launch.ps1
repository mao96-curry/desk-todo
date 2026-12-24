param(
    [switch]$TopMost
)

$ErrorActionPreference = 'Stop'

# Work in real pixels so window geometry math is predictable on scaled displays.
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class DeskTodoDpi {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern uint GetDpiForSystem();
}
"@
[DeskTodoDpi]::SetProcessDPIAware() | Out-Null

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$page = Join-Path $here 'index.html'
$dataDir = Join-Path $env:LOCALAPPDATA 'DeskTodo'
New-Item -ItemType Directory -Force -Path $dataDir | Out-Null

# Keep a stable copy of the app icon next to the local profile so the desktop shortcut icon never goes missing.
try {
    $srcIcon = Join-Path $here 'RemindMe.ico'
    if (Test-Path -LiteralPath $srcIcon) {
        Copy-Item -LiteralPath $srcIcon -Destination (Join-Path $dataDir 'RemindMe.ico') -Force
    }
} catch { }

Add-Type -AssemblyName System.Windows.Forms

if (-not (Test-Path $page)) {
    [System.Windows.Forms.MessageBox]::Show("index.html is missing. Please keep the app files together.", "RemindMe") | Out-Null
    exit 1
}

Add-Type @"
using System;
using System.Runtime.InteropServices;
public class DeskTodoWin {
    [DllImport("user32.dll")]
    public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);
}
"@

$HWND_TOPMOST = [IntPtr](-1)
$SWP_FLAGS = 0x0002 -bor 0x0001 -bor 0x0010   # NOMOVE | NOSIZE | NOACTIVATE

function Get-TodoWindow {
    $procs = Get-CimInstance Win32_Process -Filter "Name='msedge.exe' OR Name='chrome.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.CommandLine -like '*DeskTodo*profile*' }
    foreach ($pr in $procs) {
        $gp = Get-Process -Id $pr.ProcessId -ErrorAction SilentlyContinue
        if ($gp -and $gp.MainWindowHandle -ne [IntPtr]::Zero) { return $gp }
    }
    return $null
}

function Start-PinWatcher {
    $pin = Join-Path $here 'pin.ps1'
    if (-not (Test-Path $pin)) { return }
    $pa = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $pin + '"'
    Start-Process -FilePath 'powershell.exe' -ArgumentList $pa -WindowStyle Hidden
}

# Focus the running window instead of opening a duplicate.
$existing = Get-TodoWindow
if ($existing) {
    [DeskTodoWin]::ShowWindow($existing.MainWindowHandle, 9) | Out-Null   # SW_RESTORE
    [DeskTodoWin]::SetForegroundWindow($existing.MainWindowHandle) | Out-Null
    Start-PinWatcher
    exit 0
}

# Prefer Edge, fall back to Chrome.
$candidates = @(
    (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'),
    (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
    (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'),
    (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
    (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')
) | Where-Object { $_ -and (Test-Path $_) }

$exe = $candidates | Select-Object -First 1
if (-not $exe) {
    [System.Windows.Forms.MessageBox]::Show("Microsoft Edge or Google Chrome was not found.`nPlease install one of them first.", "RemindMe") | Out-Null
    exit 1
}

# Keep one local helper alive for the desktop-organize panel.
$statePath = Join-Path $dataDir 'api.json'
$apiPort = 0
$apiToken = ''
if (Test-Path $statePath) {
    try {
        $st = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
        if ($st.port -and $st.token) {
            $ping = Invoke-RestMethod -Uri ("http://127.0.0.1:" + $st.port + "/api/ping") -Headers @{ 'X-Token' = $st.token } -TimeoutSec 2
            if ($ping.ok) { $apiPort = [int]$st.port; $apiToken = [string]$st.token }
        }
    } catch { }
}

if (-not $apiPort) {
    $apiPort = 8765
    $found = $false
    while ($apiPort -lt 8820 -and -not $found) {
        try {
            $probe = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $apiPort)
            $probe.Start()
            $probe.Stop()
            $found = $true
        } catch {
            $apiPort++
        }
    }
    $apiToken = -join ((48..57) + (97..102) | Get-Random -Count 24 | ForEach-Object { [char]$_ })
    $helper = Join-Path $here 'helper.ps1'
    if (Test-Path $helper) {
        $psArgs = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $helper + '" -Port ' + $apiPort + ' -Token ' + $apiToken
        Start-Process -FilePath 'powershell.exe' -ArgumentList $psArgs -WindowStyle Hidden
        for ($i = 0; $i -lt 40; $i++) {
            Start-Sleep -Milliseconds 200
            try {
                $ping = Invoke-RestMethod -Uri ("http://127.0.0.1:" + $apiPort + "/api/ping") -Headers @{ 'X-Token' = $apiToken } -TimeoutSec 1
                if ($ping.ok) { break }
            } catch { }
        }
        [pscustomobject]@{ port = $apiPort; token = $apiToken } | ConvertTo-Json | Set-Content -LiteralPath $statePath -Encoding UTF8
    }
}

# --window-size / --window-position are in DIPs, so convert from real pixels.
$dpi = 96
try { $dpi = [int][DeskTodoDpi]::GetDpiForSystem() } catch { }
if (-not $dpi -or $dpi -lt 72) { $dpi = 96 }
$scale = $dpi / 96.0

$wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$workLeft = [Math]::Floor($wa.Left / $scale)
$workTop = [Math]::Floor($wa.Top / $scale)
$workW = [Math]::Floor($wa.Width / $scale)
$workH = [Math]::Floor($wa.Height / $scale)

$w = [Math]::Min(470, $workW - 80)
$h = [Math]::Min(800, $workH - 100)
if ($w -lt 360) { $w = 360 }
if ($h -lt 460) { $h = 460 }
$x = $workLeft + $workW - $w - 24
$y = $workTop + 24

$profileDir = Join-Path $dataDir 'profile'
New-Item -ItemType Directory -Force -Path $profileDir | Out-Null

$uri = ([System.Uri]$page).AbsoluteUri
$appUrl = $uri + '#api=' + $apiPort + '&token=' + $apiToken

$browserArgs = @(
    "--app=$appUrl",
    "--user-data-dir=$profileDir",
    "--window-size=$w,$h",
    "--window-position=$x,$y",
    '--no-first-run',
    '--no-default-browser-check',
    '--disable-features=Translate,msEdgeSplitScreen,msEdgeSidebarV2',
    '--noerrdialogs'
)

$argLine = ($browserArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
Start-Process -FilePath $exe -ArgumentList $argLine

Start-PinWatcher

# Keep the normal app window position with the Edge title bar visible.
$hwnd = [IntPtr]::Zero
for ($i = 0; $i -lt 60; $i++) {
    Start-Sleep -Milliseconds 150
    $gp = Get-TodoWindow
    if ($gp -and $gp.MainWindowHandle -ne [IntPtr]::Zero) { $hwnd = $gp.MainWindowHandle; break }
}
if ($hwnd -ne [IntPtr]::Zero) {
    $px = [int][Math]::Round($x * $scale)
    $py = [int][Math]::Round($workTop * $scale)
    $pw = [int][Math]::Round($w * $scale)
    $ph = [int][Math]::Round($h * $scale)
    [DeskTodoWin]::SetWindowPos($hwnd, [IntPtr]::Zero, $px, $py, $pw, $ph, 0x0004 -bor 0x0010) | Out-Null
}

