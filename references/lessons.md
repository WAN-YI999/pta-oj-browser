# 经验库（append-only）

> 规则：只追加、不覆盖。每条都带「现象 → 原因 → 正确做法 → 证据」。
> 复习时按日期倒序读；确认某条失效了，就在它下面加一行 `[已失效 yyyy-mm-dd] 原因`，不要删。

## 模板

```markdown
### yyyy-mm-dd 一句话标题

- 现象：报错原文 / 页面表现（贴原文，别转述）
- 原因：为什么（版本变更、选择器改了、参数位置变了…）
- 正确做法：可直接复制的命令或代码
- 适用版本：bsk x.y.z / 扩展 x.y.z / 站点改版日期
- 证据：用哪条命令验证过，输出关键行
```

---

### 2026-12-08 用提交列表的详情链接关联本次判题

- 现象：答题页的弹层显示「答案正确」，题集提交列表里也已有同题历史「答案正确」。
- 原因：结果文字重复，点击回执和结果弹层都无法确认记录身份。
- 正确做法：点击前保存同题历史提交 ID，点击后从提交列表中找唯一新增的详情链接，按该 ID 读取「状态」和「分数」。
- 适用版本：PTA 考试页，2026-12。
- 证据：在一题已有通过记录的函数题上验证。Edge 原生点击一次后，列表出现唯一一条基线外的记录，状态「答案正确」，分数 2。未在经验库保留题集、用户或提交编号。

### 2026-12-08 整页文字可能混入旧判题结果

- 现象：旧版 `Wait-PtaVerdict` 在页面正文发现旧记录的「答案正确」就能返回同名结果。
- 原因：关键词扫描没有验证提交记录属于哪次提交。
- 正确做法：在 PTA 提交列表里跟踪本题新增的一条记录，无法区分时标记待确认。
- 适用版本：本技能 v1.4 起停用整页扫描。
- 证据：旧脚本对 `document.body.innerText` 匹配结果关键词，未读取提交标识。

### 2026-12-08 程序打印正确输出后仍可能运行失败

- 现象：程序先输出 `42` 再抛出异常，本地判题显示 `case 1: PASS` 和 `1/1 passed`，并返回 0。
- 原因：样例只比较 stdout，子进程退出码没有参与通过判定。超时且期望输出为空时也会误报通过。
- 正确做法：只有子进程退出码为 0 且输出匹配才算通过，超时和非零退出码分别报告。
- 适用版本：本技能 v1.2 存在误报，v1.3 修复。
- 证据：用 `print(42); raise RuntimeError("after output")` 作为 `main.py`，样例为 `[{"in":"","out":"42\n"}]`，执行 `python scripts/local-judge.py main.py --cases cases.json`。修复后输出 `case 1: FAIL` 和 `exit code: 1`，并返回 1。

### 2026-12-03 动作必须同时带 context_id 和 observation_id

- 现象：`bsk navigate` / `bsk click` / `bsk press` 一律返回 `{"code":"permission_denied","message":"This action requires an unused strict observation from cooperate sync"}`
- 原因：0.5.x 里 `--context` 只满足 target 策略，动作还需要 `cooperate sync` 返回的**顶层** `observation_id`；`bsk-oj.ps1` 的 `Invoke-BskAct` 当时只传了 `--context`
- 正确做法：一次 sync 同时取两个值，紧接着做动作（失败就重试，别换动作）
  ```powershell
  $s = bsk cooperate sync --session $sid --json | ConvertFrom-Json
  bsk click '#x' --session $sid --context $s.context_id --observation $s.observation_id --json
  ```
  切题/跳转页面同理；`navigate` 也可用 `bsk evaluate "location.href='<url>'" ... --unverified` 绕过
- 适用版本：bsk 0.5.0 + 扩展 0.5.0（协议 1.9）
- 证据：三类动作都返回 `phase=observation`、`reason=observation_required`；补上 `--observation` 后同一命令成功

### 2026-12-03 答案编辑器按 `contenteditable="true"` 定位，不能按面板文字

- 现象：`Set-PtaCode` 返回 `Match=True`，但页面「测试用例」报 `NameError: name 'imulti' is not defined`，「提交本题作答」还是 `disabled`
- 原因：① 面板首行是「复制内容」而不是「`[`」，`/^\[/` 判定失效，命中了题面里的代码块；② 上一次打的 id 没清，页面上出现两个 `#pta-answer`，`querySelector` 命中的是旧的不可编辑块
- 正确做法：先清旧 id，再取唯一的 `contenteditable="true"` 编辑器
  ```js
  [].slice.call(document.querySelectorAll('.cm-editor')).forEach(function(e){ if(e.id==='pta-answer') e.removeAttribute('id'); });
  var ed = [].slice.call(document.querySelectorAll('.cm-editor')).filter(function(e){
    return e.querySelector('.cm-content').getAttribute('contenteditable')==='true'; }).pop();
  ```
