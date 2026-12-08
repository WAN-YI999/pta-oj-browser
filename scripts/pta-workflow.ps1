function Open-PtaProblem {
    param(
        [Parameter(Mandatory = $true)][uri]$PageUrl,
        [ValidateRange(1, 300)][int]$TimeoutSeconds = 20
    )
    if (-not $PageUrl.IsAbsoluteUri -or $PageUrl.Scheme -ne 'https' -or $PageUrl.Authority -ne 'pintia.cn' -or
        $PageUrl.AbsolutePath -notmatch '^/problem-sets/[^/]+/' -or $PageUrl.Query -notmatch '[?&]problemSetProblemId=\d+(?:&|$)') {
        throw '需要带 problemSetProblemId 的 PTA 题目链接。'
    }
    if ((Invoke-BskJs 'location.href') -cne $PageUrl.AbsoluteUri) {
        $result = Invoke-BskAct -Argv @('navigate', $PageUrl.AbsoluteUri) -Retry 1
        if ($result.Code -ne 0 -or $result.Json.ok -eq $false) { throw "打开题目失败：$($result.Raw)" }
    }
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        $ready = Invoke-BskJs "JSON.stringify({ url: location.href, ready: !!document.querySelector('.cm-editor .cm-content[contenteditable=true]') })" |
            ConvertFrom-Json
        if ($ready.url -ceq $PageUrl.AbsoluteUri -and $ready.ready) { return $PageUrl.AbsoluteUri }
        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "题目尚未就绪：$PageUrl"
}

function Get-PtaSubmissionSnapshot {
    param(
        [Parameter(Mandatory = $true)][string]$PageUrl,
        [Parameter(Mandatory = $true)][string]$RecordsUrl
    )
    $problem = [uri]$PageUrl
    $records = [uri]$RecordsUrl
    $route = [regex]::Match($problem.AbsolutePath, '^(/problem-sets/[^/]+/exam)/problems/')
    if (-not $route.Success -or $records.GetLeftPart('Authority') -cne 'https://pintia.cn' -or
        $records.AbsolutePath -cne ($route.Groups[1].Value + '/submissions') -or $records.Query -or $records.Fragment) {
        throw '提交列表链接与目标题集不一致。'
    }
    $navigation = Invoke-BskAct -Argv @('navigate', $RecordsUrl) -Retry 1
    if ($navigation.Code -ne 0 -or $navigation.Json.ok -eq $false) {
        return [pscustomobject]@{ available = $false; reason = 'submission-list-navigation-failed' }
    }
    $url64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($PageUrl))
    $records64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($RecordsUrl))
    $js = @'
(function () {
  function decode(value) {
    return new TextDecoder().decode(Uint8Array.from(atob(value), function(c) { return c.charCodeAt(0); }));
  }
  var target = new URL(decode('__URL__'));
  var pid = target.searchParams.get('problemSetProblemId');
  if (target.origin !== 'https://pintia.cn' || decode('__RECORDS__') !== location.href || !pid) {
    return JSON.stringify({ available: false, reason: 'unexpected-page' });
  }
  var candidates = [].slice.call(document.querySelectorAll('table')).filter(function (table) {
    if (!table.getClientRects().length) { return false; }
    var header = table.querySelector('thead');
    if (!header) { return false; }
    return /提交|编号/.test(header.innerText) && /状态|结果/.test(header.innerText);
  });
  if (candidates.length !== 1) {
    return JSON.stringify({ available: false, reason: 'submission-table-unrecognized' });
  }
  var table = candidates[0];
  var headers = [].slice.call(table.querySelectorAll('thead th')).map(function (cell) { return cell.innerText.trim(); });
  var statusIndex = headers.findIndex(function (header) { return /^(状态|评测状态|判题结果|结果)$/.test(header); });
  var scoreIndex = headers.findIndex(function (header) { return /^(分数|得分)$/.test(header); });
  if (statusIndex < 0) { return JSON.stringify({ available: false, reason: 'status-column-unrecognized' }); }
  var rows = [].slice.call(table.querySelectorAll('tbody tr')).filter(function (row) { return row.getClientRects().length; });
  var result = [], ids = {};
  for (var i = 0; i < rows.length; i++) {
    var row = rows[i];
    if (/^(无提交记录|暂无数据|暂无提交记录)$/.test(row.innerText.trim())) { continue; }
    var links = [].slice.call(row.querySelectorAll('a[href]')).map(function (a) { return new URL(a.href); })
      .filter(function (u) { return u.origin === target.origin; });
    var problems = links.map(function (u) { return u.searchParams.get('problemSetProblemId'); }).filter(Boolean);
    if (!problems.length) { return JSON.stringify({ available: false, reason: 'submission-problem-unverified' }); }
    if (problems.some(function (p) { return p !== problems[0]; })) {
      return JSON.stringify({ available: false, reason: 'submission-problem-ambiguous' });
    }
    if (problems[0] !== pid) { continue; }
    var submissionIds = links.map(function (u) {
      var pathId = /\/submissions\/(\d+)\/?$/.exec(u.pathname);
      return u.searchParams.get('submissionId') || (pathId && pathId[1]);
    }).filter(Boolean);
    if (!submissionIds.length || submissionIds.some(function (id) { return id !== submissionIds[0]; }) ||
        ids[submissionIds[0]] || !row.cells[statusIndex]) {
      return JSON.stringify({ available: false, reason: 'submission-id-unverified' });
    }
    ids[submissionIds[0]] = true;
    result.push({ id: submissionIds[0], verdict: row.cells[statusIndex].innerText.trim(),
      score: scoreIndex >= 0 && row.cells[scoreIndex] ? row.cells[scoreIndex].innerText.trim() : null });
  }
  if (!rows.length) { return JSON.stringify({ available: false, reason: 'submission-table-not-ready' }); }
  return JSON.stringify({ available: true, records: result });
})()
'@
    $scriptText = $js.Replace('__URL__', $url64).Replace('__RECORDS__', $records64)
    for ($i = 0; $i -lt 8; $i++) {
        $snapshot = Invoke-BskJs $scriptText | ConvertFrom-Json
        if ($snapshot.available -or $snapshot.reason -notin @('unexpected-page', 'submission-table-unrecognized', 'submission-table-not-ready')) {
            return $snapshot
        }
        Start-Sleep -Milliseconds 350
    }
    $snapshot
}

