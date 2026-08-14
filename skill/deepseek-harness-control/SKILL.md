---
name: deepseek-harness-control
description: 当用户要求让 DeepSeek Harness 页面智能体执行任务（修 bug、写功能、改代码、查问题）时使用。定义 Codex / Claude 与 DeepSeek 智能体的分工协作协议：agent 负责把需求扩展成详细 prompt 下达并独立验收，DeepSeek 负责所有实际修改，通过本地桥脚本和文件信箱双向通信，循环修复直到验收通过。
---

# DeepSeek Harness 控制协议

这台电脑上有一个 DeepSeek Harness 智能体正在网页里运行（页面地址一般是 http://127.0.0.1:3080，脚本会自动探测端口，不用写死）。

## 核心文件（<DSH文件夹> = DeepSeek Harness 文件夹的实际路径，通常在桌面，执行命令前必须确认并替换）

- 发送桥：`<DSH文件夹>\scripts\dsh-send.ps1`（自适应用户名、桌面工作区、服务端口，不需要改脚本）
- 收件箱（DeepSeek → agent）：`<DSH文件夹>\mailbox\给codex的消息.txt`
- 发件箱（agent → DeepSeek）：`<DSH文件夹>\mailbox\codex的回复.txt`

## 角色分工

- agent 主负责「下达任务」：把用户需求扩展成详细、可执行的 prompt（背景、目标、具体步骤、涉及文件、验收指标、注意事项），发给 DeepSeek。
- DeepSeek 主负责「执行修改」：所有实际改动（写代码、改文件、测试、验证）都由它完成。agent 只下达任务，不直接改源码。
- 发送时目标工作区必须用 agent 当前工作目录（`-Workspace "当前工作目录"`），这样 DeepSeek 改的就是当前项目。

## 发送命令

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<DSH文件夹>\scripts\dsh-send.ps1" "【任务】【背景】【目标】【具体步骤】【涉及文件】【验收指标】……" -Workspace "当前工作目录" -Wait
```

- `-Wait`：等待 DeepSeek 处理完并把回复带回来；任务大时加大 `-TimeoutSec`（如 600）。
- 命令显示「已连接」「已发送到会话」即发送成功。

## 双向消息协议

- DeepSeek 完成修改后，会把结果/留言写进收件箱。agent 每次回复用户前必须先读收件箱，只处理新增内容。
- agent 需要给 DeepSeek 补充说明时，把回复写入发件箱（覆盖写，开头标注时间）。

## 独立验收与修复闭环（每次任务必须遵守）

1. DeepSeek 完成后，agent 不得只相信 DeepSeek 的汇报，必须独立读取实际源码、git diff 和相关配置进行验收。
2. agent 必须检查：实际修改的文件和代码内容；git diff 和 git status；构建是否成功；错误数量和警告数量；用户原有未提交改动是否被保留。
3. 如果发现任何问题，agent 必须重新生成详细修复 prompt，发送到同一个当前工作区，让 DeepSeek 修复。
4. DeepSeek 修复后必须再次写入收件箱；agent 必须重新读取并再次独立验收。
5. 只有源码、diff、构建结果和未提交改动全部符合要求时，agent 才能向用户报告「验收通过」。
6. agent 不得直接修改源码，不得重置、覆盖、暂存或提交用户原有改动。
7. 每次任务的具体验收数值（频率、毫秒数、文件清单等）由当次 prompt 规定；本技能只规定长期行为。
