---
name: deepseek-harness-control
description: 当用户要求让 DeepSeek Harness 页面智能体执行任务（修 bug、写功能、改代码、查问题）时使用。定义 Codex / Claude 与 DeepSeek 智能体的分工协作协议：agent 负责把需求扩展成详细 prompt 下达并独立验收，DeepSeek 负责所有实际修改，通过本地桥脚本和文件信箱双向通信，循环修复直到验收通过。
---

# DeepSeek Harness 控制协议

这台电脑上有一个 DeepSeek Harness 智能体正在网页里运行（页面地址一般是 http://127.0.0.1:3080，脚本会自动探测端口，不用写死）。

## 核心文件（<DSH文件夹> = DeepSeek Harness 文件夹的实际路径，通常在桌面，执行命令前必须确认并替换）

- 发送桥：`<DSH文件夹>\scripts\dsh-send.ps1`（自适应用户名、桌面工作区、服务端口，不需要改脚本；已内置自动回执，见「双向消息协议」）
- 收件箱（DeepSeek → agent）：`<DSH文件夹>\mailbox\给codex的消息.txt`
- 发件箱（agent → DeepSeek）：`<DSH文件夹>\mailbox\codex的回复.txt`
- 用户全局持久规则：`$env:USERPROFILE\.dsh\AGENTS.md`（用 `$env:USERPROFILE` 解析当前用户，不要硬编码用户名；由 Harness 的 agent-instructions 注入每个新会话的 baseline，见「自动初始化反向通道」）

## 自动初始化反向通道（首次启用 skill 时）

首次应用本 skill 时（或检测到以下任一项缺失时），由 DS / 执行 agent 自动完成反向通道初始化，**不要**要求 Codex 或用户每次手工附加「回执请求」：

1. **检查发送桥**：确认 `<DSH文件夹>\scripts\dsh-send.ps1` 存在，且包含 `Write-AutoReceipt` 函数与 `$beforeSeq` / `$snapshotOk` / `$foundNewReply` 的严格 seq 快照门控；缺失则补齐（或提示重装桥脚本）。
2. **检查信箱**：确认 `mailbox\给codex的消息.txt`（收件箱）与 `mailbox\codex的回复.txt`（发件箱）存在；不存在则创建（收件箱先写 UTF-8 头部说明，追加不覆盖）。
3. **检查用户全局规则**：确认 `$env:USERPROFILE\.dsh\AGENTS.md` 存在且包含自动回执协议（收到桥接任务并完成后自动写收件箱；开始任务前先读发件箱；日常对话不写）；缺失则创建，已存在则**幂等更新**——只补齐缺失规则，不重复追加已存在的段落、不覆盖用户已有内容。
4. **确认持久规则生效**：Harness 的 dsh-base → dsh-agent-instructions 会把 `$DSH_HOME/AGENTS.md`（默认 `~/.dsh/AGENTS.md`）注入**每个新会话**的 baseline（"Instructions from: ~/.dsh/AGENTS.md"）。新会话无需任何额外提示即遵守协议；旧会话不会追溯注入（见「新旧会话边界」）。
5. **幂等**：初始化动作本身可重复执行；配置已存在时只做校验/补齐，不产生重复规则或重复回执。

## 角色分工

- agent 主负责「下达任务」：把用户需求扩展成详细、可执行的 prompt（背景、目标、具体步骤、涉及文件、验收指标、注意事项），发给 DeepSeek。
- DeepSeek 主负责「执行修改」：所有实际改动（写代码、改文件、测试、验证）都由它完成。agent 只下达任务，不直接改源码。
- 发送时目标工作区必须用 agent 当前工作目录（`-Workspace "当前工作目录"`），这样 DeepSeek 改的就是当前项目。

## 发送命令