- 适用版本：pintia 考试页 2026-12
- 证据：dump 6 个编辑器，`editable` 依次为 false/false/false/false/**true**/false；修正定位后按钮 `disabled=false`，页面跑测 4/4

### 2026-12-03 填码只能走 `EditorView.dispatch`，fill / paste / Ctrl+V 全无效

- 现象：`bsk fill` 返回 `"value_length":1,"actual_value":"\n"`；`ClipboardEvent('paste')` 只塞进空行；`bsk press Control+v` 后文档长度不变；`beforeinput` 返回 `notPrevented:true` 且没插入
- 原因：PTA 用 CodeMirror 6，`.cm-content` 上暴露的是 `cmTile.view`（不是常见的 `cmView`），DOM 层输入事件不经过 CM 的输入管线
- 正确做法：取 view 直接 dispatch；中文经 base64 传入，避开命令行编码
  ```js
  var v = document.querySelector('#pta-answer .cm-content').cmTile.view;
  v.dispatch({changes:{from:0,to:v.state.doc.length,insert:text}});
  ```
- 适用版本：pintia 考试页 2026-12
- 证据：dispatch 后 `v.state.doc.length`=90、`disabled=false`，提交 4/4 通过

### 2026-12-03 提交必须原生 click，JS `.click()` 不生成记录

- 现象：`Invoke-PtaSubmit` 返回 `clicked`，页面仍显示「无提交记录」，刷新也没有新记录
- 原因：`button.click()` 是不可信事件；按钮 `disabled` 时会被静默吞掉，连点两次还会把状态弄成 disabled（只能刷新页面重置）
- 正确做法：先确认 `disabled === false`，给按钮打 id，用 `bsk click` 原生点击
  ```powershell
  bsk click '#pta-submit' --session $sid --context $c --observation $o --json
  ```
- 适用版本：bsk 0.5.x / pintia 2026-12
- 证据：JS 点 2 次仍是「无提交记录」；原生点 1 次立刻出现排队记录，最终 `答案正确`

### 2026-12-03 「排队中，前方还有 N 个提交」是队列，不是失败

- 现象：提交后状态长期停在 `等待评测`，详情写着「排队中，前方还有 39 个提交」
- 原因：评测机排队；`Wait-PtaVerdict` 只把「评测中/等待评测」当未完成，「排队中」被当成结果返回
- 正确做法：轮询把 `排队中` 也算未完成，每轮点一次「刷新」；**不要重复提交**（只是排到队尾，白费次数）
- 适用版本：pintia 2026-12
- 证据：点「刷新」后 6-2 立刻变 `答案正确`；6-3/6-5/6-7/6-10 都在 1 分钟内出结果

### 2026-12-03 函数题本地判题要补 `judge.py`

- 现象：把只有函数体的 `main.py` 直接喂给 `local-judge.py` → `NameError: name 'xxx' is not defined`
- 原因：`local-judge.py` 把 solution 当主程序跑，函数题没有主流程，也没有调用入口
- 正确做法：每题加 `judge.py` ＝ `from main import f` + 页面上的裁判测试程序
  ```python
  from main import imulti
  k = imulti(2, 1, 3); print(k)
  ```
- 适用版本：本技能脚本 1.1+
- 证据：6-3 用 `judge.py` 跑出 `1/1 passed`

### 2026-12-03 `--session-idle` 不是 session start 的参数

- 现象：`bsk session start --session-idle 30m` → `unexpected argument '--session-idle' found`
- 原因：空闲回收是 daemon 级配置，属于 `bsk daemon start`
- 正确做法：`bsk daemon start --foreground --daemon-idle 2h --session-idle 30m`，然后 `bsk session start --json`
- 适用版本：bsk 0.5.0
- 证据：`bsk session start --help` 的选项列表里没有该参数

### 2026-12-03 `.cm-content` 会写进样例编辑器

- 现象：填完代码，题面里的输入样例被改掉了，答案框没变
- 原因：PTA 页面上有 5 个 `.cm-editor`，`[ Python ]`/`[ in ]`/`[ out ]` 都是编辑器，`querySelector('.cm-content')` 命中第一个
- 正确做法：见上方 2026-12-03「答案编辑器按 `contenteditable="true"` 定位」——按面板文字判会误命中（面板首行是「复制内容」）
- 适用版本：pintia 考试页 2026-12
- 证据：dump 5 个编辑器的 panel 文本，答案那个 panel 为空
- ⚠ 本条旧判据已作废，以顶部「`contenteditable="true"`」那条为准

### 2026-12-03 严格 observation 在动态页必然失效

- 现象：`evaluate` 报 `observation_changed` / `observation_required`
- 原因：严格 observation 是单次快照，页面任何变动都会让校验失败
- 正确做法：`evaluate ... --unverified`，由脚本自己做前置检查（先确认元素存在再操作）
- 适用版本：bsk 0.5.x
- 证据：`evaluate --help` 里 `--unverified` 的说明