function Save-PtaAttempt {
    param([string]$Path, $Attempt)
    $temp = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllText($temp, ($Attempt | ConvertTo-Json -Depth 6))
        if ([IO.File]::Exists($Path)) {
            [IO.File]::Replace($temp, $Path, [NullString]::Value)
        }
        else { [IO.File]::Move($temp, $Path) }
    }
    finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}

function Wait-PtaVerdict {
    param(
        [Parameter(Mandatory = $true)][string]$AttemptPath,
        [ValidateRange(1, 600)][int]$TimeoutSeconds = 60
    )
    # 调用方持有日志锁。每次轮询只读记录，因此恢复时不会触发提交。
    $attempt = Get-Content -LiteralPath $AttemptPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        $snapshot = Get-PtaSubmissionSnapshot -PageUrl $attempt.PageUrl -RecordsUrl $attempt.RecordsUrl
        if ($snapshot.available) {
            if (-not $attempt.SubmissionId) {
                $new = @($snapshot.records | Where-Object { $_.id -and $_.id -notin $attempt.BaselineIds })
                if ($new.Count -gt 1) {
                    $attempt.State = 'Ambiguous'
                    $attempt.Reason = 'multiple-new-records'
                    Save-PtaAttempt $AttemptPath $attempt
                    return $attempt
                }
                if ($new.Count -eq 1) {
                    $attempt.SubmissionId = [string]$new[0].id
                    Save-PtaAttempt $AttemptPath $attempt
                }
            }
            $record = @($snapshot.records | Where-Object { $_.id -ceq $attempt.SubmissionId })
            if ($record.Count -eq 1) {
                $attempt.Verdict = $record[0].verdict
                $attempt.Score = $record[0].score
                if ($attempt.Verdict -match '^(答案正确|部分正确|答案错误|格式错误|运行超时|内存超限|输出超限|编译错误|非零返回|运行错误|段错误|浮点错误|系统错误)$') {
                    $attempt.State = 'Finished'
                    $attempt.Reason = $null
                    Save-PtaAttempt $AttemptPath $attempt
                    return $attempt
                }
            }
        }
        else { $attempt.Reason = $snapshot.reason }
        Start-Sleep -Seconds 2
    } while ([DateTime]::UtcNow -lt $deadline)
    $attempt.State = if ($attempt.SubmissionId) { 'Pending' } else { 'Unknown' }
    if (-not $attempt.Reason) { $attempt.Reason = 'verdict-timeout' }
    Save-PtaAttempt $AttemptPath $attempt
    $attempt
}

