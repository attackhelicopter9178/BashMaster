# BashMaster 自动补全插件 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 新增第三个内置插件 `autocomplete`，在交互式 Bash 中按行尾右箭头，把当前行补成最近一条前缀匹配的历史命令，只追加后缀。

**Architecture:** 插件走现有 ABI（`plugins/autocomplete.sh`，`init/startup/cli`）。匹配逻辑拆成纯函数（`_bm_autocomplete_parse` 归一化历史、`_bm_autocomplete_pick` 选最近匹配），再加 `bind -x` 入口 `_bm_autocomplete_accept` 操作 `READLINE_LINE/POINT`。历史来自 `( unset HISTTIMEFORMAT; history 2000 )`；Bash<4 或非交互式自动降级。

**Tech Stack:** 纯 Bash（插件要求 4.0+，基座其余保持 3.2 兼容）、readline `bind -x`、`fc`/`history` 内建、纯 Bash 测试脚本。

**Spec:** `docs/superpowers/specs/2026-12-05-autocomplete-design.md`

## Global Constraints

- 纯 Bash；无运行时外部依赖。插件要求 Bash 4.0+，`BASH_VERSINFO[0] < 4` 时自动禁用。
- 插件名必须匹配 `^[a-z][a-z0-9_]*$`；`BM_PLUGIN_NAME="autocomplete"` 与文件名一致。
- 只在 `[[ $- == *i* ]]` 且插件启用时绑定按键；非交互不绑定、不输出。
- 历史来源：`( unset HISTTIMEFORMAT; history 2000 ) 2>/dev/null`。
- 禁止 `eval`/`source` 历史或数据；历史只作字符串写入 `READLINE_LINE`。
- `set -u`/`set -e` 下安全：一律 `${var-}` 展开，入口函数末尾 `return 0`。
- 只追加后缀；光标不在行尾时只右移一格。
- 跳过空 buffer、与 buffer 完全相同的条目；多行条目与含 `\r`/ESC 的条目丢弃。
- 每个任务完成后本地提交，不推送（沿用用户此前“本地提交”的选择）。

## Review Focus

1. 空 buffer / 无历史 → 不补、不报错（Task 1 `test_pick_empty_buffer`；Task 2 `test_accept_empty_line`）。
2. 光标不在行尾 → 只右移一格，不改行（Task 2 `test_accept_moves_cursor_when_not_at_end`）。
3. 历史条目与当前行完全相同 → 跳过，不重复补（Task 1 `test_pick_skips_exact_match`）。
4. 特殊字符 `* ? [ ] $ ` 反引号 空格 → 字面匹配、不执行（Task 1 `test_pick_literal_specials`）。
5. 多行条目 / 控制字符 → 整条丢弃，不污染缓冲（Task 1 `test_parse_drops_multiline_and_control`）。
6. Bash<4 或非交互 → 不绑定、无输出（Task 2 `test_startup_noninteractive_silent`）。

---

### Task 1: 插件骨架与纯匹配逻辑

**Files:**
- Create: `plugins/autocomplete.sh`
- Create: `tests/test_autocomplete.sh`
- Modify: `tests/run.sh`（在 `plugins/quickcmd.sh` 之后加 `source "$ROOT/plugins/autocomplete.sh"`）

**Interfaces:**
- Produces:
  - `BM_PLUGIN_NAME="autocomplete"`、`BM_PLUGIN_VERSION="1.0.0"`。
  - `_bm_autocomplete_supported [major]`：0 = 支持；无参用 `BASH_VERSINFO[0]`；`major >= 4` 返回 0。
  - `_bm_autocomplete_parse`：stdin 每行一条 `history` 原始输出（首行带行号 `%5d` + 两个空格）；输出归一化候选，每条一行、无行号、旧→新；多行条目与含 `\r`/ESC 的条目丢弃。
  - `_bm_autocomplete_pick <buffer>`：stdin 为归一化候选；输出**最后**一个以 buffer 为前缀且不等于 buffer 的条目；无匹配返回 1。
  - `_bm_autocomplete_candidates`：输出 `_bm_autocomplete_parse` 处理后的当前历史候选。
  - `bm_autocomplete_init()`：空实现（无配置键）。
  - `bm_autocomplete_startup()` / `bm_autocomplete_cli()`：占位，Task 2/3 填。

