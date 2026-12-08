# 变更记录

格式：`## vX.Y — yyyy-mm-dd` + 变更点。改完必须跑 `scripts\validate-skill.ps1`。

## v1.2 — 2026-12-03

- `Invoke-BskAct` 改为同时带 `--context` 和 `--observation`（缺 observation 会 `permission_denied / observation_required`），失败自动重新 sync 重试
- `Start-OjSession -Url` 不再用 `bsk navigate`（同样需要 observation），改为 JS `location.href` + 等待
- `Set-PtaCode` 判据换成唯一 `contenteditable="true"` 的 `.cm-editor`，写入改走 `EditorView.dispatch`（`cmTile.view`），回读 `state.doc` 逐字比对，并先清重复的 `#pta-answer`
- `Invoke-PtaSubmit` 改为打 id 后原生 `bsk click`（JS `.click()` 不产生提交记录），提交前先检查 `disabled`
- `Wait-PtaVerdict` 把「排队中」算未完成、超时放宽到 60 秒，新增 `-Refresh` 每 3 轮点一次「刷新」
- 文档同步：`SKILL.md` 第 1/5/6 步与铁律表、`references/pta-page.md` 的编辑器表/填代码/提交判题段
- `references/lessons.md` 追加 6 条 2026-12-03 实测教训

## v1.1 — 2026-12-03

- 新增 `references/lessons.md`：append-only 经验库，agent 发现坑就追加一条
- 新增 `scripts/validate-skill.ps1`：frontmatter、绝对路径、密钥、引用文件、ps1 语法一键校验
- `SKILL.md` 增加「维护：发现问题怎么回写」一节
- 修正：`--session-idle` 属于 `daemon start`，不是 `session start`
- 修正：`.cm-content` 会命中样例编辑器，改为识别答案编辑器（`#pta-answer`）
- 新增 `variants/doubao-智能体提示词.md`

## v1.0 — 2026-12-03

- 首版：SKILL.md + bsk 机制/PTA 页面参考 + bsk-oj.ps1 + local-judge.py
