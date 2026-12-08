# pta-oj-browser

一套面向 AI 助手的拼题 A（PTA）操作技能。AI 负责理解题意、写解和修改答案，PowerShell 工具通过 BrowserSkill 操作已登录的 Edge，完成读题、验样例、填码、提交和判题回读。

**第一次使用** · [安装与自检](#安装与自检) · [运行一道题](#运行一道题) · [恢复判题与批量运行](#恢复判题与批量运行)

## 安装与自检

需要 Windows、PowerShell 5.1+、Python 3，以及已安装 [BrowserSkill](https://github.com/Tencent/BrowserSkill) 扩展并登录 PTA 的 Edge。仓库以 BSK 0.5.0 为验证基线，CLI、后台进程和扩展需要使用兼容协议。

1. 从仓库获取完整目录。安装为 agent skill 时，将该目录放入 agent 的技能目录，保留 [SKILL.md](SKILL.md)、[scripts/](scripts/) 和 [references/](references/)。也可直接从仓库根目录在 PowerShell 中运行。
2. 执行 `bsk status --json`。确认后台进程可用、浏览器列表包含 Edge，且无协议版本不匹配。
3. 如果独立后台进程被 Windows Job Object 拦截，在可持续运行的终端中启动前台进程，再从执行 Skill 的终端重新检查状态。

```powershell
bsk daemon start --foreground --daemon-idle 2h --session-idle 30m
```

如果出现管道访问拒绝，请检查命令和 daemon 是否运行在可访问同一管道的上下文。更多诊断见 [BSK 环境与会话说明](references/bsk-mechanics.md)。

## 运行一道题

### 1. 读取题面

在仓库根目录加载脚本，并用包含 `problemSetProblemId` 的题目链接开会话。

```powershell
. ./scripts/bsk-oj.ps1
$null = Start-OjSession -Url '<PTA 具体题目链接>'
$problem = Read-PtaStatement
$problem | Select-Object ProblemId, Title, ResourceLimits, Samples, SamplePairsComplete
```

如果从题集开始，可用 `Get-PtaProblems` 获取题目链接与可识别的通过状态。处理未完成题时跳过 `Accepted`，状态不明时用提交列表核对。`SamplePairsComplete=False` 时查看原始 `Blocks`，核对每组输入与输出后再生成测试用例。

### 2. 准备答案与样例

每题在自己的工作目录保存答案和样例。`cases.json` 是非空数组，每组的 `in` 和 `out` 都是字符串，保留有意义的空白和换行。

```json
[
  { "in": "3\n", "out": "Wed\n" }
]
```

函数题把待提交的函数或类放进 `main.py`。另建 `judge.py` 导入答案并按题面裁判程序调用它，提交时只填 `main.py`。

### 3. 验样例、自动填码并提交

以下命令会实际提交。`AttemptPath` 的父目录须已存在。

```powershell
$run = @{
    PageUrl     = $problem.PageUrl
    File        = './pta/7-10/main.py'
    Cases       = './pta/7-10/cases.json'
    AttemptPath = './pta/7-10/attempt-01.json'
}
# 函数题添加：$run.JudgeFile = './pta/7-10/judge.py'
Invoke-PtaProblem @run
```

工具先验证本地样例，再保存当前题的提交基线，通过 CodeMirror 自动写入并回读答案。只有 `Match=True` 且 `SubmitDisabled=False` 才继续。原生点击前还会复核题目、答案和按钮，随后从提交列表找本题唯一新增的提交 ID，并按该 ID 跟踪结果和得分。仅需填码时，可单独运行 `Set-PtaCode -File $run.File -PageUrl $run.PageUrl`。

## 恢复判题与批量运行

重新运行 `Invoke-PtaProblem @run` 时，使用原来的 `AttemptPath`。已有尝试日志会进入恢复流程，只追踪原有提交。

| 状态 | 含义与下一步 |
| --- | --- |
| `Finished` | 已绑定提交 ID，并读到终态。以 `Verdict` 和 `Score` 判断结果。 |
| `Pending` | 已找到提交记录，仍在等待终态。用原日志继续查询。 |
| `Unknown` | 尚未确认本次提交记录。用原日志恢复，避免重复点击。 |
| `Ambiguous` | 有多个候选记录。核对 PTA 提交列表后再处理。 |
| `Blocked` | 页面、答案或记录结构未通过检查。按 `Reason` 定位原因。 |
| `SampleFailed` | 本地样例未通过。先修正答案或样例。 |

需要批量运行时，调用 `Invoke-PtaBatch -Manifest ./pta/batch.json`。清单是对象数组，每项包含 `PageUrl`、`File`、`Cases`、`AttemptPath`，函数题可附 `JudgeFile`。文件路径相对于清单所在目录。批处理遇到未完成或待确认状态会停在当前题。

## 多文件题

多文件题按题面选择入口。浏览器内可编辑的题，打开文件树中指定的文件，核对路径和内容后提交。要求上传 ZIP 的题，保留指定的目录层级。若题目要求 `src/answer.py`，压缩包内也应有该路径。等待上传通过且提交按钮启用，再点提交。详见 [PTA 页面结构与多文件题](references/pta-page.md)。

## 验证与仓库结构

```powershell
pwsh -NoProfile -File ./scripts/validate-skill.ps1
pwsh -NoProfile -File ./scripts/test-pta-workflow.ps1
```

- [SKILL.md](SKILL.md) · AI 的入口手册与操作流程。
- [scripts/bsk-oj.ps1](scripts/bsk-oj.ps1) · BSK 会话、页面读取和自动填码。
- [scripts/pta-workflow.ps1](scripts/pta-workflow.ps1) · 单题、批量、提交关联和中断恢复。
- [scripts/local-judge.py](scripts/local-judge.py) · 本地样例验证。
- [经验记录](references/lessons.md) · 实测失败、复现证据和恢复方法。
- [变更记录](CHANGELOG.md) · 各版本更新内容。
- [豆包提示词](variants/doubao-智能体提示词.md) · 无终端权限时的逐步协作流程。

v1.4 的离线回归覆盖点击回执丢失、历史判题、队列恢复和样例门槛。真实 PTA 的题面、提交记录关联以及两种多文件题入口已在 Edge 验证。BSK 连接下的 v1.4 全链路仍待联调。
