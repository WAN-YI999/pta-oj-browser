<#
.SYNOPSIS
    bsk 浏览器自动化 + PTA 做题辅助函数（PowerShell 5.1+）。
.DESCRIPTION
    点源（dot-source）后使用：
        . .\scripts\bsk-oj.ps1
        $sid = Start-OjSession
        $ctx = Sync-Ctx
        Invoke-BskAct @('click', '@e8')
    所有函数都走 bsk CLI（--json），不依赖任何 agent 专属工具。
#>

$script:Bsk = $env:BSK_EXE
if (-not $script:Bsk) {
    $cand = Join-Path $env:USERPROFILE '.local\bin\bsk.exe'
    if (Test-Path $cand) { $script:Bsk = $cand }
    else {
        $cmd = Get-Command bsk.exe -ErrorAction SilentlyContinue
        if ($cmd) { $script:Bsk = $cmd.Source }
    }
}
if (-not $script:Bsk) { throw ' 未找到 bsk.exe：设置 $env:BSK_EXE 或把它放进 PATH。' }

$script:Session = $null
$script:JsFile = Join-Path $env:TEMP 'bsk-oj-eval.js'

function Invoke-Bsk {
    param([string[]]$BskArgs)
    $raw = (& $script:Bsk @BskArgs 2>&1 | Out-String).Trim()
    $code = $LASTEXITCODE
    $json = $null
    if ($raw) {
        $i1 = $raw.IndexOf('{'); $i2 = $raw.IndexOf('[')
        $start = -1
        if ($i1 -ge 0 -and $i2 -ge 0) { $start = [Math]::Min($i1, $i2) }
        elseif ($i1 -ge 0) { $start = $i1 }
        elseif ($i2 -ge 0) { $start = $i2 }
        if ($start -ge 0) { try { $json = $raw.Substring($start) | ConvertFrom-Json } catch { $json = $null } }
    }
    [pscustomobject]@{ Code = $code; Raw = $raw; Json = $json }
}

function Assert-BskReady {
    $st = Invoke-Bsk @('status', '--json')
    if ($st.Code -ne 0) {
        throw ("daemon 不可用：{0}`n在自己的终端执行 `bsk daemon start`，或把 `bsk daemon start --foreground` 放进持久任务。" -f $st.Raw)
    }
    if ($st.Json.version_skew_browsers -and @($st.Json.version_skew_browsers).Count -gt 0) {
        throw 'CLI 与浏览器扩展协议不一致：先 bsk update，再重启 daemon。'
    }
    if (-not $st.Json.browsers -or @($st.Json.browsers).Count -eq 0) {
        throw '没有已连接的浏览器：打开 Edge，确认 BrowserSkill 扩展显示「已连接」。'
    }
    return $st.Json
}

function Start-OjSession {
    param([int]$IdleMinutes = 30, [string]$Url = '')
    Assert-BskReady | Out-Null
    # 注意：会话空闲超时是 daemon 级参数（bsk daemon start --session-idle 30m），
    # session start 本身没有 --session-idle。这里保留参数只为调用方语义清晰。
    $s = Invoke-Bsk @('session', 'start', '--json')
    if ($s.Code -ne 0) { throw "创建会话失败：$($s.Raw)" }
    $script:Session = [string]$s.Json.session_id
    if ($Url) {
        # navigate 需要 observation；用 JS 改地址更省事，改完等页面稳定
        Invoke-BskJs ("location.href='" + $Url + "';'nav'") | Out-Null
        Start-Sleep -Seconds 6
    }
    return $script:Session
}

function Set-OjSession {
    param([string]$Id)
    $script:Session = $Id
    return $script:Session
}

function Stop-OjSession {
    if (-not $script:Session) { return }
    Invoke-Bsk @('session', 'stop', $script:Session, '--json') | Out-Null
    $script:Session = $null
}

