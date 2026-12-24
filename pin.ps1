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
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder sb, int n);
}
"@

$HWND_BOTTOM = [IntPtr](1)
$HWND_NOTOPMOST = [IntPtr](-2)
$HWND_TOPMOST = [IntPtr](-1)
$SWP = 0x0001 -bor 0x0002 -bor 0x0010          # NOSIZE | NOMOVE | NOACTIVATE
$FRAME_FLAGS = 0x0020 -bor 0x0001 -bor 0x0002  # FRAMECHANGED | NOSIZE | NOMOVE
$WS_MINIMIZEBOX = 0x00020000
$GWL_STYLE = -16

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
$styleApplied = $false
$desktopShown = $false

while ($true) {
    if ($h -eq [IntPtr]::Zero -or -not [TodoPin]::IsWindow($h)) {
        $h = Find-TodoWindow
        $styleApplied = $false
        if ($h -eq [IntPtr]::Zero) {
            $misses++
            if ($misses -gt 120) { break }   # ~42 s without a window: nothing to pin
            Start-Sleep -Milliseconds 350
            continue
        }
        $misses = 0
    }

    if (-not $styleApplied) {
        try {
            $st = [TodoPin]::GetWindowLongPtr($h, $GWL_STYLE).ToInt64()
            if (($st -band $WS_MINIMIZEBOX) -ne 0) {
                $new = [IntPtr]($st -band (-bnot $WS_MINIMIZEBOX))
                [TodoPin]::SetWindowLongPtr($h, $GWL_STYLE, $new) | Out-Null
                [TodoPin]::SetWindowPos($h, [IntPtr]::Zero, 0, 0, 0, 0, $FRAME_FLAGS) | Out-Null
            }
            # make sure we never sit in the topmost band
            [TodoPin]::SetWindowPos($h, $HWND_NOTOPMOST, 0, 0, 0, 0, $SWP) | Out-Null
            $styleApplied = $true
        } catch { }
    }

    $fg = [TodoPin]::GetForegroundWindow()
    $cls = New-Object System.Text.StringBuilder 128
    [void][TodoPin]::GetClassName($fg, $cls, 128)
    $fgClass = $cls.ToString()
    if ($fgClass -eq 'Progman' -or $fgClass -eq 'WorkerW') { $desktopShown = $true }
    elseif ($fg -ne $h) { $desktopShown = $false }

    if ([TodoPin]::IsIconic($h)) { [TodoPin]::ShowWindow($h, 4) | Out-Null }   # SW_SHOWNOACTIVATE: restore without stealing focus
    if (-not [TodoPin]::IsWindowVisible($h)) { [TodoPin]::ShowWindow($h, 4) | Out-Null }

    if ($desktopShown) {
        # Show Desktop (Win+D): the shell raises the desktop above normal windows, so lift briefly.
        [TodoPin]::SetWindowPos($h, $HWND_TOPMOST, 0, 0, 0, 0, $SWP) | Out-Null
    } else {
        # Any app is in the foreground: drop out of the topmost band and stay underneath everything.
        [TodoPin]::SetWindowPos($h, $HWND_NOTOPMOST, 0, 0, 0, 0, $SWP) | Out-Null
        [TodoPin]::SetWindowPos($h, $HWND_BOTTOM, 0, 0, 0, 0, $SWP) | Out-Null
    }

    Start-Sleep -Milliseconds 250
}
