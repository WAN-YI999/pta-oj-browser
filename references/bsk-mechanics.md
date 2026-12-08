# bsk 机制与实测坑位（Windows / 0.5.x）

> 这些是实际跑通过的行为，不是文档推测。版本：bsk CLI 0.5.0 + Edge 扩展 0.5.0（协议 1.9）。

## 1. 进程与权限模型

```
agent 命令 ──(命名管道 / ws 52800)──> bsk daemon ──(ws)──> Edge 扩展 ──> 标签页
```

- daemon 独立启动需要**脱离父进程的 Job Object**。agent 的 shell 任务通常不允许 breakaway，会报
  `cannot start an independent Windows daemon ... Job Object`。
  → 用**持久后台任务**跑 `bsk daemon start --foreground`，或者让用户在自己的终端跑 `bsk daemon start`。
- daemon 的命名管道只允许**创建它的账号**访问。agent 沙箱（受限令牌 / 另一个账号）会得到
  `拒绝访问 (os error 5)`。此时不要重试，换执行上下文。
- 前台 daemon 会因空闲退出（默认 10 分钟）；`bsk session` 默认 5 分钟空闲杀会话。
  长任务用 `--daemon-idle 2h`、`session start --session-idle 30m`。

## 2. 会话与标签页

```powershell
bsk session start --session-idle 30m --json     # -> session_id
bsk tab list --scope user --session <sid> --json
bsk tab borrow <tabId> --session <sid> --json   # 把用户标签页借进 Agent Window
bsk tab return <tabId> --session <sid> --json   # 用完必须还
```

- 借来的标签页**在 Agent Window 关闭时会一起消失**（用户手动关窗口就没了），所以做完立刻 `return`。
- 会话因空闲被回收时，标签页会回到用户窗口，页面里的表单状态通常还在（DOM 没重建），但别指望一定在。
- `bsk tab list` 需要 session；没有 session 直接 `--scope user` 会报 `no_active_session`。

## 3. 动作必须带“合作上下文”

0.5.x 引入了 target 策略：任何 DOM 动作（click/fill/select/upload…）之前要

```powershell
bsk cooperate sync --session <sid> --json      # 返回 context_id + observation_id
bsk click '@e8' --session <sid> --context <context_id> --json
```

- 页面结构一变（导航、弹窗、列表刷新），旧 `context_id` 失效 → `cooperation_sync_required`。
  稳妥做法：**每个动作前都 sync 一次**，失败重试一次即可。
- `evaluate` 额外要求“未被使用的严格 observation”，否则 `observation_required` /
  `observation_changed`。对动态页面直接加 `--unverified`，由脚本自己检查前置条件。
- `screenshot` 需要 `--context` + `--observation`，页面在动时会失败，包一层 3 次重试。

## 4. 脚本注入（evaluate）的现实约束

- 表达式要**自包含**：`(async function(){ ... })()`，`awaitPromise` 默认 true。
- PowerShell 传参会破坏双引号：JS 里统一用单引号，或把 JS 存成文件后 `Get-Content -Raw -Encoding UTF8`。
- 中文写进 `.js` 文件必须是 UTF-8；PS 5.1 的 `Get-Content` 默认按 ANSI 解码，必须显式 `-Encoding UTF8`。
- 返回值在 `{"ok":true,"value":"..."}` 里；如果是 JSON 字符串，PS 5.1 要
  `ConvertFrom-Json -InputObject $value`，**不要**再套 `@()`（顶层数组会被当成单个对象，Count 恒为 1）。

## 5. PowerShell 5.1 的坑

| 现象 | 处理 |
|---|---|
| `.ps1` 里中文导致语法错 | 存成 UTF-8 **带 BOM** |
| `@e8` 报 `missing target` | 写成 `'@e8'`（`@` 是 splatting） |
| 管道/参数里的中文变乱码 | 开头 `[Console]::OutputEncoding=[Text.Encoding]::UTF8` |
| 读 `.js`/`.json` 中文乱码 | `-Encoding UTF8` |

## 6. Element-UI 组件实测配方（招聘/题库站常见）

**下拉选择**（`el-select`，不是原生 `<select>`，`bsk select` 无效）

```js
var inp = document.querySelector('input[placeholder="请选择您的性别"]');
inp.click(); await wait(450);
var pod = [].slice.call(document.querySelectorAll('.el-select-dropdown'))
             .filter(p => p.offsetParent !== null).pop();
var items = [].slice.call(pod.querySelectorAll('.el-select-dropdown__item'));
items.find(i => i.innerText.trim() === '男').click();
```

- 选项文案常和预期不一致（`中国大陆` 而不是 `中国`，`全日制统分统招` 而不是 `全日制`）：
  先列 `texts` 再决定点哪个，找不到就把选项列表打给用户。

**日期选择**（`el-date-picker`，输入框 `readOnly`，`fill` 会超时）

- 面板导航要逐级点：`a.cell`（年/月）→ 日期表格里的 `td.available`。点 `td` 本身无效，必须点它内部的 `a.cell`。
- 表单里如果 `.el-form-item` 有 `prop`，可以直接写模型：
  `fi.__vue__.fieldValue = '2024-02-07'`，再 `dp.userInput = '2024-02-07'; dp.$forceUpdate()`。

**区域级联弹窗**（`s-dialog` + `s-cascader`）

- 省/市/区三级，点叶子（如「鼎湖区」）后自动提交并关闭，不需要点「保存」。
- 叶子要按“最内层、无子节点、文本完全相等”来找：`e.children.length===0 && e.textContent.trim()===txt`。

## 7. 明确做不到的事

- **文件上传**：`input[type=file]` 被拒（`set_file_input_files` → `Not allowed`；隐藏输入 → `element not visible`）。
  只能让用户自己点「选择文件」。
- **验证码 / 滑块 / 短信**：`bsk request-help` 交给人工，或直接停下说明。
- **跨域 iframe**：`evaluate` 在主页面上拿不到子框架里的 DOM，需要 `--scope` 或 ref。

## 8. 常用命令速查

```powershell
bsk status --json
bsk doctor --json
bsk update --check --json
bsk session start --session-idle 30m --json
bsk navigate <url> --session $s --json
bsk wait-for-element <css> --session $s --timeout 25s --json
bsk cooperate sync --session $s --json
bsk click|fill|select|upload ... --session $s --context $c --json
bsk evaluate <js> --session $s --context $c --unverified --json
bsk screenshot --out <png> --session $s --context $c --observation $o --json
bsk session stop <sid> --json
```
