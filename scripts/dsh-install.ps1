$ErrorActionPreference = 'Stop'

# 智能定位：本机优先用已装好的 mcu\Telephone 那份；新电脑上则装进文件夹内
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

Write-Host '=============================================='
Write-Host '        DeepSeek Harness 一键安装'
Write-Host '=============================================='
Write-Host ''

# ===== 检查必备软件 =====
foreach ($tool in 'git', 'node', 'pnpm') {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        Write-Host "[错误] 未检测到 $tool 。" -ForegroundColor Red
        if ($tool -eq 'git') { Write-Host '       请先安装：https://git-scm.com/download/win' }
        elseif ($tool -eq 'node') { Write-Host '       请先安装：https://nodejs.org/' }
        elseif ($tool -eq 'pnpm') { Write-Host '       请先执行：npm install -g pnpm' }
        exit 1
    }
}
Write-Host 'git / node / pnpm 检查通过。'
Write-Host ''

# ===== 第 1 步：准备代码（没有就克隆） =====
if (Test-Path (Join-Path $harnessDir 'package.json')) {
    Write-Host '[1/3] 已找到 deepseek-harness，跳过下载。'
}
else {
    Write-Host '[1/3] 正在下载 deepseek-harness ...'
    New-Item -ItemType Directory -Force -Path $harnessDir | Out-Null
    git clone https://github.com/deepseek-ai/deepseek-harness.git $harnessDir
    if ($LASTEXITCODE -ne 0) {
        Write-Host '[错误] 下载失败，请检查网络后重试。' -ForegroundColor Red
        exit 1
    }
}

Set-Location $harnessDir

# ===== 第 2 步：安装依赖 =====
Write-Host '[2/3] 正在安装依赖（pnpm install）...'
pnpm install
if ($LASTEXITCODE -ne 0) {
    Write-Host '[错误] 依赖安装失败。' -ForegroundColor Red
    exit 1
}

# ===== 第 3 步：构建 =====
Write-Host '[3/3] 正在构建（pnpm run build）...'
pnpm run build
if ($LASTEXITCODE -ne 0) {
    Write-Host '[错误] 构建失败。' -ForegroundColor Red
    exit 1
}

Write-Host ''
Write-Host '=============================================='
Write-Host '     安装完成！'
Write-Host '     以后双击本文件夹里的「DeepSeek Harness 一键启动.bat」'
Write-Host '     就会自动打开使用页面。'
Write-Host '=============================================='
