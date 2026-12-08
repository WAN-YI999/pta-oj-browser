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

函数题：只实现 `Template` 里声明的函数，不要把裁判程序里的 `input()`/`print` 流程抄进答案。

## 填代码

```powershell
. .\scripts\bsk-oj.ps1
Set-OjSession $sid
Set-PtaCode -File .\pta\7-10\main.py      # 自动定位 contenteditable 编辑器、dispatch 覆盖、逐字回读校验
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

提交按钮文本是 `提交本题作答`（`innerText.replace(/\s+/g,'')` 后精确匹配）。
**必须用原生点击**：JS 的 `b.click()` 是不可信事件，页面不会生成提交记录。

```powershell
# 1) 先确认没被禁用（disabled=true 说明代码没进页面状态，先回去修编辑器定位）
# 2) 打 id 再原生点
bsk click '#pta-submit' --session $s --context $c --observation $o --json
```

打 id 的 JS：

```js
(function () {
  var b = [].slice.call(document.querySelectorAll('button')).filter(function (x) {
    return x.innerText.replace(/\s+/g, '') === '提交本题作答';
  })[0];
  if (!b) { return 'none'; }
  b.id = 'pta-submit';
  return JSON.stringify({ disabled: b.disabled });
})()
```

判题结果用关键词轮询（比记类名稳）：

```js
(function () {
  var t = document.body.innerText;
  var keys = ['答案正确', '部分正确', '答案错误', '格式错误', '运行超时', '内存超限', '编译错误', '非零返回', '评测中', '等待评测', '排队中'];
  return keys.filter(function (k) { return t.indexOf(k) >= 0; }).join('/');
})()
```

`Wait-PtaVerdict` 每 2 秒轮询一次，直到出现终态关键词或超时。
**「排队中，前方还有 N 个提交」是评测队列，不是失败**：此时点一次「刷新」再读，不要重复提交。

- 结果详情里先看**第一个**失败用例的输入/期望/实际，别整段重写。
- 部分正确通常是边界或格式问题（行尾空格、多组输入未读完）。

## 提交前自检

- [ ] 语言是 `Python (python3)`（页面底部会显示当前语言）
- [ ] 函数题只写函数体，无多余主流程
- [ ] 本地 `local-judge.py` 样例全过（含行尾换行）
- [ ] 答案编辑器 `state.doc` 与文件逐字一致（长度也对上），「提交本题作答」的 `disabled` 为 `false`
- [ ] 未超过提交次数限制
