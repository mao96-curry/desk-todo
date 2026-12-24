param(
    [int]$Port = 8765,
    [string]$Token = "",
    [string]$DesktopOverride = ""
)

$ErrorActionPreference = 'Stop'

$script:logPath = Join-Path $env:LOCALAPPDATA 'DeskTodo\helper.log'
$script:stop = $false
$script:pinSettingsPath = Join-Path $env:LOCALAPPDATA 'DeskTodo\pin.json'
$script:zonesOrderPath = Join-Path $env:LOCALAPPDATA 'DeskTodo\zones.json'

function Write-Log([string]$msg) {
    try {
        $dir = Split-Path -Parent $script:logPath
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $msg + "`r`n"
        [IO.File]::AppendAllText($script:logPath, $line, [Text.Encoding]::UTF8)
    } catch { }
}

Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;

public class DeskZones {
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string win);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(IntPtr h, StringBuilder sb, int max);
    [DllImport("user32.dll")]
    private static extern IntPtr SendMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")]
    private static extern IntPtr GetWindowLongPtr(IntPtr h, int idx);
    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int idx);
    [DllImport("user32.dll")]
    private static extern bool SetProcessDPIAware();
    [DllImport("kernel32.dll")]
    private static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")]
    private static extern IntPtr VirtualAllocEx(IntPtr proc, IntPtr addr, UIntPtr size, uint type, uint protect);
    [DllImport("kernel32.dll")]
    private static extern bool VirtualFreeEx(IntPtr proc, IntPtr addr, UIntPtr size, uint type);
    [DllImport("kernel32.dll")]
    private static extern bool WriteProcessMemory(IntPtr proc, IntPtr addr, ref LVITEM buffer, UIntPtr size, out UIntPtr written);
    [DllImport("kernel32.dll")]
    private static extern bool WriteBytes(IntPtr proc, IntPtr addr, byte[] buffer, UIntPtr size, out UIntPtr written);
    [DllImport("kernel32.dll")]
    private static extern bool ReadProcessMemory(IntPtr proc, IntPtr addr, byte[] buffer, UIntPtr size, out UIntPtr read);
    [DllImport("user32.dll")] private static extern bool SystemParametersInfo(uint action, uint param, out RECT rect, uint winini);
    [DllImport("user32.dll")] private static extern bool RedrawWindow(IntPtr hWnd, IntPtr lprcUpdate, IntPtr hrgnUpdate, uint flags);
    [DllImport("user32.dll")] private static extern bool UpdateWindow(IntPtr hWnd);
    [DllImport("shell32.dll")] private static extern void SHChangeNotify(int eventId, uint flags, IntPtr item1, IntPtr item2);

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int left, top, right, bottom; }

    [StructLayout(LayoutKind.Sequential)]
    private struct LVITEM {
        public uint mask;
        public int iItem;
        public int iSubItem;
        public uint state;
        public uint stateMask;
        public IntPtr pszText;
        public int cchTextMax;
        public int iImage;
        public IntPtr lParam;
        public int iIndent;
        public int iGroupId;
        public uint cColumns;
        public IntPtr puColumns;
        public IntPtr piColFmt;
        public int iGroup;
    }

    private const int LVM_GETITEMCOUNT = 0x1004;
    private const int LVM_SETITEMPOSITION = 0x100F;
    private const int LVM_ARRANGE = 0x1016;
    private const int LVM_GETITEMPOSITION = 0x1010;
    private const int LVM_GETITEMSPACING = 0x1033;
    private const int LVM_GETITEMTEXTW = 0x1073;
    private const uint PROCESS_VM_OPERATION = 0x0008;
    private const uint PROCESS_VM_READ = 0x0010;
    private const uint PROCESS_VM_WRITE = 0x0020;

    private static string Cls(IntPtr h) {
        StringBuilder sb = new StringBuilder(256);
        GetClassName(h, sb, 256);
        return sb.ToString();
    }

    private static IntPtr FindTop(string cls) {
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate(IntPtr h, IntPtr l) {
            if (Cls(h) == cls) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    private static IntPtr DesktopList() {
        IntPtr progman = FindTop("Progman");
        if (progman == IntPtr.Zero) return IntPtr.Zero;
        IntPtr def = FindWindowEx(progman, IntPtr.Zero, "SHELLDLL_DefView", null);
        if (def == IntPtr.Zero) return IntPtr.Zero;
        return FindWindowEx(def, IntPtr.Zero, "SysListView32", null);
    }

    public static void DpiAware() { SetProcessDPIAware(); }

    public static int ItemCount() {
        IntPtr lv = DesktopList();
        if (lv == IntPtr.Zero) return -1;
        return (int)SendMessage(lv, LVM_GETITEMCOUNT, IntPtr.Zero, IntPtr.Zero);
    }

    // Returns "cx,cy,originX,originY,workW,workH,autoArrange,workLeft,workTop"
    public static string GridInfo() {
        IntPtr lv = DesktopList();
        if (lv == IntPtr.Zero) return "";
        int spacing = (int)SendMessage(lv, LVM_GETITEMSPACING, IntPtr.Zero, IntPtr.Zero);
        int cx = spacing & 0xFFFF;
        int cy = (spacing >> 16) & 0xFFFF;
        if (cx < 40) cx = 90;
        if (cy < 40) cy = 90;

        RECT wa = new RECT();
        int workL = 0, workT = 0, workW = 0, workH = 0;
        if (SystemParametersInfo(0x0030, 0, out wa, 0)) {
            workL = wa.left; workT = wa.top;
            workW = wa.right - wa.left; workH = wa.bottom - wa.top;
        }
        if (workW <= 0) workW = GetSystemMetrics(16);
        if (workH <= 0) workH = GetSystemMetrics(17);
        if (workW <= 0) workW = GetSystemMetrics(0);
        if (workH <= 0) workH = GetSystemMetrics(1);

        int margin = 16;
        int ox = workL + margin;
        int oy = workT + margin;

        long style = GetWindowLongPtr(lv, -16).ToInt64();
        int autoArrange = (style & 0x0100) != 0 ? 1 : 0;
        return cx + "," + cy + "," + ox + "," + oy + "," + workW + "," + workH + "," + autoArrange + "," + workL + "," + workT;
    }

    public static string[] Names() {
        IntPtr lv = DesktopList();
        if (lv == IntPtr.Zero) return null;
        int count = (int)SendMessage(lv, LVM_GETITEMCOUNT, IntPtr.Zero, IntPtr.Zero);
        if (count <= 0) return new string[0];

        uint pid;
        GetWindowThreadProcessId(lv, out pid);
        IntPtr proc = OpenProcess(PROCESS_VM_OPERATION | PROCESS_VM_READ | PROCESS_VM_WRITE, false, pid);
        if (proc == IntPtr.Zero) return null;

        IntPtr remote = VirtualAllocEx(proc, IntPtr.Zero, (UIntPtr)4096, 0x3000, 0x04);
        if (remote == IntPtr.Zero) { CloseHandle(proc); return null; }

        string[] names = new string[count];
        int structSize = Marshal.SizeOf(typeof(LVITEM));
        int bufOffset = 1024;
        byte[] buffer = new byte[540];

        for (int i = 0; i < count; i++) {
            LVITEM item = new LVITEM();
            item.iItem = i;
            item.iSubItem = 0;
            item.pszText = new IntPtr(remote.ToInt64() + bufOffset);
            item.cchTextMax = 260;
            UIntPtr written;
            if (!WriteProcessMemory(proc, remote, ref item, (UIntPtr)structSize, out written)) { names[i] = ""; continue; }
            SendMessage(lv, LVM_GETITEMTEXTW, (IntPtr)i, remote);
            UIntPtr read;
            Array.Clear(buffer, 0, buffer.Length);
            if (ReadProcessMemory(proc, new IntPtr(remote.ToInt64() + bufOffset), buffer, (UIntPtr)buffer.Length, out read)) {
                string s = Encoding.Unicode.GetString(buffer);
                int z = s.IndexOf('\0');
                names[i] = z >= 0 ? s.Substring(0, z) : s;
            } else {
                names[i] = "";
            }
        }

        VirtualFreeEx(proc, remote, UIntPtr.Zero, 0x8000);
        CloseHandle(proc);
        return names;
    }

    public static bool SetPos(int index, int x, int y) {
        IntPtr lv = DesktopList();
        if (lv == IntPtr.Zero) return false;
        IntPtr packed = (IntPtr)((y << 16) | (x & 0xFFFF));
        SendMessage(lv, LVM_SETITEMPOSITION, (IntPtr)index, packed);
        return true;
    }

    public static int SnapToGrid() {
        IntPtr lv = DesktopList();
        if (lv == IntPtr.Zero) return -1;
        SendMessage(lv, LVM_ARRANGE, (IntPtr)5, IntPtr.Zero);
        return 1;
    }

    public static void RefreshDesktop() {
        IntPtr lv = DesktopList();
        if (lv != IntPtr.Zero) {
            RedrawWindow(lv, IntPtr.Zero, IntPtr.Zero, 0x0001 | 0x0080 | 0x0100);
            UpdateWindow(lv);
        }
        SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero);
    }
}
"@