function Sync-Obs {
    param([int]$Retry = 4)
    if (-not $script:Session) { throw '还没有会话：先 Start-OjSession。' }
    for ($i = 0; $i -lt $Retry; $i++) {
        $r = Invoke-Bsk @('cooperate', 'sync', '--session', $script:Session, '--json')
        if ($r.Json -and $r.Json.context_id) { return $r.Json }
        if ($r.Raw -match 'not registered') { throw '会话已失效（空闲回收或窗口被关）：重新 Start-OjSession。' }
        Start-Sleep -Milliseconds 600
    }
    throw ' cooperate sync 连续失败：页面正在跳转或被人工接管。'
}

function Sync-Ctx {
    param([int]$Retry = 4)
    return [string](Sync-Obs -Retry $Retry).context_id
}

function Invoke-BskAct {
    # 0.5.x：动作需要 context_id + observation_id 两个值，缺 observation 会 permission_denied
    param([string[]]$Argv, [int]$Retry = 3)
    $last = ''
    for ($i = 0; $i -lt $Retry; $i++) {
        $o = Sync-Obs
        $full = @() + $Argv + @('--session', $script:Session, '--context', $o.context_id,
                                '--observation', $o.observation_id, '--json')
        $r = Invoke-Bsk $full
        if ($r.Code -eq 0 -and ($null -eq $r.Json -or $r.Json.ok -ne $false)) { return $r }
        $last = $r.Raw
        if ($last -match 'cooperation_sync_required|observation') { Start-Sleep -Milliseconds 400; continue }
        return $r
    }
    throw "动作失败：$last"
}

function Invoke-BskJs {
    param([string]$Code)
    # 写文件再读，避免 PowerShell 传参吞引号/乱码；文件必须 UTF-8 无 BOM
    [IO.File]::WriteAllText($script:JsFile, $Code, (New-Object Text.UTF8Encoding($false)))
    $ctx = Sync-Ctx
    $js = Get-Content -Raw -Encoding UTF8 $script:JsFile
    $r = Invoke-Bsk @('evaluate', $js, '--session', $script:Session, '--context', $ctx, '--unverified', '--json')
    if ($r.Json -and $r.Json.ok) { return $r.Json.value }
    throw "evaluate 失败：$($r.Raw)"
}

function Save-BskShot {
    param([string]$Path)
    for ($i = 0; $i -lt 3; $i++) {
        $s = Invoke-Bsk @('cooperate', 'sync', '--session', $script:Session, '--json')
        if (-not $s.Json.context_id) { Start-Sleep -Milliseconds 500; continue }
        $r = Invoke-Bsk @('screenshot', '--out', $Path, '--session', $script:Session, '--context', $s.Json.context_id, '--observation', $s.Json.observation_id, '--json')
        if ($r.Code -eq 0) { return $Path }
        Start-Sleep -Milliseconds 700
    }
    return $null
}

# ------------------------------------------------------------------ PTA 专用

function Get-PtaProblems {
    $js = @'
JSON.stringify({
  title: document.title,
  counter: (document.querySelector('.problem-summary, [class*=overview]') || {}).innerText || '',
  list: [].slice.call(document.querySelectorAll('a[href*="problemSetProblemId"]')).map(function (a) {
    var m = /problemSetProblemId=(\d+)/.exec(a.getAttribute('href') || '');
    return { text: a.innerText.trim(), pid: m ? m[1] : '' };
  }).filter(function (x) { return x.pid; })
})
'@
    return (Invoke-BskJs $js | ConvertFrom-Json)
}

