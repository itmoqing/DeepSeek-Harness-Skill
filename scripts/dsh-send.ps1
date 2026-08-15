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

# ===== 自动回执：-Wait 取得本次回复后，把带时间戳/会话 ID/完整正文的记录追加进收件箱 =====
function Write-AutoReceipt {
    param(
        [string]$SessionId,
        [string]$Reply
    )
    # 收件箱固定位于 scripts 上一级的 mailbox 目录（随 DSH 文件夹一起拷贝，路径自适应）
    $inboxDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'mailbox'
    $inboxPath = Join-Path $inboxDir '给codex的消息.txt'
    try {
        if (-not (Test-Path $inboxDir)) { New-Item -ItemType Directory -Force -Path $inboxDir | Out-Null }
        $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        $sep = '========================================'
        # 换行用 LF（与现有收件箱一致）；UTF-8 无 BOM，保证中文可读
        $record = "`n$sep`n[$stamp] 来自 DeepSeek 页面智能体的回复（会话: $SessionId）【自动回执】：`n$Reply`n$sep`n"
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        if (-not (Test-Path $inboxPath)) {
            # 收件箱文件不存在时先建立带说明的头部，再追加记录
            $header = "【DeepSeek → codex 收件箱】`n（自动回执由 dsh-send.ps1 的 -Wait 流程生成，UTF-8）`n"
            [System.IO.File]::WriteAllText($inboxPath, $header, $utf8)
        }
        [System.IO.File]::AppendAllText($inboxPath, $record, $utf8)
        Write-Host "[自动回执] 本次回复已追加到收件箱: $inboxPath" -ForegroundColor Green
    }
    catch {
        # 写入失败只告警，绝不掩盖或中断上面已经显示的回复
        Write-Host "[警告] 自动回执写入失败（不影响上面已显示的回复）: $($_.Exception.Message)" -ForegroundColor Yellow
    }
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
# -Wait 时先快照当前历史最大 seq：之后只把 seq 更大的新事件当作"本次调用"产生的回复，
# 保证回执至多一条、且不会把会话历史里的旧回复误当成本次回执。
# $snapshotOk 标记快照是否成功：只有快照成功且找到严格晚于快照的新回复时才允许写自动回执。
$beforeSeq = $null
$snapshotOk = $false
if ($Wait) {
    try {
        $snap = Invoke-Rpc 'session.history' @{ sessionId = $SessionId; maxMessages = 500 }
        $beforeSeq = ($snap.value.events | ForEach-Object { [long]$_.event.seq } | Measure-Object -Maximum).Maximum
        # RPC 成功即快照成功（新会话尚无事件时 $beforeSeq 为 $null，属正常情况）
        $snapshotOk = $true
    }
    catch {
        $beforeSeq = $null
        $snapshotOk = $false
    }
}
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

    $hist = Invoke-Rpc 'session.history' @{ sessionId = $SessionId; maxMessages = 500 }
    $reply = ''
    $foundNewReply = $false
    foreach ($ev in $hist.value.events) {
        # 快照成功时只处理严格晚于快照的新事件；快照失败时不设过滤，仅用于"显示"可用回复
        if ($snapshotOk -and $null -ne $beforeSeq -and [long]$ev.event.seq -le $beforeSeq) { continue }
        if ($ev.event.type -eq 'assistant/message') {
            $msg = $ev.event.data.message
            $reply = ($msg.content | Where-Object { $_.type -eq 'text' } | ForEach-Object { $_.text }) -join ''
            # 快照成功时，能走到这里的事件即证明是本次调用产生的新回复
            if ($snapshotOk) { $foundNewReply = $true }
        }
    }
    Write-Host '===== 页面智能体的回复 ====='
    Write-Host $reply

    # 自动回执（严格规则）：只有 ① 发送前快照成功 且 ② 存在严格大于快照最大 seq 的新 assistant/message
    # 且 ③ 回复正文非空，才允许写入收件箱，且至多一条；否则跳过并给出清晰警告，绝不把历史旧回复写进收件箱。
    if (-not $snapshotOk) {
        if ($reply.Trim().Length -gt 0) {
            Write-Host '[警告] 发送前历史快照失败，无法证明回复是本次新事件，已跳过自动回执（未写入收件箱）。' -ForegroundColor Yellow
        }
        else {
            Write-Host '[警告] 发送前历史快照失败且未取得回复正文，已跳过自动回执。' -ForegroundColor Yellow
        }
    }
    elseif (-not $foundNewReply -or $reply.Trim().Length -eq 0) {
        Write-Host '[警告] 未找到可证明为本次调用产生的新回复正文，已跳过自动回执（未写入收件箱）。' -ForegroundColor Yellow
    }
    else {
        Write-AutoReceipt -SessionId $SessionId -Reply $reply
    }
}