普通结构化任务带 `-Wait` 即可，**无需**在消息里附加「回执请求」等临时提示：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<DSH文件夹>\scripts\dsh-send.ps1" "【任务】【背景】【目标】【具体步骤】【涉及文件】【验收指标】……" -Workspace "当前工作目录" -Wait
```

- `-Wait`：等待 DeepSeek 处理完并把回复带回来；任务大时加大 `-TimeoutSec`（如 600）。`-Wait` 会自动把本次回复作为回执写入收件箱（见「双向消息协议」）。
- 命令显示「已连接」「已发送到会话」即发送成功。

## 双向消息协议

- **桥接层自动回执（可靠兜底，由 dsh-send.ps1 保证）**：`-Wait` 仅在「发送前 session.history 快照成功」且「等待后存在严格大于快照最大 seq 的新 assistant/message」时，以 UTF-8、**追加（不覆盖）**方式写入**至多一条**回执到收件箱，内容含本地时间戳、会话 ID、完整回复正文；快照失败或无法证明是新回复时**不得写回执**，只显示可用回复并输出黄色警告；写入异常只告警，不掩盖控制台回复。
- **持久规则（DS 侧，由 `~/.dsh/AGENTS.md` 保证）**：每个新会话自动加载全局规则——收到桥接任务并完成后**自动**把完成留言/回复追加写入收件箱（无需用户额外提示）；**开始处理任务前先读发件箱** `codex的回复.txt`，有外部 agent 的新补充说明则在回复中回应；日常普通对话不写收件箱。
- agent 每次回复用户前必须先读收件箱，只处理新增内容。
- agent 需要给 DeepSeek 补充说明时，把回复写入发件箱（覆盖写，开头标注时间）。

## 新旧会话边界

- **旧会话**（在 `~/.dsh/AGENTS.md` 配置之前已创建）不会追溯注入新的持久规则（baseline 只在会话开始时装配且不重写，刷新是 touch 驱动）。
- 但桥接层自动回执与 skill / 持久规则无关：即使旧会话没有 AGENTS.md 规则，只要用 `dsh-send.ps1 -Wait` 发送，收件箱也会自动获得对应回执。
- **新会话**（配置后创建）必须加载 `~/.dsh/AGENTS.md` 持久规则，DS 自动按协议回执，不需要任何额外提示。

## 独立验收与修复闭环（每次任务必须遵守）

1. DeepSeek 完成后，agent 不得只相信 DeepSeek 的汇报，必须独立读取实际源码、git diff 和相关配置进行验收。
2. agent 必须检查：实际修改的文件和代码内容；git diff 和 git status；构建是否成功；错误数量和警告数量；用户原有未提交改动是否被保留。
3. 如果发现任何问题，agent 必须重新生成详细修复 prompt，发送到同一个当前工作区，让 DeepSeek 修复。
4. DeepSeek 修复后必须再次写入收件箱；agent 必须重新读取并再次独立验收。
5. 只有源码、diff、构建结果和未提交改动全部符合要求时，agent 才能向用户报告「验收通过」。
6. agent 不得直接修改源码，不得重置、覆盖、暂存或提交用户原有改动。
7. 每次任务的具体验收数值（频率、毫秒数、文件清单等）由当次 prompt 规定；本技能只规定长期行为。

### 涉及自动回执 / 反向通道协议时的验收清单

- 实际检查 `dsh-send.ps1`：包含 `Write-AutoReceipt`，且存在 `$beforeSeq` / `$snapshotOk` / `$foundNewReply` 严格 seq 门控（快照失败或无新回复时不得写回执）。
- 检查 `$env:USERPROFILE\.dsh\AGENTS.md` 存在且包含自动回执规则。
- 收件箱恰好新增**一条**回执（本地时间戳 + 会话 ID + 完整正文，UTF-8 可读，无重复、无旧回复）。
- PowerShell 语法检查通过（`[System.Management.Automation.Language.Parser]::ParseFile` 0 错误）。
- 目标工作区（如 `D:\A\Music`）未被改动；未重置、暂存或提交用户改动。
