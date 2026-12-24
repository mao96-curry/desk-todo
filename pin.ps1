$ErrorActionPreference = 'SilentlyContinue'

# Single instance via a named mutex (robust against launcher command lines).
$createdNew = $false
$script:pinMutex = New-Object System.Threading.Mutex($true, 'Local\DeskTodoPinWatcher', [ref]$createdNew)
if (-not $createdNew) { exit 0 }

Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class TodoPin {
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] public static extern IntPtr GetWindowLongPtr(IntPtr h, int idx);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] public static extern IntPtr SetWindowLongPtr(IntPtr h, int idx, IntPtr val);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder sb, int n);
}
"@

$HWND_TOPMOST = [IntPtr](-1)
$HWND_NOTOPMOST = [IntPtr](-2)
$SWP = 0x0001 -bor 0x0002 -bor 0x0010          # NOSIZE | NOMOVE | NOACTIVATE
$FRAME_FLAGS = 0x0020 -bor 0x0001 -bor 0x0002 -bor 0x0004  # FRAMECHANGED | NOSIZE | NOMOVE | NOZORDER
$WS_MINIMIZEBOX = 0x00020000
$GWL_STYLE = -16
$settingsPath = Join-Path $env:LOCALAPPDATA 'DeskTodo\pin.json'

function Get-PinEnabled {
    try {
        if (Test-Path -LiteralPath $settingsPath) {
            $j = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json
            if ($null -ne $j.enabled) { return [bool]$j.enabled }
        }
    } catch { }
    return $true
}

function Find-TodoWindow {
    $procs = Get-CimInstance Win32_Process -Filter "Name='msedge.exe' OR Name='chrome.exe'" |
        Where-Object { $_.CommandLine -and $_.CommandLine -like '*DeskTodo*profile*' }
    foreach ($p in $procs) {
        $gp = Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue
        if ($gp -and $gp.MainWindowHandle -ne [IntPtr]::Zero) { return $gp.MainWindowHandle }
    }
    return [IntPtr]::Zero
}

$h = [IntPtr]::Zero
$misses = 0
$applied = $null   # $true: locked against minimise; $false: normal window

while ($true) {
    $enabled = Get-PinEnabled

    if ($h -eq [IntPtr]::Zero -or -not [TodoPin]::IsWindow($h)) {
        $h = Find-TodoWindow
        $applied = $null
        if ($h -eq [IntPtr]::Zero) {
            $misses++
            if ($misses -gt 140) { break }   # ~42 s without a window
            Start-Sleep -Milliseconds 300
            continue
        }
        $misses = 0
    }

    if ($enabled) {
        if ($applied -ne $true) {
            try {
                $st = [TodoPin]::GetWindowLongPtr($h, $GWL_STYLE).ToInt64()
                if (($st -band $WS_MINIMIZEBOX) -ne 0) {
                    $new = [IntPtr]($st -band (-bnot $WS_MINIMIZEBOX))
                    [TodoPin]::SetWindowLongPtr($h, $GWL_STYLE, $new) | Out-Null
                    [TodoPin]::SetWindowPos($h, [IntPtr]::Zero, 0, 0, 0, 0, $FRAME_FLAGS) | Out-Null
                }
                $applied = $true
            } catch { }
        }

        # Restore if minimised or hidden, including by Show Desktop (Win+D).
        if ([TodoPin]::IsIconic($h)) { [TodoPin]::ShowWindow($h, 4) | Out-Null }   # SW_SHOWNOACTIVATE
        if (-not [TodoPin]::IsWindowVisible($h)) { [TodoPin]::ShowWindow($h, 4) | Out-Null }

        # While the desktop is being shown, lift above it so the widget stays visible.
        # In every other state drop back to normal z-order (never force bottom/topmost).
        $fg = [TodoPin]::GetForegroundWindow()
        $cls = New-Object System.Text.StringBuilder 128
        [void][TodoPin]::GetClassName($fg, $cls, 128)
        $fgClass = $cls.ToString()
        $desktopShown = ($fgClass -eq 'Progman' -or $fgClass -eq 'WorkerW')
        if ($desktopShown) {
            [TodoPin]::SetWindowPos($h, $HWND_TOPMOST, 0, 0, 0, 0, $SWP) | Out-Null
        } else {
            [TodoPin]::SetWindowPos($h, $HWND_NOTOPMOST, 0, 0, 0, 0, $SWP) | Out-Null
        }
    }
    else {
        if ($applied -ne $false) {
            try {
                [TodoPin]::SetWindowPos($h, $HWND_NOTOPMOST, 0, 0, 0, 0, $SWP) | Out-Null
                $st = [TodoPin]::GetWindowLongPtr($h, $GWL_STYLE).ToInt64()
                if (($st -band $WS_MINIMIZEBOX) -eq 0) {
                    $new = [IntPtr]($st -bor $WS_MINIMIZEBOX)
                    [TodoPin]::SetWindowLongPtr($h, $GWL_STYLE, $new) | Out-Null
                    [TodoPin]::SetWindowPos($h, [IntPtr]::Zero, 0, 0, 0, 0, $FRAME_FLAGS) | Out-Null
                }
                $applied = $false
            } catch { }
        }
        # Setting off: completely normal window (can minimise, follows Show Desktop).
    }

    Start-Sleep -Milliseconds 200
}

