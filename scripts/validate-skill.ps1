<#
.SYNOPSIS
    校验技能目录是否可安全迁移（frontmatter / 绝对路径 / 密钥 / 引用 / 语法）。
.DESCRIPTION
    用法：powershell -NoProfile -File .\scripts\validate-skill.ps1 [-Path <技能目录>]
    返回 0 = 通过；1 = 有错误。
#>
param([string]$Path = (Split-Path -Parent $PSScriptRoot))

$ErrorActionPreference = 'Stop'
$errors = New-Object System.Collections.ArrayList
$warns = New-Object System.Collections.ArrayList

function Add-Err([string]$m) { [void]$errors.Add($m) }
function Add-Warn([string]$m) { [void]$warns.Add($m) }

$skillMd = Join-Path $Path 'SKILL.md'
if (-not (Test-Path $skillMd)) { Add-Err "缺少 SKILL.md：$Path"; }
else {
    $md = Get-Content -Raw -Encoding UTF8 $skillMd
    $fm = [regex]::Match($md, '^---\r?\n(.*?)\r?\n---', 'Singleline')
    if (-not $fm.Success) { Add-Err 'SKILL.md 缺少 YAML frontmatter' }
    else {
        $yaml = $fm.Groups[1].Value
        $nameMatch = [regex]::Match($yaml, '(?m)^name:\s*(\S+)\s*$')
        $descMatch = [regex]::Match($yaml, '(?m)^description:\s*(.+)$')
        if (-not $nameMatch.Success) { Add-Err 'frontmatter 缺 name' }
        else {
            $name = $nameMatch.Groups[1].Value
            if ($name -notmatch '^[a-zA-Z0-9_-]{1,64}$') { Add-Err "name 不合法（只能字母数字-下划线，≤64）：$name" }
            if ($name -ne (Split-Path -Leaf $Path)) { Add-Warn "name($name) 与目录名($(Split-Path -Leaf $Path)) 不一致" }
        }
        if (-not $descMatch.Success) { Add-Err 'frontmatter 缺 description' }
        elseif ($descMatch.Groups[1].Value.Length -lt 20) { Add-Warn 'description 太短，搜索匹配度会差' }
        $extra = [regex]::Matches($yaml, '(?m)^([a-zA-Z_-]+):') | ForEach-Object { $_.Groups[1].Value } |
            Where-Object { @('name', 'description', 'allowed-tools', 'tags', 'metadata') -notcontains $_ }
        if ($extra) { Add-Warn ("frontmatter 里有非标准字段（部分 harness 会丢弃）：" + ($extra -join ', ')) }
    }

    # 引用的辅助文件是否存在
    $refs = [regex]::Matches($md, '(?<![\w/])((?:references|scripts|variants)/[\w\-.一-龥]+)') |
        ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique
    foreach ($r in $refs) {
        if (-not (Test-Path (Join-Path $Path ($r -replace '/', '\')))) { Add-Warn "正文引用了不存在的文件：$r" }
    }
}

# 所有文本文件：绝对个人路径 / 密钥
$textExt = @('.md', '.ps1', '.py', '.json', '.txt')
$files = Get-ChildItem $Path -Recurse -File | Where-Object { $textExt -contains $_.Extension.ToLower() }
foreach ($f in $files) {
    $txt = Get-Content -Raw -Encoding UTF8 $f.FullName
    $rel = $f.FullName.Substring($Path.Length).TrimStart('\')
    if ($txt -match '(?i)c:\\users\\[^\\\s]+') { Add-Err "含本机绝对路径：$rel" }
    if ($txt -match '(?i)\b(api[_-]?key|secret|password|passwd|token)\b\s*[:=]\s*[''"]?[A-Za-z0-9_\-]{12,}') {
        Add-Err "疑似写入了密钥/令牌：$rel"
    }
}

# PowerShell 语法
foreach ($ps1 in ($files | Where-Object { $_.Extension -eq '.ps1' })) {
    $errs = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($ps1.FullName, [ref]$null, [ref]$errs)
    if ($errs -and $errs.Count) { Add-Err ("PowerShell 语法错误 " + $ps1.Name + "：" + $errs[0].Message) }
    # 中文 .ps1 必须带 BOM，否则 PS 5.1 读成 ANSI
    $bytes = [IO.File]::ReadAllBytes($ps1.FullName)
    $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $nonAscii = $bytes | Where-Object { $_ -gt 127 } | Select-Object -First 1
    if ($nonAscii -and -not $hasBom) { Add-Err ("含中文但没有 UTF-8 BOM：" + $ps1.Name) }
}

# Python 语法
$py = Get-Command python -ErrorAction SilentlyContinue
foreach ($p in ($files | Where-Object { $_.Extension -eq '.py' })) {
    if (-not $py) { Add-Warn '没找到 python，跳过 .py 语法检查'; break }
    # 用 compile() 只做语法检查，避免生成 __pycache__
    & $py.Source -B -c "import sys; compile(open(sys.argv[1], encoding='utf-8').read(), sys.argv[1], 'exec')" $p.FullName 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { Add-Err ("Python 语法错误：" + $p.Name) }
}

"技能目录：$Path"
"文件数：$($files.Count)"
""
if ($warns.Count) { "警告：" ; $warns | ForEach-Object { "  - $_" } ; "" }
if ($errors.Count) { "错误：" ; $errors | ForEach-Object { "  - $_" } ; "校验未通过" ; exit 1 }
"校验通过 ✅"
exit 0
