# pta-oj-browser

把「bsk 控浏览器 + PTA 做题」打包成一个可迁移的 agent 技能。

- 主文件：`SKILL.md`（YAML frontmatter + 操作流程）
- 参考：`references/bsk-mechanics.md`（bsk 0.5.x 实测坑位）、`references/pta-page.md`（页结构与 JS 片段）
- 脚本：`scripts/bsk-oj.ps1`（会话/同步/读写/判题）、`scripts/local-judge.py`（本地跑样例）

## 依赖

| 依赖 | 说明 |
|---|---|
| `bsk`（BrowserSkill CLI） | 建议 0.5.x，与 Edge 扩展协议一致；`bsk status --json` 里 `version_skew` 必须是 false |
| Edge + BrowserSkill 扩展 | 已登录 pintia.cn，扩展显示「已连接」 |
| Python 3 | 跑 `local-judge.py`（只用标准库） |
| PowerShell 5.1+ | `scripts/bsk-oj.ps1`；其他 shell 照 `references/bsk-mechanics.md` 里的命令改写即可 |

## 快速验证

```powershell
bsk status --json                                   # daemon + 浏览器在线
. .\scripts\bsk-oj.ps1
$sid = Start-OjSession -Url "<PTA 题目链接>"
$ctx = Sync-Ctx
Invoke-BskJs "document.title"                       # 返回页面标题即链路通了
```

## 装到别的 agent

**Claude Code / Codex / Cursor**（技能目录，按你的 agent 选一个）：

```powershell
# Claude Code
Copy-Item -Recurse . "$env:USERPROFILE\.claude\skills\pta-oj-browser"
# Codex
Copy-Item -Recurse . "$env:USERPROFILE\.agents\skills\pta-oj-browser"
# Cursor
Copy-Item -Recurse . "$env:USERPROFILE\.cursor\skills\pta-oj-browser"
```

安装时保留 `SKILL.md`、`references/` 和 `scripts/`，自动化入口会加载相邻脚本。

**OpenViking**（跨机器共享）：

```
add_skill(path="<本目录绝对路径>")            # 会返回一次性上传 URL，把目录打成 zip 传上去
add_skill(path="<dir>", target_uri="viking://agent/skills")   # 需要账号内共享时
```

**其他 agent**：任何能执行 shell 的 agent 都能用——把 `SKILL.md` 放进它的技能/提示目录，
或直接把 `SKILL.md` 正文当任务说明喂给它。

**豆包电脑版**（没有本地技能目录，只能走智能体提示词）：
新建智能体 → 「人设与回复逻辑」粘贴 `variants/doubao-智能体提示词.md` 里的正文 →
知识库可选上传 `references/*.md`。豆包不能执行命令，所以是「它出命令、你执行、贴回结果」的协作模式。

## 迁移检查清单

- [ ] `bsk` 在 PATH，或 `$env:BSK_EXE` 指向可执行文件
- [ ] daemon 由**持久任务/用户终端**启动（agent 的 Job Object 杀得掉它）
- [ ] CLI 版本与扩展协议一致（`bsk update` 后重启 daemon）
- [ ] 技能目录里没有写死的个人路径（脚本用 `$env:USERPROFILE`、`$PSScriptRoot`）
- [ ] `.ps1` 是 UTF-8 **with BOM**，否则 PowerShell 5.1 读中文会语法错

## 已知限制

- 文件上传、验证码、滑块做不了，必须人工。
- 自动判题依赖可见提交表的题目 ID、提交 ID 和状态。页面结构未知时提交会停下。
- 只在 Windows + Edge 上实测；换 macOS/Linux 时把命令串改成 bash 即可，逻辑不变。

## 批量运行与验证

`Invoke-PtaBatch -Manifest ./pta/batch.json` 按顺序运行已准备好答案和样例的题。清单为对象数组，字段有 `PageUrl`、`File`、`Cases`、`AttemptPath`，函数题可附 `JudgeFile`。文件路径相对于清单目录，同一次尝试必须使用原日志。

`pwsh -NoProfile -File ./scripts/test-pta-workflow.ps1` 验证点击回执丢失、历史判题和队列恢复。
