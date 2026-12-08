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
    if (-not $st.Json) { throw 'bsk status 未返回可解析的 JSON。' }
    if ($st.Json.version_skew -eq $true -or $st.Json.version_skew_browsers) {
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
    if ($s.Code -ne 0 -or -not $s.Json.session_id) { throw "创建会话失败：$($s.Raw)" }
    $script:Session = [string]$s.Json.session_id
    if ($Url) {
        Open-PtaProblem -PageUrl $Url | Out-Null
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
    $jsFile = [IO.Path]::GetTempFileName()
    try {
        [IO.File]::WriteAllText($jsFile, $Code, (New-Object Text.UTF8Encoding($false)))
        $js = Get-Content -Raw -Encoding UTF8 -LiteralPath $jsFile
    }
    finally { Remove-Item -LiteralPath $jsFile }
    $ctx = Sync-Ctx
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
  list: (function () {
    var current = /^\/problem-sets\/([^/]+)/.exec(location.pathname);
    var rows = [].slice.call(document.querySelectorAll('table tbody tr'));
    var seen = {};
    return [].slice.call(document.querySelectorAll('a[href*=problemSetProblemId]')).map(function (a) {
      var u = new URL(a.href), pid = u.searchParams.get('problemSetProblemId');
      var route = /^\/problem-sets\/([^/]+)\/.*\/type\/([^/]+)$/.exec(u.pathname);
      if (!current || !route || u.origin !== location.origin || route[1] !== current[1] || !pid || seen[pid]) { return null; }
      seen[pid] = true;
      var text = a.innerText.trim();
      var matches = rows.filter(function (row) {
        return row.cells.length >= 3 && row.cells[1].innerText.trim() === route[2] + '-' + text;
      });
      var marker = matches.length === 1 ? matches[0].cells[0].querySelector('svg use') : null;
      var icon = marker && (marker.getAttribute('href') || marker.getAttribute('xlink:href'));
      var state = icon === '#pat-check-small' ? 'Accepted' : icon === '#pat-close-small' ? 'NotAccepted' :
        matches.length === 1 && !matches[0].cells[0].textContent.trim() && !marker ? 'Unmarked' : 'Unknown';
      return { text: text, pid: pid, pageUrl: u.href, type: route[2], state: state,
        number: matches.length === 1 ? matches[0].cells[1].innerText.trim() : null,
        title: matches.length === 1 ? matches[0].cells[2].innerText.trim() : null };
    }).filter(Boolean);
  })()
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
  var headings = [].slice.call(main.querySelectorAll('h3'));
  var blocks = [].slice.call(document.querySelectorAll('.cm-editor')).map(function (ed) {
    var label = '';
    var panel = ed.querySelector('.cm-panel, .cm-panels');
    if (panel) {
      label = panel.innerText.split('\n').map(function (line) { return line.trim(); })
        .filter(function (line) { return /^\[[^\]]+\]$/.test(line); })[0] || '';
    }
    var content = ed.querySelector('.cm-content');
    var view = content && content.cmTile && content.cmTile.view;
    var heading = headings.filter(function (h) { return h.compareDocumentPosition(ed) & 4; }).pop();
    return { label: label, section: heading ? heading.innerText.trim() : '',
      text: view ? view.state.doc.toString() : (content ? content.innerText : '') };
  }).filter(function (b) { return /^\[/.test(b.label); });
  return JSON.stringify({
    pageUrl: location.href,
    problemId: new URL(location.href).searchParams.get('problemSetProblemId'),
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
    $interface = @()
    $judge = @()
    $samples = @()
    $pending = $null
    $samplePairsComplete = $true
    foreach ($b in @($data.blocks)) {
        $label = [string]$b.label
        if ($b.section -match '^函数接口定义') { $interface += [string]$b.text }
        if ($b.section -match '^裁判测试程序样例') { $judge += [string]$b.text }
        if ($label -match '\[ ?in ?\]') {
            if ($null -ne $pending) { $samplePairsComplete = $false }
            $pending = [string]$b.text
            $sampleIn = $pending.Trim()
        }
        elseif ($label -match '\[ ?out ?\]') {
            $sampleOut = ([string]$b.text).Trim()
            if ($null -eq $pending) { $samplePairsComplete = $false }
            else {
                $samples += [pscustomobject]@{ in = $pending; out = [string]$b.text }
                $pending = $null
            }
        }
        elseif ($label -match '^\[') { if (-not $template) { $template = ([string]$b.text).Trim() } }
    }

    $limits = @{}
    $statementLines = @($data.text -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    for ($i = 0; $i -lt $statementLines.Count; $i++) {
        if ($statementLines[$i] -match '^(代码长度限制|时间限制|内存限制)\s*[:：]?\s*(.*)$') {
            $label = $Matches[1]
            $value = $Matches[2]
            if (-not $value -and $i + 1 -lt $statementLines.Count -and $statementLines[$i + 1] -match '^\d+(?:\.\d+)?\s*(?:B|KB|MB|GB|ms|s)$') {
                $value = $statementLines[$i + 1]
            }
            $limits[$label] = $value
        }
    }
    return [pscustomobject]@{
        PageUrl   = [string]$data.pageUrl
        ProblemId = [string]$data.problemId
        Title     = [string]$data.title
        Body      = $body
        SampleIn  = $sampleIn
        SampleOut = $sampleOut
        Template  = $template
        FunctionInterface = @($interface)
        JudgeProgram = @($judge)
        Samples   = @($samples)
        SamplePairsComplete = $samplePairsComplete -and ($null -eq $pending)
        ResourceLimits = $limits
        Blocks    = @($data.blocks)
    }
}

function Set-PtaCode {
    # 答案编辑器是唯一 contenteditable="true" 的 .cm-editor；不能按面板文字判（题面块首行也可能是「复制内容」）。
    # 写入走 CodeMirror 6 的 EditorView.dispatch（.cm-content 上的 cmTile.view）：fill / 剪贴板 / beforeinput 都无效。
    param(
        [Parameter(Mandatory = $true)][string]$File,
        [Parameter(Mandatory = $true)][string]$PageUrl
    )
    if (-not (Test-Path -LiteralPath $File)) { throw "找不到代码文件：$File" }
    $code = [IO.File]::ReadAllText((Get-Item -LiteralPath $File -ErrorAction Stop).FullName)
    $code = $code.Replace("`r`n", "`n").Replace("`r", "`n")
    if (-not $code.Trim()) { throw '答案文件为空。' }
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($code))
    $url64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($PageUrl))

    $js = @'
(function () {
  function decode(encoded) {
    return new TextDecoder().decode(Uint8Array.from(atob(encoded), function (c) { return c.charCodeAt(0); }));
  }
  var url = new URL(location.href);
  if (url.origin !== 'https://pintia.cn' || !url.searchParams.get('problemSetProblemId') || url.href !== decode('__URL__')) {
    return JSON.stringify({ error: 'unexpected-page' });
  }
  var selector = '.cm-editor .cm-content[contenteditable=true]';
  var editors = document.querySelectorAll(selector);
  if (editors.length !== 1) { return JSON.stringify({ error: 'ambiguous-editor' }); }
  var editor = editors[0], view = editor.cmTile && editor.cmTile.view;
  if (!view) { return JSON.stringify({ error: 'no-view' }); }
  var text = decode('__B64__');
  if (view.state.doc.toString() !== text) {
    view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: text } });
  }
  var active = document.querySelectorAll(selector);
  var actual = view.state.doc.toString();
  var buttons = [].slice.call(document.querySelectorAll('button')).filter(function (b) {
    return b.getClientRects().length && b.innerText.replace(/\s+/g, '') === '提交本题作答';
  });
  var btn = buttons.length === 1 ? buttons[0] : null;
  return JSON.stringify({
    idx: [].indexOf.call(document.querySelectorAll('.cm-editor'), editor.closest('.cm-editor')),
    match: location.href === url.href && active.length === 1 && active[0] === editor && actual === text,
    len: actual.length,
    expectLen: text.length,
    submitDisabled: btn ? btn.disabled || btn.getAttribute('aria-disabled') === 'true' : null
  });
})()
'@
    $r = Invoke-BskJs ($js.Replace('__URL__', $url64).Replace('__B64__', $b64)) | ConvertFrom-Json
    if ($r.error) { throw "填码前置检查失败：$($r.error)" }
    return [pscustomobject]@{
        Selector       = '.cm-editor .cm-content[contenteditable=true]'
        EditorIdx      = $r.idx
        Length         = $r.len
        ExpectedLength = $r.expectLen
        SubmitDisabled = $r.submitDisabled
        FirstLine      = (($code -split "`n")[0]).TrimEnd()
        Match          = [bool]$r.match
    }
}

