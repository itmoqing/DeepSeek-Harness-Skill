param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Message,
    [string]$SessionId,
    [string]$Workspace,
    [switch]$Wait,
    [int]$TimeoutSec = 300,
    [int]$Port = 0
)

$ErrorActionPreference = 'Stop'
# 输出按 UTF-8，避免中文乱码
$OutputEncoding = [System.Text.Encoding]::UTF8
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

# 自动探测 Harness 服务地址：优先指定/默认端口，找不到就扫描本机监听端口
function Find-HarnessBase {
    param([int]$PreferPort)
    $candidates = @()
    if ($PreferPort -gt 0) { $candidates += "http://127.0.0.1:$PreferPort" }
    $candidates += 'http://127.0.0.1:3080'
    try {
        $ports = netstat -ano | Select-String '127\.0\.0\.1:(\d+)\s+\S+\s+LISTENING' |
            ForEach-Object { ($_ -replace '.*127\.0\.0\.1:(\d+).*', '$1') } |
            Sort-Object { [int]$_ } -Unique
        foreach ($p in $ports) { $candidates += "http://127.0.0.1:$p" }
    } catch {}
    foreach ($c in ($candidates | Select-Object -Unique)) {
        try {
            $probe = @{ type = 'client-request'; rpcId = 'probe'; method = 'session.list'; payload = @{} } | ConvertTo-Json -Depth 4
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($probe)
            $r = Invoke-WebRequest -Uri "$c/api/session.list" -Method Post -ContentType 'application/json; charset=utf-8' -Body $bytes -UseBasicParsing -TimeoutSec 2
            $raw = [System.Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray())
            if ($raw -match '"server-response"') { return $c }
        } catch {}
    }
    return $null
}

$base = Find-HarnessBase -PreferPort $Port
if (-not $base) {
    Write-Host '[错误] 找不到 DeepSeek Harness 服务（网页）在运行。请先打开 DeepSeek Harness 页面。' -ForegroundColor Red
    exit 1
}
Write-Host "已连接: $base"

function Invoke-Rpc {
    param([string]$Method, $Payload)
    $body = @{
        type    = 'client-request'
        rpcId   = 'codex-bridge-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        method  = $Method
        payload = $Payload
    } | ConvertTo-Json -Depth 8
    # 请求体按 UTF-8 字节发送，保证中文不乱码
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($body)
    $r = Invoke-WebRequest -Uri "$base/api/$Method" -Method Post -ContentType 'application/json; charset=utf-8' -Body $bytes -UseBasicParsing -TimeoutSec 30
    # 响应按 UTF-8 解码
    $raw = $r.RawContentStream.ToArray()
    $content = [System.Text.Encoding]::UTF8.GetString($raw)
    return ($content | ConvertFrom-Json).result
}

# ===== 解析目标会话 =====
if (-not $SessionId) {
    $sessionsRoot = Join-Path $env:USERPROFILE '.dsh\sessions'
    $desktop = Join-Path $env:USERPROFILE 'Desktop'
    $workspaceDir = $null
    $cwdForCreate = $null

    if ($Workspace) {
        if ($Workspace -match '[\\/:]') {
            # 是路径：先规范化（解析 ..\、去掉尾随分隔符），再编码成会话目录名
            try { $Workspace = [System.IO.Path]::GetFullPath($Workspace).TrimEnd('\', '/') } catch {}
            $folderName = '--' + ($Workspace -replace '[^A-Za-z0-9]+', '-') + '--'
            $candidate = Join-Path $sessionsRoot $folderName
            if (Test-Path $candidate) { $workspaceDir = $candidate }
            else {
                # 该路径还没有任何会话：自动创建工作区
                $cwdForCreate = $Workspace
                New-Item -ItemType Directory -Force -Path $cwdForCreate | Out-Null
                Write-Host "工作区 '$cwdForCreate' 还没有会话，将自动创建。"
            }
        }
        else {
            # 关键字：匹配现有工作区目录名
            $match = Get-ChildItem $sessionsRoot -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -like "*$Workspace*" } |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if (-not $match) {
                Write-Host "[错误] 找不到工作区 '$Workspace'。请用完整路径，例如 -Workspace '$desktop\mcu\Telephone'。" -ForegroundColor Red
                exit 1
            }
            $workspaceDir = $match.FullName
        }
    }
    else {
        # 默认：当前用户的桌面工作区
        $desktopFolder = '--' + ($desktop -replace '[^A-Za-z0-9]+', '-') + '--'
        $workspaceDir = Join-Path $sessionsRoot $desktopFolder
        if (-not (Test-Path $workspaceDir)) { $workspaceDir = $null }
    }

    $latest = $null
    if ($workspaceDir) {
        $latest = Get-ChildItem $workspaceDir -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like 'session-*' } |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
    }

    if ($latest) {
        $SessionId = $latest.Name
        Write-Host "目标会话: $SessionId （工作区: $(Split-Path $workspaceDir -Leaf)）"
    }
    else {
        # 该工作区还没有会话：新建一个（工作区自动创建）
        if (-not $cwdForCreate) { $cwdForCreate = $desktop }
        $res = Invoke-Rpc 'session.create' @{ cwd = $cwdForCreate }
        if (-not $res.ok) {
            Write-Host "[错误] 新建会话失败: $(($res.error | ConvertTo-Json -Compress))" -ForegroundColor Red
            exit 1
        }
        $SessionId = $res.value.sessionId
        Write-Host "已新建会话: $SessionId （工作区: $cwdForCreate）"
    }
}

# ===== 发送消息 =====
$res = Invoke-Rpc 'session.prompt' @{
    sessionId = $SessionId
    mode      = 'queue'
    content   = @(@{ type = 'text'; text = $Message })
}
if (-not $res.ok) {
    Write-Host "[错误] 发送失败: $(($res.error | ConvertTo-Json -Compress))" -ForegroundColor Red
    exit 1
}
Write-Host "已发送到会话: $SessionId"

# ===== 可选：等待并读取页面智能体的回复 =====
if ($Wait) {
    Write-Host '等待智能体处理并读取回复...'
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $idle = $false
    do {
        Start-Sleep -Seconds 2
        $list = Invoke-Rpc 'session.list' @{}
        $sess = $list.value.items | Where-Object { $_.sessionId -eq $SessionId } | Select-Object -First 1
        if ($sess) { $idle = -not $sess.running }
    } while (-not $idle -and (Get-Date) -lt $deadline)

    if (-not $idle) {
        Write-Host "[超时] $TimeoutSec 秒内智能体未处理完（可能任务较长，可加大 -TimeoutSec）。" -ForegroundColor Yellow
        exit 1
    }

    $hist = Invoke-Rpc 'session.history' @{ sessionId = $SessionId; maxMessages = 50 }
    $reply = ''
    foreach ($ev in $hist.value.events) {
        if ($ev.event.type -eq 'assistant/message') {
            $msg = $ev.event.data.message
            $reply = ($msg.content | Where-Object { $_.type -eq 'text' } | ForEach-Object { $_.text }) -join ''
        }
    }
    Write-Host '===== 页面智能体的回复 ====='
    Write-Host $reply
}