[DeskZones]::DpiAware() | Out-Null

function U([int[]]$codes) { return -join ($codes | ForEach-Object { [char]$_ }) }
$script:NAME = @{
    app     = (U @(0x5E94,0x7528))
    folder  = (U @(0x6587,0x4EF6,0x5939)) + ' / ' + (U @(0x538B,0x7F29,0x5B89,0x88C5))
    doc     = (U @(0x6587,0x6863))
    media   = (U @(0x5A92,0x4F53))
    other   = (U @(0x5176,0x4ED6))
}

$imgExt = @('.png','.jpg','.jpeg','.gif','.bmp','.webp','.svg','.ico','.heic','.tif','.tiff')
$mediaExt = @('.mp4','.mkv','.avi','.mov','.wmv','.flv','.mp3','.wav','.flac','.m4a','.aac','.wma','.ogg')
$docExt = @('.doc','.docx','.xls','.xlsx','.ppt','.pptx','.pdf','.txt','.md','.csv','.rtf','.wps','.et','.dps')
$zipExt = @('.zip','.rar','.7z','.tar','.gz','.bz2')
$insExt = @('.exe','.msi','.bat','.cmd','.ps1')

function Get-DesktopRoots {
    $roots = @()
    if ($DesktopOverride -and (Test-Path -LiteralPath $DesktopOverride)) {
        $roots += $DesktopOverride
    } else {
        $roots += [Environment]::GetFolderPath('Desktop')
        $roots += [Environment]::GetFolderPath('CommonDesktopDirectory')
    }
    return $roots
}

