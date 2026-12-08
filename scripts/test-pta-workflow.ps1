$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'pta-workflow.ps1')

function Assert-Equal($Actual, $Expected) {
    if ($Actual -cne $Expected) { throw "Expected [$Expected], got [$Actual]" }
}

function Open-PtaProblem { param($PageUrl) $PageUrl }
function Invoke-BskJs { 'https://pintia.cn/problem-sets/1/exam/submissions' }
function Set-PtaCode { param($File, $PageUrl) @{ Match = $true; SubmitDisabled = $false } }
function Invoke-PtaSubmit {
    param($File, $PageUrl, $ExpectedHash)
    $script:Clicks++
    @{ State = 'Unknown'; Reason = 'no-confirmed-click-receipt' }
}
function Get-PtaSubmissionSnapshot {
    param($PageUrl)
    $rows = @(@{ id = 'old'; verdict = '答案正确'; score = '10' })
    if ($script:Clicks -and $script:NewRecords) { $rows += $script:NewRecords }
    @{ available = $true; records = $rows }
}
function Start-Sleep { param($Seconds) }

$temp = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
try {
    $file = Join-Path $temp 'main.py'
    $cases = Join-Path $temp 'cases.json'
    [IO.File]::WriteAllText($file, 'print(42)')
    [IO.File]::WriteAllText($cases, '[{"in":"","out":"42\n"}]')
    $argsForProblem = @{
        PageUrl = 'https://pintia.cn/problem-sets/1/exam/problems/type/7?problemSetProblemId=2'
        File = $file
        Cases = $cases
        AttemptPath = (Join-Path $temp 'attempt.json')
        TimeoutSeconds = 1
    }

    $script:Clicks = 0
    $script:NewRecords = @()
    $result = Invoke-PtaProblem @argsForProblem
    Assert-Equal $result.State 'Unknown'
    Assert-Equal $script:Clicks 1

    $script:NewRecords = @(@{ id = 'new'; verdict = '排队中'; score = $null })
    $result = Invoke-PtaProblem @argsForProblem
    Assert-Equal $result.State 'Pending'
    Assert-Equal $result.SubmissionId 'new'
    Assert-Equal $script:Clicks 1

    $script:NewRecords = @(@{ id = 'new'; verdict = '部分正确'; score = '8' })
    $result = Invoke-PtaProblem @argsForProblem
    Assert-Equal $result.State 'Finished'
    Assert-Equal $result.SubmissionId 'new'
    Assert-Equal $result.Score '8'
    Assert-Equal $script:Clicks 1
    'Old verdict, lost receipt, pending queue and resumed verdict: OK'

    $argsForProblem.AttemptPath = Join-Path $temp 'ambiguous.json'
    $script:Clicks = 0
    $script:NewRecords = @(@{ id = 'a' }, @{ id = 'b' })
    $result = Invoke-PtaProblem @argsForProblem
    Assert-Equal $result.State 'Ambiguous'
    Assert-Equal $script:Clicks 1
    'Multiple new submissions: OK'

    $argsForProblem.AttemptPath = Join-Path $temp 'failed.json'
    [IO.File]::WriteAllText($file, 'print(41)')
    $script:Clicks = 0
    $result = Invoke-PtaProblem @argsForProblem
    Assert-Equal $result.State 'SampleFailed'
    Assert-Equal $script:Clicks 0
    'Local sample gate: OK'
}
finally {
    foreach ($item in [IO.Directory]::GetFiles($temp)) { [IO.File]::Delete($item) }
    [IO.Directory]::Delete($temp)
}