- [x] **Step 1: 写失败测试**

在 `tests/test_autocomplete.sh` 定义并加入 `run_tests`：`test_supported_version`、`test_parse_normalizes_lines`、`test_parse_drops_multiline_and_control`、`test_pick_newest_prefix`、`test_pick_skips_exact_match`、`test_pick_empty_buffer`、`test_pick_literal_specials`。断言示例（用 `printf ... | _bm_autocomplete_pick 'git pu'`）：
- `_bm_autocomplete_supported 3` 返回 1，`4`、`5` 返回 0。
- parse 输入 `$'\tgit status\n\tgit push origin main\n'` → 输出 `git status\ngit push origin main`。
- parse 输入含续行 `$'\tgit commit \\\n-m x\n\tls\n'` → 只输出 `ls`（多行条目丢弃）。
- parse 输入 `$'\techo a\rb\n\tok\n'` → 只输出 `ok`。
- pick 候选 `git status` / `git push origin main` 对 buffer `git pu` → `git push origin main`。
- 候选含与 buffer 完全相同项 → 跳过。
- buffer 为空 → 返回 1、无输出。
- buffer 为 `echo $*[x]` → 命中字面含该串的候选，且不执行。

- [x] **Step 2: 运行测试确认失败**

Run: `bash tests/run.sh`
Expected: FAIL（函数未定义）。

- [x] **Step 3: 实现 `plugins/autocomplete.sh` 骨架与纯逻辑**

`_bm_autocomplete_parse` 用状态机：以行号（`^[[:space:]]*[0-9]+[[:space:]]{2}`）开头的行开启新条目并取捕获组为命令；其余行视为续行并把当前条目标记为多行（最终丢弃）；行内出现 `\r` 或 ESC 也标记丢弃。`_bm_autocomplete_pick` 遍历 stdin，用 `[[ $c == "$buf"* ]]` 且 `[[ $c != "$buf" ]]` 更新 `best`，最后输出 `best`。`_bm_autocomplete_candidates` 为 `( unset HISTTIMEFORMAT; history 2000 ) 2>/dev/null | _bm_autocomplete_parse`。

- [x] **Step 4: 运行测试确认通过**

Run: `bash tests/run.sh`
Expected: PASS，原有 48 个用例仍通过。

- [x] **Step 5: 提交**

```bash
git add plugins/autocomplete.sh tests/test_autocomplete.sh tests/run.sh
git commit -m "feat(autocomplete): add plugin skeleton and matching logic"
```

---

### Task 2: Readline 入口与按键绑定

**Files:**
- Modify: `plugins/autocomplete.sh`
- Modify: `tests/test_autocomplete.sh`

**Interfaces:**
- Consumes: `_bm_autocomplete_supported`、`_bm_autocomplete_candidates`、`_bm_autocomplete_pick`（Task 1）。
- Produces:
  - `_bm_autocomplete_accept()`：若 `READLINE_LINE` 含换行 → 返回；若 `READLINE_POINT < ${#READLINE_LINE}` → `READLINE_POINT=$((READLINE_POINT+1))` 并返回；空行 → 返回；否则取匹配并设置 `READLINE_LINE=$match`、`READLINE_POINT=${#match}`；始终 `return 0`。
  - `bm_autocomplete_startup()`：`_bm_autocomplete_supported` 且交互时，绑定 `\e[C`、`\eOC`（`bind -x`），尝试 `bind -m vi-insert -x`；全部 `2>/dev/null || :`。

- [x] **Step 1: 写失败测试**

在 `tests/test_autocomplete.sh` 增加 `test_accept_completes_at_end`、`test_accept_moves_cursor_when_not_at_end`、`test_accept_empty_line`、`test_startup_noninteractive_silent`。用 `history -c; history -s 'git push origin main'` 播种真实历史，再设置 `READLINE_LINE`/`READLINE_POINT` 调用 `_bm_autocomplete_accept`：
- 行尾 `git pu`（point=6）→ `READLINE_LINE` 为 `git push origin main`，point 等于其长度。
- point=3 → 只变 point=4，行不变。
- 空行 → 行与 point 不变。
- `bash -c '. plugins/autocomplete.sh; BASH_VERSINFO_OVERRIDE...'` 不便注入，改为断言 `bm_autocomplete_startup` 在非交互 runner 中不输出、返回 0。