function Get-Category([System.IO.FileSystemInfo]$item) {
    if ($item.PSIsContainer) { return 'folder' }
    $ext = $item.Extension.ToLowerInvariant()
    if ($ext -eq '.lnk' -or $ext -eq '.url') { return 'app' }
    if ($ext -in $insExt) { return 'folder' }
    if ($ext -in $zipExt) { return 'folder' }
    if ($ext -in $imgExt) { return 'media' }
    if ($ext -in $mediaExt) { return 'media' }
    if ($ext -in $docExt) { return 'doc' }
    return 'other'
}

function Get-Lookup {
    $lookup = @{}
    foreach ($root in (Get-DesktopRoots)) {
        if (-not $root -or -not (Test-Path -LiteralPath $root)) { continue }
        foreach ($item in (Get-ChildItem -LiteralPath $root -Force -ErrorAction SilentlyContinue)) {
            if ($item.Name -eq 'desktop.ini' -or $item.Name -eq 'thumbs.db') { continue }
            $cat = Get-Category $item
            $lookup[$item.Name.ToLowerInvariant()] = $cat
            $base = [IO.Path]::GetFileNameWithoutExtension($item.Name).ToLowerInvariant()
            if ($base -and -not $lookup.ContainsKey($base)) { $lookup[$base] = $cat }
        }
    }
    return $lookup
}