function Read-PtaStatement {
    # 题面正文（含杂音）+ 每个代码块。PTA 的样例/裁判代码都是 CodeMirror 块，
    # 头部面板里有 [ in ] / [ out ] / [ Python ] 标签，据此归类最稳。
    $js = @'
(function () {
  var main = document.querySelector('main') || document.body;
  var blocks = [].slice.call(document.querySelectorAll('.cm-editor')).map(function (ed) {
    var label = '';
    var panel = ed.querySelector('.cm-panel, .cm-panels');
    if (panel) { label = (panel.innerText.split('\n')[0] || '').trim(); }
    var content = ed.querySelector('.cm-content');
    return { label: label, text: content ? content.innerText : '' };
  }).filter(function (b) { return /^\[/.test(b.label); });
  return JSON.stringify({
    title: document.title.split(' - ')[0],
    text: main.innerText.replace(/\n{3,}/g, '\n\n').trim(),
    blocks: blocks
  });
})()
'@
    $data = Invoke-BskJs $js | ConvertFrom-Json

    $chrome = @('Toggle Sidebar', '函数题', '编程题', '题目描述', '上一题', '下一题', '全屏浏览',
                '切换布局', '测试用例', '查看上次提交', '提交本题作答', '题目总览', '概览',
                '题目列表', '提交列表', '排名', '答题中', '复制内容', '格式', '全屏', '收起')
    $lines = @()
    foreach ($line in ($data.text -split "`n")) {
        $s = $line.Trim()
        if (-not $s) { $lines += ''; continue }
        if ($chrome -contains $s) { continue }
        if ($s -match '^分数\s*\d+$') { continue }
        if ($s -match '^(作者|单位)\s') { continue }
        if ($s -match '代码长度限制|时间限制|内存限制') { continue }
        $lines += $line.TrimEnd()
    }
    $body = (($lines -join "`n") -replace "\n{3,}", "`n`n").Trim()

    $sampleIn = ''
    $sampleOut = ''
    $template = ''
    foreach ($b in @($data.blocks)) {
        $label = [string]$b.label
        if ($label -match '\[ ?in ?\]') { $sampleIn = ([string]$b.text).Trim() }
        elseif ($label -match '\[ ?out ?\]') { $sampleOut = ([string]$b.text).Trim() }
        elseif ($label -match '^\[') { if (-not $template) { $template = ([string]$b.text).Trim() } }
    }

    return [pscustomobject]@{
        Title     = [string]$data.title
        Body      = $body
        SampleIn  = $sampleIn
        SampleOut = $sampleOut
        Template  = $template
        Blocks    = @($data.blocks)
    }
}

function Set-PtaCode {
    # 答案编辑器是唯一 contenteditable="true" 的 .cm-editor；不能按面板文字判（题面块首行也可能是「复制内容」）。
    # 写入走 CodeMirror 6 的 EditorView.dispatch（.cm-content 上的 cmTile.view）：fill / 剪贴板 / beforeinput 都无效。
    param([Parameter(Mandatory = $true)][string]$File)
    if (-not (Test-Path -LiteralPath $File)) { throw "找不到代码文件：$File" }
    $code = (Get-Content -Raw -Encoding UTF8 -LiteralPath $File).TrimEnd("`r", "`n")
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($code))

    $mark = @'
(function () {
  var eds = [].slice.call(document.querySelectorAll('.cm-editor'));
  eds.forEach(function (e) { if (e.id === 'pta-answer') { e.removeAttribute('id'); } });
  var pick = null;
  eds.forEach(function (e) {
    var c = e.querySelector('.cm-content');
    if (c && c.getAttribute('contenteditable') === 'true') { pick = e; }
  });
  if (!pick) { return JSON.stringify({ ok: false, reason: 'no-editable' }); }
  pick.id = 'pta-answer';
  var c = pick.querySelector('.cm-content');
  var v = c && c.cmTile && c.cmTile.view;
  return JSON.stringify({ ok: true, idx: eds.indexOf(pick), hasView: !!v, docLen: v ? v.state.doc.length : -1 });
})()
'@
    $mk = Invoke-BskJs $mark | ConvertFrom-Json
    if (-not $mk.ok) { throw '页面上没有可编辑的答案编辑器（contenteditable=true 的 .cm-editor 找不到）。' }
    if (-not $mk.hasView) { throw '答案编辑器拿不到 EditorView（.cm-content 上没有 cmTile.view）：站点可能改版。' }

    # 中文经 base64 注入，避开命令行编码问题
    $set = @'
(function () {
  var u = Uint8Array.from(atob('__B64__'), function (c) { return c.charCodeAt(0); });
  var text = new TextDecoder('utf-8').decode(u);
  var c = document.querySelector('#pta-answer .cm-content');
  var v = c && c.cmTile && c.cmTile.view;
  if (!v) { return 'no-view'; }
  v.focus();
  v.dispatch({ changes: { from: 0, to: v.state.doc.length, insert: text }, selection: { anchor: text.length } });
  return JSON.stringify({ docLen: v.state.doc.length, lines: v.state.doc.lines });
})()
'@
    $set = $set.Replace('__B64__', $b64)
    Invoke-BskJs $set | Out-Null

    # 逐字回读 state.doc（innerText 在 CM6 上会丢内容）
    $check = @'
(function () {
  var u = Uint8Array.from(atob('__B64__'), function (c) { return c.charCodeAt(0); });
  var expect = new TextDecoder('utf-8').decode(u);
  var c = document.querySelector('#pta-answer .cm-content');
  var v = c && c.cmTile && c.cmTile.view;
  var a = v ? v.state.doc.toString() : '';
  var btn = [].slice.call(document.querySelectorAll('button')).filter(function (x) {
    return x.innerText.replace(/\s+/g, '') === '提交本题作答';
  })[0];
  return JSON.stringify({
    match: a.replace(/\s+$/, '') === expect.replace(/\s+$/, ''),
    len: a.length, expectLen: expect.length,
    submitDisabled: btn ? btn.disabled : null
  });
})()
'@
    $check = $check.Replace('__B64__', $b64)
    $r = Invoke-BskJs $check | ConvertFrom-Json
    return [pscustomobject]@{
        Selector       = '#pta-answer .cm-content'
        EditorIdx      = $mk.idx
        Length         = $r.len
        ExpectedLength = $r.expectLen
        SubmitDisabled = $r.submitDisabled
        FirstLine      = (($code -split "`n")[0]).TrimEnd()
        Match          = [bool]$r.match
    }
}