- [x] **Step 2: 运行测试确认失败**

Run: `bash tests/run.sh`
Expected: FAIL（`_bm_autocomplete_accept` 未定义）。

- [x] **Step 3: 实现 accept 与 startup**

按接口实现；所有 `bind` 失败静默；入口函数末尾 `return 0`，避免用户 `set -e` 中断。

- [x] **Step 4: 运行测试确认通过**

Run: `bash tests/run.sh`
Expected: PASS。

- [x] **Step 5: 提交**

```bash
git add plugins/autocomplete.sh tests/test_autocomplete.sh
git commit -m "feat(autocomplete): bind right arrow to history completion"
```

---

### Task 3: CLI、默认启用与文档收尾

**Files:**
- Modify: `plugins/autocomplete.sh`
- Modify: `lib/config.sh:42`
- Modify: `install.sh:94`
- Modify: `tests/test_config.sh:7`
- Modify: `tests/test_install.sh:74`
- Modify: `tests/test_autocomplete.sh`
- Modify: `README.md`

**Interfaces:**
- Consumes: Task 1–2 接口。
- Produces:
  - `bm_autocomplete_cli <sub>`：`status` 打印支持/绑定/默认启用状态并返回 0；`test <prefix>` 用当前 shell 实时历史打印将补全的整行，无匹配返回 1；`off` 在当前 shell 把 `\e[C`/`\eOC` 恢复为 `forward-char` 并返回 0；未知子命令返回 1。

- [x] **Step 1: 写失败测试**

在 `tests/test_autocomplete.sh` 增加 `test_cli_status`、`test_cli_off_rebinds`、`test_cli_test_uses_history`。用 `history -c; history -s 'git push origin main'` 后断言 `bm_autocomplete_cli test 'git pu'` 输出整行、`bm_autocomplete_cli status` 返回 0、`bm_autocomplete_cli off` 返回 0。同时把 `tests/test_config.sh:7` 与 `tests/test_install.sh:74` 的默认断言改为 `banner quickcmd autocomplete`。

- [x] **Step 2: 运行测试确认失败**

Run: `bash tests/run.sh`
Expected: FAIL（CLI 未实现 / 默认值不符）。

- [x] **Step 3: 实现 CLI 与默认启用**

- `bm_autocomplete_cli` 按接口实现；`off` 用 `bind '"\e[C": forward-char'` 与 `bind '"\eOC": forward-char'`。
- `lib/config.sh` 默认改 `banner quickcmd autocomplete`。
- `install.sh` 初始 `bm.conf` 改 `BM_ENABLED_PLUGINS="banner quickcmd autocomplete"`。
- README：功能列表加 autocomplete（说明右箭头、Bash 4+、`bashmaster autocomplete off`），安全映射表补多行/控制字符与版本降级两条。

- [x] **Step 4: 运行测试确认通过**

Run: `bash tests/run.sh`
Expected: PASS（原 48 + 新增 autocomplete 用例）。

- [x] **Step 5: 提交**

```bash
git add plugins/autocomplete.sh lib/config.sh install.sh tests/test_config.sh tests/test_install.sh tests/test_autocomplete.sh README.md
git commit -m "feat(autocomplete): add CLI, enable by default, document"
```

---

## Self-Review

- **Spec coverage**：§2 目标→Task 1/2；§5.1 绑定→Task 2；§5.2 accept→Task 2；§5.3 pick→Task 1；§5.4 parse→Task 1；§5.5 CLI→Task 3；§6 安全→Task 2 的 guard 与 return 0；§7 测试→Task 1–3；§4 默认启用→Task 3。
- **Step scan**：每步只做一件事；测试步骤给出用例名与断言，实现步骤给签名与算法，无 TBD。
- **Type consistency**：`_bm_autocomplete_{supported,parse,pick,candidates,accept}`、`bm_autocomplete_{init,startup,cli}` 全计划一致。
- **Review Focus**：6 条均绑定到 Task 1/2 的具体用例。
- **Proportion**：计划只记录决策与接口，未写完整函数体。
