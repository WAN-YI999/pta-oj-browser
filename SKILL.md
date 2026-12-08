---
name: pta-oj-browser
description: 用浏览器自动化（bsk / BrowserSkill）在 PTA（pintia.cn，拼题A）上读题、写解、本地验样例、填代码并提交判题；含环境自检、选择器核对和已知坑位。用户说「帮我做 PTA 题」「拼题A 作业」「在 pintia 上提交代码」「OJ 刷题」时使用。
metadata:
  version: "1.4"
  platform: windows-first
---

# PTA 浏览器做题

用已登录的浏览器读取 PTA 题面，在本地写解、验样例，再按题目规则输入代码并提交判题。
核心链路：`bsk`（BrowserSkill CLI）→ 守护进程 → 浏览器扩展 → pintia.cn 页面。

## 先决条件（每轮都查，别假设还活着）

```powershell
bsk status --json          # 需要 daemon_version / browsers 非空 / version_skew=false
```

- **没有 daemon**：`bsk daemon start --foreground --daemon-idle 2h --session-idle 30m` 要放在**持久任务**里（agent 的 Job Object 会杀掉独立启动的子进程）。让用户在自己的终端跑也行。
- **`拒绝访问 (os error 5)` 连不上管道**：命令跑在沙箱/受限令牌里。换到用户自己的终端或非沙箱上下文执行。
- **`version_skew: true`**：CLI 和扩展协议不一致，此时所有动作都会被拒。`bsk update --yes --no-restart-daemon` 后重启 daemon。
- **浏览器没连上**：让用户打开 Edge，确认扩展显示「已连接」。

## 做题循环

1. **开会话 + 打开题集**
   ```powershell
   . .\scripts\bsk-oj.ps1
   $sid = Start-OjSession -Url '<PTA 题目链接>'
   ```
   导航使用当前同步回执，等待目标地址和答案编辑器就绪。会话失效后重建会话，再恢复原尝试日志。

2. **枚举题目**：用 `scripts/bsk-oj.ps1` 的 `Get-PtaProblems`，或 `references/pta-page.md` 里的 JS 片段。
   保留每题的页面链接和状态。处理未完成题时跳过 `Accepted`，状态不明的题先用提交列表核对。

3. **读题**：保存 `$problem = Read-PtaStatement`。核对 `ProblemId` 和题号。
   后续操作传入 `PageUrl`，从 `Samples` 取配对样例，从 `ResourceLimits` 取页面限制。
   `SamplePairsComplete=False` 时根据原始 `Blocks` 核对样例后再准备测试文件。
   函数题（type 3/6）只填函数体，**不要**把裁判测试程序的 `input()` 抄进答案。

4. **本地写解 + 验样例**：每题一个目录，例如 `pta/7-10/`。答案放进 `main.py`，
   样例存为 `cases.json`，格式为非空数组，例如 `[{"in":"3\n","out":"Wed\n"}]`。
   ```powershell
   python scripts/local-judge.py pta/7-10/main.py --cases pta/7-10/cases.json
   ```
   函数题在同目录建 `judge.py`，从 `main.py` 导入待测函数，再按题面裁判程序读取输入、调用函数并输出。
   本地验样例时把命令里的 `main.py` 换成 `judge.py`，第 5 步仍填 `main.py`。
   脚本返回 0 才进入填码。失败时先看超时、退出码和 stderr，再比较期望输出与实际输出。

5. **自动填码**：`$fill = Set-PtaCode -File pta/7-10/main.py -PageUrl $problem.PageUrl`。
   直接写入唯一的可编辑 CodeMirror 6 实例，并精确回读内容。
   只有 `$fill.Match -eq $true -and $fill.SubmitDisabled -eq $false` 时才进入提交。