$virtualNames = @(
    (U @(0x6B64,0x7535,0x8111)),
    (U @(0x56DE,0x6536,0x7AD9)),
    (U @(0x7F51,0x7EDC)),
    (U @(0x63A7,0x5236,0x9762,0x677F)),
    (U @(0x7528,0x6237,0x6587,0x4EF6,0x5939)),
    'Administrator',
    (U @(0x684C,0x9762)),
    (U @(0x6587,0x6863)),
    (U @(0x4E0B,0x8F7D)),
    (U @(0x56FE,0x7247)),
    (U @(0x97F3,0x4E50)),
    (U @(0x89C6,0x9891)),
    'OneDrive'
)

function Get-Snapshot {
    $names = [DeskZones]::Names()
    if ($null -eq $names) { return @{ ok = $false; error = 'no-desktop' } }
    $lookup = Get-Lookup
    $virtual = @{}
    foreach ($n in $virtualNames) { $virtual[$n.ToLowerInvariant()] = $true }
    $zones = [ordered]@{
        app     = @()
        folder  = @()
        doc     = @()
        media   = @()
        other   = @()
    }
    for ($i = 0; $i -lt $names.Count; $i++) {
        $name = $names[$i]
        $lowName = $name.ToLowerInvariant()
        $isSystemIcon = $virtual.ContainsKey($lowName)
        $key = $null
        if ($lookup.ContainsKey($lowName)) {
            $key = $lookup[$lowName]
        } elseif ($isSystemIcon) {
            $key = 'app'
        } else {
            $key = 'other'
        }
        if (-not $zones.Contains($key)) { $key = 'other' }
        $zones[$key] += [pscustomobject]@{ index = $i; name = $name; system = $isSystemIcon }
    }
    return @{
        ok = $true
        total = $names.Count
        zones = $zones
        grid = [DeskZones]::GridInfo()
    }
}

function Get-ZoneSummary($snapshot) {
    $out = @()
    foreach ($key in (Get-ZoneOrder)) {
        $label = $script:NAME[$key]
        if (-not $label) { $label = $key }
        $out += [pscustomobject]@{ key = $key; label = $label; count = @($snapshot.zones[$key]).Count }
    }
    return $out
}

function Get-ZoneOrder {
    $valid = @('app','folder','doc','media','other')
    $order = @()
    try {
        if (Test-Path -LiteralPath $script:zonesOrderPath) {
            $j = Get-Content -LiteralPath $script:zonesOrderPath -Raw | ConvertFrom-Json
            if ($j.order) {
                foreach ($k in @($j.order)) {
                    $ks = [string]$k
                    if (($valid -contains $ks) -and ($order -notcontains $ks)) { $order += $ks }
                }
            }
        }
    } catch { }
    foreach ($k in $valid) { if ($order -notcontains $k) { $order += $k } }
    return $order
}

function Save-ZoneOrder([string[]]$order) {
    $valid = @('app','folder','doc','media','other')
    $clean = @()
    foreach ($k in $order) {
        $ks = [string]$k
        if (($valid -contains $ks) -and ($clean -notcontains $ks)) { $clean += $ks }
    }
    foreach ($k in $valid) { if ($clean -notcontains $k) { $clean += $k } }
    if ($clean.Count -ne $valid.Count) { return $false }
    $dir = Split-Path -Parent $script:zonesOrderPath
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $json = ([pscustomobject]@{ order = $clean } | ConvertTo-Json -Compress)
    [IO.File]::WriteAllText($script:zonesOrderPath, $json, [Text.Encoding]::UTF8)
    return $true
}

function Sort-DesktopName([string]$name) {
    if ($null -eq $name) { return '' }
    return [regex]::Replace($name.ToLowerInvariant(), '\d+', { param($m) $m.Value.PadLeft(10, '0') })
}