function Invoke-PtaSubmit {
    param(
        [Parameter(Mandatory = $true)][string]$PageUrl,
        [Parameter(Mandatory = $true)][string]$File,
        [string]$ExpectedHash
    )
    $bytes = [IO.File]::ReadAllBytes((Get-Item -LiteralPath $File -ErrorAction Stop).FullName)
    if ($ExpectedHash) {
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $hash = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '') }
        finally { $sha.Dispose() }
        if ($hash -cne $ExpectedHash) { return [pscustomobject]@{ State = 'Blocked'; Reason = 'answer-file-changed' } }
    }
    $reader = New-Object IO.StreamReader ([IO.MemoryStream]::new($bytes))
    try { $code = $reader.ReadToEnd() }
    finally { $reader.Dispose() }
    $code = $code.Replace("`r`n", "`n").Replace("`r", "`n")
    if (-not $code.Trim()) { throw '答案文件为空。' }
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($code))
    # JS button.click() 是不可信事件，页面不会生成提交记录；必须打 id 后原生 click。
    $js = @'
(function () {
  var url = new URL(location.href);
  var expectedUrl = new TextDecoder().decode(Uint8Array.from(atob('__URL__'), function(c) { return c.charCodeAt(0); }));
  if (url.origin !== 'https://pintia.cn' || !url.searchParams.get('problemSetProblemId') || url.href !== expectedUrl) { return 'unexpected-page'; }
  var editors = document.querySelectorAll('.cm-editor .cm-content[contenteditable=true]');
  var editor = editors.length === 1 && editors[0];
  var view = editor && editor.cmTile && editor.cmTile.view;
  var code = new TextDecoder().decode(Uint8Array.from(atob('__CODE__'), function(c) { return c.charCodeAt(0); }));
  if (!view || view.state.doc.toString() !== code) { return 'answer-changed'; }
  var bs = [].slice.call(document.querySelectorAll('button')).filter(function (b) {
    return b.getClientRects().length && b.innerText.replace(/\s+/g, '') === '提交本题作答';
  });
  if (bs.length !== 1) { return 'ambiguous-submit-button'; }
  if (bs[0].disabled || bs[0].getAttribute('aria-disabled') === 'true') { return 'submit-disabled'; }
  bs[0].setAttribute('data-pta-oj-submit', '__MARK__');
  return 'tagged';
})()
'@
    $url64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($PageUrl))
    $mark = [guid]::NewGuid().ToString('N')
    $tag = [string](Invoke-BskJs ($js.Replace('__URL__', $url64).Replace('__MARK__', $mark).Replace('__CODE__', $b64)))
    if ($tag -ne 'tagged') { return [pscustomobject]@{ State = 'Blocked'; Reason = $tag } }
    try {
        $r = Invoke-BskAct -Argv @('click', "[data-pta-oj-submit='$mark']") -Retry 1
        if ($r.Code -eq 0 -and $r.Json.ok -eq $true) {
            return [pscustomobject]@{ State = 'Clicked'; Reason = 'check-new-record-in-pta' }
        }
    }
    catch {
        return [pscustomobject]@{ State = 'Unknown'; Reason = $_.Exception.Message }
    }
    [pscustomobject]@{ State = 'Unknown'; Reason = 'no-confirmed-click-receipt' }
}

. (Join-Path $PSScriptRoot 'pta-workflow.ps1')