6. **验题、提交并追踪**：有授权的题目使用同一个入口执行本地验证、填码和提交。
   ```powershell
   Invoke-PtaProblem -PageUrl $problem.PageUrl -File pta/7-10/main.py `
     -Cases pta/7-10/cases.json -AttemptPath pta/7-10/attempt-01.json
   ```
   函数题附上 `-JudgeFile pta/7-10/judge.py`。上面的入口会自行填码，第 5 步也可单独用于只填码。
   同一尝试始终复用同一个日志路径。`Pending`、`Unknown` 时继续用该路径查记录，禁止创建新日志重放点击。
   页面记录结构无法识别时返回 `Blocked`。记录定位要求见 `references/pta-page.md`。

7. **记录**：从尝试日志汇总题号、提交编号、判题结果、得分和次数。
   判题已结束且需要修改答案时，先审查可见的第一个失败用例，再准备新版本与下一次尝试。
   多题可用 `Invoke-PtaBatch -Manifest <清单>`，遇到未确认状态会停在当前题。

多文件题按 `references/pta-page.md` 中的文件树或 ZIP 流程执行。常规单题入口用于函数题和编程题。

## 铁律（都是踩过的坑）

| 规则 | 原因 |
|---|---|
| 每个 DOM 动作前 `bsk cooperate sync`，**一次同时取 `context_id` 和 `observation_id`** | 只给 context 会 `permission_denied / observation_required`；带秒级计时器的页面里 observation 1 秒就失效，sync 与动作要连着做 |
| 答案编辑器按 `contenteditable="true"` 认，不按面板文字 | 面板首行可能是「复制内容」，`[` 判定会误命中题面块；遗留的重复 `#pta-answer` 会命中旧元素 |
| 写入用 CodeMirror 6 的 `EditorView.dispatch`，回读用 `state.doc` | PTA 的剪贴板输入可能不可用 |
| 提交前先看按钮 `disabled`，再用原生 `bsk click` | JS `.click()` 不可信事件，不产生记录；`disabled` 为 true 时会被静默吞掉 |
| `evaluate` 用 `--unverified`，脚本自己做前置检查 | 严格 observation 是单次且易失效，动态页面必然 `observation_changed` |
| 动作失败不要重放同一动作，先 `evaluate` 看页面现状 | 重放可能重复提交，成绩不可逆 |
| PowerShell 里 ref 要写 `'@e8'` | `@e8` 会被当成 splatting 变量 |
| JS 里别用双引号；或把 JS 写进 `.js` 文件用 `-Encoding UTF8` 读 | PowerShell 传原生参数会吞掉双引号，中文还会按 ANSI 解码成乱码 |
| `.ps1` 带中文必须存成 **UTF-8 with BOM** | PowerShell 5.1 按 ANSI 读无 BOM 文件，直接语法错误 |
| 会话结束/窗口关闭会带走借用的标签页 | 借了 `bsk tab borrow` 就在结束前 `bsk tab return` |
| 文件上传、验证码、滑块一律转人工 | 浏览器拒绝脚本塞文件（`set_file_input_files` / element not visible） |

更多命令细节见 `references/bsk-mechanics.md`。

## 文件

- `references/bsk-mechanics.md` —— bsk 0.5.x 命令清单、同步/观察语义、PowerShell 与 Element-UI 实测配方
- `references/pta-page.md` —— pintia 考试页结构、选择器、读题/填码/判题的 JS 片段
- `references/lessons.md` —— **append-only 经验库**，踩到新坑就往这里加一条
- `scripts/bsk-oj.ps1` —— 会话守护、sync+动作封装、PTA 专用读写函数
- `scripts/local-judge.py` —— 按 `cases.json` 在本地跑样例比对
- `scripts/pta-workflow.ps1` —— 题目导航、尝试日志、判题关联和批量入口，由 `scripts/bsk-oj.ps1` 加载
- `scripts/test-pta-workflow.ps1` —— 离线检查旧结果、点击回执丢失、排队恢复和提交门槛
- `scripts/validate-skill.ps1` —— 改完自查：frontmatter/绝对路径/密钥/引用/语法/BOM

## 维护：发现问题怎么回写

本技能允许（并鼓励）使用它的 agent 把自己踩到的坑写回来。执行顺序：

1. **先止损**：继续把当前任务做完，别为了改文档中断。
2. **记证据**：保存能复现的最小命令 + 原始报错 + 输出关键行。
3. **写入 `references/lessons.md`**（追加到顶部，用文件里的模板）——这是默认动作，冲突最小。
4. **只有确认结论稳定时**，才改 `SKILL.md` / `references/*.md` 的正文：把错误命令替换掉，别新增「旧写法也可以」的模糊表述。
5. **更新 `CHANGELOG.md`**：加一行 `vX.Y — 日期 — 改了什么`。
6. **跑校验**：`powershell -NoProfile -File .\scripts\validate-skill.ps1`，必须 `校验通过`。
7. 如果这个目录在 git 里，最后 `git diff` 给用户看改了什么；不在 git 里就口头列出改了哪几行。

硬性约束：

- 不删别人的经验条目；失效就加 `[已失效 yyyy-mm-dd]` 并写原因。
- 不把本机绝对路径、账号、令牌写进技能（校验脚本会拦）。
- 不改语义去「迁就」一次失败：一次失败通常是环境问题，先确认可复现再改文档。
- 迁移时保留 `CHANGELOG.md`，下游才知道这份技能进化到哪一步了。

## 边界

- 只做用户有权限做的题；不碰「提前结束答题」、不改分数、不做自动刷课。
- 提交前如果拿不准（题意歧义、样例对不上），停下来问，不要靠猜提交。
- 判题次数有限，先本地验样例再提交。
