---
name: pta-oj-browser
description: 用浏览器自动化（bsk / BrowserSkill）在 PTA（pintia.cn，拼题A）上读题、写解、本地验样例、填代码并提交判题；含环境自检、选择器核对和已知坑位。用户说「帮我做 PTA 题」「拼题A 作业」「在 pintia 上提交代码」「OJ 刷题」时使用。
metadata:
  version: "1.0"
  platform: windows-first
---

# PTA 浏览器做题

用已登录的浏览器把 PTA 的题面读下来，在本地写解、验样例，再填进页面的代码框提交判题。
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
   bsk session start --json                            # 空闲回收由 daemon 的 --session-idle 决定
   $s = bsk cooperate sync --session $sid --json | ConvertFrom-Json
   bsk navigate "https://pintia.cn/problem-sets/<setId>/exam/problems/type/6?problemSetProblemId=<pid>" `
       --session $sid --context $s.context_id --observation $s.observation_id --json
   ```
   `navigate` 单独给 `--context` 会被拒（`observation_required`）；不想取 observation 就用
   `bsk evaluate "location.href='<url>'" --session $sid --context $s.context_id --unverified --json` 再等 5~6 秒。

2. **枚举题目**：用 `scripts/bsk-oj.ps1` 的 `Get-PtaProblems`，或 `references/pta-page.md` 里的 JS 片段。
   拿到 `[{题号, 标题, problemSetProblemId}]`，确认这次要做哪几题。

3. **读题**：`Read-PtaStatement` 取题面纯文本（含输入/输出样例、函数题接口定义）。
   函数题（type 3/6）只填函数体，**不要**把裁判测试程序的 `input()` 抄进答案。

4. **本地写解 + 验样例**：每题一个目录，例如 `pta/7-10/main.py`，
   样例写进 `pta/7-10/cases.json`，用 `scripts/local-judge.py` 跑一遍。
   样例会暴露格式陷阱（多余空格、行尾换行、多组数据），比提交后看 WA 快得多。

5. **填代码**：`Set-PtaCode -File pta/7-10/main.py`。
   答案编辑器是唯一 `contenteditable="true"` 的 `.cm-editor`——**不要**按面板文字判（题面里 `[ Python ]`/`[ in ]`/`[ out ]` 块的首行可能是「复制内容」）。
   写入走 CodeMirror 6 的 `EditorView.dispatch`（`#pta-answer .cm-content` 上的 `cmTile.view`）；
   `bsk fill`、剪贴板、`beforeinput` 都写不进去。写完回读 `view.state.doc.toString()` 与文件**逐字**比对。

6. **提交**：确认「提交本题作答」的 `disabled === false`（为 `true` 说明代码没进页面状态，回去修编辑器定位），
   给按钮打 id 后用 `bsk click` **原生点击**——JS 的 `button.click()` 不产生提交记录。
   判题用 `Wait-PtaVerdict` 轮询；出现「排队中，前方还有 N 个提交」是队列，点「刷新」等待，别重复提交。

7. **记录**：把每题的结果写进一张表（题号 / 结果 / 得分 / 尝试次数 / 备注），交付时给用户。
   失败的题先看判题详情里**第一个**出错用例，别盲改。

## 铁律（都是踩过的坑）

| 规则 | 原因 |
|---|---|
| 每个 DOM 动作前 `bsk cooperate sync`，**一次同时取 `context_id` 和 `observation_id`** | 只给 context 会 `permission_denied / observation_required`；带秒级计时器的页面里 observation 1 秒就失效，sync 与动作要连着做 |
| 答案编辑器按 `contenteditable="true"` 认，不按面板文字 | 面板首行可能是「复制内容」，`[` 判定会误命中题面块；遗留的重复 `#pta-answer` 会命中旧元素 |
| 填码用 `EditorView.dispatch`（`.cm-content` 的 `cmTile.view`） | `fill` / paste / Ctrl+V / `beforeinput` 在 CM6 页面上都写不进去 |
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