function Invoke-Arrange {
    $snapshot = Get-Snapshot
    if (-not $snapshot.ok) { return @{ ok = $false; error = $snapshot.error } }
    if (-not $snapshot.grid) { return @{ ok = $false; error = 'no-grid' } }

    $parts = $snapshot.grid.Split(',')
    $cx = [int]$parts[0]; $cy = [int]$parts[1]
    $ox = [int]$parts[2]; $oy = [int]$parts[3]
    $workW = [int]$parts[4]; $workH = [int]$parts[5]
    $auto = [int]$parts[6]
    $workL = if ($parts.Length -gt 7) { [int]$parts[7] } else { 0 }
    $workT = if ($parts.Length -gt 8) { [int]$parts[8] } else { 0 }
    if ($auto -eq 1) { return @{ ok = $false; error = 'auto-arrange' } }

    $padLeft = $ox - $workL
    $padTop = $oy - $workT
    $rows = [Math]::Max(1, [int][Math]::Floor(($workH - $padTop) / $cy))
    $cols = [Math]::Max(1, [int][Math]::Floor(($workW - $padLeft) / $cx))

    $order = @(Get-ZoneOrder)
    $groups = @()
    $total = 0
    foreach ($key in $order) {
        $items = @($snapshot.zones[$key])
        if ($items.Count -eq 0) { continue }
        # System icons come first inside the App zone so they sit at the very top-left corner.
        $sorted = @($items | Sort-Object @{ Expression = { if ($_.system) { 0 } else { 1 } } }, @{ Expression = { Sort-DesktopName $_.name } })
        $groups += [pscustomobject]@{ key = $key; items = $sorted }
        $total += $sorted.Count
    }
    if ($total -eq 0) { return @{ ok = $true; placed = 0; rows = $rows; cols = $cols; usedCols = 0; compact = $false; zones = @() } }

    $capacity = $rows * $cols
    if ($total -gt $capacity) {
        return @{ ok = $false; error = 'too-many'; total = $total; capacity = $capacity }
    }

    # All zones sit directly next to each other with no empty columns in between,
    # starting flush against the left side of the desktop grid.
    $needCols = 0
    foreach ($g in $groups) { $needCols += [int][Math]::Ceiling($g.items.Count / $rows) }
    $separated = ($needCols -le $cols)

    $targets = @()
    $usedCols = 0
    if ($separated) {
        $usedCols = $needCols
        $startCol = 0
        $col = $startCol
        for ($gi = 0; $gi -lt $groups.Count; $gi++) {
            $g = $groups[$gi]
            $n = 0
            foreach ($it in $g.items) {
                $c = [int][Math]::Floor($n / $rows)
                $r = $n % $rows
                $targets += [pscustomobject]@{ index = $it.index; key = $g.key; x = $ox + ($col + $c) * $cx; y = $oy + $r * $cy }
                $n++
            }
            $gcols = [int][Math]::Ceiling($g.items.Count / $rows)
            $col += $gcols
        }
    } else {
        $col = 0; $row = 0
        foreach ($g in $groups) {
            foreach ($it in $g.items) {
                $targets += [pscustomobject]@{ index = $it.index; key = $g.key; x = $ox + $col * $cx; y = $oy + $row * $cy }
                $row++
                if ($row -ge $rows) { $row = 0; $col++ }
            }
        }
        $usedCols = $col + $(if ($row -gt 0) { 1 } else { 0 })
    }

    $placed = 0
    foreach ($t in $targets) {
        if ([DeskZones]::SetPos($t.index, $t.x, $t.y)) { $placed++ }
    }
    [DeskZones]::RefreshDesktop()

    $zoneInfo = @()
    foreach ($g in $groups) {
        $zoneInfo += [pscustomobject]@{ key = $g.key; placed = @($targets | Where-Object { $_.key -eq $g.key }).Count }
    }
    return @{ ok = $true; placed = $placed; rows = $rows; cols = $cols; usedCols = $usedCols; compact = (-not $separated); zones = $zoneInfo }
}

function Get-StatusText([int]$code) {
    switch ($code) {
        200 { return 'OK' }
        400 { return 'Bad Request' }
        401 { return 'Unauthorized' }
        404 { return 'Not Found' }
        default { return 'OK' }
    }
}