function Invoke-PtaSubmit {
    # JS button.click() 是不可信事件，页面不会生成提交记录；必须打 id 后原生 click。
    $js = @'
(function () {
  var bs = [].slice.call(document.querySelectorAll('button')).filter(function (b) {
    return b.innerText.replace(/\s+/g, '') === '提交本题作答';
  });
  if (!bs.length) { return 'no-submit-button'; }
  if (bs[0].disabled) { return 'submit-disabled'; }
  bs[0].id = 'pta-submit';
  return 'tagged';
})()
'@
    $tag = [string](Invoke-BskJs $js)
    if ($tag -ne 'tagged') { return $tag }
    Invoke-BskAct @('click', '#pta-submit') | Out-Null
    return 'clicked'
}

function Wait-PtaVerdict {
    # 「排队中，前方还有 N 个提交」是评测队列，不是失败：点一次刷新继续等，不要重复提交。
    param([int]$TimeoutSeconds = 60, [switch]$Refresh)
    $js = @'
(function () {
  var t = document.body.innerText;
  var keys = ['答案正确', '部分正确', '答案错误', '格式错误', '运行超时', '内存超限', '编译错误', '非零返回', '评测中', '等待评测', '排队中'];
  return keys.filter(function (k) { return t.indexOf(k) >= 0; }).join('/');
})()
'@
    $refresh = @'
(function () {
  var b = [].slice.call(document.querySelectorAll('button,a')).filter(function (x) {
    return x.innerText.replace(/\s+/g, '') === '刷新';
  })[0];
  if (b) { b.id = 'pta-refresh'; return 'tagged'; }
  return 'none';
})()
'@
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $last = ''
    $n = 0
    while ((Get-Date) -lt $deadline) {
        $last = [string](Invoke-BskJs $js)
        if ($last -and $last -notmatch '评测中|等待评测|排队中') { return $last }
        $n++
        if ($Refresh -and ($n % 3 -eq 0)) {
            if ([string](Invoke-BskJs $refresh) -eq 'tagged') { Invoke-BskAct @('click', '#pta-refresh') | Out-Null }
        }
        Start-Sleep -Seconds 2
    }
    return $last
}
