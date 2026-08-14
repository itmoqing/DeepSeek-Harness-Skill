$ErrorActionPreference = 'Stop'

# 智能定位：本机优先用已装好的 mcu\Telephone 那份；新电脑上则用文件夹内的 deepseek-harness
function Resolve-HarnessDir {
    $candidates = @(
        (Join-Path $PSScriptRoot '..\..\mcu\Telephone\deepseek-harness'),
        (Join-Path $PSScriptRoot '..\deepseek-harness')
    )
    foreach ($c in $candidates) {
        if (Test-Path (Join-Path $c 'package.json')) { return $c }
    }
    return $candidates[1]
}

$harnessDir = Resolve-HarnessDir
$url = 'http://127.0.0.1:3080'
$port = 3080

function Test-DshListener {
    $m = netstat -ano 2>$null | Select-String ":${port}" | Select-String 'LISTENING'
    return [bool]$m
}

if (-not (Test-Path (Join-Path $harnessDir 'package.json'))) {
    Write-Host '[错误] 没有找到已安装的 deepseek-harness。' -ForegroundColor Red
    Write-Host '       请先双击本文件夹里的「DeepSeek Harness 一键安装.bat」完成安装。'
    exit 1
}

if (Test-DshListener) {
    Write-Host 'DeepSeek Harness 服务已在运行，正在打开页面...'
}
else {
    Write-Host '正在启动 DeepSeek Harness 服务，请稍候...'
    Start-Process -FilePath 'cmd.exe' -ArgumentList '/k', 'title DeepSeek Harness 服务 && pnpm dsh web' -WorkingDirectory $harnessDir
    $ready = $false
    for ($i = 0; $i -lt 90; $i++) {
        Start-Sleep -Seconds 1
        if (Test-DshListener) {
            $ready = $true
            break
        }
    }
    if (-not $ready) {
        Write-Host '[错误] 等待服务启动超时。' -ForegroundColor Red
        Write-Host '       请查看标题为「DeepSeek Harness 服务」的窗口里有没有报错。'
        exit 1
    }
    Write-Host '服务已就绪。'
}

# ===== 优先用 Google Chrome 打开页面（找不到就用系统默认浏览器） =====
$chrome = $null
foreach ($p in @(
    "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
    "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
    "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"
)) {
    if (Test-Path $p) { $chrome = $p; break }
}
if (-not $chrome) {
    try {
        $reg = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe' -ErrorAction SilentlyContinue
        if ($reg -and $reg.'(default)') { $chrome = $reg.'(default)' }
    }
    catch {}
}

if ($env:DSH_NO_BROWSER -eq '1') {
    if ($chrome) { Write-Host '[测试模式] 服务已就绪，将用 Google Chrome 打开页面（已跳过）。' }
    else { Write-Host '[测试模式] 服务已就绪，未找到 Chrome，将用默认浏览器打开页面（已跳过）。' }
    exit 0
}

if ($chrome) {
    Write-Host '正在用 Google Chrome 打开页面...'
    Start-Process -FilePath $chrome -ArgumentList $url
}
else {
    Write-Host '未找到 Google Chrome，使用系统默认浏览器打开页面...'
    Start-Process $url
}
