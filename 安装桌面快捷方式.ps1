# ============================================================
#  RemindMe · 一键安装脚本
#  双击运行：在桌面创建「RemindMe」快捷方式，并可选择开机自启。
#  所有文件必须保持在同一文件夹内，不要单独移动 index.html。
# ============================================================
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$vbs  = Join-Path $here '启动 RemindMe.vbs'
$ico  = Join-Path $here 'RemindMe.ico'
if (-not (Test-Path $ico)) { $ico = Join-Path $here 'RemindMe-icon.ico' }
if (-not (Test-Path $ico)) { $ico = Join-Path $here 'todo.ico' }

# 把图标复制到固定的本地目录，快捷方式永远指向这里：即使移动应用文件夹或系统图标缓存异常也能稳定显示。
$stableDir = Join-Path $env:LOCALAPPDATA 'DeskTodo'
$stableIco = Join-Path $stableDir 'RemindMe.ico'
if ($ico -and (Test-Path -LiteralPath $ico)) {
    New-Item -ItemType Directory -Force -Path $stableDir | Out-Null
    Copy-Item -LiteralPath $ico -Destination $stableIco -Force
    $ico = $stableIco
}

if (-not (Test-Path $vbs)) {
    Write-Host ''
    Write-Host '未找到「启动 RemindMe.vbs」。' -ForegroundColor Red
    Write-Host '请把整个文件夹原样拷到目标电脑，再运行本脚本。' -ForegroundColor Red
    Write-Host ''
    Read-Host '按回车退出'
    exit 1
}

$hasBrowser = @(
    (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'),
    (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
    (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'),
    (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
    (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')
) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1

if (-not $hasBrowser) {
    Write-Host ''
    Write-Host '未检测到 Microsoft Edge 或 Google Chrome。' -ForegroundColor Yellow
    Write-Host '应用需要一个浏览器内核来显示界面，请先安装 Edge 或 Chrome。' -ForegroundColor Yellow
    Write-Host ''
    Read-Host '按回车退出'
    exit 1
}

$desktop = [Environment]::GetFolderPath('Desktop')
$lnkPath = Join-Path $desktop 'RemindMe.lnk'
$ws = New-Object -ComObject WScript.Shell

function New-TodoShortcut([string]$path) {
    $sc = $ws.CreateShortcut($path)
    $sc.TargetPath = 'wscript.exe'
    $sc.Arguments = '"' + $vbs + '"'
    $sc.WorkingDirectory = $here
    $sc.Description = 'RemindMe'
    if ($ico -and (Test-Path $ico)) { $sc.IconLocation = ($ico + ',0') }
    $sc.Save()
}

New-TodoShortcut $lnkPath
Write-Host ''
Write-Host '已创建桌面快捷方式：RemindMe' -ForegroundColor Green

# 通知资源管理器刷新图标，避免刚创建后显示默认图标或空白
try {
    Add-Type @"
using System;
using System.Runtime.InteropServices;
public class RemindMeShellRefresh {
    [DllImport("shell32.dll")] public static extern void SHChangeNotify(int eventId, uint flags, IntPtr item1, IntPtr item2);
}
"@
    [RemindMeShellRefresh]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Process -FilePath 'ie4uinit.exe' -ArgumentList '-show' -WindowStyle Hidden -ErrorAction SilentlyContinue
} catch { }

$choice = Read-Host '是否开机自动启动？(y/n，默认 n)'
if ($choice -eq 'y' -or $choice -eq 'Y') {
    $startup = [Environment]::GetFolderPath('Startup')
    New-TodoShortcut (Join-Path $startup 'RemindMe.lnk')
    Write-Host '已添加开机自启。' -ForegroundColor Green
}

Write-Host ''
Write-Host '完成。双击桌面「RemindMe」即可打开。' -ForegroundColor Green
Write-Host ''
Read-Host '按回车退出'