function Invoke-PtaProblem {
    param(
        [Parameter(Mandatory = $true)][string]$PageUrl,
        [Parameter(Mandatory = $true)][string]$File,
        [Parameter(Mandatory = $true)][string]$Cases,
        [Parameter(Mandatory = $true)][string]$AttemptPath,
        [string]$JudgeFile = $File,
        [string]$Python = 'python',
        [ValidateRange(1, 600)][int]$TimeoutSeconds = 60
    )
    $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($AttemptPath)
    $lock = [IO.File]::Open("$path.lock", 'OpenOrCreate', 'ReadWrite', 'None')
    try {
        if ([IO.File]::Exists($path)) {
            $prior = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($prior.PageUrl -cne $PageUrl) { throw '尝试日志属于另一题。' }
            if ($prior.State -in @('Finished', 'Ambiguous')) { return $prior }
            Open-PtaProblem -PageUrl $PageUrl | Out-Null
            return Wait-PtaVerdict -AttemptPath $path -TimeoutSeconds $TimeoutSeconds
        }

        $before = @(Get-FileHash -LiteralPath @($File, $JudgeFile, $Cases) -ErrorAction Stop)
        Get-Command $Python -ErrorAction Stop | Out-Null
        $sampleLog = & $Python (Join-Path $PSScriptRoot 'local-judge.py') $JudgeFile --cases $Cases 2>&1
        if ($LASTEXITCODE -ne 0) { return [pscustomobject]@{ PageUrl = $PageUrl; State = 'SampleFailed'; Reason = ($sampleLog | Out-String) } }
        $after = @(Get-FileHash -LiteralPath @($File, $JudgeFile, $Cases) -ErrorAction Stop)
        if (($before.Hash -join '/') -cne ($after.Hash -join '/')) { throw '验样例过程中有文件变化，请重新验证。' }
        Open-PtaProblem -PageUrl $PageUrl | Out-Null
        $recordsUrl = Invoke-BskJs "(function () { var links = [].slice.call(document.links).filter(function (a) { return a.innerText.trim() === '提交列表'; }); return links.length === 1 ? links[0].href : ''; })()"
        if (-not $recordsUrl) {
            return [pscustomobject]@{ PageUrl = $PageUrl; State = 'Blocked'; Reason = 'submission-list-link-unrecognized' }
        }
        $baseline = Get-PtaSubmissionSnapshot -PageUrl $PageUrl -RecordsUrl $recordsUrl
        if (-not $baseline.available) {
            return [pscustomobject]@{ PageUrl = $PageUrl; State = 'Blocked'; Reason = $baseline.reason }
        }
        Open-PtaProblem -PageUrl $PageUrl | Out-Null
        $fill = Set-PtaCode -File $File -PageUrl $PageUrl
        if ($fill.Match -ne $true -or $fill.SubmitDisabled -ne $false) {
            return [pscustomobject]@{ PageUrl = $PageUrl; State = 'Blocked'; Reason = 'answer-or-submit-not-ready' }
        }
        if ((Get-FileHash -LiteralPath $File -ErrorAction Stop).Hash -cne $before[0].Hash) { throw '答案文件已改变，请重新验证。' }
        $attempt = [pscustomobject]@{
            PageUrl = $PageUrl
            RecordsUrl = $recordsUrl
            CodeHash = $before[0].Hash
            BaselineIds = @($baseline.records | ForEach-Object { $_.id })
            State = 'Unknown'
            Reason = 'click-not-yet-confirmed'
            SubmissionId = $null
            Attempts = 1
            Verdict = $null
            Score = $null
        }
        Save-PtaAttempt $path $attempt
        $click = Invoke-PtaSubmit -File $File -PageUrl $PageUrl -ExpectedHash $attempt.CodeHash
        if ($click.State -eq 'Blocked') {
            [IO.File]::Delete($path)
            $attempt.State = 'Blocked'
            $attempt.Reason = $click.Reason
            return $attempt
        }
        $attempt.Reason = $click.Reason
        Save-PtaAttempt $path $attempt
        Wait-PtaVerdict -AttemptPath $path -TimeoutSeconds $TimeoutSeconds
    }
    finally { $lock.Dispose() }
}

function Invoke-PtaBatch {
    param([Parameter(Mandatory = $true)][string]$Manifest)
    $manifestFile = Get-Item -LiteralPath $Manifest -ErrorAction Stop
    $entries = Get-Content -LiteralPath $manifestFile.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($entry in @($entries)) {
        $argsForProblem = @{
            PageUrl = $entry.PageUrl
            File = Join-Path $manifestFile.DirectoryName $entry.File
            Cases = Join-Path $manifestFile.DirectoryName $entry.Cases
            AttemptPath = Join-Path $manifestFile.DirectoryName $entry.AttemptPath
        }
        if ($entry.JudgeFile) { $argsForProblem.JudgeFile = Join-Path $manifestFile.DirectoryName $entry.JudgeFile }
        $result = Invoke-PtaProblem @argsForProblem
        $result
        if ($result.State -ne 'Finished') { break }
    }
}
