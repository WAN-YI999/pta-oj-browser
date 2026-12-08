# PTA（pintia.cn）考试页结构

> 以下结构在真实页面（bsk 0.5.0 + Edge）上验证过；站点改版时先跑「核对脚本」，选择器对不上就先修再动。

## URL 形态

```
https://pintia.cn/problem-sets/<setId>/exam/problems/type/<type>?problemSetProblemId=<pid>
```

- `setId` 是题集，`pid` 是当前题；`type` 6=函数题（以页面侧栏文案为准）。
- 切题通常不改整页，只换 `problemSetProblemId`，但 DOM 会重建，`context_id` 要重取。
- `document.title` 形如 `6-1 生日快乐歌 - Python随堂测试（26级专升本）`，`split(' - ')[0]` 即题号+标题。

## 关键发现：样例和题面代码都是 CodeMirror

一个页面上有 **5~6 个 `.cm-editor`**（实测；数量随题型和面板开合变化）：

| # | 头部面板 | 内容 | `contenteditable` |
|---|---|---|---|
| 0 | 可能显示「复制内容」 | 函数接口定义 | false |
| 1 | 可能显示「复制内容」 | 裁判测试程序样例 | false |
| 2 | `[ in ]` | 输入样例 | false |
| 3 | `[ out ]` | 输出样例 | false |
| 4 | 空 / 也可能是「复制内容」 | **答案编辑器**（要填的那个） | **true** |
| 5 | — | 提交记录里的代码预览 | false |

所以：

- 读样例不要解析正文文本（会有行号、`复制内容/格式/全屏` 按钮），直接按面板标签取 `.cm-content`。
- 填代码**不能**用 `document.querySelector('.cm-content')`——那会命中第一个样例块。
  判定标准只有一个：`.cm-content[contenteditable="true"]` 的那个 `.cm-editor`；
  面板文字不可靠（`[ in ]` 以外的块首行常是「复制内容」）。
- 打 id 之前先清掉旧 id，否则页面上会出现两个 `#pta-answer`，`querySelector` 命中旧元素。

## 核对脚本（先跑）

```js
JSON.stringify([].slice.call(document.querySelectorAll('.cm-editor')).map(function (ed, i) {
  var p = ed.querySelector('.cm-panels');
  var c = ed.querySelector('.cm-content');
  var v = c && c.cmTile && c.cmTile.view;
  return { i: i, panel: p ? p.innerText.trim().split('\n')[0] : '',
           editable: c ? c.getAttribute('contenteditable') : null,
           doc: v ? v.state.doc.length : -1 };
}))
```

期望：`editable === "true"` 的**只有一个**，就是答案编辑器；其余全是 `"false"`。

## 题目列表

```js
JSON.stringify([].slice.call(document.querySelectorAll('a[href*="problemSetProblemId"]')).map(function (a) {
  var m = /problemSetProblemId=(\d+)/.exec(a.getAttribute('href') || '');
  return { text: a.innerText.trim(), pid: m ? m[1] : '' };
}).filter(function (x) { return x.pid; }))
```

`scripts/bsk-oj.ps1` 的 `Get-PtaProblems` 就是这段，返回 `{title, list:[{text,pid}]}`。

## 读题

`Read-PtaStatement` 返回：

| 字段 | 内容 |
|---|---|
| `Title` | `6-1 生日快乐歌` |
| `Body` | 去掉工具栏/按钮/限制行后的题面正文 |
| `SampleIn` / `SampleOut` | 从 `[ in ]` / `[ out ]` 块取，**干净无行号** |
| `Template` | 第一个 `[ ... ]` 块（函数接口定义 / 裁判程序） |
| `Blocks` | 全部块 `{label,text}` |
| `PageUrl` / `ProblemId` | 题目地址和题目 ID |
| `Samples` / `SamplePairsComplete` | 成对的样例原文和配对是否完整 |
| `ResourceLimits` | 代码长度、时间和内存限制的页面原文 |
| `FunctionInterface` / `JudgeProgram` | 按页面小节分别提取的函数接口与裁判测试程序 |

函数题：只实现 `Template` 里声明的函数，不要把裁判程序里的 `input()`/`print` 流程抄进答案。

## 填代码

答题页的剪贴板输入可能不可用。自动填码直接调用 CodeMirror 编辑接口。只有 `Match=True` 且 `SubmitDisabled=False` 时才进入提交。

```powershell
. .\scripts\bsk-oj.ps1
Set-OjSession $sid
$problem = Read-PtaStatement
Set-PtaCode -File .\pta\7-10\main.py -PageUrl $problem.PageUrl
```

手工等价步骤（`bsk fill` / 剪贴板 / `beforeinput` 在这里都写不进去）：

```js
(function () {
  var eds = [].slice.call(document.querySelectorAll('.cm-editor'));
  eds.forEach(function (e) { if (e.id === 'pta-answer') e.removeAttribute('id'); });
  var ed = eds.filter(function (e) {
    return e.querySelector('.cm-content').getAttribute('contenteditable') === 'true';
  }).pop();
  ed.id = 'pta-answer';
  var v = ed.querySelector('.cm-content').cmTile.view;
  v.focus();
  v.dispatch({ changes: { from: 0, to: v.state.doc.length, insert: text } });
})()
```

- 中文不要直接拼进 JS 参数：先 base64，页面里 `atob` + `TextDecoder` 还原。
- 填完必须回读 `v.state.doc.toString()` 与文件逐字比对（`innerText` 在 CM6 上会丢内容），
  再去检查「提交本题作答」的 `disabled` 是否已变为 `false`。

## 提交与判题

`Invoke-PtaProblem` 在验样例通过后，读取题目页的可见提交表，保存已有提交编号，再核对填码结果并点击一次。

题目页导航栏的「提交列表」指向同题集的 `/exam/submissions`。对应行的「题目」链接包含 `problemSetProblemId`，「查看」链接末段是提交 ID。「状态」「分数」列提供判题结果和得分。只在当前账号自己的提交视图执行，避免同时从另一标签页或设备提交同一道题。结构未知时返回 `Blocked`，不会点击。

同一次尝试始终复用同一个尝试日志。`Unknown` 表示尚未找到可归属的新记录，`Pending` 表示已绑定提交 ID，`Ambiguous` 表示有多个候选。恢复时只读取记录。

## 多文件题

- 文件树提供在线编辑时，先选题面指定的相对路径。实测题目以 `src/test.py` 为答案文件。只改目标文件，核对当前文件名、答案内容与提交按钮，再提交并去提交列表查对应记录。
- 题面要求上传 ZIP 时，保持题面指定的目录结构。实测 `src/answer.py` 必须连同 `src/` 目录一起放进 ZIP。若把 `answer.py` 放在 ZIP 根目录，平台会拒绝。
- 上传弹层先点「上传答题压缩包」，再点「选择文件」。等待平台确认文件结构，核对文件名并关闭成功提示，提交按钮启用后才点击。

## 提交前自检

- [ ] 语言是 `Python (python3)`（页面底部会显示当前语言）
- [ ] 函数题只写函数体，无多余主流程
- [ ] 本地 `local-judge.py` 样例全过（含行尾换行）
- [ ] 答案编辑器 `state.doc` 与文件逐字一致（长度也对上），「提交本题作答」的 `disabled` 为 `false`
- [ ] 未超过提交次数限制