function Send-Response($stream, [int]$code, [string]$json) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($json)
    $head = 'HTTP/1.1 ' + $code + ' ' + (Get-StatusText $code) + "`r`n" +
            "Content-Type: application/json; charset=utf-8`r`n" +
            "Content-Length: $($bytes.Length)`r`n" +
            "Cache-Control: no-store`r`n" +
            "Access-Control-Allow-Origin: *`r`n" +
            "Access-Control-Allow-Headers: X-Token, Content-Type`r`n" +
            "Access-Control-Allow-Methods: GET, POST, OPTIONS`r`n" +
            "Connection: close`r`n`r`n"
    $hb = [Text.Encoding]::ASCII.GetBytes($head)
    $stream.Write($hb, 0, $hb.Length)
    if ($bytes.Length -gt 0) { $stream.Write($bytes, 0, $bytes.Length) }
    $stream.Flush()
}

function Get-PinEnabledSetting {
    try {
        if (Test-Path -LiteralPath $script:pinSettingsPath) {
            $j = Get-Content -LiteralPath $script:pinSettingsPath -Raw | ConvertFrom-Json
            if ($null -ne $j.enabled) { return [bool]$j.enabled }
        }
    } catch { }
    return $true
}

function Save-PinEnabledSetting([bool]$enabled) {
    $dir = Split-Path -Parent $script:pinSettingsPath
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $json = ([pscustomobject]@{ enabled = $enabled } | ConvertTo-Json -Compress)
    [IO.File]::WriteAllText($script:pinSettingsPath, $json, [Text.Encoding]::UTF8)
}

function Handle-Request($stream) {
    $reader = New-Object System.IO.StreamReader($stream, [Text.Encoding]::UTF8, $false, 8192, $true)
    $line = $reader.ReadLine()
    if ([string]::IsNullOrWhiteSpace($line)) { return }
    $parts = $line.Split(' ')
    if ($parts.Length -lt 2) { return }
    $method = $parts[0].ToUpperInvariant()
    $rawPath = $parts[1]
    $path = $rawPath
    $query = ''
    if ($rawPath.Contains('?')) {
        $path = $rawPath.Substring(0, $rawPath.IndexOf('?'))
        $query = $rawPath.Substring($rawPath.IndexOf('?') + 1)
    }

    $headers = @{}
    while ($true) {
        $h = $reader.ReadLine()
        if ($null -eq $h -or $h -eq '') { break }
        $i = $h.IndexOf(':')
        if ($i -gt 0) { $headers[$h.Substring(0, $i).Trim().ToLowerInvariant()] = $h.Substring($i + 1).Trim() }
    }

    $len = 0
    if ($headers.ContainsKey('content-length')) { $len = [int]$headers['content-length'] }
    $bodyText = ''
    if ($len -gt 0) {
        $chars = New-Object char[] $len
        $read = 0
        while ($read -lt $len) {
            $n = $reader.Read($chars, $read, $len - $read)
            if ($n -le 0) { break }
            $read += $n
        }
        if ($read -gt 0) { $bodyText = -join $chars[0..($read - 1)] }
    }

    if ($method -eq 'OPTIONS') { Send-Response $stream 200 '{"ok":true}'; return }

    $given = $headers['x-token']
    if (-not $given) {
        foreach ($pair in $query.Split('&')) {
            if ($pair -like 'token=*') { $given = [Uri]::UnescapeDataString($pair.Substring(6)) }
        }
    }
    if ($Token -and $given -ne $Token) {
        Send-Response $stream 401 '{"ok":false,"error":"unauthorized"}'
        return
    }

    try {
        if ($path -eq '/api/ping') {
            Write-Log 'ping ok'
            Send-Response $stream 200 ('{"ok":true,"port":' + $Port + '}')
        }

        elseif ($path -eq '/api/desktop/zones') {
            $snap = Get-Snapshot
            if (-not $snap.ok) {
                Send-Response $stream 200 ('{"ok":false,"error":"' + $snap.error + '"}')
            } else {
                $payload = [pscustomobject]@{
                    ok = $true
                    total = $snap.total
                    zones = (Get-ZoneSummary $snap)
                    grid = $snap.grid
                }
                Send-Response $stream 200 ($payload | ConvertTo-Json -Compress -Depth 5)
            }
        }
        elseif ($path -eq '/api/desktop/arrange') {
            Send-Response $stream 200 ((Invoke-Arrange) | ConvertTo-Json -Compress -Depth 5)
        }
        elseif ($path -eq '/api/desktop/snap') {
            $r = [DeskZones]::SnapToGrid()
            if ($r -lt 0) { Send-Response $stream 200 '{"ok":false,"error":"desktop-not-found"}' }
            else { [DeskZones]::RefreshDesktop(); Send-Response $stream 200 '{"ok":true}' }
        }
        elseif ($path -eq '/api/desktop/order' -and $method -eq 'POST') {
            try {
                $req = $bodyText | ConvertFrom-Json
                $orderIn = @($req.order | ForEach-Object { [string]$_ })
                $valid = @('app','folder','doc','media','other')
                $okOrder = ($orderIn.Count -eq $valid.Count)
                if ($okOrder) {
                    foreach ($k in $valid) { if ($orderIn -notcontains $k) { $okOrder = $false; break } }
                }
                if (-not $okOrder) {
                    Send-Response $stream 400 '{"ok":false,"error":"bad-order"}'
                    return
                }
                [void](Save-ZoneOrder $orderIn)
                $payload = [pscustomobject]@{ ok = $true; order = @(Get-ZoneOrder) }
                Send-Response $stream 200 ($payload | ConvertTo-Json -Compress)
            } catch {
                Send-Response $stream 400 '{"ok":false,"error":"bad-request"}'
            }
        }
        elseif ($path -eq '/api/settings' -and $method -eq 'GET') {
            $en = Get-PinEnabledSetting
            $payload = [pscustomobject]@{ ok = $true; pin = $en }
            Send-Response $stream 200 ($payload | ConvertTo-Json -Compress)
        }
        elseif ($path -eq '/api/settings/pin' -and $method -eq 'POST') {
            try {
                $req = $bodyText | ConvertFrom-Json
                $en = $true
                if ($null -ne $req.enabled) { $en = [bool]$req.enabled }
            } catch {
                Send-Response $stream 400 '{"ok":false,"error":"bad-request"}'
                return
            }
            try {
                Save-PinEnabledSetting $en
                $payload = [pscustomobject]@{ ok = $true; pin = $en }
                Send-Response $stream 200 ($payload | ConvertTo-Json -Compress)
            } catch {
                Write-Log ('save settings error: ' + $_.Exception.Message)
                Send-Response $stream 500 '{"ok":false,"error":"write-failed"}'
            }
        }
        elseif ($path -eq '/api/shutdown') {
            Send-Response $stream 200 '{"ok":true}'
            $script:stop = $true
        }
        else {
            Send-Response $stream 404 '{"ok":false,"error":"not-found"}'
        }
    } catch {
        Write-Log ('request error: ' + $_.Exception.Message)
        try { Send-Response $stream 500 '{"ok":false,"error":"server"}' } catch { }
    }
}

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
$listener.Start()
Write-Log "helper started on port $Port"
$last = Get-Date

try {
    while (-not $script:stop) {
        if ($listener.Pending()) {
            $client = $listener.AcceptTcpClient()
            try {
                $client.ReceiveTimeout = 5000
                $client.SendTimeout = 5000
                $stream = $client.GetStream()
                Handle-Request $stream
            } catch {
                Write-Log ('client error: ' + $_.Exception.Message)
            } finally {
                try { $client.Close() } catch { }
            }
            $last = Get-Date
        } else {
            Start-Sleep -Milliseconds 120
            if (((Get-Date) - $last).TotalHours -gt 12) { break }
        }
    }
} finally {
    try { $listener.Stop() } catch { }
    Write-Log 'helper stopped'
}
